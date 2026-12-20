//! layout — flexbox in logical pixels, as a pure function (SPEC §5).
//!
//! `layout(node, width, height, ctx)` places a window's content in a
//! `width × height` box of logical pixels and answers a *frame*:
//!
//!   nodes     every placed node, in paint order (a parent before its
//!             children): `#{ gkey, parent, index, rel, abs, node, op,
//!             focusable }` — `gkey` the engine's key, `rel` the box
//!             relative to the parent's content origin, `abs` in the
//!             window, `op` the engine's fields for it
//!   problems  content cut without an overflow rule
//!
//! It is Heddle's layout (heddle/lib/layout.ol) in pixels: a box lays its
//! children along `dir` (`row` or `column`; `stack` layers them) with
//! `gap` between them inside `pad`. A child's size along the axis is a
//! number of pixels, a percentage of the room after gaps (`"30%"`),
//! `"fill"` (or `"fill:2"`, a weight), or `"fit"`, clamped by `min` and
//! `max`; across it a child stretches (`align: "stretch"`, the default)
//! or takes its natural size at `start`, `center`, or `end`. `justify`
//! places the children when nothing fills.
//!
//! Text is measured by the engine (`gui.measure`), which shapes it once
//! and caches it, so laying out the same text again costs a lookup.

use lib.view { role_of, key_of, prop, prop_or, children_of, LAYER_ROLES, tree_rows, ENGINE_HAS_TRANSITIONS }
use lib.flex { FLEX_INTS_PER_NODE, FLEX_FLOATS_PER_NODE, FLEX_INT_PARENT, FLEX_INT_PLACED_EVERY_FRAME, FLEX_INT_KIND, FLEX_INT_CHILD_COUNT, subtree_ends, kept_runs, dirty_marks, split_first_pane_size, offered_widths_from, natural_widths_from, natural_heights_from, place_axis_from, kept_boxes }
use lib.icons { icon_ops }
use lib.debug { has_debug_flag, is_map_or_record }
use lib.theme { font_style, heading_size, button_look, field_look, list_look, row_look, check_look, switch_look, knob_look, look_with_style, token_color }

/// A layout context: `theme`, `revs` (the edit revision of each field,
/// by key), and `memo`, last frame's memo table (`frame.memo`), so what
/// did not change is neither measured nor placed again.
// `source` with `set_key` set to `set_value`, as a map made here: the VM's own, whatever
// `source` was. A map an engine call answered holds interpreter values, and a
// value set into it is converted; the flat state's arrays must not be.
fn native_map_with(source, set_key, set_value) = {
    let mut result = map_set(#{}, set_key, set_value)
    for key in map_keys(source) {
        if key != set_key => { result = map_set(result, key, map_get(source, key)) } else => ()
    }
    result
}

// A new cell holding `value`. `cell.new`, not `cell(v)`: the bytecode tier
// cannot resolve the module called as a function, and a function left on
// the tree-walker costs a bridge each call (the host's globals set up:
// 0.15 ms a frame, a twentieth of a keystroke's), its arguments and
// answer converted on the way.
fn new_layout_cell(value) = cell.new(value)

share fn layout_ctx(theme, revs = #{}, memo = #{}, scrolls = #{}, open = #{}, unfollow = #{}, ats = #{}, model = ()) = { theme: theme, revs: revs, memo: new_layout_cell(memo.table ?? #{}), flat: memo.flat, scrolls: scrolls, open: open, unfollow: unfollow, ats: ats, model: model }

fn is_lifted_layer(node) = node != () && contains(LAYER_ROLES, role_of(node))

// ── the memo ─────────────────────────────────────────────────────────
//
// One table per window, kept from frame to frame: `m|path|width` → a
// node's measured size, `p|path` → a placed subtree. An entry is used
// only when the node is equal to the one it was made for (and, for a
// placement, the box and the parent are the same), so a stale entry is
// harmless. The table sits in a cell for the frame and is extended in
// place: `cell.take` hands `map_set` the only reference.

fn read_layout_memo(ctx, key) = map_get(cell.get(ctx.memo), key)

fn store_layout_memo(ctx, key, value) = {
    let memo_cell = ctx.memo
    cell.set(memo_cell, map_set(cell.take(memo_cell), key, value))
}

// ── sizes ────────────────────────────────────────────────────────────

fn layout_number_to_float(value) = if typeof(value) == "Int" => to_float(value) else => value

fn layout_pad_four_sides(pad) -> (Float, Float, Float, Float) = {
    if pad == () => (0.0, 0.0, 0.0, 0.0)
    else if typeof(pad) == "Int" || typeof(pad) == "Float" => (layout_number_to_float(pad), layout_number_to_float(pad), layout_number_to_float(pad), layout_number_to_float(pad))
    else if len(pad) == 1 => (layout_number_to_float(pad[0]), layout_number_to_float(pad[0]), layout_number_to_float(pad[0]), layout_number_to_float(pad[0]))
    else if len(pad) == 2 => (layout_number_to_float(pad[0]), layout_number_to_float(pad[1]), layout_number_to_float(pad[0]), layout_number_to_float(pad[1]))
    else if len(pad) == 3 => (layout_number_to_float(pad[0]), layout_number_to_float(pad[1]), layout_number_to_float(pad[2]), layout_number_to_float(pad[1]))
    else => (layout_number_to_float(pad[0]), layout_number_to_float(pad[1]), layout_number_to_float(pad[2]), layout_number_to_float(pad[3]))
}

fn node_border_width(node) -> Float = {
    let style = prop(node, "style")
    if style.border == () => 0.0 else => layout_number_to_float(style.border_width ?? 1)
}

// The inner rectangle of a box: inside its border and pad.
fn node_inner_rect(node, x, y, w, h) = {
    let border = node_border_width(node)
    let (pad_top, pad_right, pad_bottom, pad_left) = layout_pad_four_sides(prop(node, "pad"))
    (x + border + pad_left, y + border + pad_top, max(0.0, w - 2.0 * border - pad_left - pad_right), max(0.0, h - 2.0 * border - pad_top - pad_bottom))
}

fn node_border_and_pad_size(node) -> (Float, Float) = {
    let border = node_border_width(node)
    let (pad_top, pad_right, pad_bottom, pad_left) = layout_pad_four_sides(prop(node, "pad"))
    (2.0 * border + pad_left + pad_right, 2.0 * border + pad_top + pad_bottom)
}

fn node_direction(node) = {
    let direction = prop(node, "dir")
    if direction == "row" => "row" else if direction == "stack" => "stack" else => "column"
}

fn expand_memo_node(node) = {
    if role_of(node) != "memo" => node else => {
        let build = prop(node, "build")
        let built = build()
        if built == () => { role: "group", key: (), props: #{}, children: [] } else => expand_memo_node(built)
    }
}

// ── leaves ───────────────────────────────────────────────────────────

fn measure_text_node(theme, node, avail_w) = {
    let style = font_style(theme, node.props, role_of(node))
    let measured = gui.measure(prop_or(node, "text", ""), style, { width: avail_w })
    (measured.width, measured.height)
}

fn control_label_style(theme) = { size: theme.body, weight: 500 }

fn measure_control_label(theme, label, avail_w) = {
    let measured = gui.measure(label, control_label_style(theme), { width: avail_w })
    (measured.width, measured.height)
}

fn node_row_height(theme, node) = layout_number_to_float(prop_or(node, "row_height", 32))

// Each leaf's natural size, by role: a fixed `size`; its `text` measured;
// its `label` measured, plus `dw` across and `dh` down (at least `min_h`),
// or `h` high; the `widest` of its options plus `dw`; or `rows` of
// `row_h` (its `row_height`), plus `pad`, at most `max_h`, `w` wide.
// `leaf_natural_size` reads it, and so does the engine (`gui.flatten`).
let LEAF_NATURAL_SIZES = {
    text: { text: true }, heading: { text: true },
    button: { label: "label", dw: 28, dh: 14, min_h: 32 },
    checkbox: { label: "label", dw: 26, dh: 0, min_h: 24 },
    switch: { size: (36, 24) },
    menuitem: { label: "label", dw: 24, h: 32 },
    tab: { label: "label", dw: 24, h: 34 },
    select: { widest: "options", dw: 48, h: 34 },
    list: { rows: "items", w: 200, row_h: 32, pad: 2, max_h: 400 },
    input: { size: (200, 34) }, textarea: { size: (240, 96) }, table: { size: (320, 240) },
    separator: { size: (1, 1) }, log: { size: (200, 160) }, tree: { size: (200, 240) },
    canvas: { size: (300, 150) }, image: { size: (160, 120) }
}

/// The natural size `(w, h)` of a leaf given `avail_w` pixels.
fn leaf_natural_size(theme, node, avail_w) = {
    let role = role_of(node)
    let rule = map_get(LEAF_NATURAL_SIZES, role)
    let rule_number = (name, fallback) => layout_number_to_float(map_get_or(rule, name, fallback))
    if role == "split" => (avail_w, 200.0)
    else if rule == () => (0.0, 0.0)
    else if rule.size != () => (layout_number_to_float(rule.size[0]), layout_number_to_float(rule.size[1]))
    else if rule.text == true => measure_text_node(theme, node, avail_w)
    else if rule.label != () => {
        let (label_w, label_h) = measure_control_label(theme, prop_or(node, rule.label, ""), avail_w)
        // a node may say its own room around its label (a compact segment)
        let dw = if prop(node, "dw") != () => layout_number_to_float(prop(node, "dw")) else => rule_number("dw", 0)
        (label_w + dw, if rule.h != () => rule_number("h", 0) else => max(rule_number("min_h", 0), label_h + rule_number("dh", 0)))
    }
    else if rule.widest != () => {
        let options = prop_or(node, rule.widest, [])
        (fold(options, 0.0, (widest, option) => max(widest, measure_control_label(theme, option, 10000.0)[0])) + rule_number("dw", 0), rule_number("h", 0))
    }
    else => {
        let count = to_float(layout_source_row_count(prop(node, rule.rows)))
        let row_h = layout_number_to_float(prop_or(node, "row_height", rule.row_h ?? 32))
        (rule_number("w", 0), min(rule_number("max_h", 1000000000), count * row_h + rule_number("pad", 0)))
    }
}

// What a leaf takes along an axis when it does not say.
fn leaf_default_main_size(node, dir) = {
    let role = role_of(node)
    if role == "list" || role == "table" || role == "region" || role == "split" || role == "log" || role == "tree" => "fill"
    else if (role == "input" || role == "textarea") && dir == "row" => "fill"
    else => "fit"
}

// ── measuring ────────────────────────────────────────────────────────

/// The natural size `(w, h)` of `unexpanded_node` given `available_width` pixels; `path`
/// is where it sits in the view (its memo key).
share fn measure(unexpanded_node, available_width, context, path = "") = {
    let node = expand_memo_node(unexpanded_node)
    // A leaf is measured afresh: its text's size is cached by the engine,
    // and a memo entry costs more than asking again.
    if role_of(node) != "group" && role_of(node) != "region" => measure_node_fresh(node, available_width, context, path) else => measure_node_with_memo(node, available_width, context, path)
}

fn measure_node_with_memo(node, avail_w, ctx, path) = {
    let memo_key = "m|" + path + "|" + to_string(avail_w)
    let hit = read_layout_memo(ctx, memo_key)
    if hit != () && are_memo_keys_equal(hit[0], node) => hit[1]
    else => {
        let size = measure_node_fresh(node, avail_w, ctx, path)
        store_layout_memo(ctx, memo_key, (node, size))
        size
    }
}

fn measure_node_fresh(node, avail_w, ctx, path) = {
    let role = role_of(node)
    if role == "group" => measure_box_node(node, avail_w, ctx, path)
    else if role == "region" => {
        let kids = children_of(node)
        let size = if len(kids) == 0 => (0.0, 0.0) else => measure(kids[0], avail_w, ctx, path + ".0")
        // a region that fills its room asks for no height of its own: it
        // scrolls what does not fit, rather than growing the page
        let height_spec = prop_or(node, "height", ())
        if typeof(height_spec) == "String" && str.starts_with(height_spec, "fill") => (size[0], max(0.0, layout_number_to_float(prop_or(node, "min_height", 0)))) else => size
    }
    else => leaf_natural_size(ctx.theme, node, avail_w)
}

fn measure_box_node(node, avail_w, ctx, path) = {
    let (extra_w, extra_h) = node_border_and_pad_size(node)
    let inner_w = max(0.0, avail_w - extra_w)
    let kids = filter(children_of(node), (child) => !is_lifted_layer(child))
    let gap = layout_number_to_float(prop_or(node, "gap", 0))
    let dir = node_direction(node)
    let mut w = 0.0
    let mut h = 0.0
    for (i, child) in enumerate(kids) {
        let width_prop = prop(child, "width")
        let height_prop = prop(child, "height")
        let fixed_w = typeof(width_prop) == "Int" || typeof(width_prop) == "Float"
        let fixed_h = typeof(height_prop) == "Int" || typeof(height_prop) == "Float"
        let (child_w, child_h) = if fixed_w && fixed_h => (layout_number_to_float(width_prop), layout_number_to_float(height_prop))
            else => measure(child, if fixed_w => layout_number_to_float(width_prop) else => inner_w, ctx, path + "." + to_string(i))
        let used_w = if fixed_w => layout_number_to_float(width_prop) else => child_w
        let used_h = if fixed_h => layout_number_to_float(height_prop) else => child_h
        if dir == "row" => { w = w + used_w; h = max(h, used_h) }
        else if dir == "stack" => { w = max(w, used_w); h = max(h, used_h) }
        else => { w = max(w, used_w); h = h + used_h }
    }
    let gaps = if len(kids) > 1 && dir != "stack" => gap * to_float(len(kids) - 1) else => 0.0
    if dir == "row" => { w = w + gaps } else if dir == "column" => { h = h + gaps }
    // A row too wide for its room shrinks what gives, and text given less
    // width is taller: its height is its children's at the widths they get.
    if dir == "row" && w > inner_w + 0.5 => {
        let (sizes, _o, _n) = distribute_with_naturals(kids, "row", inner_w, h, gap, "start", ctx, path)
        h = fold(enumerate(kids), 0.0, (tallest, index_and_child) => {
            let height_prop = prop(index_and_child[1], "height")
            max(tallest, if typeof(height_prop) == "Int" || typeof(height_prop) == "Float" => layout_number_to_float(height_prop) else => measure(index_and_child[1], sizes[index_and_child[0]], ctx, path + "." + to_string(index_and_child[0]))[1])
        })
    }
    (w + extra_w, h + extra_h)
}

// A size spec along one axis: ("fixed", n) | ("fill", weight) | ("fit", 0) | ("auto", 0).
fn size_spec_of(spec, room: Int | Float) -> (String, Float) = {
    if spec == () => ("auto", 0.0)
    else if typeof(spec) == "Int" || typeof(spec) == "Float" => ("fixed", max(0.0, layout_number_to_float(spec)))
    else if typeof(spec) == "String" && ends_with(spec, "%") => ("fixed", max(0.0, room * to_float(unwrap_or(str.parse_int(str.substring(spec, 0, str.length(spec) - 1)), 0)) / 100.0))
    else if spec == "fill" => ("fill", 1.0)
    else if typeof(spec) == "String" && starts_with(spec, "fill:") => ("fill", max(1.0, to_float(unwrap_or(str.parse_int(str.substring(spec, 5, str.length(spec))), 1))))
    else if spec == "fit" => ("fit", 0.0)
    else => ("auto", 0.0)
}

fn main_axis_prop(dir: String) -> String = if dir == "row" => "width" else => "height"
fn cross_axis_prop(dir: String) -> String = if dir == "row" => "height" else => "width"

fn node_size_bounds(node, dir: String, main: Bool) -> (Float, Float) = {
    let props = node.props
    let width_axis = (dir == "row") == main
    let low_prop = if main && props.min != () => props.min else => map_get(props, if width_axis => "min_width" else => "min_height")
    let high_prop = if main && props.max != () => props.max else => map_get(props, if width_axis => "max_width" else => "max_height")
    (if low_prop == () => 0.0 else => layout_number_to_float(low_prop), if high_prop == () => 1000000000.0 else => layout_number_to_float(high_prop))
}

fn node_default_main_size(node, dir) = {
    if role_of(node) == "group" => (if prop(node, "spacer") == true => "fill:" + to_string(prop_or(node, "weight", 1)) else => "fit")
    else => leaf_default_main_size(node, dir)
}

/// The sizes of `children` along `direction` in `main_size` pixels with `gap` between:
/// `(sizes, offsets)`.
share fn distribute(children, direction, main_size, cross_size, gap, justify, context, path = "") = {
    let (sizes, offsets, naturals) = distribute_with_naturals(children, direction, main_size, cross_size, gap, justify, context, path)
    (sizes, offsets)
}

// `(sizes, offsets, naturals)`: `naturals[i]` is the size a
// child was measured at (its natural size), or `()`, for the cross axis
// to reuse.
// The roles that give room when a row or column is too small for its
// children: text wraps, a box lays its own children out in less.
let SHRINKABLE_ROLES = ["text", "heading", "group", "region", "memo"]

// A group that cannot give: said so (`keep: true`), or its children all
// controls and pictures (none of them text or a group that wraps).
fn is_rigid_group(node) = {
    if role_of(node) != "group" => return false
    if prop(node, "keep") == true => return true
    let kids = node.children
    len(kids) > 0 && len(filter(kids, (kid) => contains(SHRINKABLE_ROLES, role_of(kid)))) == 0
}

// Leaves whose placement reads the context (an edit revision, a scroll
// offset, an open select) as well as the view: placed every frame.
let CONTEXT_READING_ROLES = ["input", "textarea", "select", "list", "tree", "table", "log"]

fn distribute_with_naturals(kids: [Any], dir: String, main: Int | Float, cross: Int | Float, gap: Int | Float, justify, ctx, path: String) = {
    let child_count = len(kids)
    let room = max(0.0, main - gap * to_float(child_count - 1))
    let mut sizes = []
    let mut weights = []
    let mut fixed = 0.0
    let mut total_weight = 0.0
    let mut naturals = []
    for (child_index, child) in enumerate(kids) {
        let said_spec = size_spec_of(prop(child, main_axis_prop(dir)), room)
        let spec = if said_spec[0] == "auto" => size_spec_of(node_default_main_size(child, dir), room) else => said_spec
        let (lo, hi) = node_size_bounds(child, dir, true)
        if spec[0] == "fill" => {
            sizes = sizes + [-1.0]
            weights = weights + [spec[1]]
            total_weight = total_weight + spec[1]
            fixed = fixed + lo
            naturals = naturals + [()]
        } else => {
            let natural = if spec[0] == "fixed" => { naturals = naturals + [()]; spec[1] } else => {
                let avail = if dir == "row" => room else => cross
                let measured = measure(child, avail, ctx, path + "." + to_string(child_index))
                naturals = naturals + [(avail, measured)]
                if dir == "row" => measured[0] else => measured[1]
            }
            let clamped = clamp(natural, lo, max(lo, hi))
            sizes = sizes + [clamped]
            weights = weights + [0.0]
            fixed = fixed + clamped
        }
    }
    // Too much for the room: what can give (text that wraps, groups)
    // shrinks in proportion, down to its least; a control keeps its size.
    let over = fixed - room
    // a group of controls alone (a row of buttons) has nothing that gives:
    // shrunk, its last ones were cut to slivers (a panel's Close 4 pixels wide)
    let mut gives = col.filled(child_count, false)
    let mut giving = 0.0
    if over > 0.0 => {
        for child_index in 0..child_count {
            let child = kids[child_index]
            let can_give = sizes[child_index] >= 0.0 && contains(SHRINKABLE_ROLES, role_of(child)) && !is_rigid_group(child)
            gives[child_index] = can_give
            if can_give => { giving = giving + sizes[child_index] }
        }
    }
    let factor = if over > 0.0 && giving > 0.0 => max(0.0, (giving - over) / giving) else => 1.0
    if factor < 1.0 => {
        let mut given_after = 0.0
        for child_index in 0..child_count {
            if gives[child_index] => {
                let shrunk = max(node_size_bounds(kids[child_index], dir, true)[0], sizes[child_index] * factor)
                sizes[child_index] = shrunk
                given_after = given_after + shrunk
            }
        }
        fixed = fixed - giving + given_after
    }
    let rest = room - fixed
    let mut out = []
    for (i, size) in enumerate(sizes) {
        if size >= 0.0 => { out = out + [size] }
        else => {
            let (lo, hi) = node_size_bounds(kids[i], dir, true)
            let share_ = if rest <= 0.0 => 0.0 else => rest * weights[i] / total_weight
            out = out + [clamp(lo + share_, lo, max(lo, hi))]
        }
    }
    // children past the end get what is left
    let mut pos = 0.0
    let mut clipped = []
    for size in out {
        let given = min(size, max(0.0, room - pos))
        clipped = clipped + [given]
        pos = pos + given
    }
    // `pos` is what the children take, summed in order
    let free = max(0.0, room - pos)
    let mut offsets = []
    let mut next_offset = if free < 0.5 => 0.0
        else if justify == "end" => free
        else if justify == "center" => free / 2.0
        else => 0.0
    let between = if justify == "between" && child_count > 1 && free >= 0.5 => free / to_float(child_count - 1) else => 0.0
    // (no early return for no children: the loops below do nothing for
    // none)
    for size in clipped {
        offsets = offsets + [next_offset]
        next_offset = next_offset + size + gap + between
    }
    (clipped, offsets, naturals)
}

// The cross size and offset of a child in `cross` pixels; `main` is the
// child's size along the axis, the width a row's child is measured at.
fn child_cross_size_and_offset(child, dir, cross, align, ctx, main, child_path, natural = ()) = {
    let spec = size_spec_of(prop(child, cross_axis_prop(dir)), cross)
    let (lo, hi) = node_size_bounds(child, dir, false)
    let self_align = prop_or(child, "align_self", align)
    let size = if spec[0] == "fixed" => spec[1]
        else if spec[0] == "fill" => cross
        else if spec[0] == "fit" || self_align != "stretch" => {
            let avail = if dir == "row" => main else => cross
            // Measured already while the space was shared: the same width,
            // or (across a row) one at least the natural width, wraps the
            // same way, so the size stands.
            let reuse = natural != () && (natural[0] == avail || (dir == "row" && natural[1][0] <= avail))
            let cross_size = if reuse => natural[1] else => measure(child, avail, ctx, child_path)
            if dir == "row" => cross_size[1] else => cross_size[0]
        } else => cross
    let cross_size = min(clamp(size, lo, max(lo, hi)), cross)
    let offset = if self_align == "center" => (cross - cross_size) / 2.0 else if self_align == "end" => cross - cross_size else => 0.0
    (cross_size, offset)
}

// ── placing ──────────────────────────────────────────────────────────

fn engine_key_of_node(node, path) = {
    let key = key_of(node)
    if key == () => "~" + path else => show_key(key)
}

fn show_key(key) = if typeof(key) == "String" => key else => show(key)

// The engine's operation for a placed node: its key, parent, index,
// box relative to the parent, and the fields that are set.
fn new_engine_op(gkey, parent, index, rel, op) = {
    let base = if parent == () => { key: gkey, box: rel } else => { key: gkey, box: rel, parent: parent, index: index }
    fold(entries(op), base, (engine_op, name_and_value) => if name_and_value[1] == () => engine_op else => map_set(engine_op, name_and_value[0], name_and_value[1]))
}

// What a node says of itself on its own placement (not on the parts
// placed for it, a list's body or a split's divider): its
// `description`, and its assistive `actions` as their labels (the
// engine's `with_own` does the same for the flat core).
fn op_with_own_description(op, gkey, node) = {
    let props = node.props
    let description = props.description
    let actions = props.actions
    if (description == () && actions == ()) || key_of(node) == () || show_key(key_of(node)) != gkey => op
    else => {
        let described = if description == () || op.description != () => op else => map_set(op, "description", description)
        if actions == () || described.actions != () => described else => map_set(described, "actions", map(actions, (action) => show_cell(action.label)))
    }
}

// One placed node.
fn new_placement(gkey, parent, index, x, y, w, h, px, py, node, op0, focusable, path = "") = {
    let rel = (x - px, y - py, w, h)
    let op = op_with_own_description(op0, gkey, node)
    { gkey: gkey, parent: parent, index: index, rel: rel, abs: (x, y, w, h),
       node: node, op: op, gop: new_engine_op(gkey, parent, index, rel, op), focusable: focusable, path: path }
}

/// Place `unexpanded_node` at `(x, y, width, height)`; `parent` is the parent's gkey and
/// `(parent_x, parent_y)` its content origin. Answers `#{ nodes, problems }`.
share fn place(unexpanded_node, x, y, width, height, parent, parent_x, parent_y, index, path, context) = {
    let node = expand_memo_node(unexpanded_node)
    let memo_key = "p|" + path
    let where_ = (x, y, width, height, parent_x, parent_y, parent, index)
    let hit = read_layout_memo(context, memo_key)
    // A field's operation carries its edit revision, which lives outside
    // the view; a field is cheap, so it is always placed afresh.
    let role = role_of(node)
    // a field carries an edit revision from outside the view; a leaf is
    // cheaper to place again than to look up
    let cacheable = role == "group" || role == "region" || role == "split" || role == "table" || role == "list" || role == "tree" || role == "log"
    if cacheable && hit != () && hit[1] == where_ && are_memo_keys_equal(hit[0], node) => hit[2]
    else => {
        let out = place_node_fresh(node, x, y, width, height, parent, parent_x, parent_y, index, path, context)
        if cacheable => { store_layout_memo(context, memo_key, (node, where_, out)) }
        out
    }
}

fn place_node_fresh(node, x, y, w, h, parent, px, py, index, path, ctx) = {
    let role = role_of(node)
    let theme = ctx.theme
    let gkey = engine_key_of_node(node, path)
    if role == "group" => place_box_node(node, gkey, x, y, w, h, parent, px, py, index, path, ctx)
    else if role == "region" => place_region_node(node, gkey, x, y, w, h, parent, px, py, index, path, ctx)
    else => place_leaf(theme, node, gkey, x, y, w, h, parent, px, py, index, ctx, path)
}

// The roles the engine knows: a node presented as any other makes it
// refuse the whole patch (the frame draws nothing new), so an unknown
// `a11y_role` is the node's default role instead, and a problem.
// (An olang older than `gui.roles` has no list: no role is checked here.)
let ENGINE_KNOWN_ROLES = match attempt(() => gui.roles()) { Ok(r) => r, Err(e) => () }

// A node's role to present: its `a11y_role` when the engine knows it,
// else `default`.
fn presented_role(node, default) = {
    let role = prop(node, "a11y_role")
    if role == () => default else if ENGINE_KNOWN_ROLES == () => role else if typeof(role) == "String" && contains(ENGINE_KNOWN_ROLES, role) => role else => default
}

// The problem an unknown `a11y_role` is, naming the node (none when the
// role is known or not given).
fn unknown_role_problems(node, gkey, default) = {
    let role = prop(node, "a11y_role")
    if role == () || ENGINE_KNOWN_ROLES == () || (typeof(role) == "String" && contains(ENGINE_KNOWN_ROLES, role)) => []
    else => ["node \"" + gkey + "\" has the a11y_role " + show(role) + ", which is not a role; it is presented as \"" + default + "\" (the roles are " + join(ENGINE_KNOWN_ROLES, ", ") + ")"]
}

fn group_default_role(node) = if prop(node, "msg") != () => "button" else => "group"

fn group_engine_op(theme, node) = {
    let style = prop(node, "style")
    // `inert`: drawn and said, never under the pointer (a stand-in for a
    // shape on a canvas, placed over it)
    let op0 = { role: presented_role(node, group_default_role(node)), name: prop(node, "name"),
                 style: look_with_style(theme, #{}, style) }
    let op1i = if prop(node, "inert") == true => map_set(op0, "inert", true) else => op0
    // `move_window`: a unified title bar's row moves the window (the
    // engine's `drag: "window"`)
    let op1 = if ENGINE_HAS_WINDOW_DRAG && prop(node, "move_window") == true => map_set(op1i, "drag", "window") else => op1i
    // a group presented as a tab (a tab bar's) says whether it is the chosen one
    let op2 = if prop(node, "selected") == () => op1 else => map_set(op1, "selected", prop(node, "selected") == true)
    let op = if ENGINE_HAS_ACCESSIBILITY_DEPTH && prop(node, "a11y_role") != () => op_with_accessibility_fields(op2, node) else => op2
    // the engine takes the focus to it whatever role it presents
    if prop(node, "msg") != () => #{ ...op, "disabled": prop(node, "disabled") == true, "focusable": prop(node, "disabled") != true } else => op
}

// A group presenting a role says what a leaf of it says (gui's flat core
// does the same): a meter's or a stepper's value and range, a live
// region's politeness, a level, a place in its set — only values the
// engine takes as they are.
fn op_with_accessibility_fields(op, node) = {
    let props = node.props
    let o1 = if typeof(props.value) == "String" => map_set(op, "value", props.value) else => op
    let o2 = if (typeof(props.range) == "Tuple" || typeof(props.range) == "List") && len(props.range) == 3 => map_set(o1, "range", props.range) else => o1
    let o3 = if typeof(props.live) == "String" => map_set(o2, "live", props.live) else => o2
    let o4 = if typeof(props.level) == "Int" || typeof(props.level) == "Float" => map_set(o3, "level", props.level) else => o3
    if (typeof(props.pos) == "Tuple" || typeof(props.pos) == "List") && len(props.pos) == 2 => map_set(o4, "pos", props.pos) else => o4
}

// A group with a `msg` is one control (a row of a list, a card): it takes
// the focus unless disabled.
fn is_group_focusable(node) = prop(node, "msg") != () && prop(node, "disabled") != true

fn place_box_node(node, gkey, x, y, w, h, parent, px, py, index, path, ctx) = {
    let theme = ctx.theme
    let me = new_placement(gkey, parent, index, x, y, w, h, px, py, node, group_engine_op(theme, node), is_group_focusable(node), path)
    let (inner_x, inner_y, inner_w, inner_h) = node_inner_rect(node, x, y, w, h)
    let all_kids = children_of(node)
    // Dialogs, popovers, menus, and toasts are layers, not part of the
    // flow: they are placed over the page once it is laid out.
    let mut kids = []
    let mut lifted = []
    for (i, child) in enumerate(all_kids) {
        if is_lifted_layer(child) => { lifted = lifted + [(child, path + ".L" + to_string(i))] } else => { kids = kids + [child] }
    }
    let dir = node_direction(node)
    let align = prop_or(node, "align", "stretch")
    let ctxl = ctx
    let mut nodes = [me]
    let mut problems = unknown_role_problems(node, gkey, group_default_role(node))
    if dir == "stack" => {
        for (i, child) in enumerate(kids) {
            let child_path = path + "." + to_string(i)
            let (child_w, child_x_offset) = child_cross_size_and_offset(child, "column", inner_w, align, ctxl, inner_h, child_path)
            let (child_h, child_y_offset) = child_cross_size_and_offset(child, "row", inner_h, align, ctxl, child_w, child_path)
            let placed = place(child, inner_x + child_x_offset, inner_y + child_y_offset, child_w, child_h, gkey, x, y, i, child_path, ctxl)
            nodes = nodes + placed.nodes
            problems = problems + placed.problems
            lifted = lifted + (placed.lifted ?? [])
        }
    } else => {
        let main = if dir == "row" => inner_w else => inner_h
        let cross = if dir == "row" => inner_h else => inner_w
        let (sizes, offsets, naturals) = distribute_with_naturals(kids, dir, main, cross, layout_number_to_float(prop_or(node, "gap", 0)), prop_or(node, "justify", "start"), ctxl, path)
        for (i, child) in enumerate(kids) {
            let child_path = path + "." + to_string(i)
            let (cross_size, cross_offset) = child_cross_size_and_offset(child, dir, cross, align, ctxl, sizes[i], child_path, naturals[i])
            let (child_x, child_y, child_w, child_h) = if dir == "row" => (inner_x + offsets[i], inner_y + cross_offset, sizes[i], cross_size) else => (inner_x + cross_offset, inner_y + offsets[i], cross_size, sizes[i])
            let placed = place(child, child_x, child_y, child_w, child_h, gkey, x, y, i, child_path, ctxl)
            nodes = nodes + placed.nodes
            problems = problems + placed.problems
            lifted = lifted + (placed.lifted ?? [])
        }
    }
    { nodes: nodes, problems: problems, lifted: lifted }
}

fn place_region_node(node, gkey, x, y, w, h, parent, px, py, index, path, ctx) = {
    let theme = ctx.theme
    let keys = prop(node, "focusable") == true
    let op0 = map_merge(group_engine_op(theme, node), { role: presented_role(node, "region"), scroll: true })
    let op = if keys => map_set(op0, "focusable", true) else => op0
    let mine = unknown_role_problems(node, gkey, "region")
    let me = new_placement(gkey, parent, index, x, y, w, h, px, py, node, op, keys, path)
    let kids = children_of(node)
    if len(kids) == 0 => { nodes: [me], problems: mine } else => {
        // `axis: "both"`: the child as wide as it is, when wider
        let across = prop(node, "axis") == "both" || prop(node, "axis") == "x"
        let child_w = if across => max(w, measure(kids[0], 1000000.0, ctx, path + ".0")[0]) else => w
        // `axis: "x"`: sideways only, the child exactly as tall as the
        // region (a board's columns fill it and scroll their own rows)
        let child_h = if prop(node, "axis") == "x" => h else => max(h, measure(kids[0], child_w, ctx, path + ".0")[1])
        let placed = place(kids[0], x, y, child_w, child_h, gkey, x, y, 0, path + ".0", ctx)
        { nodes: [me] + placed.nodes, problems: mine + placed.problems, lifted: placed.lifted ?? [] }
    }
}

// ── lists and tables: only the rows on screen ────────────────────────

// How many rows a source has: a list's length, or a source's `count`.
fn layout_source_row_count(source) = if source == () => 0 else if typeof(source) == "List" => len(source) else => source.count ?? 0

// How many times this layout read the model through a source's `_in`
// form: a window whose frame read it is laid out again whenever the
// model moves (lib/engine.ol's reuse). The layout's thread's.
let LAYOUT_MODEL_READ_COUNT = cell(0)

/// The model reads counted from now (`reset_layout_model_reads`), and their count.
share fn reset_layout_model_reads() = cell.set(LAYOUT_MODEL_READ_COUNT, 0)
share fn layout_model_read_count() = cell.get(LAYOUT_MODEL_READ_COUNT)
fn read_model_counted(ctx) = { cell.set(LAYOUT_MODEL_READ_COUNT, cell.get(LAYOUT_MODEL_READ_COUNT) + 1); ctx.model }

fn source_row_text(ctx, source, i) = if typeof(source) == "List" => source[i] else => {
    let row_in = source.row_in
    show_cell(if row_in != () => row_in(read_model_counted(ctx), i) else => (source.row)(i))
}

// A source's function `name` at row `i`: its `name_in` form called with
// the model (a function that captures nothing), else `name` itself.
// The `_in` forms are why a source over a large model stays cheap: a
// function that captures the model is copied, model and all, every time
// the view crosses into the engine.
fn source_value_at(ctx, source, name, i) = {
    let function_in = map_get(source, name + "_in")
    if function_in != () => function_in(read_model_counted(ctx), i) else => (map_get(source, name))(i)
}

fn source_has_function(source, name) = is_map_or_record(source) && (map_get(source, name) != () || map_get(source, name + "_in") != ())

fn show_cell(value) = if typeof(value) == "String" => value else if value == () => "" else => show(value)

// The rows to lay out, `(first, last)` with `last` exclusive, and the
// scroll offset: the rows in view of `view_h` pixels at the offset the
// engine reported, plus a few either side so a fast wheel finds rows.
fn rows_in_view(ctx, gkey, count, row_h, view_h) = {
    let total = to_float(count) * row_h
    let said_offset = map_get_or(ctx.scrolls, gkey, 0.0)
    let offset = clamp(to_float(said_offset), 0.0, max(0.0, total - view_h))
    let first = max(0, to_int(offset / row_h) - 4)
    let last = min(count, to_int((offset + view_h) / row_h) + 5)
    (first, last, offset)
}

// ── keeping the selection in view, and rows not yet held ─────────────

// The offset a list or table body `skey` (selection `at`, rows of `row_h`
// in `view_h`) shows at, and whether it moved to show the selection:
// when `why` changed since the frame before (`ctx.ats`, by the list's
// key `gkey`) and the selected row is outside the view, the view moves
// the least that shows it — a selection a program moved (j and k) is
// kept in sight as one moved by the list's own keys is. `why` is the
// list's `reveal` prop when it has one (a count the program moves when
// it wants the selection shown, so rows moving under a reader who
// scrolled away do not pull the view back), else `at` itself.
fn reveal_reason(props, at) = { let reveal = props.reveal; reveal ?? at }

fn scroll_offset_revealing_row(ctx, gkey, skey, at, why, count, row_h, view_h) = {
    let offset_now = to_float(map_get_or(ctx.scrolls, skey, 0.0))
    let seen = map_get(ctx.ats ?? #{}, gkey)
    if at == () || typeof(at) != "Int" || at < 0 || at >= count || why == seen => (offset_now, false) else => {
        let top = to_float(at) * row_h
        let offset = if top < offset_now => top else if top + row_h > offset_now + view_h => top + row_h - view_h else => offset_now
        (offset, offset != offset_now)
    }
}

// `own_placement` (a list's or table's own placement) with what the runtime reads
// after the frame: why the selection was shown (`reveal_reason`), the rows laid out, and
// whether any of them is not yet held (`holes`).
fn placement_with_rows_seen(own_placement, at, first, last, holes) = #{ ...own_placement, "at_seen": at, "range": (first, last), "holes": holes }

// Whether a source says a row in `first..last` is not yet held: its
// `loaded(i)` answers false.
fn source_has_unloaded_rows(ctx, source, first, last) = {
    if !source_has_function(source, "loaded") => false else => {
        let mut any = false
        for i in range(first, last) { if !any && source_value_at(ctx, source, "loaded", i) != true => { any = true } }
        any
    }
}

// ── a list of rows made of nodes ─────────────────────────────────────

// A source whose rows are nodes: `#{ count, node }`.
fn is_node_source(source) = source_has_function(source, "node")

// The top of row `i`: from the source's `offsets` (the running sum of
// the rows' heights, one more than the rows) when it has them, else `i`
// rows of `row_h`.
fn row_top_offset(offsets, i, row_h) = if offsets == () => to_float(i) * row_h else => offsets[i]

// The first row whose bottom is below `y`.
fn row_at_offset(offsets, count, row_h, y) = {
    if offsets == () => clamp(to_int(y / row_h), 0, max(0, count - 1)) else => {
        let mut lo = 0
        let mut hi = count
        while lo < hi {
            let mid = (lo + hi) / 2
            if offsets[mid + 1] <= y => { lo = mid + 1 } else => { hi = mid }
        }
        min(lo, max(0, count - 1))
    }
}

// A list whose rows are nodes (`items` a source `#{ count, node }`,
// `node(i)` the node of row `i`, or `()` for one not yet held): only the
// rows in view, and a few either side, are asked for and laid out, each
// in a box `row_height` high (or as the source's `offsets` say). A row's
// placement is kept from frame to frame by its key, so a row that did
// not change costs a lookup — the program builds it in a `memo`. The
// list holds the focus; a row is one of its items (a click selects it,
// `on_select` with its index). `at` is kept in view when it moves.
fn place_node_list(theme, node, gkey, x, y, w, h, parent, px, py, index, ctx, path) = {
    let props = node.props
    let disabled = props.disabled == true
    let source = props.items
    let count = layout_source_row_count(source)
    let at = props.at
    let row_h = node_row_height(theme, node)
    let offsets_in = source.offsets_in
    let offsets = if offsets_in != () => offsets_in(read_model_counted(ctx)) else => source.offsets
    let total = if offsets == () => to_float(count) * row_h else => offsets[count]
    let view_h = max(0.0, h - 2.0)
    let row_h_at = if at == () || typeof(at) != "Int" || at < 0 || at >= count => row_h else => row_top_offset(offsets, at + 1, row_h) - row_top_offset(offsets, at, row_h)
    let why = reveal_reason(props, at)
    let (revealed_offset, reveal0) = if offsets == () => scroll_offset_revealing_row(ctx, gkey, gkey, at, why, count, row_h, view_h)
        else => scroll_offset_revealing_variable_row(ctx, gkey, at, why, count, offsets, row_h_at, view_h)
    let offset = clamp(revealed_offset, 0.0, max(0.0, total - view_h))
    let reveal = reveal0
    let first = if count == 0 => 0 else => max(0, row_at_offset(offsets, count, row_h, offset) - 4)
    let last = if count == 0 => 0 else => min(count, row_at_offset(offsets, count, row_h, offset + view_h) + 5)
    let mut nodes = []
    let mut active = ()
    let mut problems = []
    let mut holes = source_has_unloaded_rows(ctx, source, first, last)
    let row_w = max(0.0, w - 2.0)
    for i in range(first, last) {
        let row_y = y + 1.0 + row_top_offset(offsets, i, row_h)
        let row_h_here = row_top_offset(offsets, i + 1, row_h) - row_top_offset(offsets, i, row_h)
        let row_node = source_value_at(ctx, source, "node", i)
        let selected = i == at
        if row_node == () => {
            holes = true
            let placeholder = new_placement(gkey + ":" + to_string(i), gkey, i - first, x + 1.0, row_y, row_w, row_h_here, x, y, node,
                            op_with_set_position({ role: "listitem", text: "", selected: selected, focusable: false, style: row_look(theme, selected) }, i, count), false)
            nodes = nodes + [#{ ...placeholder, "row": i, "list": node }]
        } else => {
            let row_key = key_of(row_node)
            let placed = place_list_row(row_node, x + 1.0, row_y, row_w, row_h_here, gkey, x, y, path + ".r" + (if row_key == () => to_string(i) else => show_key(row_key)), ctx)
            let placements = placed.nodes
            if selected => { active = placements[0].gkey } else => ()
            nodes = nodes + [placement_as_list_item(placements[0], i, i - first, selected, node, count)] + skip(placements, 1)
            problems = problems + placed.problems
        }
    }
    // the selected row is the list's active descendant: where the
    // platform's focus (a screen reader's cursor) is, saying the row and
    // offering the list's actions
    let op = { role: "list", name: props.name, scroll: true, disabled: disabled,
                content: (w, total + 2.0), style: look_with_style(theme, list_look(theme), props.style), active: active }
    let me0 = new_placement(gkey, parent, index, x, y, w, h, px, py, node, op, !disabled, path)
    let me1 = placement_with_rows_seen(me0, why, first, last, holes)
    let me = if reveal => map_set(me1, "reveal_to", offset) else => me1
    { nodes: [me] + nodes, problems: problems }
}

// Row node `row_node` of a list placed at `(x, y, w, h)` under the list `parent`
// (whose box starts at `(px, py)`): laid out on its own through the flat
// core (eight times the speed of the recursive layout for a row of a
// dozen nodes), and kept from frame to frame under its path — a row
// equal to last frame's in the same box costs a lookup.
fn place_list_row(row_node, x, y, w, h, parent, px, py, row_path, ctx) = {
    let memo_key = "r|" + row_path
    let where_ = (x, y, w, h, px, py, parent)
    let hit = read_layout_memo(ctx, memo_key)
    if hit != () && hit[1] == where_ && are_memo_keys_equal(hit[0], row_node) => hit[2] else => {
        // no last frame of its own; the page's spec when the page has one
        let page_flat = ctx.flat
        let stub = if page_flat.spec == () => () else => { theme: page_flat.theme, spec: page_flat.spec }
        let laid_out = layout_page_flat(row_node, w, h, map_set(ctx, "flat", stub), row_path)
        let page = laid_out.page
        let placements = page.nodes
        let mut out = []
        for (j, placed) in enumerate(placements) {
            let (abs_x, abs_y, abs_w, abs_h) = placed.abs
            let moved = map_set(placed, "abs", (abs_x + x, abs_y + y, abs_w, abs_h))
            if j == 0 => {
                let rel = (x - px, y - py, w, h)
                let gop = #{ ...placed.gop, "parent": parent, "index": 0, "box": rel }
                out = out + [moved |> map_set("parent", parent) |> map_set("rel", rel) |> map_set("gop", gop)]
            } else => { out = out + [moved] }
        }
        let result = { nodes: out, problems: page.problems ?? [] }
        store_layout_memo(ctx, memo_key, (row_node, where_, result))
        result
    }
}

// A layer's content (a dialog's) at `(x, y, w, h)` under the layer
// `parent`: laid out on its own through the flat core, as a list's row is
// (a sheet of a few hundred nodes in a fraction of the recursive
// layout's time), its own layers lifted to be placed over it, kept from
// frame to frame under its path while it and its box are the same.
fn place_layer_content(content, x, y, w, h, parent, content_path, ctx) = {
    let memo_key = "f|" + content_path
    // what else the content's placement reads from outside the view: the
    // selects open, the scroll offsets, the fields' edit revisions, the
    // logs not following, the lists' selections seen
    let where_ = (x, y, w, h, parent, ctx.open, ctx.scrolls, ctx.revs, ctx.unfollow, ctx.ats)
    let hit = read_layout_memo(ctx, memo_key)
    if hit != () && hit[1] == where_ && are_memo_keys_equal(hit[0], content) => hit[2] else => {
        let page_flat = ctx.flat
        let stub = if page_flat.spec == () => () else => { theme: page_flat.theme, spec: page_flat.spec }
        let laid_out = layout_page_flat(content, w, h, map_set(ctx, "flat", stub), content_path)
        let page = laid_out.page
        let placements = page.nodes
        let mut out = []
        for (j, placed) in enumerate(placements) {
            let (abs_x, abs_y, abs_w, abs_h) = placed.abs
            let moved = map_set(placed, "abs", (abs_x + x, abs_y + y, abs_w, abs_h))
            if j == 0 => {
                let rel = (0.0, 0.0, w, h)
                let gop = #{ ...placed.gop, "parent": parent, "index": 0, "box": rel }
                out = out + [moved |> map_set("parent", parent) |> map_set("rel", rel) |> map_set("gop", gop)]
            } else => { out = out + [moved] }
        }
        let result = { nodes: out, problems: page.problems ?? [], lifted: page.lifted ?? [] }
        store_layout_memo(ctx, memo_key, (content, where_, result))
        result
    }
}

// The offset that shows row `at` of a list of rows of differing heights.
fn scroll_offset_revealing_variable_row(ctx, gkey, at, why, count, offsets, row_h_at, view_h) = {
    let offset_now = to_float(map_get_or(ctx.scrolls, gkey, 0.0))
    let seen = map_get(ctx.ats ?? #{}, gkey)
    if at == () || typeof(at) != "Int" || at < 0 || at >= count || why == seen => (offset_now, false) else => {
        let top = offsets[at]
        let offset = if top < offset_now => top else if top + row_h_at > offset_now + view_h => top + row_h_at - view_h else => offset_now
        (offset, offset != offset_now)
    }
}

// A row's own placement as an item of its list: presented as a list
// item, selected or not, not a stop of its own for the focus (the list
// holds it), at index `shown_index` among the rows laid out.
fn placement_as_list_item(placed, i, shown_index, selected, list, count = ()) = {
    let op = op_with_set_position(#{ ...placed.op, "role": "listitem", "selected": selected, "focusable": false }, i, count)
    let gop = op_with_set_position(#{ ...placed.gop, "role": "listitem", "selected": selected, "focusable": false, "index": shown_index }, i, count)
    #{ ...placed, "op": op, "gop": gop, "index": shown_index, "row": i, "list": list, "focusable": false }
}

// Column widths in `w` pixels: fixed pixels, percentages, and fills.
fn table_column_widths(columns, w) = {
    let specs = map(columns, (column) => size_spec_of(column.width ?? "fill", w))
    let fixed = fold(specs, 0.0, (total, spec) => if spec[0] == "fixed" => total + spec[1] else => total)
    let weights = fold(specs, 0.0, (total, spec) => if spec[0] == "fill" || spec[0] == "auto" || spec[0] == "fit" => total + (if spec[0] == "fill" => spec[1] else => 1.0) else => total)
    let rest = max(0.0, w - fixed)
    // a column keeps room for its title at any text size; past the
    // table's edge it is clipped
    map(enumerate(specs), (index_and_spec) => max(layout_number_to_float(columns[index_and_spec[0]].min ?? 56), if index_and_spec[1][0] == "fixed" => index_and_spec[1][1] else => rest * (if index_and_spec[1][0] == "fill" => index_and_spec[1][1] else => 1.0) / max(1.0, weights)))
}

fn source_cell_text(ctx, source, i, j) = if typeof(source) == "List" => show_cell(source[i][j]) else => {
    let cell_in = source.cell_in
    show_cell(if cell_in != () => cell_in(read_model_counted(ctx), i, j) else => (source.cell)(i, j))
}

fn place_table(theme, node, gkey, x, y, w, h, parent, px, py, index, ctx, path) = {
    let props = node.props
    let disabled = props.disabled == true
    let columns = props.columns ?? []
    let source = props.rows
    let count = layout_source_row_count(source)
    let at = props.at
    let row_h = node_row_height(theme, node)
    // a column's note (its type) under its title: the header two lines
    let noted = len(filter(columns, (column) => column.note != ())) > 0
    let title_h = if noted => row_h + 14.0 else => row_h
    // a column's summary (canvas operations) under its title and note
    let extra = layout_number_to_float(props.head_extra ?? 0)
    let head_h = title_h + extra
    let widths = table_column_widths(columns, max(0.0, w - 2.0))
    let sort = props.sort
    let op = { role: "table", name: props.name, disabled: disabled, style: look_with_style(theme, list_look(theme), props.style) }
    let me = new_placement(gkey, parent, index, x, y, w, h, px, py, node, op, !disabled, path)
    let head_key = gkey + ":head"
    let head = new_placement(head_key, gkey, 0, x + 1.0, y + 1.0, max(0.0, w - 2.0), head_h, x, y, node,
                      { role: "row", focusable: false, style: { bg: theme.surface } }, false)
    let mut nodes = [me, head]
    let mut column_x = x + 1.0
    for (j, column) in enumerate(columns) {
        let arrow = if sort != () && sort[0] == j => (if sort[1] == "desc" => " ↓" else => " ↑") else => ""
        let head_text = show_cell(column.title) + arrow
        let note = if column.note == () => "" else => show_cell(column.note)
        let head_style0 = { size: theme.small, weight: 600, color: theme.muted, valign: "center", align: column.align ?? "start", pad: (0, 12, 0, 12) }
        // the title in the text's colour, its note quiet and monospaced under it
        let head_style = if note == "" => head_style0 else => head_style0 |> map_set("color", theme.fg) |> map_set("spans", [(str.length(head_text) + 1, str.length(head_text) + 1 + str.length(note),
                                                                                          { weight: 400, color: theme.muted, mono: true })])
        let head_op = { role: "columnheader", text: if note == "" => head_text else => head_text + "\n" + note, focusable: false, style: head_style }
        let head_cell = new_placement(head_key + ":" + to_string(j), head_key, j, column_x, y + 1.0, widths[j], title_h, x + 1.0, y + 1.0, node, head_op, false)
        // its summary in the room under the title: a part of the header (a
        // press there is the header's), drawn on its own
        if extra > 0.0 => {
            let summary_placed = new_placement(head_key + ":" + to_string(j) + ":sum", head_key, 2 * len(columns) + j, column_x, y + 1.0 + title_h, widths[j], extra, x + 1.0, y + 1.0, node,
                            { role: "columnheader", decorative: true, focusable: false, draw: canvas_ops_with_theme_colors(theme, column.summary ?? []) }, false)
            nodes = nodes + [map_set(summary_placed, "column", j)]
        }
        nodes = nodes + [map_set(head_cell, "column", j)]
        // a column resized by a drag at its header's right edge
        if props.on_resize != () => {
            nodes = nodes + [new_placement(head_key + ":" + to_string(j) + ":colgrip", head_key, len(columns) + j, column_x + widths[j] - 4.0, y + 1.0, 8.0, head_h, x + 1.0, y + 1.0, node,
                                    { role: "separator", name: "Resize " + show_cell(column.title), focusable: false, grab: true, decorative: true }, false)]
        }
        column_x = column_x + widths[j]
    }
    let body_key = gkey + ":body"
    let body_y = y + 1.0 + head_h
    let body_h = max(0.0, h - 2.0 - head_h)
    let why = reveal_reason(props, at)
    let (revealed_offset, reveal) = scroll_offset_revealing_row(ctx, gkey, body_key, at, why, count, row_h, body_h)
    let (first, last, offset) = rows_in_view(map_set(ctx, "scrolls", map_set(ctx.scrolls, body_key, revealed_offset)), body_key, count, row_h, body_h)
    let body0 = new_placement(body_key, gkey, 1, x + 1.0, body_y, max(0.0, w - 2.0), body_h, x, y, node,
                       { role: "group", scroll: true, content: (max(0.0, w - 2.0), to_float(count) * row_h) }, false)
    let body = if reveal => map_set(body0, "reveal_to", offset) else => body0
    nodes = [placement_with_rows_seen(me, why, first, last, source_has_unloaded_rows(ctx, source, first, last))] + skip(nodes, 1) + [body]
    for i in range(first, last) {
        let selected = i == at
        let row_key = body_key + ":" + to_string(i)
        let row_y = body_y + to_float(i) * row_h
        let look = row_look(theme, selected)
        let row = new_placement(row_key, body_key, i - first, x + 1.0, row_y, max(0.0, w - 2.0), row_h, x + 1.0, body_y, node,
                         op_with_set_position({ role: "row", selected: selected, focusable: false, style: { bg: look.bg, hover: look.hover } }, i, count), false)
        nodes = nodes + [#{ ...row, "row": i, "abs": (x + 1.0, row_y - offset, max(0.0, w - 2.0), row_h) }]
        let mut cell_x = 0.0
        for (j, column) in enumerate(columns) {
            let cell_text = source_cell_text(ctx, source, i, j)
            // a column's quiet text (its null) in the muted tone; its face its own
            let quiet = column.quiet != () && cell_text == column.quiet && !selected
            let cell_style0 = { size: if column.font == "mono" => theme.small else => theme.body, color: if quiet => theme.muted else => look.color, valign: "center",
                             align: column.align ?? "start", pad: (0, 12, 0, 12), clip: true }
            let cell_placed = new_placement(row_key + ":" + to_string(j), row_key, j, x + 1.0 + cell_x, row_y, widths[j], row_h, x + 1.0, row_y, node,
                              { role: "cell", text: cell_text,
                                 style: if column.font == () => cell_style0 else => map_set(cell_style0, "font", column.font) }, false)
            nodes = nodes + [map_set(cell_placed, "abs", (x + 1.0 + cell_x, row_y - offset, widths[j], row_h))]
            cell_x = cell_x + widths[j]
        }
    }
    { nodes: nodes, problems: [] }
}

fn place_leaf(theme, node, gkey, x, y, w, h, parent, px, py, index, ctx, path = "") = {
    let role = role_of(node)
    let props = node.props
    let disabled = props.disabled == true
    let style = props.style
    if role == "text" || role == "heading" => {
        let text_style = look_with_style(theme, font_style(theme, props, role), style)
        let op = { role: role, text: props.text, style: text_style, level: props.level, name: props.name }
        let (natural_w, natural_h) = measure_text_node(theme, node, w)
        let cut = natural_h > h + 0.5 && props.truncate == () && h > 0.0
        { nodes: [new_placement(gkey, parent, index, x, y, w, h, px, py, node, op, false, path)],
           problems: if cut => ["text \"" + gkey + "\" needs " + to_string(natural_h) + "px of height and has " + to_string(h)] else => [] }
    }
    else if role == "button" => {
        let op = { role: "button", text: props.label, name: props.name, disabled: disabled,
                    style: look_with_style(theme, button_look(theme, props.primary == true, disabled), style) }
        { nodes: [new_placement(gkey, parent, index, x, y, w, h, px, py, node, op, !disabled, path)], problems: [] }
    }
    else if role == "input" || role == "textarea" => {
        let multi = role == "textarea"
        let edit0 = { value: props.value ?? "", placeholder: props.placeholder ?? "", multiline: multi,
                       secure: props.secure == true, rev: map_get_or(ctx.revs, gkey, 0), spellcheck: props.spellcheck == true }
        // the plain keys the field hands to the program's commands
        let edit1a = if props.pass_keys == () => edit0 else => map_set(edit0, "pass_keys", props.pass_keys)
        // the selection the program sets, `(anchor, focus, seq)` (a plain
        // field's too: a rename's name before its extension)
        let edit1 = if props.select == () => edit1a else => map_set(edit1a, "select", props.select)
        // a styled field (lib/editor.ol): its spans, their looks, the
        // selection the program sets, its undo, and its moves reported
        let edit = if props.rich != true => edit1 else => edit1 |> map_set("rich", true) |> map_set("spans", props.spans)
            |> map_set("styles", map(props.styles ?? [], (span_style) => look_with_style(theme, #{}, span_style))) |> map_set("select", props.select) |> map_set("undo", props.undo != false)
            |> map_set("report", true) |> map_set("gutter", gutter_for_engine(theme, props.gutter)) |> map_set("decorations", props.decorations)
            |> map_set("scroll_to", props.scroll_to)
            |> map_set("lenses", code_lenses_for_engine(theme, props.lenses)) |> map_set("hover", props.on_hover != () || props.hover == true)
            |> map_set("carets", props.carets) |> map_set("eol", line_end_texts_for_engine(theme, props.eol)) |> map_set("sticky", sticky_scroll_for_engine(theme, props.sticky))
            |> map_set("rulers", rulers_for_engine(theme, props.rulers)) |> map_set("wrap", props.wrap != false) |> map_set("readonly", props.readonly == true) |> map_set("band", props.band)
            |> map_set("track", scroll_track_marks_for_engine(theme, props.track)) |> map_set("past_end", props.past_end)
            // a `scroll_to` eased to its line (olang's engine: an older one leaves it)
            |> map_set("glide", props.glide == true)
        let op0 = { role: role, name: props.name, disabled: disabled, edit: edit,
                    style: look_with_style(theme, field_look(theme, multi, disabled), style) }
        let op = if props.active == () => op0 else => map_set(op0, "active", props.active)
        { nodes: [new_placement(gkey, parent, index, x, y, w, h, px, py, node, op, !disabled, path)], problems: [] }
    }
    else if role == "checkbox" => {
        let checked = props.checked == true
        // with no label (a list's row says what it is), the box alone,
        // centred in its target, named by `name`
        let bare = show(props.label) == ""
        let said_name = props.name ?? props.label
        let op = { role: "checkbox", name: said_name, checked: checked, disabled: disabled, style: look_with_style(theme, #{}, style) }
        let me = new_placement(gkey, parent, index, x, y, w, h, px, py, node, op, !disabled, path)
        let side = if bare => 16.0 else => 18.0
        let box_y = y + max(0.0, (h - side) / 2.0)
        let box_x = if bare => x + max(0.0, (w - side) / 2.0) else => x
        let box_placed = new_placement(gkey + ":box", gkey, 0, box_x, box_y, side, side, x, y, node,
                        { role: "group", decorative: true, text: if checked => "✓" else => (), style: check_look(theme, checked, disabled) }, false)
        if bare => return { nodes: [me, box_placed], problems: [] }
        let label_placed = new_placement(gkey + ":label", gkey, 1, x + 26.0, y, max(0.0, w - 26.0), h, x, y, node,
                         { role: "text", text: props.label, style: { size: theme.body, color: map_get(theme, if disabled => "muted" else => "fg"), valign: "center" } }, false)
        { nodes: [me, box_placed, label_placed], problems: [] }
    }
    else if role == "switch" => {
        // a switch: its box the target (36 × 24), a track 30 × 18 in it,
        // the knob at the end that says it (on: the accent's end)
        let on = props.checked == true
        let op = { role: "switch", name: props.name, checked: on, disabled: disabled, style: look_with_style(theme, { radius: 11 }, style) }
        let me = new_placement(gkey, parent, index, x, y, w, h, px, py, node, op, !disabled, path)
        // the kit's switch ends at the right edge its row's controls share
        // (`align: "end"`); Loom's own stands in the middle of its box
        let track_x = x + (if props.align == "end" => max(0.0, w - 30.0) else => max(0.0, (w - 30.0) / 2.0))
        let track_y = y + max(0.0, (h - 18.0) / 2.0)
        let track = new_placement(gkey + ":track", gkey, 0, track_x, track_y, 30.0, 18.0, x, y, node, { role: "group", decorative: true, style: switch_look(theme, on, disabled) }, false)
        let knob = new_placement(gkey + ":knob", gkey, 1, if on => track_x + 14.0 else => track_x + 2.0, track_y + 2.0, 14.0, 14.0, x, y, node,
                          { role: "group", decorative: true, style: knob_look(theme, on, disabled) }, false)
        { nodes: [me, track, knob], problems: [] }
    }
    else if role == "list" && is_node_source(props.items) => place_node_list(theme, node, gkey, x, y, w, h, parent, px, py, index, ctx, path)
    else if role == "list" => {
        let source = props.items
        let count = layout_source_row_count(source)
        let at = props.at
        let row_h = node_row_height(theme, node)
        let (first, last, offset) = rows_in_view(ctx, gkey, count, row_h, h - 2.0)
        let op = { role: "list", name: props.name, scroll: true, disabled: disabled,
                    content: (w, to_float(count) * row_h + 2.0), style: look_with_style(theme, list_look(theme), style) }
        let me = new_placement(gkey, parent, index, x, y, w, h, px, py, node, op, !disabled, path)
        let mut nodes = [me]
        for i in range(first, last) {
            let selected = i == at
            let row_y = y + 1.0 + to_float(i) * row_h
            let row = new_placement(gkey + ":" + to_string(i), gkey, i - first, x + 1.0, row_y, max(0.0, w - 2.0), row_h, x, y, node,
                             op_with_set_position({ role: "listitem", text: source_row_text(ctx, source, i), selected: selected, focusable: false, style: row_look(theme, selected) }, i, count), false)
            // Where it shows: the list scrolls its content by `offset`.
            nodes = nodes + [#{ ...row, "row": i, "abs": (x + 1.0, row_y - offset, max(0.0, w - 2.0), row_h) }]
        }
        { nodes: nodes, problems: [] }
    }
    else if role == "table" => place_table(theme, node, gkey, x, y, w, h, parent, px, py, index, ctx, path)
    else if role == "select" => {
        let options = props.options ?? []
        let at = props.at
        let label = if at != () && at >= 0 && at < len(options) => options[at] else => ""
        let open = map_get(ctx.open, gkey) == true
        let look = map_merge(button_look(theme, false, disabled), { align: "start", pad: (0, 12, 0, 12) })
        let op = { role: "button", text: label, name: props.name, value: label, disabled: disabled,
                    expanded: open, style: look_with_style(theme, look, style) }
        let me = new_placement(gkey, parent, index, x, y, w, h, px, py, node, op, !disabled, path)
        let chevron = new_placement(gkey + ":chevron", gkey, 0, x + w - 28.0, y, 20.0, h, x, y, node,
                          { role: "text", decorative: true, text: "⌄", style: { size: 15, color: theme.muted, valign: "center", align: "center", pad: (0, 0, 6, 0) } }, false)
        // Open: its options as a popover under it, a layer like any other.
        let popover = if open => [({ role: "select_options", key: gkey + ":options", props: { select: gkey, options: options, at: at, node: node }, children: [] }, path + ".O")] else => []
        { nodes: [me, chevron], problems: [], lifted: popover }
    }
    else if role == "tab" && props.segment == true => {
        // a segment of a segmented control (view.ol `segmented`): the
        // chosen one raised on the track, as a Mac's are
        let selected = props.selected == true
        let high_contrast = theme.contrast == true
        let look = { size: theme.small, weight: if selected => 600 else => 500, align: "center", valign: "center", radius: 5,
                      bg: if selected => theme.segment_on else => "transparent",
                      color: if selected && high_contrast => theme.bg else if selected => theme.fg else => theme.muted,
                      border: map_get(theme, if selected && !high_contrast => "hairline" else => "segment"), border_width: if selected => 1 else => 0,
                      hover: { color: if selected && high_contrast => theme.bg else => theme.fg } }
        let op = { role: "tab", text: props.label, selected: selected, disabled: disabled, style: look_with_style(theme, look, style) }
        { nodes: [new_placement(gkey, parent, index, x, y, w, h, px, py, node, op, !disabled, path)], problems: [] }
    }
    else if role == "tab" => {
        let selected = props.selected == true
        let op = { role: "tab", text: props.label, selected: selected, disabled: disabled,
                    style: { size: theme.body, weight: if selected => 600 else => 500, align: "center", valign: "center",
                                color: if selected => theme.fg else => theme.muted, radius: 6,
                                hover: { bg: theme.hover } } }
        let me = new_placement(gkey, parent, index, x, y, w, h, px, py, node, op, !disabled, path)
        // (`bar: false`: a row of words that says its choice by weight alone)
        let bar = if selected && props.bar != false => [new_placement(gkey + ":bar", gkey, 0, x + 8.0, y + h - 2.0, max(0.0, w - 16.0), 2.0, x, y, node,
                                    { role: "group", style: { bg: theme.accent, radius: 1 } }, false)] else => []
        { nodes: [me] + bar, problems: [] }
    }
    else if role == "split" => place_split(theme, node, gkey, x, y, w, h, parent, px, py, index, ctx, path)
    else if role == "tree" => place_tree(theme, node, gkey, x, y, w, h, parent, px, py, index, ctx, path, props, style, disabled)
    else if role == "log" => {
        let source = props.items
        let count = layout_source_row_count(source)
        let row_h = layout_number_to_float(props.row_height ?? 20)
        let total = to_float(count) * row_h + 8.0
        let view_h = h - 2.0
        // Following (the default) pins the view to the end.
        let follow = map_get(ctx.unfollow, gkey) != true
        let scrolls = if follow => map_set(ctx.scrolls, gkey, max(0.0, total - view_h)) else => ctx.scrolls
        let (first, last, offset) = rows_in_view(map_set(ctx, "scrolls", scrolls), gkey, count, row_h, view_h)
        let op = { role: "log", name: props.name, scroll: true, live: "polite", content: (w, total),
                    style: look_with_style(theme, map_merge(list_look(theme), { bg: theme.surface }), style) }
        let me = map_set(new_placement(gkey, parent, index, x, y, w, h, px, py, node, op, !disabled, path), "follow_to", if follow => offset else => ())
        let mut nodes = [me]
        for i in range(first, last) {
            let row_y = y + 4.0 + to_float(i) * row_h
            let line = new_placement(gkey + ":" + to_string(i), gkey, i - first, x + 1.0, row_y, max(0.0, w - 2.0), row_h, x, y, node,
                              { role: "text", text: source_row_text(ctx, source, i), style: { font: "mono", size: 12, color: theme.fg, valign: "center", pad: (0, 10, 0, 10) } }, false)
            nodes = nodes + [#{ ...line, "row": i, "abs": (x + 1.0, row_y - offset, max(0.0, w - 2.0), row_h) }]
        }
        { nodes: nodes, problems: [] }
    }
    else if role == "menuitem" => {
        let selected = props.selected == true
        let op = { role: "menuitem", text: props.label, disabled: disabled, selected: selected,
                    style: { bg: if selected => theme.selection else => theme.raised, radius: 4,
                                color: if disabled => theme.subtle else => theme.fg, size: theme.body,
                                valign: "center", pad: (0, 10, 0, 10), focus_ring: false,
                                // the focused item in the accent, as a native menu
                                // shows it: the pale hover alone is too faint to find
                                hover: { bg: theme.hover }, focus: { bg: theme.accent, color: theme.on_accent } } }
        { nodes: [map_set(new_placement(gkey, parent, index, x, y, w, h, px, py, node, op, !disabled, path), "item", props.item)], problems: [] }
    }
    else if role == "separator" => {
        let op = { role: "separator", style: { bg: theme.hairline } }
        { nodes: [new_placement(gkey, parent, index, x, y, w, h, px, py, node, op, false, path)], problems: [] }
    }
    else if role == "canvas" || role == "image" => place_picture(theme, node, gkey, x, y, w, h, parent, px, py, index, path)
    else => {
        refuse_role(role)
        { nodes: [], problems: [] }
    }
}

fn refuse_role(role) = raise("loom: unknown role \"" + show(role) + "\" in the view")

/// Lay out a window's content `node` in `width × height`: the frame,
/// with `memo`, the table to hand the next frame's `layout_ctx`.
share fn layout(node, width, height, context) = {
    let out = layout_window_content(node, width, height, context)
    if LAYOUT_DEBUG_CHECK => check_layout_matches_fresh(out, layout_window_content(node, width, height, #{ ...context, "memo": new_layout_cell(#{}), "flat": () }))
    out
}

// `LOOM_DEBUG=layout`: every frame is laid out twice, as it is (from last
// frame's memo and placements) and from scratch, and the two must place
// every node alike — a frame that differs is refused, naming the node.
let LAYOUT_DEBUG_CHECK = has_debug_flag("layout")

// What a placement says, but its view node (a placement kept from last
// frame holds last frame's node, its own role, key and props the same).
fn placement_without_node(r) = map_remove(r, "node")

// The first way two frames' placements differ, or `()`.
fn first_frame_difference(frame, fresh) = {
    let frame_nodes = frame.nodes
    let fresh_nodes = fresh.nodes
    if len(frame_nodes) != len(fresh_nodes) => return "the frame has " + to_string(len(frame_nodes)) + " placements, laid out afresh " + to_string(len(fresh_nodes))
    let mut said = ()
    for i in 0..len(frame_nodes) {
        if said == () => {
            let placed = frame_nodes[i]
            let fresh_placed = fresh_nodes[i]
            if !are_values_alike(placement_without_node(placed), placement_without_node(fresh_placed)) => {
                let differing = filter(map_keys(placed) + filter(map_keys(fresh_placed), (k) => !map_has_key(placed, k)), (k) => k != "node" && !are_values_alike(map_get(placed, k), map_get(fresh_placed, k)))
                said = "placement " + to_string(i) + " (\"" + show(placed.gkey) + "\") differs from the one laid out afresh in " + join(differing, ", ") + ": " + show(map(differing, (k) => (map_get(placed, k), map_get(fresh_placed, k))))
            } else if !(role_of(placed.node) == role_of(fresh_placed.node) && are_values_alike(placed.node.key, fresh_placed.node.key) && are_values_alike(placed.node.props, fresh_placed.node.props)) => {
                let placed_props = placed.node.props ?? #{}
                let fresh_props = fresh_placed.node.props ?? #{}
                let differing = filter(map_keys(placed_props) + filter(map_keys(fresh_props), (k) => !map_has_key(placed_props, k)), (k) => !are_values_alike(map_get(placed_props, k), map_get(fresh_props, k)))
                said = "placement " + to_string(i) + " (\"" + show(placed.gkey) + "\") holds another node than the one laid out afresh: its " + join(differing, ", ") + " (" + show(map(differing, (k) => typeof(map_get(placed_props, k)))) + ")"
            }
        }
    }
    said ?? (if !are_values_alike(frame.problems, fresh.problems) => "the problems differ: " + show(frame.problems) + " against " + show(fresh.problems)
    else if !are_values_alike(map(frame.layers ?? [], (l) => map_remove(l, "node")), map(fresh.layers ?? [], (l) => map_remove(l, "node"))) => "the layers differ"
    else => ())
}

// Two values alike, a function alike any other (a function has no
// equality in olang: the check cannot see one change).
fn are_values_alike(a, b) = match attempt(() => a == b) {
    Ok(same) => same,
    Err(_) => {
        let type_a = typeof(a)
        // a map and a record with the same keys are the same data
        if is_map_or_record(a) && is_map_or_record(b) => len(map_keys(a)) == len(map_keys(b)) && len(filter(map_keys(a), (k) => !map_has_key(b, k) || !are_values_alike(map_get(a, k), map_get(b, k)))) == 0
        else if type_a != typeof(b) => false
        else if type_a == "Function" => true
        else if type_a == "List" || type_a == "Tuple" => len(a) == len(b) && len(filter(range(0, len(a)), (i) => !are_values_alike(a[i], b[i]))) == 0
        else => false
    }
}

fn check_layout_matches_fresh(out, fresh) = {
    let difference = first_frame_difference(out, fresh)
    if difference != () => raise("loom: LOOM_DEBUG=layout: " + difference)
    ()
}

// The layout itself (`layout`).
fn layout_window_content(node, width, height, ctx) = {
    let w = layout_number_to_float(width)
    let h = layout_number_to_float(height)
    // The page through the flat core (lib/flex.ol); the layers over it
    // through the recursive layout below.
    let flat = if node == () => { page: { nodes: [], problems: [] }, flat: () } else => layout_page_flat(node, w, h, ctx)
    let out = place_layers_over_page(flat.page, w, h, ctx)
    // Paths that left the view, and widths a resize passed through, leave
    // entries behind; past a few per node, start the table over.
    let limit = 8 * max(64, len(out.nodes))
    let memo = cell.take(ctx.memo)
    let kept = if map_len(memo) > limit => #{} else => memo
    // The flat layout's state rides beside the cell, never in it (a cell
    // holds interpreter values), and only in maps made here: a map the
    // engine answered keeps interpreter values too, and setting the
    // state's typed arrays into one would box every number.
    // The two side by side in a map made here, the table untouched: the
    // table is an interpreter map (it lives in a cell), and rebuilding it
    // beside the state cost a pass over every entry each frame.
    let state = flat.flat
    native_map_with(out, "memo", { table: kept, flat: state })
}

// ── canvases and images ──────────────────────────────────────────────

// A picture says what it shows (a canvas its `label`, an image its `alt`)
// unless it is decorative; one that says nothing otherwise is a problem.
fn place_picture(theme, node, gkey, x, y, w, h, parent, px, py, index, path) = {
    let props = node.props
    let canvas = role_of(node) == "canvas"
    let decorative = props.decorative == true
    let said = if canvas => props.label else => props.alt
    let base = { role: if decorative => "group" else if canvas => "figure" else => "image", decorative: if decorative => true else => (),
                  name: if decorative => () else => said, style: if props.style == () => () else => look_with_style(theme, #{}, props.style) }
    // a canvas that pans and zooms hears the wheel and the pinch itself;
    // one that is `focusable` takes the keys, and its `active` node (a
    // shape's stand-in over it) is said in its place
    let keys = canvas && props.focusable == true
    let op = if canvas => base |> map_set("draw", if props.through == () => canvas_ops_with_theme_colors(theme, props.ops ?? []) else => canvas_ops_through_viewport(theme, gkey, props.ops ?? [], props.through))
                 |> map_set("wheel", if (props.on_wheel != () && props.wheel_axis != "x") || props.on_pinch != () => true else => ())
                 |> map_set("wheel_x", if props.on_wheel != () && props.wheel_axis == "x" && ENGINE_HAS_WHEEL_X => true else => ())
                 |> map_set("focusable", if keys => true else => ()) |> map_set("active", props.active)
                 |> op_with_raw_input(props)
             else => #{ ...base, "image": props.src, "fit": props.fit }
    let what = if canvas => "canvas \"" + gkey + "\" has no label" else => "image \"" + gkey + "\" has no alt text"
    { nodes: [new_placement(gkey, parent, index, x, y, w, h, px, py, node, op, keys, path)],
       problems: if !decorative && (said == () || said == "") => [what + " (or say it is decorative)"] else => [] }
}

// A canvas that takes the keyboard as it is (a terminal: `input`, its
// input method's place `ime_area`), on an engine that has it.
let ENGINE_HAS_RAW_INPUT = gui.platform().terminal == true
// an engine that sends a node the wheel's sideways part alone (`wheel_x`)
let ENGINE_HAS_WHEEL_X = gui.platform().wheel_x == true
// a node's `move_window` (an engine with a unified title bar)
let ENGINE_HAS_WINDOW_DRAG = gui.platform().window_titlebar == true

// The engine keeps what a frame of another shape keeps, by engine key
// (`gui.flat_emit`'s keep "keyed", the same rules as keep_keyed_placements, in
// one native pass); an older engine leaves it to keep_keyed_placements (as does
// a context that says `olang_keep`: the tests that hold the two alike).
share let ENGINE_KEEPS_KEYED_PLACEMENTS = gui.platform().flat_keyed == true
// an engine that takes a row's place in its set (`pos`: a virtualized
// list's, a table's, a tree's rows say "41 of 1,000") and a group's
// assistive value, range, politeness and level (`a11y_depth`)
let ENGINE_HAS_ACCESSIBILITY_DEPTH = gui.platform().a11y_depth == true
fn op_with_set_position(op, i, count) = if !ENGINE_HAS_ACCESSIBILITY_DEPTH || i == () || count == () || count < 1 => op else => map_set(op, "pos", (i, count))
fn op_with_raw_input(op, props) = if !ENGINE_HAS_RAW_INPUT || props.input != true => op
    else => op |> map_set("input", true) |> map_set("ime_area", props.ime_area)

// A canvas operation with its theme tokens made colours. `"accent/20"` is
// the token at 20% opacity (a chart's area under its line).
fn canvas_op_with_theme_colors(theme, op) = {
    let colored = fold(["fill", "stroke", "color"], op, (colored_so_far, field) => {
        let color = map_get(colored_so_far, field)
        if typeof(color) != "String" => colored_so_far else => map_set(colored_so_far, field, canvas_token_color(theme, color))
    })
    // a gradient's stops are colours too
    let gradient = colored.gradient
    if typeof(gradient) != "List" => colored else => map_set(colored, "gradient", map(gradient, (color) => if typeof(color) == "String" => canvas_token_color(theme, color) else => color))
}

// The canvases drawn through a viewport, by key: the operations each was
// last given, the theme they were coloured for and what they came to.
let CANVAS_PLANES_RESOLVED = cell(#{})
// How many such canvases are remembered.
let CANVAS_PLANES_KEPT = 8

// A canvas drawn through a viewport (`through`: lib/canvas.ol's
// `viewport`): its operations are in the plane's own units, and are
// coloured once while they are the same list (a value is equal to itself
// without a walk), so a pan or a zoom of thousands of operations costs a
// push and a pop. The push is lib/canvas.ol's `viewport_push_operation`'s.
fn canvas_ops_through_viewport(theme, gkey, ops, through) = {
    let kept = map_get(cell.get(CANVAS_PLANES_RESOLVED), gkey)
    let colored = if kept != () && kept.theme == theme && kept.ops == ops => kept.colored else => {
        let made = canvas_ops_with_theme_colors(theme, ops)
        let planes = cell.get(CANVAS_PLANES_RESOLVED)
        // (a table of many keys is begun again: the canvases on screen fill it back)
        cell.set(CANVAS_PLANES_RESOLVED, map_set(if map_len(planes) >= CANVAS_PLANES_KEPT => #{} else => planes, gkey, { ops: ops, theme: theme, colored: made }))
        made
    }
    let (scale_x, scale_y) = (to_float(through.kx), to_float(through.ky))
    [{ op: "push", translate: (0.0 - to_float(through.x) * scale_x, 0.0 - to_float(through.y) * scale_y), scale: (scale_x, scale_y) }] + colored + [{ op: "pop" }]
}

// A canvas's operations with their tokens made colours, each colour
// resolved once for the canvas (a flame graph draws thousands of
// operations in a dozen colours).
fn canvas_ops_with_theme_colors(theme, ops) = {
    let mut known = #{}
    let mut out = []
    for op in ops {
        let mut colored = op
        for field in ["fill", "stroke", "color"] {
            let color = map_get(colored, field)
            if typeof(color) == "String" => {
                let hit = map_get(known, color)
                let resolved = hit ?? canvas_token_color(theme, color)
                if hit == () => { known = map_set(known, color, resolved) }
                if resolved != color => { colored = map_set(colored, field, resolved) }
            }
        }
        let gradient = colored.gradient
        out = out + [if typeof(gradient) != "List" => colored else => map_set(colored, "gradient", map(gradient, (color) => if typeof(color) == "String" => canvas_token_color(theme, color) else => color))]
    }
    out
}


// A colour as a canvas spells it: a token, a token at an opacity
// (`"accent/20"`), or itself.
fn canvas_token_color(theme, color) = {
    if map_has_key(theme, color) => map_get(theme, color)
    else => {
        let slash = str.index_of(color, "/")
        let base = if slash == () => () else => map_get(theme, str.substring(color, 0, slash))
        let percent = if slash == () => () else => match str.parse_int(str.substring(color, slash + 1, str.length(color))) { Ok(n) => n, Err(e) => () }
        if typeof(base) != "String" || percent == () || str.length(base) != 7 => color
        else => base + int_to_hex_pair(to_int(clamp(to_float(percent), 0.0, 100.0) * 255.0 / 100.0 + 0.5))
    }
}

// Two hex digits' value (0 for anything else).
fn canvas_hex_pair_to_int(pair) = {
    let digits = "0123456789abcdef"
    let hi = str.index_of(digits, str.to_lower(str.substring(pair, 0, 1)))
    let lo = str.index_of(digits, str.to_lower(str.substring(pair, 1, 2)))
    if hi == () || lo == () => 0 else => hi * 16 + lo
}

fn int_to_hex_pair(value) = {
    let digits = "0123456789abcdef"
    str.substring(digits, value / 16, value / 16 + 1) + str.substring(digits, value % 16, value % 16 + 1)
}

test "a canvas's operations resolve each colour once, as one operation does" {
    let t = { accent: "#2563eb", ok: "#16a34a" }
    let ops = [{ op: "rect", fill: "accent/20" }, { op: "rect", fill: "accent/20", stroke: "ok" }, { op: "text", color: "#000000", text: "a" }]
    assert_eq(canvas_ops_with_theme_colors(t, ops), map(ops, (o) => canvas_op_with_theme_colors(t, o)))
}

test "a token with an opacity is the token's colour with an alpha" {
    let o = canvas_op_with_theme_colors({ accent: "#2563eb" }, { op: "rect", fill: "accent/20", stroke: "accent", color: "nope/5" })
    assert_eq(o.fill, "#2563eb33")
    assert_eq(o.stroke, "#2563eb")
    assert_eq(o.color, "nope/5")
}

// ── split ────────────────────────────────────────────────────────────

// A split's share as the core reads it (`FLEX_FLOAT_SPLIT_RATIO`; olang flat.rs
// `split_ratio`): its ratio, or `2 + size` (the first pane in pixels), or
// `-(1 + size)` (the second's, `fixed: "second"`).
// Whether two keys of a memo are equal: a key that holds a function
// (a node's handler) has no equality in olang, so it misses.
fn are_memo_keys_equal(a, b) = unwrap_or(attempt(() => a == b), false)

fn split_ratio_for_core(props) = if props.size == () => props.ratio ?? 0.5
    else if props.fixed == "second" => -1.0 - max(0.0, layout_number_to_float(props.size))
    else => 2.0 + max(0.0, layout_number_to_float(props.size))

// A tree's rows placed (only those on screen). Kept in the window's memo
// for the same node, box and scroll: a tree reads its scroll from the
// context, so it is placed every frame, and a sidebar's rarely changes.
fn place_tree(theme, node, gkey, x, y, w, h, parent, px, py, index, ctx, path, props, style, disabled) = {
    let memo_key = "tp|" + gkey
    let here = (node, x, y, w, h, px, py, parent, index, path, map_get(ctx.scrolls, gkey), theme)
    let hit = read_layout_memo(ctx, memo_key)
    if hit != () && are_memo_keys_equal(hit[0], here) => hit[1] else => {
        let out = place_tree_rows(theme, node, gkey, x, y, w, h, parent, px, py, index, ctx, path, props, style, disabled)
        store_layout_memo(ctx, memo_key, (here, out))
        out
    }
}

fn place_tree_rows(theme, node, gkey, x, y, w, h, parent, px, py, index, ctx, path, props, style, disabled) = {
        let rows = flattened_tree_rows(ctx, gkey, props.roots ?? [], props.open ?? [])
        let count = len(rows)
        let at = props.at
        let row_h = node_row_height(theme, node)
        let focused = props.focused != false
        let step = layout_number_to_float(props.indent ?? 14)
        let (first, last, offset) = rows_in_view(ctx, gkey, count, row_h, h - 2.0)
        let op = { role: "tree", name: props.name, scroll: true, disabled: disabled,
                    content: (w, to_float(count) * row_h + 8.0), style: look_with_style(theme, list_look(theme), style) }
        let me = new_placement(gkey, parent, index, x, y, w, h, px, py, node, op, !disabled, path)
        let mut nodes = [me]
        // a row is inset from the edges and rounded, as a sidebar's are
        let inset = 6.0
        let row_x = x + inset
        let row_w = max(0.0, w - inset * 2.0)
        for i in range(first, last) {
            let tree_row = rows[i]
            let selected = tree_row.id == at
            let row_y = y + 4.0 + to_float(i) * row_h
            let indent = 4.0 + to_float(tree_row.depth) * step
            let icon = tree_row.icon
            let text_x = indent + 18.0 + (if icon == () => 0.0 else => 22.0)
            let bg = if !selected => () else if focused => theme.sel_row else => theme.sel_row_inactive
            let fg = if selected && focused => theme.on_sel_row else if tree_row.dim == true => theme.muted else => theme.fg
            // what sits at the row's end: its badges, then its detail
            // past the row's room (a long detail, a narrow navigator) the
            // detail gives way: the badges never run over the label's icon
            let ends0 = tree_row_end_badges(tree_row)
            let ends = if fold(ends0, 0.0, (total, row_end) => total + row_end[1]) > row_w - text_x - 48.0 => filter(ends0, (row_end) => row_end[0] != "detail") else => ends0
            let ends_w = fold(ends, 0.0, (total, row_end) => total + row_end[1])
            let look0 = { bg: bg, color: fg, size: theme.body - 1, valign: "center", radius: 5, truncate: true,
                          pad: (0, 8.0 + ends_w, 0, text_x), hover: { bg: if selected => bg else => theme.row_hover } }
            let look = if tree_row.strong == true => map_set(look0, "weight", 600) else => look0
            let row_key = gkey + ":" + to_string(i)
            let row = new_placement(row_key, gkey, i - first, row_x, row_y, row_w, row_h, x, y, node,
                             op_with_set_position({ role: "treeitem", text: tree_row.label, selected: selected, focusable: false,
                                level: tree_row.depth + 1, expanded: if tree_row.branch => tree_row.expanded else => (),
                                style: map_set(look, "bg", bg ?? "transparent") }, tree_row.at, tree_row.of), false)
            // the row's id, its parent's and its icon: what a drag of it, or
            // onto it, reads (lib/engine.ol's `tree_row_drag_from_press`, `tree_drop_zone`)
            let placed = row |> map_set("row", i) |> map_set("tree_id", tree_row.id) |> map_set("tree_parent", tree_row.parent) |> map_set("tree_icon", icon)
            nodes = nodes + [map_set(placed, "abs", (row_x, row_y - offset, row_w, row_h))]
            let mid = (row_h - 16.0) / 2.0
            let mark = if selected && focused => theme.on_sel_row else => theme.muted
            if tree_row.branch => {
                // a 24-pixel target: the chevron's 18 and the start of the icon's room
                let disclosure = new_placement(row_key + ":disc", row_key, 0, row_x + indent, row_y, 24.0, row_h, row_x, row_y, node,
                                  { role: "button", name: if tree_row.expanded => "Collapse" else => "Expand", focusable: false,
                                     draw: icon_drawing_in_row(ctx, theme, if tree_row.expanded => "chevron.down" else => "chevron.right", mid, mark),
                                     style: { focus_ring: false } }, false)
                nodes = nodes + [#{ ...disclosure, "tree_id": tree_row.id, "abs": (row_x + indent, row_y - offset, 24.0, row_h) }]
            }
            if icon != () => {
                let icon_placed = new_placement(row_key + ":icon", row_key, 1, row_x + indent + 18.0, row_y, 18.0, row_h, row_x, row_y, node,
                                { role: "group", decorative: true,
                                   draw: icon_drawing_in_row(ctx, theme, icon, mid, if selected && focused => theme.on_sel_row else => tree_row.icon_color ?? "muted") }, false)
                nodes = nodes + [map_set(icon_placed, "abs", (row_x + indent + 18.0, row_y - offset, 18.0, row_h))]
            }
            // the badges and the detail, right to left from the row's end
            let mut end_x = row_x + row_w - 8.0
            let mut end_index = 0
            for row_end in ends {
                let (kind, end_w, end_text, end_icon, end_color) = row_end
                end_x = end_x - end_w
                // on a chosen row (its quiet fill) a quiet end reads in the text's colour: muted
                // does not hold 4.5:1 on it
                let tone = if selected && focused => theme.on_sel_row else if selected && (end_color == () || end_color == "muted") => theme.fg else if end_color == () => theme.muted else => text_color_from_theme(theme, end_color)
                let end_key = row_key + ":end" + to_string(end_index)
                if end_icon != () => {
                    let end_icon_placed = new_placement(end_key + ":i", row_key, 2 + end_index * 2, end_x, row_y, 14.0, row_h, row_x, row_y, node,
                                     { role: "group", decorative: true, draw: icon_drawing_at_size(ctx, theme, end_icon, (row_h - 12.0) / 2.0, if selected && focused => theme.on_sel_row else => end_color ?? "muted", 12) }, false)
                    nodes = nodes + [map_set(end_icon_placed, "abs", (end_x, row_y - offset, 14.0, row_h))]
                }
                let label_x = if end_icon != () => end_x + 15.0 else => end_x
                let label_w = if end_icon != () => end_w - 15.0 else => end_w
                // a detail ends at the row's end whatever its width; a badge starts by its mark
                let label_placed = new_placement(end_key, row_key, 3 + end_index * 2, label_x, row_y, label_w, row_h, row_x, row_y, node,
                                 { role: "text", text: end_text, style: { size: theme.body - 2, color: tone, valign: "center", align: if kind == "detail" => "end" else => "start" } }, false)
                nodes = nodes + [map_set(label_placed, "abs", (label_x, row_y - offset, label_w, row_h))]
                end_index = end_index + 1
            }
        }
        { nodes: nodes, problems: [] }
    }

// A tree row's ends: `(kind, width, text, icon, color)` for each badge
// and its detail, in the order drawn from the row's end leftwards.
fn tree_row_end_badges(row) = {
    let detail = row.detail
    let badges = row.badges
    let detail_end = if detail == () || detail == "" => [] else => [("detail", small_label_width(label_value_to_text(detail)) + 10.0, label_value_to_text(detail), (), ())]
    let badge_ends = if badges == () => [] else => map(badges, (badge) => {
        let badge_text = label_value_to_text(badge.text ?? "")
        let icon = badge.icon
        ("badge", small_label_width(badge_text) + (if icon == () => 0.0 else => 15.0) + 8.0, badge_text, icon, badge.color)
    })
    detail_end + col.reverse(badge_ends)
}

// A value as a label's text.
fn label_value_to_text(value) = if typeof(value) == "String" => value else => show(value)

// About how wide a small label is (the tree's quiet size): a digit's
// width a character, a little more for capitals.
fn small_label_width(label) = to_float(str.length(label)) * 6.4

// A token or a colour resolved by the theme, for a text's style.
fn text_color_from_theme(theme, color) = if typeof(color) == "String" && map_get(theme, color) != () => map_get(theme, color) else => color

// An icon's drawing at a size other than the row's, kept as `icon_drawing_in_row` keeps it.
fn icon_drawing_at_size(ctx, theme, name, y, color, size) = {
    let memo_key = "ic|" + name + "|" + show(y) + "|" + show(color) + "|" + to_string(size)
    let hit = read_layout_memo(ctx, memo_key)
    if hit != () && hit[0] == theme => hit[1] else => {
        let ops = map(icon_ops(name, 1.0, y, size, color), (op) => canvas_op_with_theme_colors(theme, op))
        store_layout_memo(ctx, memo_key, (theme, ops))
        ops
    }
}

// A tree's rows, flattened once for its roots and what is open: the
// window's memo keeps the last (a tree is placed every frame, and its
// roots are the same value frame to frame — equal without a walk).
fn flattened_tree_rows(ctx, gkey, roots, open) = {
    let memo_key = "tr|" + gkey
    let hit = read_layout_memo(ctx, memo_key)
    if hit != () && hit[0] == roots && hit[1] == open => hit[2] else => {
        let rows = tree_rows(roots, open)
        store_layout_memo(ctx, memo_key, (roots, open, rows))
        rows
    }
}

// An icon's drawing (lib/icons.ol) at `y` in a row, its colours resolved:
// kept in the window's memo by name, place, colour and theme.
fn icon_drawing_in_row(ctx, theme, name, y, color) = {
    let memo_key = "ic|" + name + "|" + show(y) + "|" + show(color)
    let hit = read_layout_memo(ctx, memo_key)
    if hit != () && hit[0] == theme => hit[1] else => {
        let ops = map(icon_ops(name, 1.0, y, 16, color), (op) => canvas_op_with_theme_colors(theme, op))
        store_layout_memo(ctx, memo_key, (theme, ops))
        ops
    }
}

fn place_split(theme, node, gkey, x, y, w, h, parent, px, py, index, ctx, path) = {
    let props = node.props
    let row = props.dir ?? "row" == "row"
    let kids = children_of(node)
    let bar = layout_number_to_float(props.bar ?? 8.0)
    let room = max(0.0, (if row => w else => h) - bar)
    let least = min(layout_number_to_float(props.min ?? 80), room / 2.0)
    // `size`: the first pane's pixels (a sidebar), else its share
    let first = split_first_pane_size(to_float(split_ratio_for_core(props)), least, room)
    let me = new_placement(gkey, parent, index, x, y, w, h, px, py, node, { role: "group", name: props.name }, false, path)
    let first_box = if row => (x, y, first, h) else => (x, y, w, first)
    // The divider takes `bar` of the space, and its target reaches over
    // the panes' edges to 24 pixels; it grabs the pointer before them, and
    // keeps its place between them for reading and Tab.
    let grab = 24.0
    let reach = (grab - bar) / 2.0
    let divider_box = if row => (x + first - reach, y, grab, h) else => (x, y + first - reach, w, grab)
    let second_box = if row => (x + first + bar, y, room - first, h) else => (x, y + first + bar, w, room - first)
    let first_placed = place(kids[0], first_box[0], first_box[1], first_box[2], first_box[3], gkey, x, y, 0, path + ".0", ctx)
    let percent = to_int(100.0 * first / max(1.0, room))
    let divider = new_placement(gkey + ":divider", gkey, 1, divider_box[0], divider_box[1], divider_box[2], divider_box[3], x, y, node,
                     { role: "separator", name: "Resize", value: to_string(percent) + "%", focusable: true, grab: true,
                        style: { focus_ring: theme.accent } }, true)
    let mid = if bar <= 1.0 => reach else => reach + bar / 2.0
    let line = new_placement(gkey + ":line", gkey + ":divider", 0, if row => divider_box[0] + mid else => divider_box[0], if row => divider_box[1] else => divider_box[1] + mid,
                      if row => 1.0 else => divider_box[2], if row => divider_box[3] else => 1.0, divider_box[0], divider_box[1], node, { role: "group", style: { bg: theme.hairline } }, false)
    let second_placed = place(kids[1], second_box[0], second_box[1], second_box[2], second_box[3], gkey, x, y, 2, path + ".1", ctx)
    { nodes: [me] + first_placed.nodes + [divider, line] + second_placed.nodes, problems: first_placed.problems + second_placed.problems,
       lifted: (first_placed.lifted ?? []) + (second_placed.lifted ?? []) }
}

// ── layers ───────────────────────────────────────────────────────────

// The page with its lifted layers placed over it: dialogs centred over a
// backdrop, popovers and menus under their anchors, toasts stacked at the
// bottom right. Each layer is a child of the window's root, after the
// page, so it paints on top; `layers` lists them, topmost last.
fn place_layers_over_page(page, W, H, ctx) = {
    let lifted = page.lifted ?? []
    if len(lifted) == 0 => map_set(page, "layers", []) else => {
        let root = if len(page.nodes) == 0 => () else => page.nodes[0].gkey
        // the boxes the layers are anchored under, found only for the keys
        // they name (a popover at a caret's `rect`, a dialog, a toast name none)
        let mut wanted = #{}
        for (lifted_node, _path) in lifted {
            let lifted_props = lifted_node.props
            let lifted_role = role_of(lifted_node)
            if (lifted_role == "popover" || lifted_role == "menu") && lifted_props.rect == () => { wanted = map_set(wanted, show_key(lifted_props.anchor), true) }
            else if lifted_role == "select_options" => { wanted = map_set(wanted, lifted_props.select, true) }
        }
        let mut anchors = #{}
        if map_len(wanted) > 0 => {
            for placed in page.nodes {
                if map_has_key(wanted, placed.gkey) => { anchors = map_set(anchors, placed.gkey, placed.abs) }
                let view_key = key_of(placed.node)
                if view_key != () && map_has_key(wanted, show_key(view_key)) && !map_has_key(anchors, show_key(view_key)) => { anchors = map_set(anchors, show_key(view_key), placed.abs) }
            }
        }
        // where a scroll region shows an anchor, not where it was laid out
        // (a help tag under a row scrolled down the Control Center)
        // (a help tag under a row scrolled down the Control Center); an
        // anchor its scroll region does not show holds no help tag
        let scrolled = filter(entries(ctx.scrolls ?? #{}), (key_and_value) => layout_number_to_float(key_and_value[1]) != 0.0)
        let mut unseen = #{}
        if map_len(anchors) > 0 => {
            let (shown, hidden) = anchor_boxes_as_shown(anchors, page.nodes, ctx.scrolls ?? #{})
            anchors = shown
            unseen = hidden
        }
        // the bands a help tag never covers (a status bar: `keep_clear`),
        // found only when a tag is lifted
        let tags = len(filter(lifted, (node_and_path) => role_of(node_and_path[0]) == "popover" && prop(node_and_path[0], "modal") == false)) > 0
        let clear = if !tags => [] else => map(filter(page.nodes, (placed) => prop(placed.node, "keep_clear") == true), (placed) => placed.abs)
        let mut nodes = page.nodes
        let mut layers = []
        let mut toast_y = H - 16.0
        // a layer may lift layers of its own (a select's list in a
        // dialog): they are placed after it, over it, anchored inside it
        let mut queue = lifted
        let mut layer_index = 0
        while layer_index < len(queue) {
            let (layer_node, layer_path) = queue[layer_index]
            let role = role_of(layer_node)
            let stack_index = 1000 + layer_index
            let placed_layer = if role == "dialog" => place_dialog(layer_node, layer_path, root, stack_index, W, H, ctx)
                else if role == "toast" => {
                    let toast = place_toast(layer_node, layer_path, root, stack_index, W, toast_y, ctx)
                    toast_y = toast_y - toast.height - 8.0
                    toast
                }
                else if role == "overlay" => place_overlay(layer_node, layer_path, root, stack_index, ctx)
                else => place_popover(layer_node, layer_path, root, stack_index, W, H, ctx, anchors, clear, unseen)
            nodes = nodes + placed_layer.nodes
            if len(placed_layer.nodes) > 0 => { layers = layers + [{ role: role, gkey: placed_layer.gkey, node: layer_node, modal: role != "toast" && role != "overlay" && prop(layer_node, "modal") != false }] }
            let inner = placed_layer.lifted ?? []
            // a later layer may be anchored inside this one (a help tag
            // under a row of a sheet), or a layer it lifts
            if len(inner) > 0 || layer_index + 1 < len(queue) => {
                let mut mine = #{}
                for placed in placed_layer.nodes {
                    mine = map_set(mine, placed.gkey, placed.abs)
                    let view_key = key_of(placed.node)
                    if view_key != () && !map_has_key(mine, show_key(view_key)) => { mine = map_set(mine, show_key(view_key), placed.abs) }
                }
                let (shown, hidden) = if len(scrolled) > 0 => anchor_boxes_as_shown(mine, placed_layer.nodes, ctx.scrolls) else => (mine, #{})
                for key_and_value in entries(shown) { anchors = map_set(anchors, key_and_value[0], key_and_value[1]) }
                for key in map_keys(hidden) { unseen = map_set(unseen, key, true) }
            }
            if len(inner) > 0 => { queue = queue + inner }
            layer_index = layer_index + 1
        }
        #{ ...page, "nodes": nodes, "layers": layers }
    }
}

fn layer_box_style(theme, role) = {
    let box = { bg: theme.raised, border: theme.border, border_width: 1,
               radius: if role == "dialog" => 10 else => 8, clip: true }
    // a popover, a menu and a help tag float as the Mac's do, over a soft
    // shadow (the engine's own: a Gaussian of their shape); none where
    // transparency is reduced or contrast raised (they draw edges)
    let lifted = if role == "dialog" || !theme_allows_shadows(theme) => box else => map_set(box, "shadow", { color: theme.shadow, blur: 16, y: 4 })
    // and over a material, as the Mac's popovers and sheets are: what is
    // under them blurred through their surface, a touch translucent
    if !ENGINE_DRAWS_MATERIALS || !theme_allows_shadows(theme) || typeof(theme.raised) != "String" || str.length(theme.raised) != 7 => lifted
    else => #{ ...lifted, "bg": theme.raised + "eb", "material": (if role == "dialog" => "sheet" else => "popover") }
}

// Shadows are the engine's (`shadow`, an analytic Gaussian) on an engine
// that draws them (`gui.platform().shadow`); else a sheet's are rings.
let ENGINE_DRAWS_SHADOWS = gui.platform().shadow == true
// an engine that draws materials (`gui.platform().material`)
let ENGINE_DRAWS_MATERIALS = gui.platform().material == true
fn theme_allows_shadows(theme) = ENGINE_DRAWS_SHADOWS && theme.solid != true && theme.contrast != true

// How a layer comes and goes, on an engine with transitions (SPEC §7), as
// the Mac's do: a popover fades in growing a touch, a help tag fades, a
// dialog settles in, a menu shows at once and fades as it closes. The
// layer's own `transition` instead, when it says one. Short, and nothing
// eases while it is open (`animate` none); reduced motion and a headless
// window draw them still.
fn layer_transition(style, node, role, tag = false) = {
    if !ENGINE_HAS_TRANSITIONS => return style
    let own = prop(node, "style").transition
    let transition = own ?? (if role == "dialog" => { curve: "spring", duration: 240, animate: [], enter: { opacity: 0, scale: 0.96 }, exit: { opacity: 0, scale: 0.98 } }
        else if role == "backdrop" => { curve: "ease_out", duration: 200, animate: [], enter: { opacity: 0 }, exit: { opacity: 0 } }
        else if role == "popover" && tag => { curve: "ease_out", duration: 120, animate: [], enter: { opacity: 0 }, exit: { opacity: 0 } }
        else if role == "popover" => { curve: "ease_out", duration: 160, animate: [], enter: { opacity: 0, scale: 0.97 }, exit: { opacity: 0 } }
        else => { curve: "ease_out", duration: 150, animate: [], exit: { opacity: 0 } })
    map_set(style ?? #{}, "transition", transition)
}

fn place_dialog(node, path, root, stack_index, W, H, ctx) = {
    let theme = ctx.theme
    let props = node.props
    let kids = children_of(node)
    let body = if len(kids) > 0 => kids[0] else => ()
    let actions = skip(kids, 1)
    // a small window (or the text at 200%) narrows the margins; a dialog
    // taller than the room scrolls, and the focus brings its buttons in
    let margin = if W < 360.0 || H < 300.0 => 8.0 else => 24.0
    let dialog_w = min(layout_number_to_float(props.width ?? 420), max(0.0, W - 2.0 * margin))
    let pad = if props.pad != () => layout_number_to_float(props.pad) else if margin < 24.0 => 16.0 else => 24.0
    let title = props.title ?? ""
    // the buttons side by side at the end, or stacked when they do not fit
    let row_ = { role: "group", key: (), props: { dir: "row", gap: 8, justify: "end" }, children: actions }
    let fits = len(actions) == 0 || measure(row_, 100000.0, ctx, path + ".a")[0] <= dialog_w - 2.0 * pad
    let content = { role: "group", key: (), props: { dir: "column", gap: props.gap ?? 16, pad: pad }, children: filter([
        // a dialog with no title (a palette) draws no heading; it still says its name
        if title == "" => () else => { role: "heading", key: (), props: { text: title, level: 2 }, children: [] },
        body,
        if len(actions) == 0 => () else if fits => row_ else => { role: "group", key: (), props: { dir: "column", gap: 8 }, children: actions }
    ], (c) => c != ()) }
    let (content_w, content_h) = measure(content, dialog_w, ctx, path + ".c")
    let dialog_h = min(content_h, max(0.0, H - 2.0 * margin))
    let dialog_x = (W - dialog_w) / 2.0
    let dialog_y = if props.placement == "top" => max(margin, min(H * 0.14, H - dialog_h - margin)) else => max(margin, (H - dialog_h) / 2.5)
    let gkey = engine_key_of_node(node, path)
    let backdrop = new_placement(gkey + ":backdrop", root, stack_index, 0.0, 0.0, W, H, 0.0, 0.0, node,
                          { role: "group", style: layer_transition({ bg: if theme.solid == true => "#18181b99" else => "#18181b59" }, node, "backdrop") }, false)
    // `radius`: the sheet's corners (10 by default); `shadow: true`: a soft
    // shadow under it, rings of the theme's shadow colour widening and
    // fading below the box (none under Increase Contrast, which draws edges)
    let radius = layout_number_to_float(props.radius ?? 10)
    let shadow_color = show(theme.shadow ?? "#00000024")
    let shadow_alpha = if str.length(shadow_color) == 9 => to_float(canvas_hex_pair_to_int(str.substring(shadow_color, 7, 9))) else => 36.0
    let shadow = if props.shadow != true || theme.solid == true || ENGINE_DRAWS_SHADOWS => [] else => map(range(0, 6), (i) => {
        let spread = to_float(i + 1) * 4.0
        let alpha = to_int(shadow_alpha * [0.16, 0.12, 0.09, 0.06, 0.04, 0.02][i] + 0.5)
        new_placement(gkey + ":shadow" + to_string(i), root, stack_index, dialog_x - spread, dialog_y - spread * 0.4, dialog_w + 2.0 * spread, dialog_h + 2.0 * spread, 0.0, 0.0, node,
               { role: "group", style: layer_transition({ bg: str.substring(shadow_color, 0, 7) + int_to_hex_pair(clamp(alpha, 0, 255)), radius: radius + spread }, node, "dialog") }, false)
    })
    // on an engine that draws shadows: one, a sheet's (large and soft, off
    // its bottom edge)
    let box = map_set(layer_box_style(theme, "dialog"), "radius", radius)
    let look = if props.shadow == true && theme_allows_shadows(theme) => map_set(box, "shadow", { color: theme.shadow, blur: 40, y: 12 }) else => box
    let me = new_placement(gkey, root, stack_index + 1, dialog_x, dialog_y, dialog_w, dialog_h, 0.0, 0.0, node,
                    { role: "dialog", name: if title == "" => props.name else => title, modal: true, scroll: true, style: layer_transition(look, node, "dialog") }, false, path)
    let placed = place_layer_content(content, dialog_x, dialog_y, dialog_w, max(dialog_h, content_h), gkey, path + ".c", ctx)
    { nodes: [backdrop] + shadow + [me] + placed.nodes, gkey: gkey, lifted: placed.lifted ?? [] }
}

// The anchors' boxes where they show: each moved up by what the scroll
// regions above it (among `nodes`, the placements it was laid out in)
// have scrolled. Answers `(shown, unseen)`: `unseen` the anchors wholly
// outside a scroll region above them (scrolled past, or laid out below
// its end).
fn anchor_boxes_as_shown(anchors, nodes, scrolls) = {
    let mut parent = #{}
    let mut gkey_by_view_key = #{}
    let mut box = #{}
    for placed in nodes {
        parent = map_set(parent, placed.gkey, placed.parent)
        if placed.op.scroll == true => { box = map_set(box, placed.gkey, placed.abs) }
        let view_key = key_of(placed.node)
        if view_key != () => { gkey_by_view_key = map_set(gkey_by_view_key, show_key(view_key), placed.gkey) }
    }
    let mut out = #{}
    let mut unseen = #{}
    for key_and_box in entries(anchors) {
        let anchor_box = key_and_box[1]
        let mut at = if map_has_key(parent, key_and_box[0]) => map_get(parent, key_and_box[0]) else => map_get(parent, map_get(gkey_by_view_key, key_and_box[0]))
        // the regions above, nearest first: each one's own scroll
        let mut chain = []
        let mut hops = 0
        while at != () && hops < 64 {
            chain = chain + [at]
            at = map_get(parent, at)
            hops = hops + 1
        }
        let offsets = map(chain, (region) => layout_number_to_float(map_get_or(scrolls, region, 0.0)))
        let scrolled = fold(offsets, 0.0, (total, offset) => total + offset)
        let shown_y = anchor_box[1] - scrolled
        // a region's box shows moved by the regions above it
        let mut above = scrolled
        let mut hidden = false
        for (i, region) in enumerate(chain) {
            above = above - offsets[i]
            let region_box = map_get(box, region)
            if region_box != () && !hidden => {
                let region_y = region_box[1] - above
                if shown_y + anchor_box[3] <= region_y || shown_y >= region_y + region_box[3] || anchor_box[0] + anchor_box[2] <= region_box[0] || anchor_box[0] >= region_box[0] + region_box[2] => { hidden = true }
            }
        }
        out = map_set(out, key_and_box[0], if scrolled == 0.0 => anchor_box else => (anchor_box[0], shown_y, anchor_box[2], anchor_box[3]))
        if hidden => { unseen = map_set(unseen, key_and_box[0], true) }
    }
    (out, unseen)
}

// `(x, y, w, h)` as floats.
fn layout_rect_to_floats(rect) = (layout_number_to_float(rect[0]), layout_number_to_float(rect[1]), layout_number_to_float(rect[2]), layout_number_to_float(rect[3]))

// The room a help tag may take around anchor `anchor`: `(top, bottom)` of
// the window less its edges and the bands kept clear (`clear`: a status
// bar's box) that do not hold the anchor — a band below the anchor ends
// the room there, one above starts it under it.
fn help_tag_room(anchor, W, H, clear) = {
    let mid = anchor[1] + anchor[3] / 2.0
    fold(clear, (8.0, H - 8.0), (room, band) => {
        let (band_x, band_y, band_w, band_h) = layout_rect_to_floats(band)
        if mid >= band_y && mid <= band_y + band_h => room
        else if band_y + band_h / 2.0 > mid => (room[0], min(room[1], band_y - 4.0))
        else => (max(room[0], band_y + band_h + 4.0), room[1])
    })
}

// Where a help tag `tag_w` × `tag_h` goes about anchor `anchor` within `(top,
// bottom)`: below it when it fits, else above, else beside it (right,
// then left) as high as the room allows, else on the larger side, cut
// to the room (it scrolls) — never over the anchor, the edges or a band
// kept clear. `(x, y, h)`.
fn help_tag_position(anchor, tag_w, tag_h, W, room) = {
    let (top, bottom) = room
    let below_y = anchor[1] + anchor[3] + 4.0
    let room_below = bottom - below_y
    let room_above = anchor[1] - 4.0 - top
    let x_under = clamp(anchor[0], 8.0, max(8.0, W - tag_w - 8.0))
    let side_y = clamp(anchor[1], top, max(top, bottom - tag_h))
    if tag_h <= room_below => (x_under, below_y, tag_h)
    else if tag_h <= room_above => (x_under, anchor[1] - 4.0 - tag_h, tag_h)
    else if tag_h <= bottom - top && anchor[0] + anchor[2] + 4.0 + tag_w <= W - 8.0 => (anchor[0] + anchor[2] + 4.0, side_y, tag_h)
    else if tag_h <= bottom - top && anchor[0] - 4.0 - tag_w >= 8.0 => (anchor[0] - 4.0 - tag_w, side_y, tag_h)
    else if room_above > room_below => (x_under, top, max(0.0, room_above))
    else => (x_under, below_y, max(0.0, room_below))
}

fn place_popover(node, path, root, stack_index, W, H, ctx, anchors, clear = [], unseen = #{}) = {
    let theme = ctx.theme
    let role = role_of(node)
    let props = node.props
    let gkey = engine_key_of_node(node, path)
    let anchor_key = if role == "select_options" => props.select else => show_key(props.anchor)
    // a help tag whose anchor is not laid out, or not shown by its scroll
    // region, is not drawn (never left at the window's middle)
    if role == "popover" && props.modal == false && props.over != true && props.rect == () && (!map_has_key(anchors, anchor_key) || map_has_key(unseen, anchor_key)) => return { nodes: [], gkey: gkey, lifted: [] }
    // `rect`: a rect in the window (a caret's) instead of a node's box
    let anchor_box = if props.rect != () => layout_rect_to_floats(props.rect) else => map_get_or(anchors, anchor_key, (W / 2.0, H / 3.0, 0.0, 0.0))
    let modal = props.modal != false
    let content = if role == "popover" => children_of(node)[0]
        else => menu_items_column(theme, node, gkey)
    // `over`: on its anchor (an inline field over a row: from `inset` in
    // from its left to its right end, its top on the anchor's)
    let over = props.over == true
    let inset = if over => layout_number_to_float(props.inset ?? 0) else => 0.0
    let popover_w0 = if over => max(24.0, anchor_box[2] - inset) else => layout_number_to_float(map_get_or(props, "width", max(anchor_box[2], measure(content, W, ctx, path + ".c")[0])))
    let popover_w = if over => min(popover_w0, max(0.0, W - anchor_box[0] - inset)) else => min(max(popover_w0, 160.0), max(0.0, W - 16.0))
    let (content_w, content_h0) = measure(content, popover_w, ctx, path + ".c")
    // `max_height`: no taller (what is past it scrolls inside)
    let content_h = if props.max_height == () => content_h0 else => min(content_h0, layout_number_to_float(props.max_height))
    // a help tag (a popover that is not modal): inside the window, off its
    // anchor and the bands kept clear, flipped above or beside it
    let tag = role == "popover" && !modal && !over
    let placed = if tag => help_tag_position(anchor_box, popover_w, content_h, W, help_tag_room(anchor_box, W, H, clear)) else => ()
    // below the anchor, or above it when there is more room there; never
    // past the window (a long menu scrolls). The anchor's box is held to
    // the window first: one a scroll or a resize left below or above it
    // still has its popover inside the window.
    let anchor_top = clamp(anchor_box[1], 4.0, max(4.0, H - 4.0))
    let anchor_bottom = clamp(anchor_box[1] + anchor_box[3], 4.0, max(4.0, H - 4.0))
    let room_below = H - (anchor_bottom + 4.0) - 8.0
    let room_above = anchor_top - 4.0 - 8.0
    let up = !over && content_h > room_below && room_above > room_below
    let popover_h0 = if placed != () => placed[2] else if over => content_h else => max(0.0, min(content_h, if up => room_above else => room_below))
    let below0 = if placed != () => placed[1] else if over => anchor_box[1] + max(0.0, (anchor_box[3] - content_h) / 2.0) else if up => anchor_top - 4.0 - popover_h0 else => max(8.0, min(anchor_bottom + 4.0, H - popover_h0 - 8.0))
    let popover_x = if placed != () => placed[0] else if over => anchor_box[0] + inset else => clamp(anchor_box[0], 8.0, max(8.0, W - popover_w - 8.0))
    let laid0 = place(content, popover_x, below0, popover_w, max(popover_h0, content_h0), gkey, popover_x, below0, 0, path + ".c", ctx)
    // one that scrolls ends where a row of its content ends, never through
    // one (above its anchor, it keeps its edge on the anchor)
    let popover_h = if placed == () && !over && content_h0 > popover_h0 + 0.5 => last_row_end_within(laid0.nodes, gkey, below0, popover_h0) else => popover_h0
    let below = if up && popover_h < popover_h0 => below0 + (popover_h0 - popover_h) else => below0
    let me = new_placement(gkey, root, stack_index, popover_x, below, popover_w, popover_h, 0.0, 0.0, node,
                    { role: if role == "popover" && !modal => "list" else if role == "popover" => "dialog" else => "menu", name: props.name, modal: modal,
                       scroll: !over, style: if over => { radius: 6, clip: true } else => layer_transition(layer_box_style(theme, role), node, role, tag) }, false, path)
    let laid = if below == below0 => laid0 else => place(content, popover_x, below, popover_w, max(popover_h, content_h0), gkey, popover_x, below, 0, path + ".c", ctx)
    // a help tag (`pass`) is never under the pointer: a press where it
    // shows goes to what it covers (it is said all the same)
    let nodes = if tag && props.pass == true => map([me] + laid.nodes, placement_passing_pointer) else => [me] + laid.nodes
    { nodes: nodes, gkey: gkey, lifted: laid.lifted ?? [] }
}

// Where a layer `h` high at `top` that scrolls its content (`nodes`,
// placed under the layer `layer`) ends: the lowest end of a row of the
// content (its root's children, or its one child's) inside `h`, or `h`
// when none ends past half of it.
fn last_row_end_within(nodes, layer, top, h) = {
    let root = first(filter(nodes, (placed) => placed.parent == layer))
    if root == () => return h
    let kids0 = filter(nodes, (placed) => placed.parent == root.gkey)
    let kids = if len(kids0) == 1 => filter(nodes, (placed) => placed.parent == kids0[0].gkey) else => kids0
    let ends = filter(map(kids, (placed) => placed.abs[1] + placed.abs[3] - top), (row_end) => row_end <= h + 0.5 && row_end >= h * 0.5)
    if len(ends) == 0 => h else => min(h, fold(ends, 0.0, (lowest, row_end) => max(lowest, row_end)))
}

// A placement the pointer passes through: drawn and said, never under it.
fn placement_passing_pointer(placed) = placed |> map_set("op", map_set(placed.op ?? #{}, "inert", true)) |> map_set("gop", if placed.gop == () => () else => map_set(placed.gop, "inert", true))

// A menu's items, or an open select's options, as a column of menu items.
fn menu_items_column(theme, node, gkey) = {
    let props = node.props
    let is_select = role_of(node) == "select_options"
    let items = if is_select => map(props.options ?? [], (o) => { label: o }) else => props.items ?? []
    let at = props.at
    let rows = map(enumerate(items), (pair) => {
        let (i, item) = pair
        if item == "separator" => { role: "separator", key: (), props: { height: 1 }, children: [] }
        else => { role: "menuitem", key: gkey + ":" + to_string(i),
                   props: { label: show_cell(item.label), disabled: item.disabled == true,
                               selected: is_select && i == at, item: i, of: gkey, height: 32 }, children: [] }
    })
    { role: "group", key: (), props: { dir: "column", pad: (4, 4, 4, 4) }, children: rows }
}

// What an overlay's placements are: drawn, never under the pointer,
// never said, never focused.
fn placement_made_inert(placed) = {
    let op = #{ ...placed.op, "inert": true, "decorative": true, "focusable": false }
    let gop = #{ ...placed.gop, "inert": true, "decorative": true, "focusable": false }
    placed |> map_set("op", op) |> map_set("gop", gop) |> map_set("focusable", false)
}

// An overlay (lib/dnd.ol: a dragged node's picture, a drop target's
// outline): its child at the window's `(x, y)`, `width` wide and
// `height` high (its own height when not given), over everything.
fn place_overlay(node, path, root, stack_index, ctx) = {
    let props = node.props
    let x = layout_number_to_float(props.x ?? 0)
    let y = layout_number_to_float(props.y ?? 0)
    let w = layout_number_to_float(props.width ?? 200)
    let kids = children_of(node)
    let child = if len(kids) == 0 => () else => kids[0]
    let h = if props.height != () => layout_number_to_float(props.height) else if child == () => 0.0 else => measure(child, w, ctx, path + ".c")[1]
    let gkey = engine_key_of_node(node, path)
    let say = props.say
    // an announcement: a status assistive output says, drawn as nothing
    if say != () => { nodes: [new_placement(gkey, root, stack_index, x, y, w, h, 0.0, 0.0, node,
                                        { role: if props.urgent == true => "alert" else => "status", name: say, live: if props.urgent == true => "assertive" else => "polite", inert: true }, false, path)], gkey: gkey }
    else => {
        let me = new_placement(gkey, root, stack_index, x, y, w, h, 0.0, 0.0, node, { role: "group" }, false, path)
        let placed = if child == () => { nodes: [] } else => place(child, x, y, w, h, gkey, x, y, 0, path + ".c", ctx)
        { nodes: map([me] + placed.nodes, (r) => placement_made_inert(r)), gkey: gkey }
    }
}

fn place_toast(node, path, root, stack_index, W, bottom, ctx) = {
    let theme = ctx.theme
    let props = node.props
    let gkey = engine_key_of_node(node, path)
    let text_ = props.text ?? ""
    let measured = gui.measure(text_, { size: theme.body }, { width: 320.0 })
    let toast_w = min(measured.width + 32.0, max(0.0, W - 32.0))
    let toast_h = measured.height + 20.0
    let level = props.level
    let bg = if level == "danger" => theme.danger else if level == "warn" => theme.warn else => theme.fg
    let me = new_placement(gkey, root, stack_index, W - toast_w - 16.0, bottom - toast_h, toast_w, toast_h, 0.0, 0.0, node,
                    { role: "status", text: text_, live: "polite",
                       // the window's own background colour on the inverted (or
                       // severity) fill: legible in every set
                       style: { bg: bg, color: theme.bg, radius: 8, pad: (10, 16, 10, 16), size: theme.body, wrap: true } }, false, path)
    { nodes: [me], gkey: gkey, height: toast_h }
}

/// The placements that take focus, in tab order.
share fn focus_order(frame) = filter(frame.nodes, (n) => n.focusable)

/// The placement with engine key `gkey`, or `()`.
share fn placement(frame, gkey) = {
    let hits = filter(frame.nodes, (n) => n.gkey == gkey)
    first(hits)
}

// ── right to left ────────────────────────────────────────────────────

// A text's alignment mirrored: what began at the left begins at the right.
fn mirrored_text_align(align) = if align == () || align == "start" || align == "left" => "right" else if align == "end" || align == "right" => "left" else => align

fn engine_op_mirrored(op) = {
    let style = op.style
    if style == () || (op.text == () && op.edit == ()) => op else => map_set(op, "style", map_set(style, "align", mirrored_text_align(style.align)))
}

/// A frame laid out left to right, mirrored for a right-to-left window
/// `width` wide: every box flipped within its parent, text aligned from
/// the right. A canvas's drawing is not mirrored (a chart's axis keeps
/// its direction).
share fn mirror_frame(frame, width) = {
    let nodes = frame.nodes
    let widths = fold(nodes, #{}, (widths_so_far, placed) => map_set(widths_so_far, placed.gkey, placed.rel[2]))
    map_set(frame, "nodes", map(nodes, (placed) => {
        let (rel_x, rel_y, rel_w, rel_h) = placed.rel
        let parent_w = if placed.parent == () => width else => map_get_or(widths, placed.parent, width)
        let rel = (parent_w - rel_x - rel_w, rel_y, rel_w, rel_h)
        let (abs_x, abs_y, abs_w, abs_h) = placed.abs
        map_merge(placed, { rel: rel, abs: (width - abs_x - abs_w, abs_y, abs_w, abs_h), op: engine_op_mirrored(placed.op),
                        gop: engine_op_mirrored(map_set(placed.gop, "box", rel)) })
    }))
}

/// A frame whose focusable nodes ring in `color` (the theme's accent)
/// where they say nothing of their own: the engine's default ring is one
/// blue, whatever the theme.
share fn ring_frame(frame, color) = map_set(frame, "nodes", map(frame.nodes, (placed) => {
    if placed.focusable != true => placed else => {
        let style = placed.gop.style ?? #{}
        if map_has_key(style, "focus_ring") => placed else => {
            let ringed = map_set(style, "focus_ring", color)
            #{ ...placed, "gop": map_set(placed.gop, "style", ringed), "op": map_set(placed.op, "style", ringed) }
        }
    }
}))

// ── the flat layout: arrays in, boxes out (lib/flex.ol) ──────────────
//
// Three steps a frame. The engine reads the view into the core's arrays
// (`gui.flatten`: props, leaf sizes, text measured); the core's passes
// (lib/flex.ol, olang's native tier) compute every box; the engine makes
// the boxes placements (`gui.flat_emit`) for groups, regions, splits,
// and the leaves in "placed", and `place_leaf` places the rest. The
// rules the engine follows are Loom's, handed over in a spec.

// The roles that fill their parent's main axis when they say nothing.
let MAIN_AXIS_FILLING_ROLES = ["list", "table", "region", "split", "log", "tree"]

// The leaves the engine places (the rest read the context, or are rare).
let ENGINE_PLACED_LEAF_ROLES = ["text", "heading", "button", "separator"]

// The spec the engine lays out by, for theme `theme`.
fn flat_layout_spec(theme) = {
    fields: (FLEX_INTS_PER_NODE, FLEX_FLOATS_PER_NODE), theme: theme, lifted: LAYER_ROLES, fills: MAIN_AXIS_FILLING_ROLES, ctx: CONTEXT_READING_ROLES, shrinks: SHRINKABLE_ROLES,
    placed: ENGINE_PLACED_LEAF_ROLES, leaves: LEAF_NATURAL_SIZES, heading: [heading_size(1), heading_size(2), heading_size(3), heading_size(4)],
    label: control_label_style(theme),
    looks: { button: button_look(theme, false, false), button_primary: button_look(theme, true, false),
                button_disabled: button_look(theme, false, true), separator: { bg: theme.hairline } }
}

// A view with every `memo` node built (the engine cannot call a build).
fn expand_all_memo_nodes(node) = {
    let expanded = expand_memo_node(node)
    let children = children_of(expanded)
    if len(children) == 0 => expanded else => map_set(expanded, "children", map(children, (c) => if c == () => () else => expand_all_memo_nodes(c)))
}

/// The core's arrays for a view (for tools and tests of the core).
share fn flat_arrays(theme, root) = {
    let flattened = gui.flatten(root, flat_layout_spec(theme), ())
    flattened ?? gui.flatten(expand_all_memo_nodes(root), flat_layout_spec(theme), ())
}

// A node's own role, key, and props are another's (its children are
// compared as nodes of their own): the engine's `own_eq`. Props holding
// a function have no equality, and differ.
fn is_node_own_same(a, b) = role_of(a) == role_of(b) && are_memo_keys_equal(a.key, b.key) && are_memo_keys_equal(a.props, b.props)

// A subtree this large or smaller is compared whole with last frame's
// (one comparison, at once when it is the same value: a `memo`'s node);
// a larger one node by node, so a large subtree that changed deep inside
// is not walked again at every level above the change.
let WHOLE_COMPARE_MAX_NODES = 400

// What last frame placed that this frame keeps, when the view changed
// shape (a node came or went, so the arrays no longer line up by index):
// a node is kept when last frame had its key (its engine key: keys are
// unique in a window) and it is placed as it was — its own role, key and
// props the same, not placed every frame, the same kind and number of
// children, the same box and index under a parent with the same key and
// origin, and the same layers lifted. Answers `(keep, out)`: `keep` marks
// (1) each node kept, and `out` holds, at its index now, what it was
// placed as (`gui.flat_emit`'s `prev`), its path the one it has now. A
// cell scrolled into a notebook moves every cell after it along its
// column, and the cells keep their placements.
fn keep_keyed_placements(flat, I, geo, prev, old, slots) = {
    let prev_flat = prev.flat
    let prev_out = prev.out
    let arrays = gui.flat_arrays(prev_flat.id)
    if arrays == () || prev_out == () => return ((), ())
    let (OI, _of, okids) = arrays
    let (_ni, _nf, kids) = gui.flat_arrays(flat.id)
    let node_count = flat.n
    let old_node_count = prev_flat.n
    let gkeys = flat.gkeys
    let old_gkeys = prev_out.gkeys
    let mut index_then = #{}
    for then_index in 0..old_node_count { index_then = map_set(index_then, old_gkeys[then_index], then_index) }
    let ends = subtree_ends(node_count, I, kids, col.filled(slots, 0))
    let oends = subtree_ends(old_node_count, OI, okids, col.filled(max(old_node_count, 20), 0))
    let nodes = flat.nodes
    let paths = flat.paths
    let index = flat.index
    let glifts = flat.glifts
    let onodes = prev_flat.nodes
    let opaths = prev_flat.paths
    let oindex = prev_flat.index
    let oglifts = prev_flat.glifts
    // the subtrees that are what they were, at the same paths: judged by
    // the core in one pass, their placements taken as slices
    let mut run_now = []
    let mut run_then = []
    let mut run_size = []
    let mut run_ok = []
    // the nodes judged one by one, and kept: (index now, index then)
    let mut same_now = []
    let mut same_then = []
    let mut i = 0
    while i < node_count {
        let then_start = map_get(index_then, gkeys[i])
        let size = ends[i] - i
        // moved on the page: what it holds moved with it, and none of it is
        // kept (rarely a child stays put as its parent moves: laid out again)
        let shifted = then_start != () && (geo[i * 4] != old[then_start * 4] || geo[i * 4 + 1] != old[then_start * 4 + 1])
        // the whole subtree alike: each node in it is its own role, key and
        // props at the same offset in last frame's, and at the same path
        // its index among its siblings, its key and its layers too
        let whole = !shifted && then_start != () && size > 1 && size <= WHOLE_COMPARE_MAX_NODES && oends[then_start] - then_start == size && are_memo_keys_equal(nodes[i], onodes[then_start])
        let moved = then_start == () || paths[i] != opaths[then_start]
        let run = whole && !moved
        if run => {
            // what the arrays do not say of its first: its parent's key, its index
            let parent_now = I[i * FLEX_INTS_PER_NODE + FLEX_INT_PARENT]
            let parent_then = OI[then_start * FLEX_INTS_PER_NODE + FLEX_INT_PARENT]
            let first_ok = (if parent_now < 0 => parent_then < 0 else => parent_then >= 0 && gkeys[parent_now] == old_gkeys[parent_then]) && index[i] == oindex[then_start]
            run_now = run_now + [i]
            run_then = run_then + [then_start]
            run_size = run_size + [size]
            run_ok = run_ok + [if first_ok => 1 else => 0]
        }
        let count = if run || shifted => 0 else if whole => size else => 1
        for step in 0..count {
            let now_index = i + step
            let then_index = if step == 0 => then_start else => then_start + step
            let inner = whole && step > 0
            let parent_now = I[now_index * FLEX_INTS_PER_NODE + FLEX_INT_PARENT]
            let parent_then = if then_index == () => -1 else => OI[then_index * FLEX_INTS_PER_NODE + FLEX_INT_PARENT]
            let same = then_index != () && I[now_index * FLEX_INTS_PER_NODE + FLEX_INT_PLACED_EVERY_FRAME] == 0
                && OI[then_index * FLEX_INTS_PER_NODE + FLEX_INT_KIND] == I[now_index * FLEX_INTS_PER_NODE + FLEX_INT_KIND] && OI[then_index * FLEX_INTS_PER_NODE + FLEX_INT_CHILD_COUNT] == I[now_index * FLEX_INTS_PER_NODE + FLEX_INT_CHILD_COUNT]
                && geo[now_index * 4] == old[then_index * 4] && geo[now_index * 4 + 1] == old[then_index * 4 + 1] && geo[now_index * 4 + 2] == old[then_index * 4 + 2] && geo[now_index * 4 + 3] == old[then_index * 4 + 3]
                && (if parent_now < 0 => parent_then < 0 else => parent_then >= 0 && geo[parent_now * 4] == old[parent_then * 4] && geo[parent_now * 4 + 1] == old[parent_then * 4 + 1])
                && (if inner => gkeys[now_index] == old_gkeys[then_index] && gkeys[parent_now] == old_gkeys[parent_then] else => (parent_now < 0 || gkeys[parent_now] == old_gkeys[parent_then]) && index[now_index] == oindex[then_index] && is_node_own_same(nodes[now_index], onodes[then_index]))
                && ((len(glifts[now_index]) == 0 && len(oglifts[then_index]) == 0) || are_memo_keys_equal(glifts[now_index], oglifts[then_index]))
            if same => {
                same_now = same_now + [now_index]
                same_then = same_then + [then_index]
            }
        }
        i = i + (if run || shifted => size else => count)
    }
    if len(run_now) == 0 && len(same_now) == 0 => return ((), ())
    let runs = len(run_now)
    let pad = (xs) => if len(xs) > 64 => xs else => xs + col.filled(65 - len(xs), 0)
    let keep0 = if runs == 0 => col.filled(slots, 0) else => kept_runs(runs, pad(run_now), pad(run_then), pad(run_size), pad(run_ok), I, OI, geo, old, col.filled(slots, 0))
    let mut keep = keep0
    let orecs = prev_out.recs
    let oprobs = prev_out.probs
    let olifts = prev_out.lifts
    let mut recs = paths
    let mut probs = paths
    let mut lifts = paths
    // the runs' placements: one slice for each stretch of runs that moved
    // by as much in the arrays (a node came or went before them)
    let mut run_index = 0
    while run_index < runs {
        let delta = run_now[run_index] - run_then[run_index]
        let mut run_end = run_index
        while run_end + 1 < runs && run_now[run_end + 1] - run_then[run_end + 1] == delta { run_end = run_end + 1 }
        let slice_start = run_now[run_index]
        let slice_end = run_now[run_end] + run_size[run_end]
        recs = col.splice(recs, slice_start, slice_end - slice_start, col.slice(orecs, slice_start - delta, slice_end - delta))
        probs = col.splice(probs, slice_start, slice_end - slice_start, col.slice(oprobs, slice_start - delta, slice_end - delta))
        lifts = col.splice(lifts, slice_start, slice_end - slice_start, col.slice(olifts, slice_start - delta, slice_end - delta))
        run_index = run_end + 1
    }
    for q in 0..len(same_now) {
        let now_index = same_now[q]
        let then_index = same_then[q]
        keep = col.set(keep, now_index, 1)
        let old_placements = orecs[then_index]
        // a node's own placement (the first) says its path
        recs = col.set(recs, now_index, if len(old_placements) == 0 || paths[now_index] == opaths[then_index] => old_placements else => col.set(old_placements, 0, map_set(old_placements[0], "path", paths[now_index])))
        probs = col.set(probs, now_index, oprobs[then_index])
        lifts = col.set(lifts, now_index, olifts[then_index])
    }
    (keep, { recs: recs, gkeys: gkeys, probs: probs, lifts: lifts })
}

// The flat layout of the page. Last frame's arrays, boxes, and
// placements are kept in the memo under "flat": the engine marks the
// nodes that changed, `kept_boxes` those that also kept their box, and
// those take last frame's placements.
fn layout_page_flat(root, width, height, ctx, base = ()) = {
    // the core's passes take the room as Float
    let W = layout_number_to_float(width)
    let H = layout_number_to_float(height)
    let theme = ctx.theme
    let prev0 = ctx.flat
    let prev = if prev0 == () => () else if prev0.theme != theme => () else => prev0
    let spec = if prev == () => flat_layout_spec(theme) else => prev.spec
    let last = prev.flat
    let flattened = gui.flatten(root, spec, last, base)
    let flat = flattened ?? gui.flatten(expand_all_memo_nodes(root), spec, last, base)
    let node_count = flat.n
    let id = flat.id
    // the arrays stay in the engine; in the VM they arrive typed, sharing
    // the engine's memory (a copy or a boxed list would cost more than the
    // passes)
    let (I, F, kids) = gui.flat_arrays(id)
    let nodes = flat.nodes
    // at least 20 slots: a list of 64 numbers or fewer crosses into the
    // VM boxed, a longer one typed, and the passes keep one compiled form
    let slots = max(node_count, 20)
    let changed = flat.changed
    let old = if prev.flat == () => () else => gui.flat_geo(prev.id)
    // The same shape as last frame: each pass starts from last frame's
    // answer and visits only what the changed nodes reach (their own
    // entries, the offers, natural sizes and boxes that moved), so a
    // subtree whose room and contents are the same is not visited; a
    // wrapping text is measured again only when it changed or its width
    // did. Another shape: every node, from nothing.
    let from = changed != () && old != () && prev.nw != ()
    let zeros = col.filled(slots, 0.0)
    let marks = if from => dirty_marks(node_count, I, changed, col.filled(slots, 0)) else => col.filled(slots, 1)
    let offered_before = if from => prev.off else => zeros
    let natural_w_before = if from => prev.nw else => zeros
    let wrap_h_before = if from => prev.wh else => zeros
    let natural_h_before = if from => prev.nh else => zeros
    let offered = offered_widths_from(node_count, I, F, kids, W, offered_before, marks)
    let natural_w = natural_widths_from(node_count, I, F, kids, offered, offered_before, natural_w_before, marks)
    let geo1 = if from => place_axis_from(node_count, I, F, kids, natural_w, natural_w_before, W, old, old, 0, marks)
        else => place_axis_from(node_count, I, F, kids, natural_w, natural_w, W, col.filled(slots * 4, 0.0), zeros, 0, marks)
    // wrapping text measured at its final width (the engine caches it)
    let mut wrap_h = wrap_h_before
    for i in flat.wraps {
        if !from || changed[i] != 0 || geo1[i * 4 + 2] != old[i * 4 + 2] => { wrap_h = col.set(wrap_h, i, measure_text_node(theme, nodes[i], geo1[i * 4 + 2])[1]) }
    }
    let natural_h = natural_heights_from(node_count, I, F, kids, wrap_h, wrap_h_before, natural_h_before, marks)
    let geo = place_axis_from(node_count, I, F, kids, natural_h, if from => natural_h_before else => natural_h, H, geo1, if from => old else => geo1, 1, marks)
    // the same shape as last frame: the nodes kept are those at the same
    // index; another shape (a node came or went): those with the same key
    let (keep, kept_out) = if old == () => ((), ())
        else if changed != () => (kept_boxes(node_count, I, geo, old, changed, col.filled(slots, 0)), prev.out)
        else if ENGINE_KEEPS_KEYED_PLACEMENTS && ctx.olang_keep != true => ("keyed", { flat: prev.flat, out: prev.out })
        else => keep_keyed_placements(flat, I, geo, prev, old, slots)
    // the boxes go to the engine beside the arrays, for the placements now
    // and for the next frame's `kept_boxes`
    gui.flat_keep(id, geo)
    let emitted = gui.flat_emit(flat, (), spec, keep, kept_out)
    // the leaves the engine left: placed here, written into their slots
    let mut recs = emitted.recs
    let mut probs = emitted.probs
    let mut lifts = emitted.lifts
    let gkeys = emitted.gkeys
    let paths = flat.paths
    let indexes = flat.index
    for i in emitted.todo {
        let parent_index = I[i * FLEX_INTS_PER_NODE + FLEX_INT_PARENT]
        let (px, py) = if parent_index < 0 => (0.0, 0.0) else => (geo[parent_index * 4], geo[parent_index * 4 + 1])
        let placed = place_leaf(theme, nodes[i], gkeys[i], geo[i * 4], geo[i * 4 + 1], geo[i * 4 + 2], geo[i * 4 + 3],
                              if parent_index < 0 => () else => gkeys[parent_index], px, py, indexes[i], ctx, paths[i])
        recs = col.set(recs, i, placed.nodes)
        probs = col.set(probs, i, placed.problems)
        lifts = col.set(lifts, i, placed.lifted ?? [])
    }
    let out = gui.flat_join(emitted.pre, recs, probs, lifts)
    { page: out, flat: { theme: theme, spec: spec, flat: flat, id: id, off: offered, nw: natural_w, wh: wrap_h, nh: natural_h,
        out: { recs: recs, gkeys: gkeys, probs: probs, lifts: lifts } } }
}

// A code field's gutter with its tokens resolved: the numbers' colour,
// the caret line's, its background, and each mark's.
// A code field's lenses (bands drawn under lines, from canvas
// operations), their colours the theme's.
// A field's lenses as olang's engine reads them: their line from 1.
fn code_lenses_for_engine(theme, lenses) = if lenses == () => () else => map(lenses, (lens) => #{ ...lens, "line": lens.line + 1, "ops": map(lens.ops ?? [], (op) => canvas_op_with_theme_colors(theme, op)) })

// A code field's text after line ends, its colours the theme's, a little
// quieter than the token (it is said beside the code, not over it).
fn line_end_texts_for_engine(theme, line_ends) = if line_ends == () => () else => map(line_ends, (line_end) => (line_end[0], line_end[1], quieter_hex_color(token_color(theme, if len(line_end) > 2 && line_end[2] != () => line_end[2] else => "subtle"))))

fn quieter_hex_color(color) = if typeof(color) == "String" && str.length(color) == 7 && str.starts_with(color, "#") => color + "c4" else => color

// Sticky scroll's scopes, the pinned rows' background and the line under them.
fn sticky_scroll_for_engine(theme, sticky) = if sticky == () => () else => sticky |> map_set("bg", token_color(theme, sticky.bg ?? "bg")) |> map_set("line", token_color(theme, sticky.line ?? "hairline"))

// The scroll bar's marks: `(line, colour token)`, the colours the theme's.
fn scroll_track_marks_for_engine(theme, track) = if track == () || len(track) == 0 => () else => map(track, (mark) => (mark[0], token_color(theme, mark[1])))

// Rulers: columns, drawn in a hairline's colour.
fn rulers_for_engine(theme, columns) = if columns == () || len(columns) == 0 => () else => { cols: columns, color: token_color(theme, "hairline") }

fn gutter_for_engine(theme, gutter) = if gutter == () => () else => gutter
    |> map_remove("shapes")
    |> map_set("color", token_color(theme, gutter.color ?? "muted"))
    |> map_set("current", token_color(theme, gutter.current ?? "fg"))
    |> map_set("line_bg", if gutter.line_bg == () => () else => token_color(theme, gutter.line_bg))
    // a mark is a glyph in a colour, or a shape drawn from canvas
    // operations (in a 12 × 12 box), their colours the theme's
    |> map_set("marks", gutter_marks_for_engine(theme, gutter.marks ?? [], gutter.shapes))
    // the changes' lane: `(line, kind, colour token)`, each kind's colour
    // resolved once a frame (a file's changes share three)
    |> map_set("changes", gutter_changes_for_engine(theme, gutter.changes))

fn gutter_changes_for_engine(theme, changes) = if changes == () || len(changes) == 0 => () else => {
    let mut tones = #{}
    let mut out = []
    for change in changes {
        let token = show(change[2] ?? "muted")
        let have = map_get(tones, token)
        let tone = have ?? token_color(theme, token)
        if have == () => { tones = map_set(tones, token, tone) }
        out = out + [(change[0], change[1], tone)]
    }
    out
}

// A gutter's marks with their colours the theme's. A mark's shape is its
// canvas operations, or the name of one of the gutter's `shapes` (a
// file's problems are two shapes over many lines: each resolved once a
// frame, not once a mark — resolved a mark each, they cost more than the
// rest of the gutter), else a glyph.
fn gutter_marks_for_engine(theme, marks, shapes) = {
    let resolved = if shapes == () => #{} else => fold(map_keys(shapes), #{}, (resolved_so_far, name) => map_set(resolved_so_far, name, canvas_ops_with_theme_colors(theme, map_get(shapes, name))))
    map(marks, (mark) => {
        let shape = mark[1]
        (mark[0], if typeof(shape) == "List" => canvas_ops_with_theme_colors(theme, shape) else => map_get(resolved, shape) ?? shape, token_color(theme, mark[2]))
    })
}

test "LOOM_DEBUG=layout names the first placement that differs from the frame laid out afresh" {
    let at = (k, y) => { gkey: k, abs: (0.0, y, 10.0, 10.0), node: { role: "group", key: k, props: { on: () => 1 } } }
    let a = { nodes: [at("a", 0.0), at("b", 10.0)], problems: [] }
    assert_eq(first_frame_difference(a, a), ())
    let d = first_frame_difference(a, { nodes: [at("a", 0.0), at("b", 12.0)], problems: [] })
    assert_eq(str.contains(d, "\"b\"") && str.contains(d, "abs"), true)
    assert_eq(str.contains(first_frame_difference(a, { nodes: [at("a", 0.0)], problems: [] }), "2 placements"), true)
}
