//! inspect — showing values: a tree of a value (its keys, what each
//! holds and its type, opened a level at a time and loaded as it opens),
//! a sparkline and a chart as canvas operations (a code field's lenses
//! draw from canvas operations too), and a table's column widths after a
//! drag at a header's edge (`table_view`'s `on_resize`).

use lib.view { row, column, text, spacer, button }
use lib.icons { icon }
use lib.message { msg }
use lib.debug { is_map_or_record }

// A range narrower than this is drawn as if it were flat.
let PLOT_SMALLEST_RANGE = 0.000000001
// The rows a value tree shows when `props.limit` says nothing.
let VALUE_TREE_ROWS_AT_MOST = 400
// How far each level of a value tree sits in from the one above it.
let VALUE_TREE_LEVEL_INDENT = 14.0

// ── a sparkline and a chart ──────────────────────────────────────────

// The least and most of `points` (numbers), apart by at least a little.
fn plot_value_range(points, options) = {
    let lowest = if options.lo != () => to_float(options.lo) else => to_float(fold(points, points[0], (extreme, value) => min(extreme, value)))
    let highest = if options.hi != () => to_float(options.hi) else => to_float(fold(points, points[0], (extreme, value) => max(extreme, value)))
    if highest - lowest < PLOT_SMALLEST_RANGE => (lowest - 1.0, highest + 1.0) else => (lowest, highest)
}

// `points` as points in the box (x, y, width, height), the first at its
// left edge, the last at its right, `lowest` at its bottom and `highest`
// at its top.
fn plot_points_in_box(points, x, y, width, height, lowest, highest) = {
    let point_count = len(points)
    let step = if point_count < 2 => 0.0 else => to_float(width) / to_float(point_count - 1)
    let span = highest - lowest
    let mut placed = []
    let mut index = 0
    for value in points {
        placed = placed + [(to_float(x) + step * to_float(index), to_float(y) + to_float(height) - (to_float(value) - lowest) / span * to_float(height))]
        index = index + 1
    }
    placed
}

/// A sparkline: the numbers `numbers` as a line across the box `(x, y,
/// width, height)`, its last point marked. `options`: `color` (a token, `"accent"`),
/// `fill` (true: the area under it, faintly), `width` (the line's, 1.5),
/// `lo` and `hi` (the range drawn; the numbers' own by default).
share fn sparkline_ops(numbers, x, y, width, height, options = #{}) = {
    if len(numbers) < 2 => return []
    let color = options.color ?? "accent"
    let (lowest, highest) = plot_value_range(numbers, options)
    let points = plot_points_in_box(numbers, x, y, width, height, lowest, highest)
    let last_point = points[len(points) - 1]
    let area = if options.fill == true => [{ op: "path", points: points + [(to_float(x + width), to_float(y + height)), (to_float(x), to_float(y + height))], close: true, fill: color + "/12" }] else => []
    area + [{ op: "path", points: points, stroke: color, width: options.width ?? 1.5 },
            { op: "circle", cx: last_point[0], cy: last_point[1], r: 2.5, fill: color }]
}

// A number short enough for an axis: 1.2k, 3.4M, 0.05.
fn short_axis_number(value) = {
    let magnitude = math.abs(to_float(value))
    if magnitude >= 1000000000.0 => to_string(math.round(to_float(value) / 100000000.0) / 10.0) + "G"
    else if magnitude >= 1000000.0 => to_string(math.round(to_float(value) / 100000.0) / 10.0) + "M"
    else if magnitude >= 10000.0 => to_string(math.round(to_float(value) / 100.0) / 10.0) + "k"
    else if magnitude >= 100.0 || magnitude == 0.0 => to_string(math.round(to_float(value)))
    else => {
        let rounded = math.round(to_float(value) * 100.0) / 100.0
        if rounded == math.floor(rounded) => to_string(to_int(rounded)) else => to_string(rounded)
    }
}

/// A chart of the numbers `numbers` filling `width × height`: three quiet rules with
/// their values at the left (the least, the middle, the most), the line
/// and the area under it, and how many points along the bottom.
/// `options`: `color`, `lo`, `hi`, `label` (said under the plot, at the
/// right), `size` (the labels', 11).
share fn chart_ops(numbers, width, height, options = #{}) = {
    if len(numbers) < 2 => return []
    let size = options.size ?? 11
    let (lowest, highest) = plot_value_range(numbers, options)
    let left = 8.0 + to_float(size) * 3.6
    let top = 8.0
    let bottom = to_float(size) + 14.0
    let plot_width = max(10.0, to_float(width) - left - 10.0)
    let plot_height = max(10.0, to_float(height) - top - bottom)
    let mut ops = []
    for rule in [0, 1, 2] {
        let value = lowest + (highest - lowest) * to_float(rule) / 2.0
        let rule_y = top + plot_height - plot_height * to_float(rule) / 2.0
        ops = ops + [{ op: "line", x1: left, y1: rule_y, x2: left + plot_width, y2: rule_y, color: if rule == 0 => "border" else => "hairline", width: 1 },
                     { op: "text", x: left - 6.0, y: rule_y - to_float(size) * 0.65, text: short_axis_number(value), size: size, align: "end", color: "muted" }]
    }
    let label = options.label ?? to_string(len(numbers)) + " points"
    ops + sparkline_ops(numbers, left, top, plot_width, plot_height, map_merge(options, { fill: true, lo: lowest, hi: highest })) +
        [{ op: "text", x: left + plot_width, y: top + plot_height + 6.0, text: label, size: size, align: "end", color: "muted" }]
}

// ── a tree of a value ────────────────────────────────────────────────

// The rows shown, depth first through what is open: (node, depth,
// more) — `more` true for the row after an open node's children that
// offers what it has not loaded.
fn value_tree_shown_rows(nodes, open, depth, limit, rows_so_far) = {
    let mut rows = rows_so_far
    for node in nodes {
        if len(rows) < limit => {
            rows = rows + [(node, depth, false)]
            let children = node.children
            let opened = (children != () || node.branch == true) && is_value_tree_node_open(open, node.id)
            if children != () && opened => { rows = value_tree_shown_rows(children, open, depth + 1, limit, rows) }
            if opened && node.more ?? 0 > 0 && len(rows) < limit => { rows = rows + [(node, depth, true)] }
        }
    }
    rows
}

fn is_value_tree_node_open(open, id) = if is_map_or_record(open) => map_get(open, id) == true else => contains(open, id)

/// A tree of a value: each node `#{ id, key, text, type, color, children,
/// branch, more }` is a row — its key, what it holds (`text`, in `color`,
/// a token), its type at the right — and a node with `children` (or
/// `branch: true`, its children not loaded yet) opens with a chevron or
/// a click: `on_toggle` is sent with its id (load what it holds then, and
/// open it in `open`, a list of ids or a map of id → true). `more` (a
/// count) says how many of its items are not loaded: a row offers them
/// (`props.on_more`, sent with the node's id). `props`: `limit` (rows at
/// most, 400), `size` (12), `row_height` (22), `name`.
share fn value_tree(key, roots, open, on_toggle, props = #{}) = {
    let limit = props.limit ?? VALUE_TREE_ROWS_AT_MOST
    let size = props.size ?? 12
    let row_height = props.row_height ?? 22
    let rows = value_tree_shown_rows(roots, open, 0, limit, [])
    let on_more = props.on_more
    let mut row_nodes = []
    for (node, depth, is_more) in rows {
        let id = to_string(node.id)
        let node_key = key + ":" + id
        let indent = to_float(depth) * VALUE_TREE_LEVEL_INDENT
        if is_more => {
            if on_more != () => {
                row_nodes = row_nodes + [row({ key: node_key + ":more", height: row_height, align: "center", pad: (0, 8, 0, 4.0 + indent + 30.0) }, [
                    button(node_key + ":more:b", to_string(node.more) + " more…", msg(on_more, node.id),
                           { height: row_height - 4, style: { bg: "transparent", border_width: 0, color: "link", size: size, pad: (0, 4, 0, 4), hover: { bg: "row_hover" } } })])]
            }
        } else => {
            let branch = node.children != () || node.branch == true
            let is_open = branch && is_value_tree_node_open(open, node.id)
            let label = node.key
            row_nodes = row_nodes + [row({ key: node_key, height: row_height, gap: 6, align: "center", pad: (0, 8, 0, 4.0 + indent),
                                msg: if branch => msg(on_toggle, node.id) else => (), a11y_role: if branch => "button" else => "group",
                                name: (if label == () => "" else => value_tree_label(label) + ": ") + (node.text ?? ""),
                                style: { radius: 4, hover: if branch => { bg: "row_hover" } else => () } }, [
                if branch => icon(node_key + ":chev", if is_open => "chevron.down" else => "chevron.right", { size: 10, color: "muted" })
                else => spacer_with_width(spacer(0), 10),
                if label == () => () else => text(node_key + ":k", value_tree_label(label), { size: size, font: "mono", color: "syn_property", truncate: true, max_width: 260 }),
                text(node_key + ":v", node.text ?? "", { size: size, font: "mono", color: node.color ?? "fg", truncate: true, width: "fill" }),
                if node.type == () => () else => text(node_key + ":t", node.type, { size: size - 1, color: "muted" })])]
        }
    }
    column({ key: key, width: "fill", gap: 0, a11y_role: "tree", name: props.name ?? "Value" }, row_nodes)
}

fn value_tree_label(value) = if typeof(value) == "String" => value else => show(value)

// A spacer of `width` pixels (a leaf's room where a branch has its chevron).
fn spacer_with_width(spacer_node, width) = map_set(spacer_node, "props", map_set(spacer_node.props, "width", width))

// ── a table's columns ────────────────────────────────────────────────

/// `columns` (a table's, `#{ title, width }`) after `table_view`'s
/// `on_resize` said `(column, width)`: that column the width, at least
/// `min_width` (48) pixels.
share fn columns_resized(columns, said, min_width = 48) = {
    let (column_index, width) = said
    map(enumerate(columns), (index_and_column) =>
        if index_and_column[0] == column_index => map_set(index_and_column[1], "width", max(to_float(min_width), to_float(width)))
        else => index_and_column[1])
}

test "a sparkline spans its box, the least at the bottom and the most at the top" {
    let ops = sparkline_ops([1, 3, 2], 10, 20, 100, 40)
    let line = ops[0]
    assert_eq(line.op, "path")
    assert_eq(line.points, [(10.0, 60.0), (60.0, 20.0), (110.0, 40.0)])
    assert_eq(ops[1].cx, 110.0)
    assert_eq(sparkline_ops([5], 0, 0, 10, 10), [])
    // a flat series is drawn across the middle
    let flat = sparkline_ops([2, 2], 0, 0, 10, 10)
    assert_eq(flat[0].points, [(0.0, 5.0), (10.0, 5.0)])
}

test "a chart's rules say the range" {
    let ops = chart_ops([0, 50, 100], 300, 120)
    let labels = map(filter(ops, (o) => o.op == "text"), (o) => o.text)
    assert_eq(labels, ["0", "50", "100", "3 points"])
    assert_eq(short_axis_number(1234567), "1.2M")
    assert_eq(short_axis_number(0.123), "0.12")
}

test "a value tree shows what is open, and offers what is not loaded" {
    let roots = [{ id: 1, key: "a", text: "1", type: "Int" },
                 { id: 2, key: "b", text: "[3 items]", type: "List", children: [{ id: 3, key: 0, text: "\"x\"", type: "String" }], more: 2 }]
    let shut = value_tree("t", roots, [], "toggle", { on_more: "more" })
    assert_eq(len(shut.children), 2)
    let opened = value_tree("t", roots, [2], "toggle", { on_more: "more" })
    let keys = map(opened.children, (r) => r.key)
    assert_eq(keys, ["t:1", "t:2", "t:3", "t:2:more"])
    assert_eq(columns_resized([{ title: "a", width: 100 }, { title: "b" }], (1, 20)), [{ title: "a", width: 100 }, { title: "b", width: 48.0 }])
}
