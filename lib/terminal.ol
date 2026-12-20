//! terminal — the terminal face (SPEC §12): a Loom program as a Heddle
//! program. Loom does not draw a terminal; it hands Heddle a view and a
//! key table translated from its own.
//!
//! The program's model, `update`, effects, and subscriptions are carried
//! unchanged (the shapes are Heddle's). Around the model the face keeps
//! what only the terminal needs: each field's edit state (Heddle edits a
//! field in the model; Loom's field is a value and a message), the
//! window shown, and the focus. Its own messages are tagged `term.`.
//!
//! | Loom | in the terminal |
//! |---|---|
//! | the command table | Heddle's key table, `mod+` as `ctrl+`, menus as the help's groups |
//! | several windows | one at a time, full-screen: the newest; `ctrl+w` switches, `esc` closes one that is not the first |
//! | logical pixels | cells: 8 a column, 16 a row |
//! | `heading` | bold |
//! | `tabs` | a row of buttons, `left`/`right` between them |
//! | `split` | two boxes side by side, the ratio as their widths |
//! | `popover`, `menu` | a dialog; `esc` sends its `on_close` |
//! | `canvas`, `image` | its label or alt text; nothing when decorative |
//! | `hover`, `pressed`, the text size | ignored |
//!
//! `terminal_program(program)` answers the Heddle program;
//! `run_terminal(program, options)` runs it.

use heddle { run as heddle_run, box, text, list_view, table_view, tree_view, input as h_input, textarea as h_textarea, button as h_button,
             checkbox as h_checkbox, select as h_select, dialog as h_dialog, toast as h_toast, log_view as h_log_view, viewport, spacer as h_spacer,
             key, input_state, input_edit, textarea_edit, input_value, DEFAULT_THEME, TOKENS }
use lib.view { role_of, key_of, prop, prop_or, children_of, windows_of, find_key, walk, tree_rows }
use lib.message { message_of, msg }
use lib.commands { command_table_of, chord_of }

// A terminal cell in Loom's logical pixels.
let CELL_WIDTH_PIXELS = 8.0
let CELL_HEIGHT_PIXELS = 16.0
// Text at this weight or this size is bold in the terminal.
let BOLD_WEIGHT_FROM = 600
let BOLD_SIZE_FROM = 18
let TEXTAREA_ROWS = 4
// A list's natural height is at most this many rows.
let LIST_NATURAL_ROWS_MAX = 12
let TABLE_ROWS_SHOWN = 14
// A log source shows its last lines only.
let LOG_LINES_KEPT = 2000
// The share of a split its first side takes.
let SPLIT_RATIO_DEFAULT = 0.5
let SPLIT_RATIO_MIN = 0.1
let SPLIT_RATIO_MAX = 0.9
// The command key as Loom's chords spell it, and as the terminal's do.
let LOOM_COMMAND_KEY_PREFIX = "mod+"
let TERMINAL_COMMAND_KEY_PREFIX = "ctrl+"
// Rows a page key moves by, and a move far enough to reach either end.
let PAGE_ROWS = 10
let PAST_EVERY_ROW = 1000000000
// The roles drawn over a window, closed by esc.
let LAYER_ROLES = ["dialog", "popover", "menu"]

// ── cells ────────────────────────────────────────────────────────────

fn pixels_to_columns(pixels) = max(0, math.round(to_float(pixels) / CELL_WIDTH_PIXELS))
fn pixels_to_rows(pixels) = max(0, math.round(to_float(pixels) / CELL_HEIGHT_PIXELS))

// A size prop in pixels as cells; percentages, fill, and fit as they are.
fn size_prop_to_cells(size, horizontal) = if typeof(size) == "Int" || typeof(size) == "Float" => (if horizontal => max(1, pixels_to_columns(size)) else => max(1, pixels_to_rows(size))) else => size

fn padding_to_cells(padding) = {
    if padding == () => () else if typeof(padding) == "Int" || typeof(padding) == "Float" => (pixels_to_rows(padding), pixels_to_columns(padding), pixels_to_rows(padding), pixels_to_columns(padding))
    else if len(padding) == 2 => (pixels_to_rows(padding[0]), pixels_to_columns(padding[1]), pixels_to_rows(padding[0]), pixels_to_columns(padding[1]))
    else => (pixels_to_rows(padding[0]), pixels_to_columns(padding[1]), pixels_to_rows(padding[2]), pixels_to_columns(padding[3]))
}

// A message spec with `arg`, as Loom's runtime sends it.
fn terminal_message_with_arg(spec, arg) = if spec == () => () else => #{ ...message_of(spec), "arg": arg, "source": "key" }

// A Loom colour token as Heddle's style, when it is one Heddle knows.
fn heddle_style_from_props(props) = {
    let color = props.color
    let token = if props.muted == true => "muted" else if typeof(color) == "String" && contains(TOKENS, color) => color else => ()
    let bold = (props.weight != () && props.weight >= BOLD_WEIGHT_FROM) || (props.size != () && props.size >= BOLD_SIZE_FROM)
    if token == () && !bold => () else if !bold => token else if token == () => "bold" else => { fg: token, bold: true }
}

fn props_with_optional(props, name, value) = if value == () => props else => map_set(props, name, value)

// ── the view ─────────────────────────────────────────────────────────

// The Heddle node for a Loom node; `ui` is the face's own state.
// A list source's row `index` as text: its `row` (or `row_in`), or for a row
// made of nodes, the row's name (or key) — what a screen reader says of it.
fn list_row_text_source(items, model) = {
    let row_in = items.row_in
    let node_in = items.node_in
    let node = items.node
    items.row ?? (if row_in != () => (index) => row_in(model, index)
    else => (index) => {
        let row_node = if node_in != () => node_in(model, index) else if node != () => node(index) else => ()
        if row_node == () => "" else => value_to_terminal_text(prop_or(row_node, "name", key_of(row_node)))
    })
}

fn loom_node_to_heddle(node, ui) = {
    if node == () => return ()
    let role = role_of(node)
    let node_key = key_of(node)
    let loom_props = node.props ?? #{}
    if role == "group" => loom_group_to_heddle(node, loom_props, ui)
    // a terminal can be 20 columns wide: text wraps unless the program
    // truncates it, or says it must not wrap
    else if role == "text" => text(node_key, value_to_terminal_text(loom_props.text ?? ""), props_with_optional(props_with_optional(props_with_optional({ wrap: loom_props.wrap != false && loom_props.truncate == () }, "truncate", if loom_props.truncate == () => () else => "end"), "style", heddle_style_from_props(loom_props)), "align", heddle_text_align(loom_props.align)))
    else if role == "heading" => text(node_key, value_to_terminal_text(loom_props.text ?? ""), { style: "bold", wrap: true })
    else if role == "button" => h_button(node_key, loom_props.label ?? "", terminal_message_with_arg(loom_props.msg, ()), props_with_optional({ disabled: loom_props.disabled == true, label: loom_props.name }, "style", if loom_props.primary == true => "accent" else => ()))
    else if role == "input" || role == "textarea" => {
        let field_state = terminal_field_state(ui, node_key, loom_props.value ?? "")
        let props = props_with_optional(props_with_optional({ placeholder: loom_props.placeholder ?? "", on_edit: "term.edit", label: loom_props.name }, "on_submit", terminal_message_with_arg(loom_props.on_submit, ())), "mask", if loom_props.secure == true => "•" else => ())
        if role == "textarea" => h_textarea(node_key, field_state, map_set(props, "rows", TEXTAREA_ROWS)) else => h_input(node_key, field_state, props)
    }
    else if role == "switch" => h_checkbox(node_key, loom_props.name ?? "", loom_props.checked == true, terminal_message_with_arg(loom_props.msg, loom_props.checked != true), { disabled: loom_props.disabled == true })
    else if role == "checkbox" => h_checkbox(node_key, loom_props.label ?? "", loom_props.checked == true, terminal_message_with_arg(loom_props.msg, loom_props.checked != true), { disabled: loom_props.disabled == true })
    else if role == "list" => {
        let items = loom_props.items
        let count = if typeof(items) == "List" => len(items) else => items.count ?? 0
        // as in a window: a natural height of at most 12 rows, and the
        // rest of the room when there is more (a list is not its length tall)
        let props = props_with_list_height(loom_props, { on_select: loom_props.on_select, label: loom_props.name, rows: max(1, min(count, LIST_NATURAL_ROWS_MAX)) })
        if typeof(items) == "List" => list_view(node_key, items, loom_props.at, props)
        else => list_view(node_key, [], loom_props.at, map_merge(props, { count: items.count ?? 0, row: list_row_text_source(items, ui.model) }))
    }
    else if role == "table" => {
        let columns = map(loom_props.columns ?? [], (column) => props_with_optional(props_with_optional({ title: value_to_terminal_text(column.title ?? "") }, "width", size_prop_to_cells(column.width, true)), "align", heddle_text_align(column.align)))
        let rows = loom_props.rows
        let props = props_with_list_height(loom_props, props_with_optional({ on_select: loom_props.on_select, label: loom_props.name, rows_shown: TABLE_ROWS_SHOWN }, "sort", loom_props.sort))
        if typeof(rows) == "List" => table_view(node_key, columns, rows, loom_props.at, props)
        else => {
            let column_count = len(columns)
            let cell_in = rows.cell_in
            let model = ui.model
            let cell_of = if cell_in != () => (row_index, column_index) => cell_in(model, row_index, column_index) else => rows.cell
            table_view(node_key, columns, (), loom_props.at, map_merge(props, { count: rows.count ?? 0, row: (row_index) => map(range(0, column_count), (column_index) => cell_of(row_index, column_index)) }))
        }
    }
    else if role == "tree" => {
        let roots = loom_props.roots ?? []
        let open = loom_props.open ?? []
        let rows = tree_rows(roots, open)
        let at = col.index_of(map(rows, (row) => row.id), loom_props.at)
        let opened = fold(open, #{}, (opened_so_far, id) => map_set(opened_so_far, to_string(id), true))
        tree_view(node_key, roots, { at: at ?? 0, open: opened }, props_with_list_height(loom_props, { label: loom_props.name }))
    }
    // a select's name is for a screen reader; the program draws its own label
    else if role == "select" => h_select(node_key, loom_props.options ?? [], loom_props.at ?? 0, { on_change: loom_props.on_change, name: loom_props.name })
    else if role == "tab" => h_button(node_key, loom_props.label ?? "", terminal_message_with_arg(loom_props.on_change, loom_props.index), props_with_optional(#{}, "style", if loom_props.selected == true => { fg: "accent", bold: true } else => ()))
    else if role == "separator" => h_spacer(1)
    else if role == "split" => {
        let children = children_of(node)
        let is_row = loom_props.dir ?? "row" == "row"
        let percent = to_string(to_int(100.0 * clamp(to_float(loom_props.ratio ?? SPLIT_RATIO_DEFAULT), SPLIT_RATIO_MIN, SPLIT_RATIO_MAX))) + "%"
        let along = if is_row => "width" else => "height"
        box({ dir: if is_row => "row" else => "column", gap: 1, key: node_key }, [
            box(map_set({ dir: "column" }, along, percent), [loom_node_to_heddle(children[0], ui)]),
            box(map_set({ dir: "column" }, along, "fill"), [loom_node_to_heddle(children[1], ui)])
        ])
    }
    else if role == "log" => {
        let items = loom_props.items
        let lines = if typeof(items) == "List" => items else => {
            let line_count = items.count ?? 0
            map(range(max(0, line_count - LOG_LINES_KEPT), line_count), (row_index) => map_get(items, "row")(row_index))
        }
        h_log_view(node_key, map(lines, (line) => value_to_terminal_text(line)), props_with_list_height(loom_props, { label: loom_props.name }))
    }
    else if role == "region" => viewport(node_key, loom_node_to_heddle(children_of(node)[0], ui))
    else if role == "dialog" => {
        let children = children_of(node)
        let dialog_key = if node_key == () => "dialog" else => value_to_terminal_text(node_key)
        h_dialog(loom_props.title ?? "", scrolling_layer_body(dialog_key, loom_node_to_heddle(children[0], ui)), map(skip(children, 1), (child) => loom_node_to_heddle(child, ui)), { key: dialog_key })
    }
    else if role == "popover" => h_dialog(loom_props.name ?? "", scrolling_layer_body(value_to_terminal_text(node_key), loom_node_to_heddle(children_of(node)[0], ui)), [], { key: value_to_terminal_text(node_key) })
    else if role == "menu" => {
        let items = filter(loom_props.items ?? [], (item) => item != "separator")
        let buttons = map(enumerate(items), (index_and_item) => h_button(value_to_terminal_text(node_key) + ":item:" + to_string(index_and_item[0]), index_and_item[1].label ?? "",
            msg("term.choose", { msg: index_and_item[1].msg, close: loom_props.on_close }), { disabled: index_and_item[1].disabled == true }))
        h_dialog(loom_props.name ?? "", scrolling_layer_body(value_to_terminal_text(node_key), box({ dir: "column" }, buttons)), [], { key: value_to_terminal_text(node_key) })
    }
    else if role == "toast" => h_toast(loom_props.text ?? "", props_with_optional({ key: if node_key == () => () else => value_to_terminal_text(node_key) }, "style", loom_props.level))
    else if role == "canvas" => if loom_props.decorative == true => () else => text(node_key, value_to_terminal_text(loom_props.label ?? ""), { wrap: true })
    else if role == "image" => if loom_props.decorative == true => () else => text(node_key, value_to_terminal_text(loom_props.alt ?? ""), { wrap: true })
    else if role == "memo" => loom_node_to_heddle((loom_props.build)(), ui)
    else => text(node_key, show(role), #{})
}

fn value_to_terminal_text(value) = if typeof(value) == "String" => value else => show(value)

// A layer's body, scrolling when it is taller than the room (a terminal
// can be six rows tall); the focus inside keeps it in view.
fn scrolling_layer_body(layer_key, body) = viewport(layer_key + ":scroll", body, (), { focusable: false })

// A list, a table, a tree, a log: the height the program gave it, or the
// rest of the room, as in a window.
fn props_with_list_height(loom_props, props) = map_set(props, "height", if loom_props.height != () => size_prop_to_cells(loom_props.height, false) else => "fill")

fn heddle_text_align(align) = if align == "end" || align == "right" => "right" else if align == "center" => "center" else => ()

fn loom_group_to_heddle(node, loom_props, ui) = {
    if loom_props.spacer == true => return h_spacer()
    let dir = loom_props.dir ?? "column"
    let horizontal = dir == "row"
    let gap = loom_props.gap
    let base_props = { dir: if dir == "row" => "row" else => "column", key: key_of(node) }
    let spaced_props = props_with_optional(base_props, "gap", if gap == () => () else => if horizontal => max(1, pixels_to_columns(gap)) else => pixels_to_rows(gap))
    let padded_props = props_with_optional(props_with_optional(spaced_props, "pad", padding_to_cells(loom_props.pad)), "label", loom_props.name)
    let sized_props = props_with_optional(props_with_optional(padded_props, "width", size_prop_to_cells(loom_props.width, true)), "height", size_prop_to_cells(loom_props.height, false))
    let props = props_with_optional(props_with_optional(sized_props, "align", loom_props.align), "justify", loom_props.justify)
    box(props, filter(map(children_of(node), (child) => loom_node_to_heddle(child, ui)), (child) => child != ()))
}

// A field's edit state: the face's own while it holds the program's
// value, else a fresh one at the value's end.
fn terminal_field_state(ui, field_key, value) = {
    let kept_state = map_get(ui.fields, value_to_terminal_text(field_key))
    if kept_state != () && input_value(kept_state) == value => kept_state else => input_state(value)
}

// ── the windows ──────────────────────────────────────────────────────

fn terminal_program_windows(program, app) = windows_of((program.view)(app))

// The window shown: the face's choice while it is open, else the newest.
fn terminal_window_shown(windows, ui) = {
    let keys = map(windows, (window) => value_to_terminal_text(key_of(window)))
    let wanted_key = ui.window
    if len(windows) == 0 => () else if wanted_key != () && contains(keys, wanted_key) => windows[col.index_of(keys, wanted_key)] else => windows[len(windows) - 1]
}

fn terminal_view_function(program) = (face_model) => {
    // the model rides with the face's state: a source's `_in` functions take it
    let ui = map_set(face_model.ui, "model", face_model.app)
    let windows = terminal_program_windows(program, face_model.app)
    let window = terminal_window_shown(windows, ui)
    if window == () => text("loom:empty", "") else => {
        let props = window.props ?? #{}
        let others = filter(windows, (other) => key_of(other) != key_of(window))
        let title = value_to_terminal_text(props.title ?? (program.name ?? ""))
        // the title names the window for a screen reader; a line says when
        // there are others to switch to
        let hint = if len(others) == 0 => () else => text("loom:windows", title + " · " + to_string(len(others)) + " more window" + (if len(others) == 1 => "" else => "s") + " (ctrl+w)", { style: "muted", truncate: "end" })
        // the content scrolls, following the focus, when it is taller than
        // the terminal
        box({ dir: "column", key: "loom:window:" + value_to_terminal_text(key_of(window)), label: title }, filter([
            hint,
            viewport("loom:page", loom_node_to_heddle(children_of(window)[0], ui), (), { focusable: false })
        ], (heddle_node) => heddle_node != ()))
    }
}

// ── keys ─────────────────────────────────────────────────────────────

/// A chord as the terminal spells it: the command key is ctrl.
share fn terminal_chord_text(chord) = chord_to_terminal_chord(chord)

// A chord as the terminal spells it: the command key is ctrl.
fn chord_to_terminal_chord(chord) = {
    let loom_chord = chord_of(chord)
    if starts_with(loom_chord, LOOM_COMMAND_KEY_PREFIX) => TERMINAL_COMMAND_KEY_PREFIX + str.substring(loom_chord, str.length(LOOM_COMMAND_KEY_PREFIX), str.length(loom_chord)) else => str.replace(loom_chord, LOOM_COMMAND_KEY_PREFIX, TERMINAL_COMMAND_KEY_PREFIX)
}

// The program's commands, then the face's own: moving in a list, a
// table, a tree, between tabs; switching and closing windows.
fn terminal_key_table(program) = {
    let commands = filter(command_table_of(program.commands ?? [], false), (command) => len(command.keys ?? []) > 0)
    let own = map(commands, (command) => key(map(command.keys, (chord) => chord_to_terminal_chord(chord)), command.label, command.msg,
        { id: command.id, group: command.menu, when: if command.context == "global" || command.context == () => () else => command.context }))
    own + [
        key(["down", "j"], "Next", msg("term.move", 1), { when: "list", id: "term.next" }),
        key(["up", "k"], "Previous", msg("term.move", -1), { when: "list", id: "term.prev" }),
        key(["pgdown"], "Page down", msg("term.move", PAGE_ROWS), { when: "list", id: "term.pgdown" }),
        key(["pgup"], "Page up", msg("term.move", -PAGE_ROWS), { when: "list", id: "term.pgup" }),
        key(["home"], "First", msg("term.move", -PAST_EVERY_ROW), { when: "list", id: "term.first" }),
        key(["end"], "Last", msg("term.move", PAST_EVERY_ROW), { when: "list", id: "term.last" }),
        key(["down", "j"], "Next row", msg("term.move", 1), { when: "table", id: "term.next_row" }),
        key(["up", "k"], "Previous row", msg("term.move", -1), { when: "table", id: "term.prev_row" }),
        key(["pgdown"], "Page down", msg("term.move", PAGE_ROWS), { when: "table", id: "term.pgdown_row" }),
        key(["pgup"], "Page up", msg("term.move", -PAGE_ROWS), { when: "table", id: "term.pgup_row" }),
        key(["home"], "First row", msg("term.move", -PAST_EVERY_ROW), { when: "table", id: "term.first_row" }),
        key(["end"], "Last row", msg("term.move", PAST_EVERY_ROW), { when: "table", id: "term.last_row" }),
        key(["down", "j"], "Next", msg("term.move", 1), { when: "tree", id: "term.next_node" }),
        key(["up", "k"], "Previous", msg("term.move", -1), { when: "tree", id: "term.prev_node" }),
        key(["right", "left", "enter", "space"], "Open or close", msg("term.toggle"), { when: "tree", id: "term.toggle" }),
        key(["right"], "Next tab", msg("term.tab", 1), { when: "button", id: "term.next_tab", hidden: true }),
        key(["left"], "Previous tab", msg("term.tab", -1), { when: "button", id: "term.prev_tab", hidden: true }),
        key(["ctrl+w"], "Switch window", msg("term.window"), { id: "term.window" }),
        key(["esc"], "Close", msg("term.close"), { id: "term.close" })
    ]
}

// ── update ───────────────────────────────────────────────────────────

fn terminal_focused_node(program, face_model) = {
    let focus_key = face_model.ui.focus
    if focus_key == () => () else => {
        let mut hit = ()
        for window in terminal_program_windows(program, face_model.app) {
            if hit == () => { hit = find_key(window, focus_key) }
        }
        // a tab, a menu item: the face's own keys name them
        hit
    }
}

// Run the program's update on `message`; windows that appeared are shown.
fn update_program_in_terminal(program, face_model, message) = {
    let before = map(terminal_program_windows(program, face_model.app), (window) => value_to_terminal_text(key_of(window)))
    let (next_app, effects) = (program.update)(face_model.app, message)
    let after = map(terminal_program_windows(program, next_app), (window) => value_to_terminal_text(key_of(window)))
    let fresh = filter(after, (window_key) => !contains(before, window_key))
    let ui = face_model.ui
    let next_ui = if len(fresh) > 0 => map_set(ui, "window", last(fresh)) else => ui
    (#{ ...face_model, "app": next_app, "ui": next_ui }, effects_for_terminal(effects))
}

// One of Loom's effects as the terminal performs it: `()` for one it
// has no way to.
fn effect_for_terminal(effect) = match effect.fx {
    "clipboard_write" => { fx: "clipboard", text: effect.text, tag: (), key: "heddle:clipboard", owner: () },
    "dialog" => { fx: "send", msg: #{ ...msg(effect.tag), "error": "no " + (effect.kind ?? "file") + " dialog in the terminal yet", "source": "effect" } },
    "clipboard_image" => { fx: "send", msg: #{ ...msg(effect.tag), "error": "no image from the clipboard in the terminal", "source": "effect" } },
    "image_info" => { fx: "task", tag: effect.tag, key: effect.key, owner: (), "fn": { let source = effect.src; () => unwrap(gui.image_info(source)) } },
    "window_op" => (),
    "open_url" => (),
    "open_path" => (),
    "reveal" => (),
    _ => effect,
}

// Effects as the terminal performs them: the clipboard through Heddle's
// (OSC 52); a window's raise, a browser, the file manager not at all;
// a platform dialog answered with an error that says so (SPEC §12 names
// Heddle's own file picker, which does not exist yet). The rest are
// Heddle's already.
fn effects_for_terminal(effects) = {
    let list = if effects == () => [] else if typeof(effects) == "List" => effects else => [effects]
    filter(map(list, (effect) => if effect == () => () else => effect_for_terminal(effect)), (effect) => effect != ())
}

fn row_index_of_id(rows, id) = {
    let index = col.index_of(map(rows, (row) => row.id), id)
    index ?? 0
}

fn terminal_update_function(program) = (face_model, message) => {
    let tag = message.tag
    let ui = face_model.ui
    if tag == "heddle.focused" => (map_set(face_model, "ui", map_set(ui, "focus", message.key)), [])
    else if starts_with(value_to_terminal_text(tag), "heddle.") => (face_model, [])
    else if tag == "term.edit" => {
        let field_key = value_to_terminal_text(message.key)
        let node = terminal_focused_node(program, map_set(face_model, "ui", map_set(ui, "focus", field_key)))
        if node == () => (face_model, []) else => {
            let props = node.props
            let field_state = terminal_field_state(ui, field_key, props.value ?? "")
            let edited_state = if role_of(node) == "textarea" => textarea_edit(field_state, message.arg) else => input_edit(field_state, message.arg)
            let next_face_model = map_set(face_model, "ui", map_set(ui, "fields", map_set(ui.fields, field_key, edited_state)))
            if input_value(edited_state) == input_value(field_state) || props.on_change == () => (next_face_model, []) else => update_program_in_terminal(program, next_face_model, terminal_message_with_arg(props.on_change, input_value(edited_state)))
        }
    }
    else if tag == "term.move" => {
        let node = terminal_focused_node(program, face_model)
        if node == () => (face_model, []) else => {
            let props = node.props
            let delta = message.arg
            if role_of(node) == "tree" => {
                let rows = tree_rows(props.roots ?? [], props.open ?? [])
                if len(rows) == 0 => (face_model, []) else => update_program_in_terminal(program, face_model, terminal_message_with_arg(props.on_select, rows[clamp(row_index_of_id(rows, props.at) + delta, 0, len(rows) - 1)].id))
            } else => {
                let source = if role_of(node) == "table" => props.rows else => props.items
                let count = if typeof(source) == "List" => len(source) else => source.count ?? 0
                if count == 0 || props.on_select == () => (face_model, []) else => update_program_in_terminal(program, face_model, terminal_message_with_arg(props.on_select, clamp((props.at ?? 0) + delta, 0, count - 1)))
            }
        }
    }
    else if tag == "term.toggle" => {
        let node = terminal_focused_node(program, face_model)
        if node == () || role_of(node) != "tree" => (face_model, []) else => {
            let props = node.props
            let rows = tree_rows(props.roots ?? [], props.open ?? [])
            let row = if len(rows) == 0 => () else => rows[row_index_of_id(rows, props.at)]
            if row == () || !row.branch => (face_model, []) else => update_program_in_terminal(program, face_model, terminal_message_with_arg(props.on_toggle, row.id))
        }
    }
    else if tag == "term.tab" => {
        let node = terminal_focused_node(program, face_model)
        if node == () || role_of(node) != "tab" => (face_model, []) else => {
            let props = node.props
            let index = clamp(props.index + message.arg, 0, props.count - 1)
            let (next_face_model, effects) = update_program_in_terminal(program, face_model, terminal_message_with_arg(props.on_change, index))
            (next_face_model, effects + [{ fx: "focus", key: value_to_terminal_text(props.of) + ":tab:" + to_string(index) }])
        }
    }
    else if tag == "term.choose" => {
        let choice = message.arg
        let (next_face_model, choice_effects) = update_program_in_terminal(program, face_model, message_of(choice.msg))
        if choice.close == () => (next_face_model, choice_effects) else => {
            let (closed_face_model, close_effects) = update_program_in_terminal(program, next_face_model, message_of(choice.close))
            (closed_face_model, choice_effects + close_effects)
        }
    }
    else if tag == "term.window" => {
        let keys = map(terminal_program_windows(program, face_model.app), (window) => value_to_terminal_text(key_of(window)))
        if len(keys) < 2 => (face_model, []) else => {
            let current_key = key_of(terminal_window_shown(terminal_program_windows(program, face_model.app), ui))
            let index = col.index_of(keys, value_to_terminal_text(current_key))
            (map_set(face_model, "ui", map_set(ui, "window", keys[((index ?? 0) + 1) % len(keys)])), [])
        }
    }
    else if tag == "term.close" => {
        // the topmost layer's on_close, else a window's that is not the first
        let windows = terminal_program_windows(program, face_model.app)
        let window = terminal_window_shown(windows, ui)
        let layers = if window == () => [] else => filter(walk(window), (x) => contains(LAYER_ROLES, role_of(x)) && prop(x, "on_close") != ())
        if len(layers) > 0 => update_program_in_terminal(program, face_model, message_of(prop(last(layers), "on_close")))
        else if window != () && len(windows) > 1 && key_of(window) != key_of(windows[0]) && prop(window, "on_close") != () => update_program_in_terminal(program, face_model, message_of(prop(window, "on_close")))
        else => (face_model, [])
    }
    else => update_program_in_terminal(program, face_model, message)
}

// ── the program ──────────────────────────────────────────────────────

// The program's tokens onto Heddle's by name; the rest are Heddle's,
// made for a terminal's colours.
fn terminal_theme_tokens(program) = {
    let own = program.theme
    if own == () => DEFAULT_THEME else => fold(TOKENS, DEFAULT_THEME, (theme, token) => {
        let value = map_get(own, token)
        let dark_value = if own.dark == () => () else => map_get(own.dark, token)
        if value == () && dark_value == () => theme else => map_set(theme, token, { light: value ?? map_get(theme, token).light, dark: dark_value ?? (value ?? map_get(theme, token).dark) })
    })
}

/// The Heddle program for a Loom program: the same model, update,
/// effects, and subscriptions, a translated view and key table.
share fn terminal_program(program) = {
    let subscriptions = program.subscriptions
    {
        name: program.name ?? "Loom",
        module: program.module,
        init: (args) => {
            let (app, effects) = (program.init)(args)
            ({ app: app, ui: { fields: #{}, window: (), focus: () } }, effects_for_terminal(effects))
        },
        update: terminal_update_function(program),
        view: terminal_view_function(program),
        subscriptions: if subscriptions == () => () else => (face_model) => subscriptions(face_model.app),
        keys: terminal_key_table(program),
        theme: terminal_theme_tokens(program),
        runtime_messages: true,
        mode: "fullscreen"
    }
}

/// Run a Loom program in the terminal (Heddle's `run`).
share fn run_terminal(program, options = #{}) = heddle_run(terminal_program(program), options)

/// The keys of the windows the program shows for model `model` (the terminal
/// shows one at a time).
share fn terminal_window_keys(program, model) = map(terminal_program_windows(program, model), (window) => value_to_terminal_text(key_of(window)))

/// The model of the program inside the face's own.
share fn app_model(face_model) = face_model.app
