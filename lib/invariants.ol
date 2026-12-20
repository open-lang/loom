//! invariants — what must hold of every frame (SPEC §10), checked by the
//! fuzzer after each step and by the sweep at each size, scale, and
//! theme. Each problem is `#{ kind, window, detail }`:
//!
//!   cut          text cut short with no overflow rule (from the layout)
//!   overflow     a line of text in a row wider than its box with no rule for it
//!                (no `truncate`, `wrap` or `clip`): the engine draws it
//!                past its box, over whatever is beside it; or a text the
//!                engine shapes at its box's width (one that wraps, or is
//!                aligned to its end or centre) on more lines than the box
//!                is high: drawn over what is under it (a list's rows that
//!                float, a popover's, overlapping)
//!   spill        a node in a row past the row's end, over the node
//!                before it, or squeezed to nothing (a head whose controls
//!                do not fit its width: a button drawn over another, cut
//!                by the window's edge); asked for with `spill: true`
//!                beside `full` (a left-to-right window's), as tiny
//!                windows and 200% text find many
//!   unnamed      an image or canvas that neither says what it shows nor
//!                is decorative (from the layout)
//!   focus        the focused node is not on screen
//!   focus_ring   the focus indicator has less than 3:1 contrast with
//!                what is behind it (a text field with its ring off
//!                shows its focus by its caret)
//!   contrast     text under 4.5:1 against its background (3:1 when large)
//!   target       a pointer target under 24×24
//!   mouse_only   a pointer target the keyboard cannot reach
//!   modal        two windows each showing a modal dialog
//!   caret        a focused field with no caret inside it
//!   key          two nodes in one window under the same key
//!   lost         a node of the frame the engine does not hold (a patch
//!                that dropped it: the window does not show it)
//!   engine       a patch the engine refused (the window shows an older
//!                frame, or part of one)
//!   a11y         what a screen reader is given is wrong (an engine that
//!                says `a11y_depth`; with `full`): a control with no name
//!                (a button, a field with no name nor placeholder, a tab,
//!                a link, a stepper, a slider); something that takes a
//!                press or the keys but says neither what it is (a plain
//!                group) nor its name; a control that cannot be acted on
//!                as it says (a button VoiceOver cannot press, a slider or
//!                a stepper it cannot step); a slider, a stepper or a
//!                progress with no value; a heading with no level; an
//!                item placed past its set's size; the focus on a node
//!                left out of the accessibility tree, or on one with no
//!                size (VoiceOver cannot reach it, Zoom cannot follow
//!                it); a focused field whose caret the platform cannot
//!                place (`caret_box`, on an engine that says it: Zoom
//!                would centre the field)
//!
//! Contrast is computed from the styles the layout sends the engine,
//! composited over what is behind each node, not from pixels: the
//! sweep's check holds whatever the font smoothing.

use lib.engine { runtime_window_keys, window_frame }
use lib.test { gui_window }

// A box: `(x, y, width, height)`.
let INVARIANT_BOX_X = 0
let INVARIANT_BOX_Y = 1
let INVARIANT_BOX_WIDTH = 2
let INVARIANT_BOX_HEIGHT = 3
// A node's place in its set: `(index, size)`.
let INVARIANT_SET_INDEX = 0
let INVARIANT_SET_SIZE = 1
// A colour is `[r, g, b, a]`: where its alpha is, and an opaque one's.
let INVARIANT_COLOR_ALPHA = 3
let INVARIANT_OPAQUE = 255
// What is behind a window's own background.
let INVARIANT_WHITE = [255, 255, 255, 255]
// How far up a placement's ancestors are followed.
let INVARIANT_MAX_DEPTH = 200
// What the engine draws with when a style says nothing.
let INVARIANT_DEFAULT_TEXT_SIZE = 14
let INVARIANT_DEFAULT_TEXT_COLOR = "#18181b"
let INVARIANT_DEFAULT_FOCUS_RING = "#2563eb"
// A pointer target's least width and height.
let INVARIANT_SMALLEST_TARGET = 24.0
// The lost nodes said for one window at most.
let INVARIANT_LOST_SAID_AT_MOST = 3
// A width or height at or under this is squeezed to nothing.
let INVARIANT_SQUEEZED_SIZE = 0.5
// The pixels a node may pass its row's end, or lie over the node before it.
let INVARIANT_SPILL_SLACK = 1.5
// The pixels a text may pass its box.
let INVARIANT_OVERFLOW_SLACK = 2.0
// The pixels a caret may lie outside its field: as the engine shows it,
// and as the platform places it.
let INVARIANT_SHOWN_CARET_SLACK = 1.0
let INVARIANT_PLACED_CARET_SLACK = 2.0
// A window's `dir` when it reads right to left.
let INVARIANT_RIGHT_TO_LEFT = "rtl"

fn new_invariant_problem(kind, window_key, detail) = { kind: kind, window: window_key, detail: detail }

// ── colour ───────────────────────────────────────────────────────────

let INVARIANT_HEX_DIGITS = "0123456789abcdef"

fn hex_byte_at(hex_text, position) = str.index_of(INVARIANT_HEX_DIGITS, str.char_at(hex_text, position)) * 16 + str.index_of(INVARIANT_HEX_DIGITS, str.char_at(hex_text, position + 1))

/// A colour as `[r, g, b, a]` (0–255), from `"#rgb"`, `"#rrggbb"`,
/// `"#rrggbbaa"`, or a tuple; `()` when it is none of them.
share fn rgba(color) = {
    if color == () => return ()
    if typeof(color) == "Tuple" || typeof(color) == "List" => return [color[0], color[1], color[2], if len(color) > INVARIANT_COLOR_ALPHA => color[INVARIANT_COLOR_ALPHA] else => INVARIANT_OPAQUE]
    if typeof(color) != "String" || !str.starts_with(color, "#") => return ()
    let hex_text = str.to_lower(color)
    let hex_length = str.length(hex_text)
    if hex_length == 4 => {
        let digit_at = (position) => str.index_of(INVARIANT_HEX_DIGITS, str.char_at(hex_text, position)) * 17
        [digit_at(1), digit_at(2), digit_at(3), INVARIANT_OPAQUE]
    }
    else if hex_length == 7 => [hex_byte_at(hex_text, 1), hex_byte_at(hex_text, 3), hex_byte_at(hex_text, 5), INVARIANT_OPAQUE]
    else if hex_length == 9 => [hex_byte_at(hex_text, 1), hex_byte_at(hex_text, 3), hex_byte_at(hex_text, 5), hex_byte_at(hex_text, 7)]
    else => ()
}

// `top` over the opaque `under`.
fn color_composited_over(top, under) = {
    let alpha = to_float(top[INVARIANT_COLOR_ALPHA]) / 255.0
    [top[0] * alpha + under[0] * (1.0 - alpha), top[1] * alpha + under[1] * (1.0 - alpha), top[2] * alpha + under[2] * (1.0 - alpha), INVARIANT_OPAQUE]
}

fn invariant_linear_channel(channel) = {
    let fraction = to_float(channel) / 255.0
    if fraction <= 0.03928 => fraction / 12.92 else => math.pow((fraction + 0.055) / 1.055, 2.4)
}

fn invariant_relative_luminance(color) = 0.2126 * invariant_linear_channel(color[0]) + 0.7152 * invariant_linear_channel(color[1]) + 0.0722 * invariant_linear_channel(color[2])

/// WCAG's contrast ratio of two opaque colours, 1 to 21.
share fn contrast(one_color, other_color) = {
    let one_luminance = invariant_relative_luminance(one_color)
    let other_luminance = invariant_relative_luminance(other_color)
    (max(one_luminance, other_luminance) + 0.05) / (min(one_luminance, other_luminance) + 0.05)
}

// ── reading a frame ──────────────────────────────────────────────────

fn placement_style(placement) = placement.op.style ?? #{}

// What is behind `placement`: the backgrounds of its ancestors,
// composited from the window's own up.
fn background_behind_placement(index, placement) = {
    let mut chain = []
    let mut at = placement.parent
    let mut guard = 0
    while at != () && guard < INVARIANT_MAX_DEPTH {
        let ancestor = map_get(index, at)
        if ancestor == () => { at = () } else => {
            chain = [ancestor] + chain
            at = ancestor.parent
        }
        guard = guard + 1
    }
    fold(chain, INVARIANT_WHITE, (under, ancestor) => {
        let bg = rgba(placement_style(ancestor).bg)
        if bg == () => under else => color_composited_over(bg, under)
    })
}

fn placement_background(index, placement) = {
    let behind = background_behind_placement(index, placement)
    let bg = rgba(placement_style(placement).bg)
    if bg == () => behind else => color_composited_over(bg, behind)
}

fn placement_display_name(placement) = {
    let op = placement.op
    let said = op.name ?? op.text
    show(op.role) + " \"" + (if said == () => placement.gkey else => show(said)) + "\""
}

// The text a placement shows and the colour it is drawn in, or `()`.
fn placement_text_and_color(placement) = {
    let op = placement.op
    let edit = op.edit
    if op.disabled == true => ()
    else if edit != () => {
        let value = edit.value ?? ""
        if value != "" => (value, placement_style(placement).color)
        else if edit.placeholder ?? "" != "" => (edit.placeholder, placement_style(placement).placeholder_color)
        else => ()
    }
    else if op.text != () && str.trim(show(op.text)) != "" => (op.text, placement_style(placement).color)
    else => ()
}

fn is_large_text_style(style) = {
    let size = to_float(style.size ?? INVARIANT_DEFAULT_TEXT_SIZE)
    let weight = style.weight ?? 400
    size >= 24.0 || (size >= 18.66 && weight >= 700)
}

/// The roles a pointer activates (the engine's), and the others it acts
/// on: a select opens, a divider drags.
share let POINTER_ROLES = ["button", "checkbox", "radio", "switch", "tab", "menuitem", "link", "listitem", "treeitem", "row", "columnheader", "select"]

// An inert node is never under the pointer (a stand-in said over a
// canvas's shape, reached as the canvas's active one): no target.
fn is_pointer_target_placement(placement) = {
    let op = placement.op
    let role = op.role
    op.inert != true && (contains(POINTER_ROLES, role) || (role == "separator" && op.focusable == true))
}

// Is `placement`, or what holds it, reachable by Tab?
fn is_keyboard_reachable(index, placement) = {
    let mut at = placement
    let mut ok = false
    let mut guard = 0
    while at != () && !ok && guard < INVARIANT_MAX_DEPTH {
        if at.focusable == true => { ok = true }
        at = if at.parent == () => () else => map_get(index, at.parent)
        guard = guard + 1
    }
    ok
}

// ── the checks ───────────────────────────────────────────────────────

fn check_layout_problem_invariants(window_key, frame) = map(frame.problems ?? [], (detail) => new_invariant_problem(if str.contains(detail, " has no ") => "unnamed" else => "cut", window_key, detail))

fn placements_by_engine_key(frame) = fold(frame.nodes, #{}, (by_key, placement) => map_set(by_key, placement.gkey, placement))

fn shown_box_in_engine(window, gkey) = {
    let node = gui.read(window, "node", gkey)
    node.visible
}

// a field of lines scrolled away from its own caret: the caret is not
// drawn, and that is right (the engine's `ime` box, drawn or not, lies
// above or below what shows of the field)
fn is_field_scrolled_from_caret(window, placement, shown) = {
    if placement.op.role != "textarea" || shown == () => return false
    let caret_box = unwrap_or(attempt(() => gui.read(window, "ime")), ())
    caret_box != () && (caret_box[INVARIANT_BOX_Y] + caret_box[INVARIANT_BOX_HEIGHT] <= shown[INVARIANT_BOX_Y] ||
        caret_box[INVARIANT_BOX_Y] >= shown[INVARIANT_BOX_Y] + shown[INVARIANT_BOX_HEIGHT])
}

fn check_focus_invariants(window_key, window, frame, index) = {
    let focused_key = gui.read(window, "focus")
    let placement = if focused_key == () => () else => map_get(index, focused_key)
    if placement == () => return []
    let shown = shown_box_in_engine(window, focused_key)
    let any_shown = len(filter(frame.nodes, (other) => other.focusable == true && shown_box_in_engine(window, other.gkey) != ())) > 0
    let hidden = if shown == () && any_shown => [new_invariant_problem("focus", window_key, "the focused " + placement_display_name(placement) + " is not on screen")] else => []
    // the indicator: the engine's ring, or the node's own focus look
    let style = placement_style(placement)
    let behind = background_behind_placement(index, placement)
    let own = placement_background(index, placement)
    let look = style.focus
    let ring = if style.focus_ring == false => () else => rgba(style.focus_ring ?? INVARIANT_DEFAULT_FOCUS_RING)
    let ratio = if look.border != () => contrast(color_composited_over(rgba(look.border), behind), behind)
        else if look.bg != () => contrast(color_composited_over(rgba(look.bg), behind), own)
        else if ring != () => contrast(color_composited_over(ring, behind), behind)
        else => 1.0
    // a text field that turned the ring off shows its focus by its caret
    // (an editor filling a pane, a palette's query): seen while the caret
    // is inside it (the `caret` check says when it is not), or a field of
    // lines scrolled away from it
    let by_caret = placement.op.edit != () && style.focus_ring == false && (gui.read(window, "caret") != () || is_field_scrolled_from_caret(window, placement, shown))
    let weak = if shown != () && ratio < 3.0 && !by_caret => [new_invariant_problem("focus_ring", window_key, "the focus on " + placement_display_name(placement) + " shows at " + str.fixed(ratio, 2) + ":1 (needs 3:1)")] else => []
    hidden + weak
}

fn check_caret_invariants(window_key, window, index) = {
    // a window that is not the key one shows no caret (as the Mac's do)
    if gui.read(window, "key") != true => return []
    let focused_key = gui.read(window, "focus")
    let placement = if focused_key == () => () else => map_get(index, focused_key)
    if placement.op.edit == () => return []
    let shown = shown_box_in_engine(window, focused_key)
    if shown == () => return []
    let caret = gui.read(window, "caret")
    // a selection shows where the field is (⌘A keeps the view where it was)
    let selection = gui.read(window, "selection", focused_key)
    let selecting = selection != () && selection[0] != selection[1]
    if caret == () => (if selecting || is_field_scrolled_from_caret(window, placement, shown) => [] else => [new_invariant_problem("caret", window_key, "the focused " + placement_display_name(placement) + " shows no caret")])
    else if caret[INVARIANT_BOX_X] < shown[INVARIANT_BOX_X] - INVARIANT_SHOWN_CARET_SLACK || caret[INVARIANT_BOX_Y] < shown[INVARIANT_BOX_Y] - INVARIANT_SHOWN_CARET_SLACK ||
        caret[INVARIANT_BOX_X] + caret[INVARIANT_BOX_WIDTH] > shown[INVARIANT_BOX_X] + shown[INVARIANT_BOX_WIDTH] + INVARIANT_SHOWN_CARET_SLACK ||
        caret[INVARIANT_BOX_Y] + caret[INVARIANT_BOX_HEIGHT] > shown[INVARIANT_BOX_Y] + shown[INVARIANT_BOX_HEIGHT] + INVARIANT_SHOWN_CARET_SLACK => [new_invariant_problem("caret", window_key, "the caret of " + placement_display_name(placement) + " is outside it")]
    else => []
}

fn check_contrast_invariants(window_key, window, frame, index) = {
    let mut out = []
    for placement in frame.nodes {
        let text_and_color = placement_text_and_color(placement)
        if text_and_color != () && shown_box_in_engine(window, placement.gkey) != () => {
            let (shown_text, color) = text_and_color
            let foreground = rgba(color ?? INVARIANT_DEFAULT_TEXT_COLOR)
            if foreground != () => {
                let bg = placement_background(index, placement)
                let ratio = contrast(color_composited_over(foreground, bg), bg)
                let need = if is_large_text_style(placement_style(placement)) => 3.0 else => 4.5
                if ratio < need => { out = out + [new_invariant_problem("contrast", window_key, placement_display_name(placement) + " is drawn at " + str.fixed(ratio, 2) + ":1 (needs " + str.fixed(need, 1) + ":1)")] }
            }
        }
    }
    out
}

fn check_pointer_target_invariants(window_key, window, frame, index) = {
    let mut out = []
    for placement in frame.nodes {
        if is_pointer_target_placement(placement) && shown_box_in_engine(window, placement.gkey) != () => {
            let box = placement.abs
            if box[INVARIANT_BOX_WIDTH] < INVARIANT_SMALLEST_TARGET || box[INVARIANT_BOX_HEIGHT] < INVARIANT_SMALLEST_TARGET => { out = out + [new_invariant_problem("target", window_key, placement_display_name(placement) + " is " + to_string(box[INVARIANT_BOX_WIDTH]) + "×" + to_string(box[INVARIANT_BOX_HEIGHT]) + " (needs 24×24)")] }
            if placement.op.disabled != true && !is_keyboard_reachable(index, placement) => { out = out + [new_invariant_problem("mouse_only", window_key, placement_display_name(placement) + " cannot be reached by the keyboard")] }
        }
    }
    out
}

/// Every problem of a session's windows now. `options.full` adds the checks
/// the sweep makes and the fuzzer skips for speed: contrast, the focus
/// indicator's contrast, and pointer targets.
// Two nodes under one key: the engine takes the second for the first and
// refuses the patch, so everything after it is missing from the window.
fn check_duplicate_key_invariants(window_key, frame) = {
    let mut seen = #{}
    let mut out = []
    for node in frame.nodes {
        let key_text = show(node.gkey)
        if map_get(seen, key_text) == true => { out = out + [new_invariant_problem("key", window_key, "two nodes are keyed \"" + key_text + "\"")] } else => { seen = map_set(seen, key_text, true) }
    }
    out
}

// What the frame placed and the engine does not hold.
fn check_lost_node_invariants(window_key, window, frame) = {
    let missing = filter(frame.nodes, (node) => gui.read(window, "node", show(node.gkey)) == ())
    map(take(missing, INVARIANT_LOST_SAID_AT_MOST), (node) => new_invariant_problem("lost", window_key, "the engine does not hold \"" + show(node.gkey) + "\""))
}

// Is `placement` in a row (what it overflows onto is beside it)?
// Nodes in a row that run past its end or over the one before them: the
// row had less room than its rigid parts need and nothing gave way.
fn check_row_spill_invariants(window_key, frame, index) = {
    let mut out = []
    let mut last_end = #{}
    for placement in frame.nodes {
        let parent_placement = if placement.parent == () => () else => map_get(index, placement.parent)
        if parent_placement == () || ((parent_placement.node ?? #{}).props ?? #{}).dir != "row" => continue
        let (x, y, width, height) = placement.abs
        // squeezed to nothing: a control, or words, the row had no room for
        // (the engine still draws the words, over what is beside them)
        if to_float(width) <= INVARIANT_SQUEEZED_SIZE && to_float(height) > INVARIANT_SQUEEZED_SIZE && to_float(parent_placement.abs[INVARIANT_BOX_WIDTH]) > INVARIANT_SQUEEZED_SIZE &&
            (placement.focusable == true || ((placement.op.role == "text" || placement.op.role == "button") && show(placement.op.text ?? placement.op.name ?? "") != "")) => {
            out = out + [new_invariant_problem("spill", window_key, placement_display_name(placement) + " (" + show(placement.gkey) + ") is squeezed to nothing in its row")]
            continue
        }
        if to_float(width) <= INVARIANT_SQUEEZED_SIZE || to_float(height) <= INVARIANT_SQUEEZED_SIZE => continue
        let (pad_top, pad_right, pad_bottom, pad_left) = invariant_pad_four_sides(((parent_placement.node ?? #{}).props ?? #{}).pad)
        let end = to_float(parent_placement.abs[INVARIANT_BOX_X]) + to_float(parent_placement.abs[INVARIANT_BOX_WIDTH]) - pad_right
        let right = to_float(x) + to_float(width)
        if right > end + INVARIANT_SPILL_SLACK => { out = out + [new_invariant_problem("spill", window_key, placement_display_name(placement) + " (" + show(placement.gkey) + ") ends " + str.fixed(right - end, 0) + "px past its row's end")] }
        let previous = map_get(last_end, placement.parent)
        if previous != () && to_float(x) < previous[0] - INVARIANT_SPILL_SLACK => { out = out + [new_invariant_problem("spill", window_key, placement_display_name(placement) + " (" + show(placement.gkey) + ") is drawn " + str.fixed(previous[0] - to_float(x), 0) + "px over " + previous[1])] }
        last_end = map_set(last_end, placement.parent, (right, placement_display_name(placement) + " (" + show(placement.gkey) + ")"))
    }
    out
}

fn is_placement_in_row(index, placement) = {
    let parent_placement = if placement.parent == () => () else => map_get(index, placement.parent)
    parent_placement != () && ((parent_placement.node ?? #{}).props ?? #{}).dir == "row"
}

// A node's pad as `(top, right, bottom, left)`.
fn invariant_pad_four_sides(pad) = if pad == () => (0.0, 0.0, 0.0, 0.0)
    else if typeof(pad) == "Int" || typeof(pad) == "Float" => (to_float(pad), to_float(pad), to_float(pad), to_float(pad))
    else if len(pad) == 2 => (to_float(pad[0]), to_float(pad[1]), to_float(pad[0]), to_float(pad[1]))
    else if len(pad) == 4 => (to_float(pad[0]), to_float(pad[1]), to_float(pad[2]), to_float(pad[3]))
    else => (0.0, 0.0, 0.0, 0.0)

// Text wider than its box (a row with too little room gave a line less
// than it needs: a header's chips, a list's text ran under the control
// beside it), or drawn on more lines
// than its box is high (the engine shapes a wrapping text, and one
// aligned to its end or centre, at its box's width: a completion's
// description wrapped onto the rows under it). Measured as the engine
// sets it, against the box less its own padding; the lines down a box
// wherever the text is (a popover's rows too).
fn check_text_overflow_invariants(window_key, window, frame, index, rtl = false) = {
    let mut out = []
    // a right-to-left window's text begins at the right: that is its start
    // (the engine wraps it too, but no program asked for it)
    let start = if rtl => ["start", "right"] else => ["start", "left"]
    for placement in frame.nodes {
        let op = placement.op
        let style = op.style ?? #{}
        let role = op.role
        if (role == "text" || role == "heading") && op.edit == () && op.text != () && style.clip != true && shown_box_in_engine(window, placement.gkey) != () => {
            let shown_text = show(op.text)
            let (pad_top, pad_right, pad_bottom, pad_left) = invariant_pad_four_sides(((placement.node ?? #{}).props ?? #{}).pad)
            let has = to_float(placement.abs[INVARIANT_BOX_WIDTH]) - pad_left - pad_right
            let alignment = style.align
            let aligned = alignment != () && !contains(start, alignment)
            let look = { size: style.size ?? INVARIANT_DEFAULT_TEXT_SIZE, font: style.font, weight: style.weight, italic: style.italic }
            if shown_text != "" && has > 0.0 => {
                // shaped at the box's width: its lines down the box
                // (a wrapping text the layout measured already, unless cut)
                // (an aligned line is one line, cut when it is truncate: an
                // engine since olang 9fd0008; wider and not cut, it is
                // drawn across, as below)
                if style.wrap == true && style.truncate == true => {
                    let measured = gui.measure(shown_text, map_set(look, "wrap", true), { width: has })
                    let inner_height = to_float(placement.abs[INVARIANT_BOX_HEIGHT]) - pad_top - pad_bottom
                    if to_float(measured.height) > inner_height + INVARIANT_OVERFLOW_SLACK => { out = out + [new_invariant_problem("overflow", window_key, placement_display_name(placement) + " (" + show(placement.gkey) + ") is drawn on " + to_string(measured.lines) + " lines, " + str.fixed(to_float(measured.height), 0) + "px of height, and has " + str.fixed(inner_height, 0))] }
                }
                // one line in a row: across the box, over what is beside it
                else if (is_placement_in_row(index, placement) || aligned) && style.wrap != true && style.truncate != true && !str.contains(shown_text, "\n") => {
                    let need = to_float(gui.measure(shown_text, look, #{}).width)
                    if need > has + INVARIANT_OVERFLOW_SLACK => { out = out + [new_invariant_problem("overflow", window_key, placement_display_name(placement) + " (" + show(placement.gkey) + ") needs " + str.fixed(need, 0) + "px of width and has " + str.fixed(has, 0))] }
                }
            }
        }
    }
    out
}

// ── what a screen reader is given ────────────────────────────────────

// An engine whose accessibility tree says names, places and boxes as the
// checks read them (an older one is not checked).
let ENGINE_SAYS_ACCESSIBILITY_TREE = match attempt(() => gui.platform()) { Ok(platform) => platform.a11y_depth == true, Err(failure) => false }

// The platform roles (AccessKit's) a person acts on: each needs a name.
let ACCESSIBILITY_CONTROL_ROLES = ["Button", "CheckBox", "RadioButton", "Switch", "Slider", "SpinButton", "TextInput", "MultilineTextInput",
                   "SearchInput", "PasswordInput", "Link", "Tab", "MenuItem", "ComboBox"]

fn has_spoken_text(t) = t != () && str.trim(show(t)) != ""

// The action each control role must offer, to an enabled one: what
// VoiceOver's VO-Space and VO-⇧↑/↓ ask of it.
let ACCESSIBILITY_ROLE_ACTIONS = { Button: "click", CheckBox: "click", RadioButton: "click", Switch: "click", Link: "click", Tab: "click",
                 MenuItem: "click", Slider: "increment", SpinButton: "increment" }

// The roles that say an amount: each needs a value or a range.
let ACCESSIBILITY_VALUED_ROLES = ["Slider", "SpinButton", "ProgressIndicator", "Meter"]

// The fields whose caret the platform places (a password says none).
let ACCESSIBILITY_CARET_ROLES = ["TextInput", "MultilineTextInput", "SearchInput"]

fn check_accessibility_invariants(window_key, window) = {
    if !ENGINE_SAYS_ACCESSIBILITY_TREE => return []
    let nodes = unwrap_or(attempt(() => gui.read(window, "a11y")), [])
    let mut out = []
    let mut keys = #{}
    for said in nodes {
        keys = map_set(keys, said.key, said)
        if contains(ACCESSIBILITY_CONTROL_ROLES, said.role) && said.disabled != true && !has_spoken_text(said.name) && !has_spoken_text(said.placeholder) => {
            out = out + [new_invariant_problem("a11y", window_key, "the " + str.to_lower(said.role) + " \"" + said.key + "\" has no name a screen reader can say")]
        }
        // a name that is the node's key (`pv:tp`): VoiceOver says it
        let name_text = if said.name == () => "" else => show(said.name)
        // (only its own key: a row may well be named by data that looks like one)
        if name_text != "" && name_text == said.key => {
            out = out + [new_invariant_problem("a11y", window_key, "\"" + said.key + "\" is named by a key (\"" + name_text + "\"), not words")]
        }
        let need = map_get(ACCESSIBILITY_ROLE_ACTIONS, said.role)
        if need != () && said.disabled != true && !contains(said.actions ?? [], need) => {
            out = out + [new_invariant_problem("a11y", window_key, "the " + str.to_lower(said.role) + " \"" + said.key + "\" cannot be acted on as it says (no " + need + ")")]
        }
        if contains(ACCESSIBILITY_VALUED_ROLES, said.role) && !has_spoken_text(said.value) && said.range == () => {
            out = out + [new_invariant_problem("a11y", window_key, "the " + str.to_lower(said.role) + " \"" + said.key + "\" says no value")]
        }
        if said.role == "Heading" && said.level == () => {
            out = out + [new_invariant_problem("a11y", window_key, "the heading \"" + said.key + "\" says no level")]
        }
        // a press or the keys taken by something that says neither what it
        // is nor its name: VoiceOver says "group", or nothing
        let actions = said.actions ?? []
        if (said.role == "GenericContainer" || said.role == "Label") && said.disabled != true && (contains(actions, "click") || contains(actions, "focus")) && !has_spoken_text(said.name) => {
            out = out + [new_invariant_problem("a11y", window_key, "\"" + said.key + "\" takes " + (if contains(actions, "click") => "a press" else => "the focus") + " but says neither what it is nor its name")]
        }
        let place = said.in_set
        if place != () && place[INVARIANT_SET_INDEX] >= place[INVARIANT_SET_SIZE] => {
            out = out + [new_invariant_problem("a11y", window_key, "\"" + said.key + "\" says it is " + to_string(place[INVARIANT_SET_INDEX] + 1) + " of " + to_string(place[INVARIANT_SET_SIZE]))]
        }
    }
    let focused_key = gui.read(window, "focus")
    if focused_key != () => {
        let said = map_get(keys, focused_key)
        if said == () => { out = out + [new_invariant_problem("a11y", window_key, "the focus is on \"" + focused_key + "\", which the accessibility tree leaves out")] }
        else if said.bounds != () && (said.bounds[INVARIANT_BOX_WIDTH] <= 0.0 || said.bounds[INVARIANT_BOX_HEIGHT] <= 0.0) => {
            out = out + [new_invariant_problem("a11y", window_key, "the focus is on \"" + focused_key + "\", which has no size (Zoom cannot follow it)")]
        }
        // a focused field: its caret placed by the platform inside it (an
        // engine that says `caret_box`; a password says none)
        else if contains(ACCESSIBILITY_CARET_ROLES, said.role) && map_has_key(said, "caret_box") && said.text_runs != () && said.text_runs > 0 && said.bounds != () => {
            let caret = said.caret_box
            let box = said.bounds
            if caret == () => { out = out + [new_invariant_problem("a11y", window_key, "the field \"" + focused_key + "\" is focused but the platform cannot place its caret (Zoom centres the field)")] }
            // a line keeps its caret in sight (a field of lines may be
            // scrolled away from its own)
            else if said.role != "MultilineTextInput" && (caret[INVARIANT_BOX_X] < box[INVARIANT_BOX_X] - INVARIANT_PLACED_CARET_SLACK ||
                    caret[INVARIANT_BOX_X] > box[INVARIANT_BOX_X] + box[INVARIANT_BOX_WIDTH] + INVARIANT_PLACED_CARET_SLACK ||
                    caret[INVARIANT_BOX_Y] + caret[INVARIANT_BOX_HEIGHT] < box[INVARIANT_BOX_Y] - INVARIANT_PLACED_CARET_SLACK ||
                    caret[INVARIANT_BOX_Y] > box[INVARIANT_BOX_Y] + box[INVARIANT_BOX_HEIGHT] + INVARIANT_PLACED_CARET_SLACK) => {
                out = out + [new_invariant_problem("a11y", window_key, "the field \"" + focused_key + "\"'s caret is placed outside it, at " + show(caret))]
            }
        }
    }
    out
}

share fn invariants(session, options = #{}) = {
    let loom_runtime = session.rt
    let full = options.full == true
    let mut out = []
    let mut modals = []
    for window_key in runtime_window_keys(loom_runtime) {
        let frame = window_frame(loom_runtime, window_key)
        let window = gui_window(session, window_key)
        if frame != () && window != () => {
            let index = placements_by_engine_key(frame)
            out = out + check_duplicate_key_invariants(window_key, frame) + (if options.lost == false => [] else => check_lost_node_invariants(window_key, window, frame)) + check_layout_problem_invariants(window_key, frame) + check_caret_invariants(window_key, window, index)
            // a window behind the key one shows no focus (macOS draws a
            // caret and a ring in the key window alone): its ring not held
            let behind = len(runtime_window_keys(loom_runtime)) > 1 && gui.read(window, "key") == false
            let focus_problems = filter(check_focus_invariants(window_key, window, frame, index), (problem) => !behind || problem.kind != "focus_ring")
            out = out + (if full => focus_problems else => filter(focus_problems, (problem) => problem.kind == "focus"))
            if full => { out = out + check_accessibility_invariants(window_key, window) + check_contrast_invariants(window_key, window, frame, index) +
                check_pointer_target_invariants(window_key, window, frame, index) +
                check_text_overflow_invariants(window_key, window, frame, index, (map_get(loom_runtime.windows, window_key) ?? #{}).props.dir == INVARIANT_RIGHT_TO_LEFT) +
                (if options.spill == true && (map_get(loom_runtime.windows, window_key) ?? #{}).props.dir != INVARIANT_RIGHT_TO_LEFT => check_row_spill_invariants(window_key, frame, index) else => []) }
            if len(filter(frame.nodes, (placement) => placement.op.role == "dialog" && placement.op.modal == true)) > 0 => { modals = modals + [window_key] }
        }
    }
    // a patch the engine refused leaves the window showing an older frame
    out = out + map((session.io ?? #{}).errors ?? [], (refusal) => new_invariant_problem("engine", "", show(refusal)))
    if len(modals) > 1 => { out = out + [new_invariant_problem("modal", modals[1], "the windows " + join(modals, ", ") + " each show a modal dialog")] }
    out
}
