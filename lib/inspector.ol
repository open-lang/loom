//! inspector — Loom's inspector for any program (`LOOM_DEBUG=inspect`;
//! ⌃⌥⌘I hides and shows it): a layer the engine adds over each window,
//! drawn by Loom with no part in the program's view, never under the
//! pointer and never said (it is decorative), as lib/hud.ol's overlay is.
//!
//! - **Layout boxes.** The node under the pointer outlined where the
//!   engine placed it (its box as the engine holds it, scrolled), its
//!   padding inside it, its parent's box faintly, and a tag with its
//!   role, key and size.
//! - **The tree.** A panel in the window's corner: the node's ancestors
//!   from the window down, and its props.
//! - **The accessibility tree** (⌃⌥⌘T switches the panel): what a screen
//!   reader is given for the node (the engine's own tree:
//!   `gui.read(w, "a11y")`) — its platform role, name, value, place in
//!   its set, table row and column, live politeness, actions and box —
//!   and its accessible ancestors.
//! - **The repaint rainbow** (⌃⌥⌘R): every region a frame drew tinted,
//!   each frame its own colour, so what is drawn again and again shows
//!   (the engine tints its damage: `gui.set(w, #{ "flash": true })`, on an
//!   engine that says `flash` in `gui.platform()`; the panel says when it
//!   cannot).
//!
//! The pointer's place comes from the engine's `pointer` moves (lib/
//! watch.ol hands each turn's batch to `take_inspector_input`); the windows'
//! engine handles from the loop (`set_inspector_window_handles`).

use lib.debug { has_debug_flag, is_map_or_record }

/// `LOOM_DEBUG=inspect` (or `all`): read once.
share let INSPECTOR_ON = has_debug_flag("inspect")

let INSPECTOR_WIDTH = 340.0
let INSPECTOR_PADDING = 10.0
let INSPECTOR_LINE_HEIGHT = 15.0
let INSPECTOR_MAX_LINES = 22
// The room the panel's head takes above its lines.
let INSPECTOR_HEAD_HEIGHT = 22.0
// The panel's distance from the window's edges.
let INSPECTOR_MARGIN = 12.0
// The size of the tag's and the lines' text.
let INSPECTOR_TEXT_SIZE = 11
// How far up from the node its ancestors are followed.
let INSPECTOR_MAX_ANCESTORS = 64
// The deepest an ancestor's line is indented, in steps of two spaces.
let INSPECTOR_MAX_INDENT = 12
// The accessible ancestors the panel names at most.
let INSPECTOR_MAX_SAID_ANCESTORS = 6
// The panel's two modes (the state's `mode`).
let INSPECTOR_MODE_NODES = "nodes"
let INSPECTOR_MODE_ACCESSIBILITY = "a11y"
// The inspector's pointer in a window: `(x, y, target)`.
let INSPECTOR_POINTER_X = 0
let INSPECTOR_POINTER_Y = 1
let INSPECTOR_POINTER_TARGET = 2
// A window's pointer as the loop keeps it: `(x, y, down)`.
let WINDOW_POINTER_DOWN = 2
// A box: `(x, y, width, height)`.
let INSPECTOR_BOX_X = 0
let INSPECTOR_BOX_Y = 1
let INSPECTOR_BOX_WIDTH = 2
let INSPECTOR_BOX_HEIGHT = 3
// A pad of four sides: `(top, right, bottom, left)`.
let INSPECTOR_PAD_TOP = 0
let INSPECTOR_PAD_RIGHT = 1
let INSPECTOR_PAD_BOTTOM = 2
let INSPECTOR_PAD_LEFT = 3
// A node's place in its set: `(index, size)`.
let INSPECTOR_SET_INDEX = 0
let INSPECTOR_SET_SIZE = 1

// An engine that tints the regions a frame drew (the rainbow).
fn engine_can_tint_regions() = match attempt(() => gui.platform()) { Ok(platform) => platform.flash == true, Err(failure) => false }

// The inspector's state: whether it shows, the panel (`"nodes"` or
// `"a11y"`), the rainbow, the pointer by window (`(x, y, target)`), and
// the windows' engine handles by key.
let INSPECTOR_STATE = cell.new({ shown: INSPECTOR_ON, mode: INSPECTOR_MODE_NODES, rainbow: false, at: #{}, handles: #{} })

/// The inspector's state.
share fn inspector_state() = cell.get(INSPECTOR_STATE)

fn set_inspector_state_field(field, value) = {
    let state = cell.take(INSPECTOR_STATE)
    cell.set(INSPECTOR_STATE, map_set(state, field, value))
}

/// The loop's windows' engine handles, by key (lib/run.ol, each turn).
share fn set_inspector_window_handles(handles) = if INSPECTOR_ON => set_inspector_state_field("handles", handles ?? #{}) else => ()

// Every window's engine handle by key, as the loop last had them: for a
// program that reads its own window (`window_engine`).
let WINDOW_ENGINE_HANDLES = cell.new(#{})

/// The loop's windows' engine handles kept (lib/run.ol and lib/test.ol,
/// each turn; a cell written only when they changed).
share fn keep_window_engine_handles(handles) = if cell.get(WINDOW_ENGINE_HANDLES) != handles => cell.set(WINDOW_ENGINE_HANDLES, handles ?? #{}) else => ()

// Where the pointer last was in each window (`key` → `(x, y, down)`).
let WINDOW_POINTERS = cell.new(#{})

/// The pointer at `(x, y)` of window `key` (the loop, as it hears it).
share fn note_window_pointer(key, x, y, action) = {
    let was = map_get(cell.get(WINDOW_POINTERS), show(key))
    let down = if action == "down" => true else if action == "up" || action == "click" || action == "leave" => false else => (was ?? (0.0, 0.0, false))[WINDOW_POINTER_DOWN]
    cell.set(WINDOW_POINTERS, map_set(cell.get(WINDOW_POINTERS), show(key), if action == "leave" => () else => (to_float(x), to_float(y), down)))
}

/// Where the pointer is in the program's window `key`: `(x, y, down)` in
/// the window's points (`down` while a button is held), `()` when it is
/// not over it. As the loop last heard it: readable from a task.
share fn window_pointer(key) = map_get(cell.get(WINDOW_POINTERS), show(key))

/// The engine's handle of the program's window `key` (`()` before it is
/// open): what `gui.read` takes, so a program can read its own window —
/// `gui.read(window_engine("main"), "frame")` is what the GPU last drew
/// there as a PNG (asked of the render thread: safe from a task), and
/// `"pixels"` the software renderer's picture (a headless window has only
/// that). Reading is all a program should do with it.
share fn window_engine(key) = map_get(cell.get(WINDOW_ENGINE_HANDLES), show(key))

// The chords: ⌃⌥⌘I shows or hides it, ⌃⌥⌘T switches its panel, ⌃⌥⌘R the rainbow.
// Off the Mac `mod` is the control key: ctrl+alt with the letter.
let INSPECTOR_CHORD_MODIFIERS = if os.os_type() == "macos" => "mod+ctrl+alt+" else => "mod+alt+"

fn inspector_chord_action(item) = {
    if item.src != "input" || item.event.kind != "key" => return ()
    let chord = item.event.mod_chord
    if chord == INSPECTOR_CHORD_MODIFIERS + "i" => "toggle" else if chord == INSPECTOR_CHORD_MODIFIERS + "t" => "mode" else if chord == INSPECTOR_CHORD_MODIFIERS + "r" => "rainbow" else => ()
}

// The rainbow on or off in every window the engine can tint.
fn set_inspector_rainbow(on) = {
    if !engine_can_tint_regions() => return ()
    for (window_key, handle) in entries(inspector_state().handles) {
        let _r = attempt(() => gui.set(handle, { flash: on }))
    }
}

/// Before a turn (lib/watch.ol): the inspector's chords taken out of the
/// batch and acted on, the pointer's moves noted. Answers `(batch,
/// changed)`: `changed` when the windows must be laid out again (the
/// layer shows something else).
share fn take_inspector_input(batch) = {
    if !INSPECTOR_ON => return (batch, false)
    let mut changed = false
    let mut kept = []
    for item in batch {
        let action = inspector_chord_action(item)
        if action == "toggle" => {
            let now_shown = inspector_state().shown != true
            set_inspector_state_field("shown", now_shown)
            if !now_shown && inspector_state().rainbow => { set_inspector_rainbow(false) }
            if now_shown && inspector_state().rainbow => { set_inspector_rainbow(true) }
            changed = true
        } else if action == "mode" => {
            set_inspector_state_field("mode", if inspector_state().mode == INSPECTOR_MODE_ACCESSIBILITY => INSPECTOR_MODE_NODES else => INSPECTOR_MODE_ACCESSIBILITY)
            changed = true
        } else if action == "rainbow" => {
            let rainbow_on = inspector_state().rainbow != true
            set_inspector_state_field("rainbow", rainbow_on)
            set_inspector_rainbow(rainbow_on && inspector_state().shown)
            changed = true
        } else => {
            kept = kept + [item]
            let event = item.event
            if item.src == "input" && event.kind == "pointer" && event.action == "move" && item.window != () && inspector_state().shown => {
                let was = map_get(inspector_state().at, item.window)
                let now = (to_float(event.x), to_float(event.y), event.target)
                if was == () || was[INSPECTOR_POINTER_TARGET] != now[INSPECTOR_POINTER_TARGET] => { changed = true }
                set_inspector_state_field("at", map_set(inspector_state().at, item.window, now))
            }
        }
    }
    (kept, changed)
}

/// A turn's batch through the inspector (the loop's `begin_watched_turn`, the
/// driver's `settle`): its chords taken, the pointer noted, and every
/// window laid out again when what it shows changed (a window kept would
/// keep the layer as it was). Answers `(batch, runtime)`.
share fn run_inspector_turn(runtime, batch) = {
    if !INSPECTOR_ON => return (batch, runtime)
    let (kept, changed) = take_inspector_input(batch)
    if !changed => (kept, runtime) else => {
        let cleared_windows = fold(entries(runtime.windows ?? #{}), #{}, (windows_so_far, key_and_window) =>
            map_set(windows_so_far, key_and_window[0], map_remove(key_and_window[1], "ctx_in")))
        (kept, runtime |> map_set("windows", cleared_windows) |> map_set("dirty", true))
    }
}

// ── what the layer draws ─────────────────────────────────────────────

fn inspector_text_op(x, y, content, size, color, max_width = ()) = { op: "text", x: x, y: y, text: content, size: size, color: color, max_w: max_width }

// A value as a line shows it: short, one line.
fn short_value_line(value, limit = 48) = {
    let line = str.replace(str.replace(show(value), "\n", "⏎"), "\t", " ")
    if str.length(line) > limit => str.substring(line, 0, limit - 1) + "…" else => line
}

fn rounded_number_text(value) = to_string(math.round(to_float(value)))

fn box_size_text(box) = if box == () => "" else => rounded_number_text(box[INSPECTOR_BOX_WIDTH]) + "×" + rounded_number_text(box[INSPECTOR_BOX_HEIGHT])

// The placement keyed `gkey` in a frame's nodes, or `()`.
fn find_frame_placement(nodes, gkey) = {
    if gkey == () => return ()
    for placement in nodes { if placement.gkey == gkey => return placement }
    ()
}

// The props worth a line: not the children, not functions, the short.
fn inspector_prop_lines(node) = {
    if node == () || !is_map_or_record(node) || !is_map_or_record(node.props) => return []
    let names = sort(map_keys(node.props))
    let mut lines = []
    for name in names {
        let value = map_get(node.props, name)
        if value != () && typeof(value) != "Function" && name != "children" => { lines = lines + [name + ": " + short_value_line(value, 40)] }
    }
    lines
}

// The node's ancestors from the window's root down to it, as lines.
fn inspector_ancestor_lines(nodes, placement) = {
    let mut chain = []
    let mut at = placement
    let mut guard = 0
    while at != () && guard < INSPECTOR_MAX_ANCESTORS {
        chain = chain + [at]
        at = find_frame_placement(nodes, at.parent)
        guard = guard + 1
    }
    map(enumerate(reverse(chain)), (depth_and_placement) =>
        str.repeat("  ", min(depth_and_placement[0], INSPECTOR_MAX_INDENT)) + show(depth_and_placement[1].op.role ?? "group") +
        "  " + depth_and_placement[1].gkey + "  " + box_size_text(depth_and_placement[1].abs))
}

// What a screen reader is given for `key`: its lines, from the engine's
// tree (the nearest node of it at or above the key, when the key is not
// said: a decorative part).
fn inspector_accessibility_lines(a11y, nodes, placement) = {
    if a11y == () => return ["no accessibility tree (an engine window is needed)"]
    let said_by_key = fold(a11y, #{}, (by_key, said) => map_set(by_key, said.key, said))
    let mut at = placement
    let mut said = ()
    while at != () && said == () {
        said = map_get(said_by_key, at.gkey)
        if said == () => { at = find_frame_placement(nodes, at.parent) }
    }
    if said == () => return ["not in the accessibility tree"]
    let mut lines = [said.role + (if said.name == () => "" else => "  “" + short_value_line(said.name, 36) + "”")]
    if at.gkey != placement.gkey => { lines = lines + ["(said by " + at.gkey + ": " + placement.gkey + " is decorative)"] }
    if said.value != () => { lines = lines + ["value  " + short_value_line(said.value)] }
    if said.description != () => { lines = lines + ["description  " + short_value_line(said.description)] }
    if said.placeholder != () => { lines = lines + ["placeholder  " + short_value_line(said.placeholder)] }
    if said.in_set != () => { lines = lines + ["item " + to_string(said.in_set[INSPECTOR_SET_INDEX] + 1) + " of " + to_string(said.in_set[INSPECTOR_SET_SIZE])] }
    if said.rows != () => { lines = lines + ["table: " + to_string(said.rows) + " rows, " + to_string(said.columns ?? 0) + " columns"] }
    if said.row != () || said.column != () => { lines = lines + ["row " + show(said.row) + ", column " + show(said.column)] }
    if said.level != () => { lines = lines + ["level " + show(said.level)] }
    if said.live != () => { lines = lines + ["live  " + said.live] }
    let states = filter([if said.focused == true => "focused" else => (), if said.disabled == true => "unavailable" else => (),
                         if said.checked != () => "checked " + show(said.checked) else => (), if said.selected == true => "selected" else => (),
                         if said.expanded != () => (if said.expanded => "expanded" else => "collapsed") else => ()], (s) => s != ())
    if len(states) > 0 => { lines = lines + [join(states, ", ")] }
    let actions = (said.actions ?? []) + (said.custom ?? [])
    if len(actions) > 0 => { lines = lines + ["actions  " + join(actions, ", ")] }
    if said.bounds != () => { lines = lines + ["box  " + rounded_number_text(said.bounds[INSPECTOR_BOX_X]) + ", " + rounded_number_text(said.bounds[INSPECTOR_BOX_Y]) + "  " + box_size_text(said.bounds)] }
    // its accessible ancestors
    let mut ancestors = []
    let mut above = find_frame_placement(nodes, at.parent)
    while above != () && len(ancestors) < INSPECTOR_MAX_SAID_ANCESTORS {
        let said_above = map_get(said_by_key, above.gkey)
        // a plain container is no element of the platform's (flattened)
        if said_above != () && said_above.role != "GenericContainer" => { ancestors = ancestors + [said_above.role + (if said_above.name == () => "" else => " “" + short_value_line(said_above.name, 20) + "”")] }
        above = find_frame_placement(nodes, above.parent)
    }
    if len(ancestors) > 0 => { lines = lines + ["in  " + join(ancestors, " ‹ ")] }
    lines
}

/// The layer's canvas operations for a window `window_width` × `window_height` (the panel in
/// the corner away from the pointer): the frame's
/// placements `nodes`, the pointer `pointer` (`(x, y, target)` or `()`), the
/// engine's box of the target (`(x, y, w, h)`, scrolled; `()`: the
/// placement's own), the accessibility tree `accessibility_tree` (`()`: none), the
/// panel's `mode`, and the rainbow (`true`, `false`, or `()`: the engine
/// cannot).
share fn inspector_canvas_ops(nodes, pointer, box, accessibility_tree, mode, window_width, window_height, rainbow) = {
    let mut ops = []
    let target = if pointer == () => () else => pointer[INSPECTOR_POINTER_TARGET]
    let placement = find_frame_placement(nodes, target)
    let shown_box = box ?? (placement.abs)
    if placement != () && shown_box != () => {
        // its parent, faintly; itself; its padding inside it
        let parent_placement = find_frame_placement(nodes, placement.parent)
        if parent_placement.abs != () => {
            ops = ops + [{ op: "rect", x: parent_placement.abs[INSPECTOR_BOX_X] + 0.5, y: parent_placement.abs[INSPECTOR_BOX_Y] + 0.5,
                           w: max(0.0, parent_placement.abs[INSPECTOR_BOX_WIDTH] - 1.0), h: max(0.0, parent_placement.abs[INSPECTOR_BOX_HEIGHT] - 1.0),
                           stroke: "muted/50", width: 1 }]
        }
        ops = ops + [{ op: "rect", x: shown_box[INSPECTOR_BOX_X], y: shown_box[INSPECTOR_BOX_Y],
                       w: shown_box[INSPECTOR_BOX_WIDTH], h: shown_box[INSPECTOR_BOX_HEIGHT], fill: "accent/12" },
                     { op: "rect", x: shown_box[INSPECTOR_BOX_X] + 0.5, y: shown_box[INSPECTOR_BOX_Y] + 0.5,
                       w: max(0.0, shown_box[INSPECTOR_BOX_WIDTH] - 1.0), h: max(0.0, shown_box[INSPECTOR_BOX_HEIGHT] - 1.0), stroke: "accent", width: 1 }]
        let pad = (placement.op.style ?? #{}).pad
        let pad_sides = if pad == () => () else if typeof(pad) == "Tuple" || typeof(pad) == "List" => (if len(pad) == 4 => pad else if len(pad) == 2 => (pad[0], pad[1], pad[0], pad[1]) else => ()) else => (pad, pad, pad, pad)
        if pad_sides != () && (to_float(pad_sides[INSPECTOR_PAD_TOP]) > 0.0 || to_float(pad_sides[INSPECTOR_PAD_RIGHT]) > 0.0 ||
                               to_float(pad_sides[INSPECTOR_PAD_BOTTOM]) > 0.0 || to_float(pad_sides[INSPECTOR_PAD_LEFT]) > 0.0) => {
            let inner_x = shown_box[INSPECTOR_BOX_X] + to_float(pad_sides[INSPECTOR_PAD_LEFT])
            let inner_y = shown_box[INSPECTOR_BOX_Y] + to_float(pad_sides[INSPECTOR_PAD_TOP])
            let inner_width = shown_box[INSPECTOR_BOX_WIDTH] - to_float(pad_sides[INSPECTOR_PAD_RIGHT]) - to_float(pad_sides[INSPECTOR_PAD_LEFT])
            let inner_height = shown_box[INSPECTOR_BOX_HEIGHT] - to_float(pad_sides[INSPECTOR_PAD_TOP]) - to_float(pad_sides[INSPECTOR_PAD_BOTTOM])
            if inner_width > 0.0 && inner_height > 0.0 => { ops = ops + [{ op: "rect", x: inner_x + 0.5, y: inner_y + 0.5, w: inner_width - 1.0, h: inner_height - 1.0, stroke: "warn/70", width: 1 }] }
        }
        // the tag: above the box, else under it
        let tag = show(placement.op.role ?? "group") + "  " + placement.gkey + "  " + box_size_text(shown_box)
        let measured = match attempt(() => gui.measure(tag, { size: INSPECTOR_TEXT_SIZE })) { Ok(measured_text) => to_float(measured_text.width), Err(failure) => to_float(str.length(tag)) * 6.4 }
        let tag_width = min(window_width - 8.0, measured + 12.0)
        let tag_y = if shown_box[INSPECTOR_BOX_Y] >= 22.0 => shown_box[INSPECTOR_BOX_Y] - 20.0
            else => min(window_height - 20.0, shown_box[INSPECTOR_BOX_Y] + shown_box[INSPECTOR_BOX_HEIGHT] + 2.0)
        let tag_x = clamp(shown_box[INSPECTOR_BOX_X], 4.0, max(4.0, window_width - tag_width - 4.0))
        ops = ops + [{ op: "rect", x: tag_x, y: tag_y, w: tag_width, h: 18.0, radius: 4, fill: "accent" },
                     inspector_text_op(tag_x + 6.0, tag_y + 2.0, tag, INSPECTOR_TEXT_SIZE, "on_accent", tag_width - 12.0)]
    }
    // the panel, in the window's lower right corner
    let all_lines = if placement == () => ["the pointer is over no node"]
        else if mode == INSPECTOR_MODE_ACCESSIBILITY => inspector_accessibility_lines(accessibility_tree, nodes, placement)
        else => inspector_ancestor_lines(nodes, placement) + [""] + inspector_prop_lines(placement.node)
    let lines = take(all_lines, INSPECTOR_MAX_LINES)
    let panel_height = INSPECTOR_PADDING * 2.0 + INSPECTOR_HEAD_HEIGHT + to_float(len(lines)) * INSPECTOR_LINE_HEIGHT + 16.0
    // in the corner away from the pointer (the lower right, else across
    // or above it), never over what it inspects
    let panel_x = if pointer != () && pointer[INSPECTOR_POINTER_X] > window_width - INSPECTOR_WIDTH - 24.0 && pointer[INSPECTOR_POINTER_X] > window_width / 2.0 => INSPECTOR_MARGIN
        else => max(4.0, window_width - INSPECTOR_WIDTH - INSPECTOR_MARGIN)
    let panel_y = if pointer != () && pointer[INSPECTOR_POINTER_Y] > window_height - panel_height - 24.0 && panel_x != INSPECTOR_MARGIN => INSPECTOR_MARGIN
        else => max(4.0, window_height - panel_height - INSPECTOR_MARGIN)
    let head = if mode == INSPECTOR_MODE_ACCESSIBILITY => "Inspector · accessibility" else => "Inspector · nodes"
    ops = ops + [{ op: "rect", x: panel_x, y: panel_y, w: INSPECTOR_WIDTH, h: panel_height, radius: 8, fill: "raised", stroke: "hairline", width: 1 },
                 inspector_text_op(panel_x + INSPECTOR_PADDING, panel_y + INSPECTOR_PADDING, head, 12, "fg", INSPECTOR_WIDTH - 2.0 * INSPECTOR_PADDING)]
    for (index, line) in enumerate(lines) {
        ops = ops + [inspector_text_op(panel_x + INSPECTOR_PADDING, panel_y + INSPECTOR_PADDING + INSPECTOR_HEAD_HEIGHT + to_float(index) * INSPECTOR_LINE_HEIGHT,
                                       line, INSPECTOR_TEXT_SIZE, if index == 0 && mode == INSPECTOR_MODE_ACCESSIBILITY => "fg" else => "muted", INSPECTOR_WIDTH - 2.0 * INSPECTOR_PADDING)]
    }
    let rainbow_hint = if rainbow == () => "no repaint rainbow on this engine" else if rainbow => "⌃⌥⌘R rainbow off" else => "⌃⌥⌘R repaint rainbow"
    ops + [inspector_text_op(panel_x + INSPECTOR_PADDING, panel_y + panel_height - INSPECTOR_PADDING - 12.0, "⌃⌥⌘I hides · ⌃⌥⌘T " + (if mode == INSPECTOR_MODE_ACCESSIBILITY => "nodes" else => "accessibility") + " · " + rainbow_hint, 10, "subtle", INSPECTOR_WIDTH - 2.0 * INSPECTOR_PADDING)]
}

/// The inspector over window `window_key` (`window_width` × `window_height`), while it shows: a
/// layer for the engine's frame (lib/engine.ol adds it under
/// LOOM_DEBUG=inspect), `[]` while hidden. `frame` is the window's last
/// frame (what the pointer is over).
share fn inspector_layer(window_key, window_width, window_height, frame) = {
    let state = inspector_state()
    if state.shown != true => return []
    let at = map_get(state.at, window_key)
    let handle = map_get(state.handles, window_key)
    let target = if at == () => () else => at[INSPECTOR_POINTER_TARGET]
    let box = if handle == () || target == () => () else => match attempt(() => gui.read(handle, "node", target)) { Ok(node) => node.bounds, Err(failure) => () }
    let a11y = if handle == () || state.mode != INSPECTOR_MODE_ACCESSIBILITY => () else => match attempt(() => gui.read(handle, "a11y")) { Ok(tree) => tree, Err(failure) => () }
    let rainbow = if engine_can_tint_regions() => state.rainbow == true else => ()
    let ops = inspector_canvas_ops(if frame == () => [] else => frame.nodes ?? [], at, box, a11y, state.mode, to_float(window_width), to_float(window_height), rainbow)
    [{ role: "overlay", key: "loom:inspect", props: { x: 0, y: 0, width: window_width, height: window_height, inert: true },
        children: [{ role: "canvas", key: "loom:inspect:c", props: { ops: ops, decorative: true, inert: true, width: window_width, height: window_height }, children: [] }] }]
}
