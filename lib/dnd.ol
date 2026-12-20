//! dnd — drag and drop's pure parts: what a press can drag, where a
//! drag may land, the insertion point in a list, and the pictures drawn
//! over a window while a drag is on (the runtime, lib/engine.ol, keeps
//! the drag itself and calls these).
//!
//! A program says what can be dragged and where it can land with props,
//! and hears only the drop:
//!
//!   `drag: #{ kind, data, label }`   on any node (a list's row too): a
//!                                    press on it that moves 4 pixels
//!                                    starts a drag of `data`
//!   `on_drop: msg`, `accepts: [kind]` on any node: a drag of a kind it
//!                                    accepts (any, without `accepts`)
//!                                    may land on it; on a `list_view`,
//!                                    between two of its rows
//!
//!   `on_files: msg`                  on any node: files from another
//!                                    program (a file manager) may be
//!                                    dropped on it; while they hover over
//!                                    the window every such node is
//!                                    outlined, and the drop sends `msg`
//!                                    with `#{ paths, window, zone, x, y }`
//!
//!   `drop_slot: i` on a zone's child, `drop_axis: "x"` on the zone:
//!                                    the zone lands between its children
//!                                    as a list between its rows (a row
//!                                    of tabs: across)
//!   `drop_sides: [side]` on a zone:  which part of it the pointer is
//!                                    over — "left", "right", "top",
//!                                    "bottom" (its outer third), else
//!                                    "center" — that half (or all of it)
//!                                    outlined (an editor split by a tab)
//!   `drop_outline: false` on a zone: nothing drawn over it (the program
//!                                    draws where it lands itself)
//!   `drag_rows: kind` on a tree:     a press on a row that moves starts a
//!                                    drag of its id (its picture its icon
//!                                    and label); with `on_drop`, the tree
//!                                    takes a drag into a folder — the row
//!                                    under the pointer when a branch, else
//!                                    its parent — outlined with what shows
//!                                    of it, and the drop says `row` (the
//!                                    row under it) and `into` (the folder;
//!                                    `()` the top); `drop_into: (model,
//!                                    data, into) => Bool` names a folder
//!                                    that refuses it (not outlined)
//!
//! The drop sends `on_drop` with `#{ kind, data, index, side, row, into,
//! alt, zone, from, from_window, window }` (`alt`: ⌥ held as it dropped,
//! a copy where the program makes one; `over` says it too): `index` the row the drag lands before, among
//! the list's rows (or the zone's slots) as they are (the dragged row
//! included; `()` on a zone that has neither), `side` the part of a zone
//! with `drop_sides`. While the drag is on, the picture of the dragged
//! node follows the pointer, the zone under it is outlined, and a line
//! shows where in a list it lands; Escape cancels. The program hears
//! `loom.drag` as a drag starts, moves to another place (`over`: its
//! zone, index and side), drops and is cancelled. The drag is the
//! runtime's, not the model's: a model that changes under it (a live
//! update) does not end it, and the picture is the node as it was
//! pressed.

use lib.view { role_of, key_of, prop, children_of }
use lib.icons { icon }
use lib.debug { is_map_or_record }

/// The pointer must move this far from the press before a drag starts:
/// less is a click.
share let DRAG_SLOP = 4.0

// A hex colour's digits, and the length of one without its strength
// (`"#2563eb"`).
let HEX_DIGITS = "0123456789abcdef"
let HEX_COLOR_LENGTH = 7
// How strong the accent is under a zone's outline, in percent.
let DROP_ZONE_TINT_PERCENT = 8
// A tree row's picture: its icon and pads, and about one character of
// its label.
let TREE_GHOST_FIXED_WIDTH = 48.0
let TREE_GHOST_CHARACTER_WIDTH = 8.0
// The line where a drag lands in a list is this thick.
let DROP_LINE_THICKNESS = 3.0
// The dragged picture's strength where transparency is not reduced.
let DRAG_GHOST_OPACITY = 0.94
// An edge of a zone is its outer third.
let DROP_EDGE_SHARE = 1.0 / 3.0

/// Does zone node `zone` take a drag of `kind`?
share fn zone_accepts_drag_kind(zone, kind) = {
    let accepted = prop(zone, "accepts")
    accepted == () || (typeof(accepted) == "List" && contains(accepted, kind))
}

fn drag_key_to_text(key) = if typeof(key) == "String" => key else => show(key)

// Props that act (a message, a drag, a drop, assistive actions): a
// picture of a node does none of them.
fn is_acting_prop(name) = name == "msg" || name == "drag" || name == "actions" || name == "context" || name == "accepts" || starts_with(name, "on_")

/// The picture of node `node` that follows the pointer: the same node,
/// its keys under `loom:drag:` (a key is a window's once), nothing in it
/// a control.
share fn drag_ghost_of_node(node) = {
    if node == () || !is_map_or_record(node) => return node
    let props = node.props
    let ghost_props = if props == () => #{} else => fold(map_keys(props), #{}, (kept, name) => if is_acting_prop(name) => kept else => map_set(kept, name, map_get(props, name)))
    let node_key = key_of(node)
    { role: role_of(node), key: if node_key == () => () else => "loom:drag:" + drag_key_to_text(node_key), props: ghost_props,
       children: map(children_of(node), (c) => drag_ghost_of_node(c)) }
}

/// The overlay layer that draws `child` at `(x, y)`, `width` wide (its own
/// height unless `height`): drawn over the page, never under the pointer,
/// never said.
share fn drag_overlay_layer(key, x, y, width, height, child) = { role: "overlay", key: key,
    props: { x: x, y: y, width: width, height: height }, children: [child] }

// A hex colour at `percent` percent strength (`"#2563eb"` → `"#2563eb1f"`).
fn hex_color_at_percent(color, percent) = {
    let strength = to_int(clamp(to_float(percent), 0.0, 100.0) * 255.0 / 100.0 + 0.5)
    if typeof(color) != "String" || str.length(color) != HEX_COLOR_LENGTH => color else => color + str.substring(HEX_DIGITS, strength / 16, strength / 16 + 1) + str.substring(HEX_DIGITS, strength % 16, strength % 16 + 1)
}

/// A zone outlined, as one that takes what is over it: an overlay
/// `key` at `box` (`(x, y, w, h)`). Files from another program hovering
/// over a window outline every zone in it that takes them.
share fn drop_zone_outline(key, box, accent) = {
    let (zone_x, zone_y, zone_width, zone_height) = box
    drag_overlay_layer(key, zone_x, zone_y, zone_width, zone_height,
        { role: "group", key: key + ":box", props: { dir: "column", width: "fill", height: "fill",
            style: { bg: hex_color_at_percent(accent, DROP_ZONE_TINT_PERCENT), border: "accent", border_width: 2, radius: 8 } }, children: [] })
}

/// The picture of a tree's row that follows the pointer (a row is the
/// tree's own drawing, not a node of its own): its icon and its label,
/// `key` the row's.
share fn tree_row_drag_ghost(key, label, icon_name) = { role: "group", key: key,
    props: { dir: "row", width: "fill", height: "fill", align: "center", gap: 6, pad: (0, 10, 0, 8) },
    children: (if icon_name == () => [] else => [icon(key + ":i", icon_name, { size: 16, color: "muted" })]) +
        [{ role: "text", key: key + ":t", props: { text: label ?? "", style: { valign: "center", truncate: true } }, children: [] }] }

/// About how wide a tree row's picture is for `label`: its icon, the
/// label at the tree's size, the pads (`max_width` at most).
share fn tree_row_drag_ghost_width(label, max_width) = min(max_width, TREE_GHOST_FIXED_WIDTH + TREE_GHOST_CHARACTER_WIDTH * to_float(str.length(label ?? "")))

/// What a drag draws over the window it is in, always three overlays (an
/// absent one empty, so the window's tree keeps its shape while the drag
/// moves): the zone under it outlined (`zone` its on-screen box, or
/// `()`), the line where it lands in a list (`line` `(x, y, w)`, or
/// `()`), and the picture `ghost`, its top left at `(ghost_x, ghost_y)`,
/// `ghost_width` by `ghost_height`. `accent` is the theme's; `solid`
/// (reduced transparency) draws the picture opaque; `round` and `edge`
/// are the outline's corner and border (a tree's row: its own corner and
/// a hairline).
share fn drag_overlay_layers(zone, line, ghost, ghost_x, ghost_y, ghost_width, ghost_height, accent, solid = false, round = 8, edge = 2) = {
    let outline = if zone == () => drag_overlay_layer("loom:drop", 0.0, 0.0, 0.0, 0.0, ()) else => {
        let (zone_x, zone_y, zone_width, zone_height) = zone
        drag_overlay_layer("loom:drop", zone_x, zone_y, zone_width, zone_height,
            { role: "group", key: "loom:drop:box", props: { dir: "column", width: "fill", height: "fill",
                style: { bg: hex_color_at_percent(accent, DROP_ZONE_TINT_PERCENT), border: "accent", border_width: edge, radius: round } }, children: [] })
    }
    let mark = if line == () => drag_overlay_layer("loom:drop:line", 0.0, 0.0, 0.0, 0.0, ()) else => {
        // across a list `(x, y, w)`; between slots side by side, a box `(x, y, w, h)`
        let (line_x, line_y, line_width, line_height) = if len(line) == 4 => line else => (line[0], line[1] - 1.0, line[2], DROP_LINE_THICKNESS)
        drag_overlay_layer("loom:drop:line", line_x, line_y, line_width, line_height,
            { role: "group", key: "loom:drop:bar", props: { dir: "column", width: "fill", height: "fill",
                style: { bg: "accent", radius: 2 } }, children: [] })
    }
    // the picture's frame a border wider than the node, so what it holds
    // keeps the node's own room (a tab's name is not cut by it)
    let picture = if ghost == () => drag_overlay_layer("loom:drag", 0.0, 0.0, 0.0, 0.0, ()) else => drag_overlay_layer("loom:drag", ghost_x - 1.0, ghost_y - 1.0, ghost_width + 2.0, ghost_height + 2.0,
        { role: "group", key: "loom:drag:frame", props: { dir: "column", width: "fill", height: "fill",
            style: { bg: "raised", opacity: if solid => 1.0 else => DRAG_GHOST_OPACITY, radius: 8, border: "accent", border_width: 1, clip: true } }, children: [ghost] })
    [outline, mark, picture]
}

/// The part of zone `box` (`(x, y, w, h)`) the point `(x, y)` is over,
/// among `sides`: an edge's outer third, else "center" (when listed; else
/// the nearest edge listed).
share fn drop_side_at_point(box, x, y, sides) = {
    let (box_x, box_y, box_width, box_height) = box
    let across = (x - box_x) / max(1.0, box_width)
    let down = (y - box_y) / max(1.0, box_height)
    let near = [("left", across), ("right", 1.0 - across), ("top", down), ("bottom", 1.0 - down)]
    let edges = col.sort_by(filter(near, (side_and_distance) => contains(sides, side_and_distance[0]) && side_and_distance[1] < DROP_EDGE_SHARE), (side_and_distance) => side_and_distance[1])
    if len(edges) > 0 => edges[0][0]
    else if contains(sides, "center") => "center"
    else => {
        let listed = col.sort_by(filter(near, (side_and_distance) => contains(sides, side_and_distance[0])), (side_and_distance) => side_and_distance[1])
        if len(listed) == 0 => () else => listed[0][0]
    }
}

/// The part of `box` a drop on `side` takes: its half on that side, or
/// all of it for "center".
share fn drop_side_box(box, side) = {
    let (box_x, box_y, box_width, box_height) = box
    match side {
        "left" => (box_x, box_y, box_width / 2.0, box_height),
        "right" => (box_x + box_width / 2.0, box_y, box_width / 2.0, box_height),
        "top" => (box_x, box_y, box_width, box_height / 2.0),
        "bottom" => (box_x, box_y + box_height / 2.0, box_width, box_height / 2.0),
        _ => box
    }
}

/// Where a drag at height `y` lands among a list's rows laid out now,
/// `rows` a list of `(index, top, bottom)` on screen in index order:
/// `(index, line_y)` — before the first row whose middle is below `y`,
/// else after the last; `(0, top)` when no row is laid out (`top` the
/// list's own top).
share fn drop_insertion_among_rows(rows, y, top) = {
    if len(rows) == 0 => return (0, top + 2.0)
    let mut found = ()
    for row_span in rows {
        let (index, row_top, row_bottom) = row_span
        if found == () && y < (row_top + row_bottom) / 2.0 => { found = (index, row_top) }
    }
    if found != () => found else => {
        let (index, row_top, row_bottom) = rows[len(rows) - 1]
        (index + 1, row_bottom)
    }
}

test "a zone's sides: an edge's outer third, else its middle; the half a side takes" {
    let b = (0.0, 0.0, 300.0, 300.0)
    assert_eq(drop_side_at_point(b, 20.0, 150.0, ["left", "right", "center"]), "left")
    assert_eq(drop_side_at_point(b, 280.0, 150.0, ["left", "right", "center"]), "right")
    assert_eq(drop_side_at_point(b, 150.0, 150.0, ["left", "right", "center"]), "center")
    assert_eq(drop_side_at_point(b, 150.0, 20.0, ["left", "right", "center"]), "center")
    assert_eq(drop_side_at_point(b, 150.0, 20.0, ["left", "right", "top", "bottom", "center"]), "top")
    assert_eq(drop_side_at_point(b, 140.0, 150.0, ["left", "right"]), "left")
    assert_eq(drop_side_box(b, "right"), (150.0, 0.0, 150.0, 300.0))
    assert_eq(drop_side_box(b, "center"), b)
}

test "a drag lands before the first row whose middle is below it" {
    let rows = [(4, 100.0, 140.0), (5, 140.0, 180.0), (6, 180.0, 220.0)]
    assert_eq(drop_insertion_among_rows(rows, 110.0, 90.0), (4, 100.0))
    assert_eq(drop_insertion_among_rows(rows, 150.0, 90.0), (5, 140.0))
    assert_eq(drop_insertion_among_rows(rows, 170.0, 90.0), (6, 180.0))
    assert_eq(drop_insertion_among_rows(rows, 500.0, 90.0), (7, 220.0))
    assert_eq(drop_insertion_among_rows([], 10.0, 90.0), (0, 92.0))
}

test "a picture of a node acts as nothing and shares no key" {
    let n = { role: "group", key: "card:1", props: { msg: "open", drag: { kind: "issue" }, on_drop: "x", name: "OT-1" },
               children: [{ role: "text", key: "card:1:t", props: { text: "OT-1" }, children: [] }] }
    let g = drag_ghost_of_node(n)
    assert_eq(key_of(g), "loom:drag:card:1")
    assert_eq(prop(g, "msg"), ())
    assert_eq(prop(g, "drag"), ())
    assert_eq(prop(g, "on_drop"), ())
    assert_eq(prop(g, "name"), "OT-1")
    assert_eq(key_of(children_of(g)[0]), "loom:drag:card:1:t")
    assert(zone_accepts_drag_kind({ props: #{} }, "issue"))
    assert(!zone_accepts_drag_kind({ props: { accepts: ["file"] } }, "issue"))
}
