//! view — the semantic tree a program's `view` answers.
//!
//! A node is `#{ role, key, props, children }`. Authors build it with the
//! constructors here; nothing in a view is a draw call. `view(model)`
//! answers a list of `window` nodes (or one), and a window opens when its
//! key appears and closes when it leaves.
//!
//! Layout props (lib/layout.ol): `width`, `height` (logical pixels, a
//! percentage `"30%"`, `"fill"` or `"fill:2"`, `"fit"`), `min`, `max`,
//! `min_width`, `max_width`, `min_height`, `max_height`, `align_self`;
//! on boxes `gap`, `pad`, `align`, `justify`. Style props pass through to
//! the engine (`bg`, `border`, `radius`, `color`, `size`, `weight`, …) in
//! `style`, over the theme's look for the role (lib/theme.ol).

use lib.icons { icon_ops }
use lib.debug { DEBUG_INSTRUMENTS_ON, build_memo_with_debug, is_map_or_record }

// The height of a segmented control's segments, and of a tab bar, unless
// its props say.
let SEGMENTED_HEIGHT = 22
let TAB_BAR_HEIGHT = 34
// A memo's entry: `(inputs, node)`.
let MEMO_ENTRY_INPUTS = 0
let MEMO_ENTRY_NODE = 1
// What `scope_node_for_guest` answers: `[node, dropped]`.
let SCOPED_NODE = 0
let SCOPED_DROPPED = 1

// Props any node may carry (beside its role's own):
//
//   `drag: #{ kind, data, label }`  it can be dragged (lib/dnd.ol): a
//       press that moves 4 pixels starts a drag of `data`; its picture
//       follows the pointer, into another of the program's windows too
//   `on_drop`, `accepts`  a drag of a kind it accepts lands on it: the
//       message's `arg` is `#{ kind, data, index, zone, from,
//       from_window, window }`; on a `list_view`, `index` is the row it
//       lands before (a line shows where)
//   `on_files`  files from another program (a file manager) land on it:
//       while they hover over the window it is outlined, and a drop sends
//       the message with `arg` `#{ paths, window, zone, x, y }`. Files
//       need a keyboard way too (an open panel: `open_file`)
//   `actions: [#{ label, msg, disabled }]`  its assistive actions: a
//       screen reader lists them (VoiceOver's Actions rotor on macOS;
//       a list's are its active row's too), and Shift-F10, a right
//       click, or `show_actions(key)` opens them as a menu; each sends
//       `msg` keyed by the node
//   `context`  its context menu: `[#{ label, msg, keys?, enabled?,
//       checked?, submenu?, command? } or "separator"]`, or a function
//       `(model, arg) => items` read as it opens (`arg`: the tree row's
//       id or the list row's index under the pointer, else
//       `context_arg`). A right click, a control-click, Shift-F10, the
//       Menu key or `show_context(key)` opens it — the platform's own
//       menu (macOS), the keys of `command` items said in it — and the
//       item chosen sends its `msg` (a list's items without an argument
//       take `arg`). Given as a list, its labelled items are the node's
//       assistive actions too
//   `description`  what assistive output says after its name (a card's
//       place: "In progress, 3 of 7")
//   `transition: #{ duration, curve, bounce, delay, animate, enter, exit }`
//       how the engine moves it, at the display's refresh with no turn
//       (SPEC §7): `animate` what eases when a frame changes it
//       (`["opacity", "box", "color"]` by default: its opacity, its place
//       and size, its colours; `"hover"`: its colours only as the pointer
//       comes and goes, a selection landing at once); `enter` the
//       pose it comes in from when it appears, `exit` the pose it leaves
//       to when it goes (`#{ opacity, x, y, scale }`); `duration` in ms
//       (200), `curve` "ease", "ease_in", "ease_out", "ease_in_out",
//       "linear" or "spring" (with `bounce` 0 … 0.9). Reduced motion makes
//       it instant, as does an engine without transitions and a headless
//       window (a test's frames are still unless it asks: `with_motion(s)`)

fn new_view_node(role, key, props, children) = {
    let given_props = props ?? #{}
    { role: role, key: key, props: if given_props.transition == () => given_props else => props_with_style_transition(given_props), children: children }
}

// A node's transition rides in its style (the engine's `transition`), on
// an engine that has transitions; an older one draws it still.
share let ENGINE_HAS_TRANSITIONS = gui.platform().transitions == true
fn props_with_style_transition(props) = {
    let rest = map_remove(props, "transition")
    if !ENGINE_HAS_TRANSITIONS => rest else => map_set(rest, "style", map_set(props.style ?? #{}, "transition", props.transition))
}

/// A node made already, with a `transition` (as the prop: a component's
/// child that comes in, a disclosure's body). `()` stays `()`.
share fn node_with_transition(node, transition) = if node == () || transition == () => node
    else => map_set(node, "props", props_with_style_transition(map_set(node.props ?? #{}, "transition", transition)))

// A node's children without the `()`s an `if` left: most lists have none,
// and a look costs less than the filter's call a child.
fn children_without_units(children) = {
    let given = children ?? []
    let mut clean = true
    for child in given { if child == () => { clean = false } }
    if clean => given else => filter(given, (child) => child != ())
}

/// A window: opened when its key appears in the view, closed when it
/// leaves. `props`: `title`, `size` `(w, h)`, `min` `(w, h)`, `at` `(x, y)`
/// (where on the screen it opens: its frame's top left), `resizable`,
/// `on_close` (the message the close button sends; without one, closing
/// the last window quits), `background`, `edited` (true while the
/// document it shows has unsaved edits: the dot in a Mac window's close
/// button). A changed `title` or `edited` reaches the open window.
/// `props.same` (optional): what the window's content depends on —
/// everything its view and its lists' sources read of the model. Shown
/// again with an equal `same` (and the same size, scroll, and open
/// selects), the window is not laid out or diffed again that frame: a
/// window beside another being typed in costs nothing.
share fn window(key, props, child) = new_view_node("window", key, props, [child])

/// Children laid out side by side. A row or a column with a `msg`
/// (and optional `disabled`) is one control — a list's row, a card: it
/// takes the focus, a click, Enter, or Space sends `msg`, and it is a
/// button to assistive output unless `a11y_role` says otherwise.
share fn row(props, children) = new_view_node("group", props.key, map_set(props, "dir", "row"), children_without_units(children))

/// Children laid out top to bottom.
share fn column(props, children) = new_view_node("group", props.key, map_set(props, "dir", "column"), children_without_units(children))

/// Children layered in one box, later ones on top.
share fn stack(props, children) = new_view_node("group", props.key, map_set(props, "dir", "stack"), children_without_units(children))

/// A flexible empty space along its parent's axis (`weight` shares it).
share fn spacer(weight = 1) = new_view_node("group", (), { spacer: true, weight: weight }, [])

/// A line between groups.
share fn separator(props = #{}) = new_view_node("separator", props.key, props, [])

/// Text. `props`: `wrap`, `truncate`, `size`, `weight`, `color`, `font`,
/// `align`, `muted`, `selectable`.
share fn text(key, content, props = #{}) = new_view_node("text", key, map_set(props, "text", if content == () => "" else => show_text(content)), [])

/// A heading, levels 1 to 4: the screen reader's outline.
share fn heading(level, content, props = #{}) = new_view_node("heading", props.key, #{ ...props, "text": show_text(content), "level": clamp(level, 1, 4) }, [])

/// A button that sends `message` when activated. `props`: `primary`,
/// `disabled`, `name` (for assistive output when the label is a symbol).
share fn button(key, label, message, props = #{}) = new_view_node("button", key, #{ ...props, "label": show_text(label), "msg": message }, [])

/// A single-line text field showing `value`; each edit sends `on_change`
/// with the new value as `arg`. `props`: `placeholder`, `on_submit`,
/// `name` (its label for assistive output), `secure`, `disabled`,
/// `pass_keys` (plain keys — `"up"`, `"down"`, `"tab"` — the field
/// hands to the commands instead of editing with them: a completion
/// list under the field moves with them).
share fn input(key, value, on_change, props = #{}) = new_view_node("input", key, #{ ...props, "value": show_text(value), "on_change": on_change }, [])

/// A multi-line text field (see `input`).
share fn textarea(key, value, on_change, props = #{}) = new_view_node("textarea", key, #{ ...props, "value": show_text(value), "on_change": on_change, "multiline": true }, [])

/// A checkbox: activating it sends `message` with the new state as `arg`.
share fn checkbox(key, label, checked, message, props = #{}) = new_view_node("checkbox", key, #{ ...props, "label": show_text(label), "checked": checked == true, "msg": message }, [])

/// A switch: on or off, a setting that applies at once. Activating it
/// (a press, Space) sends `message` with the new state as `arg`. Its box is
/// 36 × 24 (a pointer target), the track drawn inside. `props`: `name`
/// (what it switches, for assistive output: a switch says no label of
/// its own — a row's label is beside it), `disabled`.
share fn toggle(key, on, message, props = #{}) = new_view_node("switch", key, #{ ...props, "checked": on == true, "msg": message }, [])

/// A list with `at` selected; choosing a row sends `on_select` with its
/// index as `arg`. `items` is a list of texts, or a source for a list
/// too long to hold — only the rows on screen are laid out and asked
/// for:
///
///   `#{ count, row }`   `row(i)` the text of row `i`
///   `#{ count, node }`  `node(i)` the node of row `i` (a rich row: build
///                       it in a `memo`, so a row that did not change is
///                       neither built nor laid out again), or `()` for a
///                       row not yet held; `offsets` (optional) the
///                       running sum of the rows' heights, `count + 1` of
///                       them, when they differ
///
/// and either may say `loaded(i)`: false for a row it does not hold (or
/// holds stale). Each function has an `_in` form that takes the model
/// first — `node_in(model, i)`, `row_in`, `loaded_in`, `offsets_in(model)`
/// — so it need capture nothing: a function that captures a large model
/// is copied, model and all, each frame on its way to the engine, which
/// at 100,000 rows costs more than the frame. `props`: `name`, `row_height`; `on_range`, sent with
/// `#{ first, last }` when rows on screen are not held (once for the
/// same rows, until they are); `reveal`, a value the program changes
/// when the selection should be scrolled into view (without it, a
/// change of `at` does that).
share fn list_view(key, items, at, on_select, props = #{}) = new_view_node("list", key, #{ ...props, "items": (if typeof(items) == "List" => map(items, (i) => show_text(i)) else => items), "at": at, "on_select": on_select }, [])

/// A table: `columns` (`[#{ title, width, align, note, font, quiet, summary }]`, a
/// width in pixels, a percentage, or `"fill"`/`"fill:2"`; `note` a quiet
/// monospaced line under the title, a column's type; `font` its cells'
/// face, `"mono"` for numbers; `quiet` a text drawn in the muted tone,
/// a null's), `rows` (a list of rows, each a
/// list of texts, or a source `#{ count, cell }`, `cell(i, j)` the text
/// of row `i`, column `j`), `at` selected, `on_select` sent with a row's
/// index. Only the rows on screen are laid out and asked for, so a table
/// of a million rows costs what fits in its box. `props`: `name`,
/// `row_height`, `on_sort` (sent with a column's index when its header is
/// activated), `sort` (`(column, "asc" | "desc")`, shown in the header),
/// `on_range` and `reveal` (as a list's; the source's `loaded(i)` too,
/// and `cell_in(model, i, j)`, `loaded_in` as a list's `_in` forms),
/// `on_resize` (a drag at a header's right edge sends `(column, width)`
/// as it moves: `columns_resized` makes the columns that), `head_extra`
/// (pixels the header grows by, under each title, for a column's
/// `summary`: canvas operations in its own pixels — a histogram, the top
/// values), `on_head` (sent with a column's index when its header is
/// pressed, instead of `on_sort`: a program's own column menu).
share fn table_view(key, columns, rows, at, on_select, props = #{}) = new_view_node("table", key, #{ ...props, "columns": columns, "rows": rows, "at": at, "on_select": on_select }, [])

/// A dialog: a modal layer centred over the window, wherever it sits in
/// the view. `body` is its content; `actions` its buttons (right-aligned
/// under the body). The focus moves into it and stays there; Escape
/// sends `on_close`. `props`: `on_close`, `width`, `pad`, `gap`,
/// `placement` (`"top"`: high in the window, as a palette sits), `name`
/// (its name for assistive output when the title is empty — an empty
/// title draws no heading).
share fn dialog(key, title, body, actions, props = #{}) = new_view_node("dialog", key, map_set(props, "title", show_text(title)), children_without_units([body] + (actions ?? [])))

/// A popover anchored under the node with key `anchor`: a modal layer
/// that closes (sends `on_close`) on Escape or a press outside it.
/// `props`: `on_close`, `width`, `name`, `modal` (false: the window
/// behind takes the pointer and keys), `rect` (a box in the window to
/// anchor at instead), `max_height` (no taller: what is past it scrolls
/// inside), `over` (on the anchor itself, from `inset` pixels
/// in from its left to its right end, no frame of its own: an inline
/// field over a row, a tree's rename).
share fn popover(key, anchor, child, props = #{}) = new_view_node("popover", key, map_set(props, "anchor", anchor), [child])

/// A menu under `anchor`: `items` are `#{ label, msg, disabled }` (or
/// `"separator"`); choosing one sends its `msg`, then `on_close`. Up and
/// down move between items; Escape or a press outside closes it.
share fn menu(key, anchor, items, on_close, props = #{}) = new_view_node("menu", key, #{ ...props, "anchor": anchor, "items": items, "on_close": on_close }, [])

/// A select: a button showing `options[at]` that opens a list of the
/// options; choosing one sends `on_change` with its index. Whether it is
/// open is the runtime's, not the model's. `props`: `name`, `disabled`.
share fn select(key, options, at, on_change, props = #{}) = new_view_node("select", key, #{ ...props, "options": map(options, (o) => show_text(o)), "at": at, "on_change": on_change }, [])

/// A toast: a short status at the bottom right of the window, announced
/// politely. The program removes it (an `after` effect, typically).
/// `props`: `level` (`"ok"`, `"warn"`, `"danger"`).
share fn toast(key, content, props = #{}) = new_view_node("toast", key, map_set(props, "text", show_text(content)), [])

/// Tabs: a row of `labels` with `at` selected over `panel`, the selected
/// tab's content. Activating a tab, or left and right on the focused
/// one, sends `on_change` with its index. `props`: `name`.
share fn tabs(key, labels, at, on_change, panel, props = #{}) = {
    let tablist = new_view_node("group", key + ":tabs", { dir: "row", gap: 4, a11y_role: "tablist", name: props.name },
        map(enumerate(labels), (index_and_label) => new_view_node("tab", key + ":tab:" + to_string(index_and_label[0]),
            { label: show_text(index_and_label[1]), index: index_and_label[0], selected: index_and_label[0] == at, on_change: on_change, of: key, count: len(labels) }, [])))
    new_view_node("group", key, map_merge({ dir: "column", gap: 12, height: "fill" }, props), [
        tablist,
        new_view_node("separator", (), #{}, []),
        new_view_node("group", key + ":panel", { dir: "column", a11y_role: "tabpanel", height: "fill", name: if at >= 0 && at < len(labels) => show_text(labels[at]) else => () }, [panel])
    ])
}

/// A segmented control: `labels` as one row of segments, `at` chosen;
/// choosing one (or left and right on the focused one) sends `on_change`
/// with its index. It is a tab list to assistive output — a sidebar's
/// Files | Symbols. `props`: `name`, `fill` (the segments share the
/// width), `height` (22).
share fn segmented(key, labels, at, on_change, props = #{}) = {
    let segment_height = props.height ?? SEGMENTED_HEIGHT
    let fill = props.fill == true
    new_view_node("group", key, { dir: "row", gap: 2, pad: 2, a11y_role: "tablist", name: props.name,
                            width: if fill => "fill" else => (), style: { bg: "segment", radius: 7, border: "segment_edge", border_width: 1 } },
        map(enumerate(labels), (index_and_label) => new_view_node("tab", key + ":seg:" + to_string(index_and_label[0]),
            { label: show_text(index_and_label[1]), index: index_and_label[0], selected: index_and_label[0] == at, on_change: on_change, of: key, count: len(labels),
               segment: true, height: segment_height, width: if fill => "fill" else => () }, [])))
}

/// A tab bar: one tab a document — `tab_items` are `#{ id, label, dirty,
/// icon, icon_color, detail }` — `at` the id shown. Choosing a tab sends
/// `on_select` with its id; its close button sends `on_close` with the
/// id. A tab with unsaved edits shows a dot where its close button is.
/// The bar scrolls across when the tabs outgrow it. `props`: `name`,
/// `height` (34).
share fn tab_bar(key, tab_items, at, on_select, on_close, props = #{}) = {
    let bar_height = props.height ?? TAB_BAR_HEIGHT
    let items = map(tab_items, (tab) => {
        let id = tab.id
        let tab_key = key + ":t:" + show_text(id)
        let shown = id == at
        let dirty = tab.dirty == true
        let tab_icon = tab.icon
        new_view_node("group", tab_key, { dir: "row", height: bar_height, gap: 6, align: "center", pad: (0, 6, 0, 12), a11y_role: "tab", selected: shown,
                               name: show_text(tab.label) + (if dirty => ", edited" else => ""), msg: { tag: on_select, arg: id },
                               style: { bg: if shown => "bg" else => "sidebar", hover: { bg: if shown => "bg" else => "row_hover" } } },
            children_without_units((if tab_icon == () => [] else => [new_view_node("canvas", tab_key + ":i", { ops: icon_ops(tab_icon, 0, 0, 14, tab.icon_color ?? "muted"),
                                                                       width: 14, height: 14, decorative: true }, [])]) + [
            new_view_node("text", tab_key + ":l", { text: show_text(tab.label), size: 12, weight: if shown => 500 else => 400, color: if shown => "fg" else => "muted" }, []),
            if tab.detail == () => () else => new_view_node("text", tab_key + ":d", { text: show_text(tab.detail), size: 11, color: "subtle" }, []),
            new_view_node("button", tab_key + ":x", { label: if dirty => "●" else => "×", msg: { tag: on_close, arg: id }, name: "Close " + show_text(tab.label),
                                          width: 18, height: 18, style: { bg: "transparent", border_width: 0, radius: 4, size: if dirty => 9 else => 14, weight: 400,
                                                                                   color: if dirty => "fg" else => if shown => "muted" else => "subtle",
                                                                                   pad: 0, hover: { bg: "pressed", color: "fg" } } }, []),
            new_view_node("separator", tab_key + ":sep", { vertical: true, height: bar_height, style: { bg: "hairline" } }, [])]))
    })
    new_view_node("group", key, map_merge({ dir: "column", width: "fill" }, map_remove(map_remove(props, "height"), "name")), [
        new_view_node("region", key + ":scroll", { axis: "x", width: "fill", height: bar_height, style: { bg: "sidebar" } }, [
            new_view_node("group", key + ":row", { dir: "row", height: bar_height, a11y_role: "tablist", name: props.name ?? "Open files" }, children_without_units(items))]),
        new_view_node("separator", key + ":edge", #{}, [])])
}

/// Two panes side by side (`dir: "row"`, the default) or stacked
/// (`"column"`), `ratio` (0 to 1) of the space to the first, with a
/// divider between them: dragging it, or left and right (up and down)
/// on it when focused, sends `on_resize` with the new ratio. `props`:
/// `dir`, `min` (each pane's least size, pixels; `min_second` the
/// second's), `bar` (the divider's thickness, 8; 1 is a hairline whose
/// grip still reaches 24 pixels), `size` (the first pane's size in
/// pixels instead of a ratio — a sidebar — and `on_resize` is sent
/// pixels; with `fixed: "second"` the size is the second pane's).
share fn split(key, ratio, on_resize, first, second, props = #{}) = new_view_node("split", key, #{ ...props, "ratio": ratio, "on_resize": on_resize }, [first, second])

/// A log: `lines` (a list of texts, or a source `#{ count, row }`) in a
/// monospace list that follows the end as lines arrive, until the reader
/// scrolls up; scrolling back to the end follows again. Only the lines on
/// screen are laid out. `props`: `name`, `row_height`.
share fn log_view(key, lines, props = #{}) = new_view_node("log", key, map_set(props, "items", lines), [])

/// A tree: `roots` are `#{ id, label, children }` (children a list of
/// the same, or absent for a leaf; `branch: true` makes a node a branch
/// with no children yet, an empty folder), and may say `icon` (a name
/// from lib/icons.ol) and `icon_color` (a token), `strong` (the label in
/// a heavier weight: a section's header), `dim` (the label in the muted
/// tone: a file a `.gitignore` leaves out, a hidden one), `detail` (a quiet text at the
/// row's end) and `badges` (`[#{ text, icon, color }]` before the
/// detail: a count with its mark, a status); `open` lists the ids
/// expanded (a list, or a map of id → true for a large tree); `at` is the
/// selected id. Choosing a row sends `on_select` with its id (`source`
/// says whether by the pointer or a key); its arrow, Enter, or right/left
/// on it sends `on_toggle` with the id; Enter on a leaf sends
/// `on_activate`, when given. Only the rows on screen are laid out.
/// `props`: `name`, `row_height`, `on_activate`, `focused` (false draws
/// the selection muted, as a sidebar does when the focus is elsewhere),
/// `indent` (pixels a level, 14), `drag_rows` (a kind: a row dragged as
/// its id) and `on_drop` with `accepts` (a drag into a folder:
/// lib/dnd.ol).
share fn tree_view(key, roots, open, at, on_select, on_toggle, props = #{}) = new_view_node("tree", key,
    map_merge(props, { roots: roots, open: open, at: at, on_select: on_select, on_toggle: on_toggle }), [])

/// The rows a tree shows, depth first through what is open: each
/// `#{ id, label, depth, parent, branch, expanded, icon, icon_color,
/// detail, badges, strong }`.
share fn tree_rows(roots, open) = {
    let mut rows = []
    let root_count = len(roots)
    for (index, root) in enumerate(roots) { rows = rows + tree_rows_under(root, open, 0, (), index, root_count) }
    rows
}

fn is_tree_row_open(open, id) = if is_map_or_record(open) => map_get(open, id) == true else => contains(open, id)

// A row says its place among its siblings (`at` of `of`): assistive
// output says "3 of 12" though only the rows on screen are laid out.
fn tree_rows_under(node, open, depth, parent, at, of) = {
    let kids = node.children ?? []
    let id = node.id
    let branch = len(kids) > 0 || node.branch == true
    let expanded = branch && is_tree_row_open(open, id)
    let tree_row = { id: id, label: show_text(node.label ?? id), depth: depth, parent: parent, branch: branch, expanded: expanded,
                icon: node.icon, icon_color: node.icon_color, detail: node.detail, badges: node.badges,
                strong: node.strong, dim: node.dim, at: at, of: of }
    if !expanded || len(kids) == 0 => [tree_row] else => {
        let mut rows = [tree_row]
        let kid_count = len(kids)
        for (index, kid) in enumerate(kids) { rows = rows + tree_rows_under(kid, open, depth + 1, id, index, kid_count) }
        rows
    }
}

/// A canvas: `ops` drawn in order in its own pixels, each an `op` with
/// its fields — `"rect"` (`x`, `y`, `w`, `h`, `radius`; `gradient`, a
/// list of colours mixed in linear light, across, with `dir: "y"` down,
/// `dir: "radial"` out from its centre), `"line"` (`x1`, `y1`, `x2`,
/// `y2`), `"circle"` (`cx`, `cy`, `r`), `"path"` (`points`, a list of
/// `(x, y)`, and `close`; or `d`, commands `("M", x, y)`, `("L", x, y)`,
/// `("Q", cx, cy, x, y)`, `("C", c1x, c1y, c2x, c2y, x, y)`, `("Z")`;
/// `rule: "evenodd"`; an engine whose `gui.platform()` says `vector` draws
/// curves and the stroke options), a stroke's `cap` (`"round"`, `"butt"`,
/// `"square"`), `join` (`"round"`, `"miter"`, `"bevel"`), `dash` (lengths
/// on and off) and `dash_offset`, `"text"` (`x`, `y` the top of its line,
/// `text`, `size`, `weight`, `align` `"start"`/`"center"`/`"end"`,
/// `max_w`: cut with an ellipsis to that width), `"image"` (`src`, `x`,
/// `y`, `w`, `h`, `fit`), and `"push"` (`clip` `(x, y, w, h)`,
/// `translate` `(x, y)`, `scale` `(kx, ky)` or one number) and `"pop"`:
/// a stack of clips and transforms — a transform moves and sizes
/// geometry, never a stroke's width, a corner, or a text's size
/// (lib/canvas.ol's `viewport_push_operation` draws a plane through a viewport). A shape
/// takes `fill`, `stroke`, `width`; a line's colour is `color`. Colours
/// are `"#rrggbb"`, `(r, g, b[, a])`, or a theme token (`"accent"`,
/// `"fg"`, `"muted"`, …, `"accent/20"` at 20%). Any operation may say
/// `hit` (a value): it is a hit region, and the pointer's message names
/// the topmost one under it. Rectangles, lines along an axis, and text
/// are drawn as the window draws boxes and text, so draw what is visible
/// each frame. `props`: `label` (what it shows, said to a screen reader:
/// a chart's summary), `decorative` (says nothing), `width`, `height`
/// (300 × 150 unless given), `on_pointer` (a message whose `arg` is
/// `#{ action, x, y, w, h, button, clicks, hit }`: `action` `"move"`,
/// `"down"`, `"up"`, or `"leave"`, the point in the canvas's own pixels —
/// a press holds the canvas, so a drag past its edge still reports,
/// outside its box, until the release), `on_wheel` (the wheel and a
/// trackpad's two fingers over it, before any region around it scrolls:
/// `#{ dx, dy, x, y, w, h, mod, shift, alt, ctrl }`; positive moves the
/// view up and left), `on_pinch` (a trackpad's pinch: `#{ delta, phase,
/// x, y, w, h }`; without it a pinch is an `on_wheel` with `mod`),
/// `wheel_axis` (`"x"`: the canvas hears only the wheel's sideways part
/// — `on_wheel` with `dy` 0 — and down scrolls what is around it: lines
/// in a list that scroll across together; an engine without it, where
/// `gui.platform().wheel_x` is not true, sends it nothing),
/// `on_size` (a message whose `arg` is `#{ w, h }`, the canvas's size as
/// laid out, when it is first laid out and whenever it changes: draw
/// what fits), `focusable` (it takes the focus and the keys: commands in
/// the `"canvas"` context), `active` (the key of the element that
/// says its focused shape: `canvas_follow`), and `through` (a viewport,
/// lib/canvas.ol's: every operation is then in the plane's own units and
/// drawn through it. Give the same list of operations from frame to
/// frame and only the viewport changes: a map of thousands of shapes
/// panned and zoomed costs what a push and a pop cost, the shapes
/// coloured once. Make a new list only when the shapes change).
share fn canvas(key, ops, props = #{}) = new_view_node("canvas", key, map_set(props, "ops", ops), [])

/// An image: `source` a file's path or its Bytes — PNG, JPEG, WebP, GIF, or
/// SVG — fitted to its box. An animated GIF or WebP plays (its delays,
/// its loop count), drawing frames only while it is in view and its
/// window can be seen; under Reduce Motion it stands on its first frame
/// with a play button (a press, or VoiceOver's press, plays and pauses
/// it). `props`: `alt` (what
/// it shows; a file's name will do), `decorative` (says nothing), `fit`
/// (`"contain"`, the default, `"cover"`, `"fill"`, or `"none"`: its own
/// size, one image pixel to one display pixel from the top left, so it
/// is sharp on every display), `width`, `height` (160 × 120 unless
/// given). The engine decodes off the window's thread, keeps the
/// picture at the size it shows (a photo as a thumbnail is held as a
/// thumbnail), and draws it when it is ready. At its own size, its box
/// is its pixels over the window's scale (`loom.resize`'s `scale`;
/// `image_info` reads its pixels).
share fn image(key, source, props = #{}) = new_view_node("image", key, map_set(props, "src", source), [])

/// A region that scrolls `child` when it is larger than the region.
/// `props`: `axis` (`"y"`, the default: the child is the region's width;
/// `"both"`: as wide as it is, when wider, and the region scrolls across
/// too; `"x"`: across only, the child as wide as it is and exactly as
/// tall as the region — a board whose columns scroll their own rows),
/// `focusable` (it takes the focus, and the arrows, page keys, home and
/// end scroll it: a picture at its own size), `name`. Two fingers
/// sideways and shift with the wheel scroll it across, even over a list
/// inside it that scrolls down; the focus moving into a part out of view
/// scrolls it there; a drag held near its edge scrolls it toward that
/// edge (a list's rows too). `follow: true` keeps it at its end as its
/// child grows (a REPL's cells, a transcript) until the reader scrolls
/// up, and again once they are back at the end. `anchor: [keys]` (the
/// keys of children it holds, in order) keeps what the reader sees in
/// place as what it holds changes: the first of them in view at its top
/// stays where it was on the screen when something above it grows or
/// shrinks (a cell an agent edited, a cell measured as it came into
/// view), in the same frame; a scroll the program, the focus or a follow
/// asks for in that frame goes first.
share fn scroll(key, child, props = #{}) = new_view_node("region", key, props, [child])

/// `build()`'s node, rebuilt only when `inputs` changed since the last
/// frame: the node built then is answered again, as it was, so the
/// layout and the diff find it equal at once (a value is equal to
/// itself without a walk). `inputs` must hold everything the build
/// reads; `key` is unique in the view.
share fn memo(key, inputs, build) = {
    let hit = find_memo_node(key, inputs)
    if hit != () => hit[0] else => {
        // LOOM_DEBUG: the build timed, its inputs and its node checked
        let built_or_unit = if DEBUG_INSTRUMENTS_ON => build_memo_with_debug(key, inputs, build) else => build()
        let built = built_or_unit ?? new_view_node("group", (), #{}, [])
        keep_memo_entry(key, inputs, built)
        built
    }
}

// The memo's table: this frame's entries (`cur`) and last frame's
// (`prev`), each `key → (inputs, node)`. An entry used is carried into
// this frame's; one no frame used is gone two frames on. Held in a cell
// beside the views (a view is a pure function of the model, so the
// table cannot ride in it); read and written only on the thread that
// builds the view.
let VIEW_MEMO_TABLE = cell({ prev: #{}, cur: #{} })

// Whether a memo's inputs are the same: inputs that hold a function (a
// handler) have no equality in olang, so they read as changed.
fn is_memo_input_same(kept_inputs, inputs) = unwrap_or(attempt(() => kept_inputs == inputs), false)

fn find_memo_node(key, inputs) = {
    // the entry read in a function of its own: the table it read is let
    // go before an entry carried from last frame is kept (a table still
    // held here made the keep copy this frame's entries, every hit: a
    // view of 1,600 memos took 25 ms to find them all unchanged)
    let (in_this_frame, entry) = memo_entry_for_key(key)
    if entry == () || !is_memo_input_same(entry[MEMO_ENTRY_INPUTS], inputs) => ()
    else => {
        if !in_this_frame => { keep_memo_entry(key, inputs, entry[MEMO_ENTRY_NODE]) }
        [entry[MEMO_ENTRY_NODE]]
    }
}

// `(in this frame's entries, the entry)` for `key`, or `(false, ())`.
fn memo_entry_for_key(key) = {
    let table = cell.get(VIEW_MEMO_TABLE)
    let current = map_get(table.cur, key)
    if current != () => (true, current) else => (false, map_get(table.prev, key))
}

fn keep_memo_entry(key, inputs, built) = {
    let table = cell.take(VIEW_MEMO_TABLE)
    let current = table.cur
    let emptied = map_set(table, "cur", ())
    cell.set(VIEW_MEMO_TABLE, map_set(emptied, "cur", map_set(current, key, (inputs, built))))
}

/// A frame begins: last frame's memo entries become the ones to reuse
/// (the runtime calls this before each `view`).
share fn start_memo_frame() = {
    let table = cell.take(VIEW_MEMO_TABLE)
    cell.set(VIEW_MEMO_TABLE, { prev: table.cur, cur: #{} })
}

/// How many memo entries this frame has made or reused (for tests).
share fn memo_size() = map_len(cell.get(VIEW_MEMO_TABLE).cur)

fn show_text(value) = if typeof(value) == "String" => value else => show(value)

// ── reading a tree ───────────────────────────────────────────────────

share fn role_of(node) = node.role
share fn key_of(node) = node.key
share fn prop(node, name) = if node == () => () else => map_get(node.props, name)
share fn prop_or(node, name, fallback) = {
    let value = prop(node, name)
    value ?? fallback
}
share fn children_of(node) = if node == () => [] else => node.children ?? []

/// Every node of a tree, depth first.
share fn walk(node) = {
    if node == () => return []
    let mut nodes = [node]
    for child in children_of(node) { nodes = nodes + walk(child) }
    nodes
}

/// The node with `key`, or `()`.
share fn find_key(node, key) = {
    if node == () => return ()
    if key_of(node) == key => return node
    for child in children_of(node) {
        let found = find_key(child, key)
        if found != () => return found
    }
    ()
}

// ── a guest's view ───────────────────────────────────────────────────

/// The roles a guest's view (`scope_view`) may not hold: what would
/// leave its place — a window, a dialog, a popover, a menu, a toast.
share let GUEST_REFUSED = ["window", "dialog", "popover", "menu", "toast"]

/// A view another party built (a plugin's pane) made fit to show inside
/// this program's own: every key prefixed with `prefix` (a prefix with no
/// colon, as `"plug.hello."`: a tag's colon starts its argument), so it cannot
/// collide with the host's or name the host's nodes; every message it
/// sends (`msg`, `on_*`, an action's) tagged `prefix + tag`, so the host
/// hears it as the guest's (`unscope` takes it back); and what would
/// escape its place or run its code outside its host's watch dropped —
/// windows and the overlays (`GUEST_REFUSED`), a picture read from a
/// path (the host reads no file for it), and every function in its props
/// (a list's row source, a `memo`'s build: code the layout would call).
/// Answers `#{ node, dropped }` — `dropped` counts what was taken out.
share fn scope_view(node, prefix) = {
    let scoped = scope_node_for_guest(node, prefix)
    { node: scoped[SCOPED_NODE], dropped: scoped[SCOPED_DROPPED] }
}

/// A message `scope_view` tagged, back as the guest made it: its tag
/// without `prefix`, or `()` when the tag is not the guest's.
share fn unscope(tag, prefix) = {
    let tag_text = if typeof(tag) == "String" => tag else => show(tag)
    if str.starts_with(tag_text, prefix) => str.substring(tag_text, str.length(prefix), str.length(tag_text)) else => ()
}

fn scope_node_for_guest(node, prefix) = {
    if node == () || !is_map_or_record(node) => return [(), 0]
    let role = node.role
    if contains(GUEST_REFUSED, role) => return [(), 1]
    let given_props = node.props ?? #{}
    if role == "image" && typeof(given_props.src) == "String" => return [(), 1]
    let mut dropped = 0
    let mut props = #{}
    for name_and_value in entries(given_props) {
        let name = name_and_value[0]
        let value = name_and_value[1]
        if is_prop_holding_code(value) => { dropped = dropped + 1 }
        else if name == "msg" || str.starts_with(name, "on_") => { props = map_set(props, name, message_with_guest_prefix(value, prefix)) }
        else if name == "actions" && typeof(value) == "List" => { props = map_set(props, name, map(value, (action) => if is_map_or_record(action) => map_set(action, "msg", message_with_guest_prefix(action.msg, prefix)) else => action)) }
        else if name == "key" && value != () => { props = map_set(props, name, prefix + show_text(value)) }
        else => { props = map_set(props, name, value) }
    }
    let mut kids = []
    for child in node.children ?? [] {
        let scoped = scope_node_for_guest(child, prefix)
        dropped = dropped + scoped[SCOPED_DROPPED]
        if scoped[SCOPED_NODE] != () => { kids = kids + [scoped[SCOPED_NODE]] }
    }
    let key = node.key
    [{ role: role, key: if key == () => () else => prefix + show_text(key), props: props, children: kids }, dropped]
}

// Whether a prop holds code the layout would call: a function, or a
// source map holding one (a list's `row`, a table's `cell`).
fn is_prop_holding_code(value) = typeof(value) == "Function" || (is_map_or_record(value) && len(filter(map_values(value), (x) => typeof(x) == "Function")) > 0)

// A message as a guest wrote it — a tag, or `#{ tag, arg, … }` — tagged
// as the guest's.
fn message_with_guest_prefix(message, prefix) = {
    if message == () => ()
    else if typeof(message) == "String" => prefix + message
    else if is_map_or_record(message) => map_set(message, "tag", prefix + show_text(message.tag))
    else if message.tag != () => map_set(message, "tag", prefix + show_text(message.tag))
    else => ()
}

/// The roles that take focus.
share let FOCUSABLE_ROLES = ["button", "input", "textarea", "checkbox", "switch", "list", "table", "select", "tab", "split", "tree"]

/// The roles that are lifted out of the page's flow into layers.
share let LAYER_ROLES = ["dialog", "popover", "menu", "toast", "overlay"]

/// The windows a view answers: a window, a list of them, or `()`.
share fn windows_of(answer) = {
    if answer == () => []
    else if typeof(answer) == "List" => filter(answer, (w) => w != ())
    else => [answer]
}
