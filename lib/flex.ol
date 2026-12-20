//! flex — the layout's core: boxes over typed arrays, compiled to native
//! code by olang's JIT (SPEC §14's budget).
//!
//! The engine reads a view into arrays (`gui.flatten`, by the rules
//! lib/layout.ol hands it), one entry per node in tree order (a parent
//! before its children), and these passes compute every
//! box with nothing but integer and float arithmetic, list reads, and
//! in-place list writes — no maps, no closures, no builtin calls, no `&&`
//! (each of those keeps a function off the native tier; `olang check
//! --tier` and OLANG_JIT_DEBUG=1 say which).
//!
//! The arrays: `ints` (FI ints a node), `floats` (FF floats a node), `kids` (the
//! children of node i are `kids[ints[i*FLEX_INTS_PER_NODE+FIRST] .. + COUNT]`). The passes, in
//! order: offered widths (top-down), natural widths at them (bottom-up),
//! final widths and x (top-down), then — once the layout has measured
//! wrapping text at its final width — natural heights (bottom-up) and
//! final heights and y (top-down). The semantics are the old recursive
//! layout's: a row shares its room among fixed, natural, and filling
//! children, shrinking what gives when too narrow; a column's child is as
//! wide as its room unless aligned or sized; a region scrolls a child
//! taller than itself; a split shares its room by a ratio.

// ── the int fields ───────────────────────────────────────────────────
share let FLEX_INTS_PER_NODE = 14
share let FLEX_INT_KIND = 0      // 0 group, 1 region, 2 split, 3 leaf, 4 wrapping text
share let FLEX_INT_DIRECTION = 1       // 0 column, 1 row, 2 stack; a region's 3: it scrolls across too
share let FLEX_INT_FIRST_CHILD = 2
share let FLEX_INT_CHILD_COUNT = 3
share let FLEX_INT_ALIGN = 4     // its children's: 0 stretch, 1 start, 2 center, 3 end
share let FLEX_INT_JUSTIFY = 5   // 0 start, 1 center, 2 end, 3 between
share let FLEX_INT_ALIGN_SELF = 6      // align_self: -1 none, else as FLEX_INT_ALIGN
share let FLEX_INT_WIDTH_KIND = 7        // the width spec: 0 auto, 1 fixed, 2 fill, 3 fit, 4 percent
share let FLEX_INT_HEIGHT_KIND = 8        // the height spec
share let FLEX_INT_ROW_DEFAULT_KIND = 9      // the main spec when auto, in a row: 2 fill, 3 fit
share let FLEX_INT_COLUMN_DEFAULT_KIND = 10     // in a column
share let FLEX_INT_SHRINK = 11   // 1: gives room when its row is too narrow
share let FLEX_INT_PARENT = 12
share let FLEX_INT_PLACED_EVERY_FRAME = 13     // 1: placed every frame (it reads the context, or is a split)

// ── the float fields ─────────────────────────────────────────────────
share let FLEX_FLOATS_PER_NODE = 22
share let FLEX_FLOAT_WIDTH_VALUE = 0        // fixed width, percent, or fill weight
share let FLEX_FLOAT_HEIGHT_VALUE = 1
share let FLEX_FLOAT_ROW_DEFAULT_WEIGHT = 2      // the default spec's fill weight
share let FLEX_FLOAT_COLUMN_DEFAULT_WEIGHT = 3
share let FLEX_FLOAT_BORDER = 4
share let FLEX_FLOAT_PADDING_TOP = 5
share let FLEX_FLOAT_PADDING_RIGHT = 6
share let FLEX_FLOAT_PADDING_BOTTOM = 7
share let FLEX_FLOAT_PADDING_LEFT = 8
share let FLEX_FLOAT_GAP = 9
share let FLEX_FLOAT_MAIN_MIN = 10      // main-axis min and max (-1: none)
share let FLEX_FLOAT_MAIN_MAX = 11
share let FLEX_FLOAT_MIN_WIDTH = 12
share let FLEX_FLOAT_MAX_WIDTH = 13
share let FLEX_FLOAT_MIN_HEIGHT = 14
share let FLEX_FLOAT_MAX_HEIGHT = 15
share let FLEX_FLOAT_NATURAL_WIDTH = 16     // a leaf's natural size
share let FLEX_FLOAT_NATURAL_HEIGHT = 17
share let FLEX_FLOAT_ONE_LINE_WIDTH = 18    // wrapping text: its width on one line
share let FLEX_FLOAT_SPLIT_RATIO = 19    // a split's ratio
share let FLEX_FLOAT_SPLIT_MIN_PANE = 20 // a split's least pane
share let FLEX_FLOAT_SPLIT_BAR = 21   // a split's divider thickness (`bar`)

/// A split's first pane in `room`, each pane at least `least_pane`, from its
/// share `ratio` (`FLEX_FLOAT_SPLIT_RATIO`): a ratio (0 to 1), `2 + size` (the first pane in
/// pixels), or `-(1 + size)` (the second pane in pixels).
share fn split_first_pane_size(ratio: Float, least_pane: Float, room: Float) -> Float = {
    let most_pane = larger_float(least_pane, room - least_pane)
    if ratio > 1.5 => clamped_float(ratio - 2.0, least_pane, most_pane) else if ratio < 0.0 => clamped_float(room - (0.0 - ratio - 1.0), least_pane, most_pane) else => clamped_float(room * clamped_float(ratio, 0.0, 1.0), least_pane, most_pane)
}

share let FLEX_UNBOUNDED_SIZE = 1000000000.0

fn larger_float(a: Float, b: Float) -> Float = if a > b => a else => b
fn larger_int(a: Int, b: Int) -> Int = if a > b => a else => b
fn smaller_float(a: Float, b: Float) -> Float = if a < b => a else => b
fn clamped_float(value: Float, least: Float, most: Float) -> Float = smaller_float(larger_float(value, least), larger_float(least, most))

// The least and most of node i along the width (`width_axis`) or the
// height, the main axis's "min"/"max" first when `main`.
fn flex_least_size(floats: [Float], node: Int, main: Bool, width_axis: Bool) -> Float = {
    let main_least = floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_MAIN_MIN]
    let axis_least = if width_axis => floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_MIN_WIDTH] else => floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_MIN_HEIGHT]
    if main => (if main_least >= 0.0 => main_least else => larger_float(axis_least, 0.0)) else => larger_float(axis_least, 0.0)
}

fn flex_most_size(floats: [Float], node: Int, main: Bool, width_axis: Bool) -> Float = {
    let main_most = floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_MAIN_MAX]
    let axis_most = if width_axis => floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_MAX_WIDTH] else => floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_MAX_HEIGHT]
    if main => (if main_most >= 0.0 => main_most else => (if axis_most >= 0.0 => axis_most else => FLEX_UNBOUNDED_SIZE)) else => (if axis_most >= 0.0 => axis_most else => FLEX_UNBOUNDED_SIZE)
}

fn border_and_padding_width(floats: [Float], node: Int) -> Float = 2.0 * floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_BORDER] + floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_PADDING_LEFT] + floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_PADDING_RIGHT]
fn border_and_padding_height(floats: [Float], node: Int) -> Float = 2.0 * floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_BORDER] + floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_PADDING_TOP] + floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_PADDING_BOTTOM]

/// Pass 1: the width each node is offered (what it is measured at).
share fn offered_widths(node_count: Int, ints: [Int], floats: [Float], kids: [Int], root_width: Float, out: [Float]) -> [Float] = offered_widths_from(node_count, ints, floats, kids, root_width, out, col.filled(larger_int(node_count, 1), 1))

/// Pass 1 visiting only the nodes `marks` holds (1) and those whose offer
/// changed: `out` holds last frame's offers (or anything, with every node
/// marked), and a node not visited keeps its children's.
share fn offered_widths_from(node_count: Int, ints: [Int], floats: [Float], kids: [Int], root_width: Float, out: [Float], marks: [Int]) -> [Float] = {
    let mut offers = out
    let mut visit_marks = marks
    if offers[0] != root_width => {
        offers = col.set(offers, 0, root_width)
        visit_marks = col.set(visit_marks, 0, 1)
    }
    for node in 0..node_count {
        if visit_marks[node] != 0 => {
            let kind = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_KIND]
            let child_count = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_CHILD_COUNT]
            let first_child = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_FIRST_CHILD]
            let inner = larger_float(0.0, offers[node] - border_and_padding_width(floats, node))
            if kind == 0 => {
                let row = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_DIRECTION] == 1
                let room = if row => larger_float(0.0, inner - floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_GAP] * (0.0 + child_count - 1)) else => inner
                for j in 0..child_count {
                    let child = kids[first_child + j]
                    let width_kind = ints[child * FLEX_INTS_PER_NODE + FLEX_INT_WIDTH_KIND]
                    let offer = if width_kind == 1 => floats[child * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_WIDTH_VALUE] else if width_kind == 4 => room * floats[child * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_WIDTH_VALUE] / 100.0 else => room
                    if offer != offers[child] => {
                        offers = col.set(offers, child, offer)
                        visit_marks = col.set(visit_marks, child, 1)
                    }
                    ()
                }
                ()
            } else if kind == 1 => {
                if child_count > 0 => {
                    let child = kids[first_child]
                    if offers[node] != offers[child] => {
                        offers = col.set(offers, child, offers[node])
                        visit_marks = col.set(visit_marks, child, 1)
                    }
                    ()
                }
                ()
            } else if kind == 2 => {
                let row = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_DIRECTION] == 1
                if child_count > 1 => {
                    let room = larger_float(0.0, offers[node] - floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_SPLIT_BAR])
                    let least_pane = smaller_float(floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_SPLIT_MIN_PANE], room / 2.0)
                    let first_pane = split_first_pane_size(floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_SPLIT_RATIO], least_pane, room)
                    let first_pane_node = kids[first_child]
                    let second_pane_node = kids[first_child + 1]
                    let first_offer = if row => first_pane else => offers[node]
                    let second_offer = if row => room - first_pane else => offers[node]
                    if first_offer != offers[first_pane_node] => {
                        offers = col.set(offers, first_pane_node, first_offer)
                        visit_marks = col.set(visit_marks, first_pane_node, 1)
                    }
                    if second_offer != offers[second_pane_node] => {
                        offers = col.set(offers, second_pane_node, second_offer)
                        visit_marks = col.set(visit_marks, second_pane_node, 1)
                    }
                    ()
                }
                ()
            }
            ()
        }
        ()
    }
    offers
}

/// Pass 2: each node's natural width at its offer, children first.
share fn natural_widths(node_count: Int, ints: [Int], floats: [Float], kids: [Int], offers: [Float], out: [Float]) -> [Float] = natural_widths_from(node_count, ints, floats, kids, offers, offers, out, col.filled(larger_int(node_count, 1), 1))

/// Pass 2 visiting only the nodes `marks` holds, those whose offer is not
/// `old_offers`'s, and the parents of those whose natural width changed:
/// `out` holds last frame's natural widths.
share fn natural_widths_from(node_count: Int, ints: [Int], floats: [Float], kids: [Int], offers: [Float], old_offers: [Float], out: [Float], marks: [Int]) -> [Float] = {
    let mut widths = out
    let mut visit_marks = marks
    for from_end in 0..node_count {
        let node = node_count - 1 - from_end
        let visit = if visit_marks[node] != 0 => true else => offers[node] != old_offers[node]
        if visit => {
            let kind = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_KIND]
            let child_count = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_CHILD_COUNT]
            let first_child = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_FIRST_CHILD]
            // the value first, then one write: a branch's value must never be
            // the list (the JIT refuses a written list moved anywhere)
            let width = if kind == 3 => floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_NATURAL_WIDTH]
                else if kind == 4 => smaller_float(floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_ONE_LINE_WIDTH], offers[node])
                else if kind == 1 => (if child_count > 0 => widths[kids[first_child]] else => 0.0)
                else if kind == 2 => offers[node]
                else => {
                    let direction = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_DIRECTION]
                    let mut total = 0.0
                    for j in 0..child_count {
                        let child = kids[first_child + j]
                        let child_width = if ints[child * FLEX_INTS_PER_NODE + FLEX_INT_WIDTH_KIND] == 1 => floats[child * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_WIDTH_VALUE] else => widths[child]
                        total = if direction == 1 => total + child_width else => larger_float(total, child_width)
                    }
                    let gaps = if direction == 1 => (if child_count > 1 => floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_GAP] * (0.0 + child_count - 1) else => 0.0) else => 0.0
                    total + gaps + border_and_padding_width(floats, node)
                }
            if width != widths[node] => {
                widths = col.set(widths, node, width)
                let parent = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_PARENT]
                if parent >= 0 => { visit_marks = col.set(visit_marks, parent, 1) }
                ()
            }
            ()
        }
        ()
    }
    widths
}

// The spec node c takes along its parent's main axis: (kind, value), the
// default for its role when it says nothing.
fn main_axis_spec_kind(ints: [Int], child: Int, row: Bool) -> Int = {
    let spec_kind = if row => ints[child * FLEX_INTS_PER_NODE + FLEX_INT_WIDTH_KIND] else => ints[child * FLEX_INTS_PER_NODE + FLEX_INT_HEIGHT_KIND]
    if spec_kind == 0 => (if row => ints[child * FLEX_INTS_PER_NODE + FLEX_INT_ROW_DEFAULT_KIND] else => ints[child * FLEX_INTS_PER_NODE + FLEX_INT_COLUMN_DEFAULT_KIND]) else => spec_kind
}

fn main_axis_spec_value(ints: [Int], floats: [Float], child: Int, row: Bool) -> Float = {
    let spec_kind = if row => ints[child * FLEX_INTS_PER_NODE + FLEX_INT_WIDTH_KIND] else => ints[child * FLEX_INTS_PER_NODE + FLEX_INT_HEIGHT_KIND]
    if spec_kind == 0 => (if row => floats[child * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_ROW_DEFAULT_WEIGHT] else => floats[child * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_COLUMN_DEFAULT_WEIGHT]) else => (if row => floats[child * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_WIDTH_VALUE] else => floats[child * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_HEIGHT_VALUE])
}

// The cross size of child c in `cross` pixels: its spec, its alignment
// (its own, else the parent's `align`), its natural `natural`, its bounds.
fn cross_axis_size(ints: [Int], floats: [Float], child: Int, row: Bool, cross: Float, align: Int, natural: Float) -> Float = {
    let spec_kind = if row => ints[child * FLEX_INTS_PER_NODE + FLEX_INT_HEIGHT_KIND] else => ints[child * FLEX_INTS_PER_NODE + FLEX_INT_WIDTH_KIND]
    let spec_value = if row => floats[child * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_HEIGHT_VALUE] else => floats[child * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_WIDTH_VALUE]
    let alignment = if ints[child * FLEX_INTS_PER_NODE + FLEX_INT_ALIGN_SELF] >= 0 => ints[child * FLEX_INTS_PER_NODE + FLEX_INT_ALIGN_SELF] else => align
    let size = if spec_kind == 1 => spec_value else if spec_kind == 4 => cross * spec_value / 100.0 else if spec_kind == 2 => cross else if spec_kind == 3 => natural else if alignment != 0 => natural else => cross
    smaller_float(clamped_float(size, flex_least_size(floats, child, false, if row => false else => true), flex_most_size(floats, child, false, if row => false else => true)), cross)
}

fn cross_axis_offset(ints: [Int], child: Int, cross: Float, align: Int, size: Float) -> Float = {
    let alignment = if ints[child * FLEX_INTS_PER_NODE + FLEX_INT_ALIGN_SELF] >= 0 => ints[child * FLEX_INTS_PER_NODE + FLEX_INT_ALIGN_SELF] else => align
    if alignment == 2 => (cross - size) / 2.0 else if alignment == 3 => cross - size else => 0.0
}

/// Pass 5: natural heights at the final widths, children first. `wrapped_heights`
/// holds a wrapping text's measured height (the layout fills it in).
share fn natural_heights(node_count: Int, ints: [Int], floats: [Float], kids: [Int], wrapped_heights: [Float], out: [Float]) -> [Float] = natural_heights_from(node_count, ints, floats, kids, wrapped_heights, wrapped_heights, out, col.filled(larger_int(node_count, 1), 1))

/// Pass 5 visiting only the nodes `marks` holds, the wrapping texts whose
/// height is not `old_wrapped_heights`'s, and the parents of those whose natural
/// height changed: `out` holds last frame's natural heights.
share fn natural_heights_from(node_count: Int, ints: [Int], floats: [Float], kids: [Int], wrapped_heights: [Float], old_wrapped_heights: [Float], out: [Float], marks: [Int]) -> [Float] = {
    let mut heights = out
    let mut visit_marks = marks
    for from_end in 0..node_count {
        let node = node_count - 1 - from_end
        let visit = if visit_marks[node] != 0 => true else => wrapped_heights[node] != old_wrapped_heights[node]
        if visit => {
            let kind = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_KIND]
            let child_count = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_CHILD_COUNT]
            let first_child = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_FIRST_CHILD]
            let height = if kind == 3 => floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_NATURAL_HEIGHT]
                else if kind == 4 => wrapped_heights[node]
                // a region that fills its room asks for none of its own: it
                // scrolls what does not fit, rather than growing the page; one
                // that holds its child asks for the child's height within its
                // least and most (`max_height`: what it shows, not what it holds)
                else if kind == 1 => (if ints[node * FLEX_INTS_PER_NODE + FLEX_INT_HEIGHT_KIND] == 2 => larger_float(0.0, floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_MIN_HEIGHT]) else if child_count > 0 => clamped_float(heights[kids[first_child]], flex_least_size(floats, node, false, false), flex_most_size(floats, node, false, false)) else => 0.0)
                else if kind == 2 => 200.0
                else => {
                    let direction = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_DIRECTION]
                    let mut total = 0.0
                    for j in 0..child_count {
                        let child = kids[first_child + j]
                        let child_height = if ints[child * FLEX_INTS_PER_NODE + FLEX_INT_HEIGHT_KIND] == 1 => floats[child * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_HEIGHT_VALUE] else => heights[child]
                        total = if direction == 0 => total + child_height else => larger_float(total, child_height)
                    }
                    let gaps = if direction == 0 => (if child_count > 1 => floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_GAP] * (0.0 + child_count - 1) else => 0.0) else => 0.0
                    total + gaps + border_and_padding_height(floats, node)
                }
            if height != heights[node] => {
                heights = col.set(heights, node, height)
                let parent = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_PARENT]
                if parent >= 0 => { visit_marks = col.set(visit_marks, parent, 1) }
                ()
            }
            ()
        }
        ()
    }
    heights
}

/// Passes 3 and 6: final sizes and positions along one axis (`axis` 0:
/// widths and x, 1: heights and y), top-down, from the naturals `naturals`
/// along it. `geo` holds x, y, w, h a node (4 floats); a row's children
/// use their size slot as scratch while their parent shares its room
/// (a filling child holds -1 - its weight until the rest is known).
/// Answers `geo`.
share fn place_axis(node_count: Int, ints: [Int], floats: [Float], kids: [Int], naturals: [Float], root: Float, last_geo: [Float], axis: Int) -> [Float] = place_axis_from(node_count, ints, floats, kids, naturals, naturals, root, last_geo, last_geo, axis, col.filled(larger_int(node_count, 1), 1))

/// Passes 3 and 6 visiting only the nodes `marks` holds, those whose box
/// along the axis is not `old_geo`'s (last frame's boxes), and those with a
/// child whose natural size is not `old_naturals`'s: `last_geo` holds last frame's
/// boxes along the axis, and a node not visited keeps its children's.
share fn place_axis_from(node_count: Int, ints: [Int], floats: [Float], kids: [Int], naturals: [Float], old_naturals: [Float], root: Float, last_geo: [Float], old_geo: [Float], axis: Int, marks: [Int]) -> [Float] = {
    let mut geo = last_geo
    let mut visit_marks = marks
    let row = axis == 0
    let position_slot = axis
    let size_slot = axis + 2
    let main_dir = if row => 1 else => 0
    geo = col.set(geo, position_slot, 0.0)
    geo = col.set(geo, size_slot, root)
    // a child's natural size changed: its parent shares its room again
    for child in 1..node_count {
        if naturals[child] != old_naturals[child] => {
            let parent = ints[child * FLEX_INTS_PER_NODE + FLEX_INT_PARENT]
            if parent >= 0 => { visit_marks = col.set(visit_marks, parent, 1) }
            ()
        }
        ()
    }
    for node in 0..node_count {
        let visit = if visit_marks[node] != 0 => true else if geo[node * 4 + position_slot] != old_geo[node * 4 + position_slot] => true else => geo[node * 4 + size_slot] != old_geo[node * 4 + size_slot]
        if visit => {
            let kind = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_KIND]
            let child_count = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_CHILD_COUNT]
            let first_child = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_FIRST_CHILD]
            let node_position = geo[node * 4 + position_slot]
            let node_size = geo[node * 4 + size_slot]
            let inner_position = node_position + floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_BORDER] + (if row => floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_PADDING_LEFT] else => floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_PADDING_TOP])
            let inner = larger_float(0.0, node_size - (if row => border_and_padding_width(floats, node) else => border_and_padding_height(floats, node)))
            if kind == 0 => {
                let direction = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_DIRECTION]
                if direction == main_dir => {
                    // along: natural, fixed, and the minimum of what fills
                    let gap = floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_GAP]
                    let room = larger_float(0.0, inner - gap * (0.0 + child_count - 1))
                    let mut fixed = 0.0
                    let mut total_weight = 0.0
                    let mut giving = 0.0
                    for j in 0..child_count {
                        let child = kids[first_child + j]
                        let spec_kind = main_axis_spec_kind(ints, child, row)
                        let spec_value = main_axis_spec_value(ints, floats, child, row)
                        let least = flex_least_size(floats, child, true, row)
                        let natural = if spec_kind == 1 => spec_value else if spec_kind == 4 => room * spec_value / 100.0 else => naturals[child]
                        let size = if spec_kind == 2 => -1.0 - spec_value else => clamped_float(natural, least, flex_most_size(floats, child, true, row))
                        geo = col.set(geo, child * 4 + size_slot, size)
                        total_weight = total_weight + (if spec_kind == 2 => spec_value else => 0.0)
                        fixed = fixed + (if spec_kind == 2 => least else => size)
                        giving = giving + (if spec_kind == 2 => 0.0 else if spec_kind == 1 => 0.0 else if spec_kind == 4 => 0.0 else if ints[child * FLEX_INTS_PER_NODE + FLEX_INT_SHRINK] == 1 => size else => 0.0)
                    }
                    // too much: what gives shrinks in proportion, to its least
                    let over = fixed - room
                    let factor = if over > 0.0 => (if giving > 0.0 => larger_float(0.0, (giving - over) / giving) else => 1.0) else => 1.0
                    if factor < 1.0 => {
                        for j in 0..child_count {
                            let child = kids[first_child + j]
                            let spec_kind = main_axis_spec_kind(ints, child, row)
                            let gives = if spec_kind == 2 => false else if spec_kind == 1 => false else if spec_kind == 4 => false else => ints[child * FLEX_INTS_PER_NODE + FLEX_INT_SHRINK] == 1
                            let size_before = geo[child * 4 + size_slot]
                            let size = if gives => larger_float(flex_least_size(floats, child, true, row), size_before * factor) else => size_before
                            geo = col.set(geo, child * 4 + size_slot, size)
                            fixed = fixed - size_before + size
                        }
                        ()
                    }
                    let rest = room - fixed
                    // what fills shares the rest by weight; past the end, what is left
                    let mut at = 0.0
                    for j in 0..child_count {
                        let child = kids[first_child + j]
                        let scratch = geo[child * 4 + size_slot]
                        let least = flex_least_size(floats, child, true, row)
                        let share = if scratch >= 0.0 => 0.0 else if rest <= 0.0 => 0.0 else => rest * (-1.0 - scratch) / total_weight
                        let filled_size = if scratch >= 0.0 => scratch else => clamped_float(least + share, least, flex_most_size(floats, child, true, row))
                        let size = smaller_float(filled_size, larger_float(0.0, room - at))
                        geo = col.set(geo, child * 4 + size_slot, size)
                        at = at + size
                    }
                    let free = larger_float(0.0, room - at)
                    // room a fill left (one held to its most) is placed by
                    // justify as any other: a column of at most 944 in the middle
                    let justify = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_JUSTIFY]
                    let start = if free < 0.5 => 0.0 else if justify == 2 => free else if justify == 1 => free / 2.0 else => 0.0
                    let between = if justify == 3 => (if child_count > 1 => (if free < 0.5 => 0.0 else => free / (0.0 + child_count - 1)) else => 0.0) else => 0.0
                    let mut position = inner_position + start
                    for j in 0..child_count {
                        let child = kids[first_child + j]
                        geo = col.set(geo, child * 4 + position_slot, position)
                        position = position + geo[child * 4 + size_slot] + gap + between
                    }
                    ()
                } else => {
                    // across
                    let align = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_ALIGN]
                    let across = if row => false else => true
                    for j in 0..child_count {
                        let child = kids[first_child + j]
                        let cross_size = cross_axis_size(ints, floats, child, across, inner, align, naturals[child])
                        geo = col.set(geo, child * 4 + position_slot, inner_position + cross_axis_offset(ints, child, inner, align, cross_size))
                        geo = col.set(geo, child * 4 + size_slot, cross_size)
                    }
                    ()
                }
                ()
            } else if kind == 1 => {
                if child_count > 0 => {
                    let child = kids[first_child]
                    // across, its child is the region's width, or (FLEX_INT_DIRECTION 3: it
                    // scrolls both ways) its own when that is wider
                    let cross_size = if row => (if ints[node * FLEX_INTS_PER_NODE + FLEX_INT_DIRECTION] == 3 => larger_float(node_size, naturals[child]) else => node_size) else => larger_float(node_size, naturals[child])
                    geo = col.set(geo, child * 4 + position_slot, node_position)
                    geo = col.set(geo, child * 4 + size_slot, cross_size)
                }
                ()
            } else if kind == 2 => {
                if child_count > 1 => {
                    let along = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_DIRECTION] == main_dir
                    let bar = floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_SPLIT_BAR]
                    let room = larger_float(0.0, node_size - bar)
                    let least_pane = smaller_float(floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_SPLIT_MIN_PANE], room / 2.0)
                    let first_pane = split_first_pane_size(floats[node * FLEX_FLOATS_PER_NODE + FLEX_FLOAT_SPLIT_RATIO], least_pane, room)
                    let first_pane_node = kids[first_child]
                    let second_pane_node = kids[first_child + 1]
                    geo = col.set(geo, first_pane_node * 4 + position_slot, node_position)
                    geo = col.set(geo, first_pane_node * 4 + size_slot, if along => first_pane else => node_size)
                    geo = col.set(geo, second_pane_node * 4 + position_slot, if along => node_position + first_pane + bar else => node_position)
                    geo = col.set(geo, second_pane_node * 4 + size_slot, if along => room - first_pane else => node_size)
                }
                ()
            }
            ()
        }
        ()
    }
    geo
}

/// The nodes a frame of last frame's shape visits first: each node whose
/// own entry changed (`changed`, the engine's marks), and its parent,
/// which reads its spec. Answers `out` (zeros), written.
share fn dirty_marks(node_count: Int, ints: [Int], changed: [Int], out: [Int]) -> [Int] = {
    let mut dirty = out
    for node in 0..node_count {
        if changed[node] != 0 => {
            dirty = col.set(dirty, node, 1)
            let parent = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_PARENT]
            if parent >= 0 => { dirty = col.set(dirty, parent, 1) }
            ()
        }
        ()
    }
    dirty
}

/// Where each node's subtree ends in tree order: the nodes after node i
/// and before `ends[i]` are its descendants. Answers `out`.
share fn subtree_ends(node_count: Int, ints: [Int], kids: [Int], out: [Int]) -> [Int] = {
    let mut ends = out
    for from_end in 0..node_count {
        let node = node_count - 1 - from_end
        let child_count = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_CHILD_COUNT]
        let subtree_end = if child_count == 0 => node + 1 else => ends[kids[ints[node * FLEX_INTS_PER_NODE + FLEX_INT_FIRST_CHILD] + child_count - 1]]
        ends = col.set(ends, node, subtree_end)
    }
    ends
}

/// Which nodes of subtrees that are what they were can be placed as last
/// frame placed them (1 in `out`): run r is the `run_lengths[r]` nodes from `run_starts[r]`,
/// the nodes from `old_run_starts[r]` in last frame's arrays (`old_ints`, boxes `old_geo`) in
/// the same order. Each is kept when it is not placed every frame, has
/// the same kind, number of children and box, and its parent's origin is
/// the same; a run's first only when `run_first_ok[r]` is 1 (what the arrays do
/// not say of it is the caller's to judge). Answers `out`.
share fn kept_runs(runs: Int, run_starts: [Int], old_run_starts: [Int], run_lengths: [Int], run_first_ok: [Int], ints: [Int], old_ints: [Int], geo: [Float], old_geo: [Float], out: [Int]) -> [Int] = {
    let mut keep = out
    for run_index in 0..runs {
        let run_start = run_starts[run_index]
        let old_run_start = old_run_starts[run_index]
        for step in 0..run_lengths[run_index] {
            let node = run_start + step
            let old_node = old_run_start + step
            let parent = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_PARENT]
            let old_parent = old_ints[old_node * FLEX_INTS_PER_NODE + FLEX_INT_PARENT]
            let kept = if ints[node * FLEX_INTS_PER_NODE + FLEX_INT_PLACED_EVERY_FRAME] != 0 => 0
                else if old_ints[old_node * FLEX_INTS_PER_NODE + FLEX_INT_KIND] != ints[node * FLEX_INTS_PER_NODE + FLEX_INT_KIND] => 0
                else if old_ints[old_node * FLEX_INTS_PER_NODE + FLEX_INT_CHILD_COUNT] != ints[node * FLEX_INTS_PER_NODE + FLEX_INT_CHILD_COUNT] => 0
                else if geo[node * 4] != old_geo[old_node * 4] => 0
                else if geo[node * 4 + 1] != old_geo[old_node * 4 + 1] => 0
                else if geo[node * 4 + 2] != old_geo[old_node * 4 + 2] => 0
                else if geo[node * 4 + 3] != old_geo[old_node * 4 + 3] => 0
                else if parent < 0 => (if old_parent < 0 => 1 else => 0)
                else if old_parent < 0 => 0
                else if geo[parent * 4] != old_geo[old_parent * 4] => 0
                else if geo[parent * 4 + 1] != old_geo[old_parent * 4 + 1] => 0
                else => 1
            let kept_in_run = if step == 0 => (if run_first_ok[run_index] == 1 => kept else => 0) else => kept
            keep = col.set(keep, node, kept_in_run)
        }
    }
    keep
}

/// Which nodes can be placed as last frame placed them (1): unchanged
/// (`changed` 0), not placed every frame, in the same box, under a
/// parent whose origin did not move. `old_geo`
/// is last frame's `geo`, for the same nodes. Answers `out`.
share fn kept_boxes(node_count: Int, ints: [Int], geo: [Float], old_geo: [Float], changed: [Int], out: [Int]) -> [Int] = {
    let mut keep = out
    for node in 0..node_count {
        let parent = ints[node * FLEX_INTS_PER_NODE + FLEX_INT_PARENT]
        let same = if changed[node] != 0 => 0
            else if ints[node * FLEX_INTS_PER_NODE + FLEX_INT_PLACED_EVERY_FRAME] != 0 => 0
            else if geo[node * 4] != old_geo[node * 4] => 0
            else if geo[node * 4 + 1] != old_geo[node * 4 + 1] => 0
            else if geo[node * 4 + 2] != old_geo[node * 4 + 2] => 0
            else if geo[node * 4 + 3] != old_geo[node * 4 + 3] => 0
            else if parent < 0 => 1
            else if geo[parent * 4] != old_geo[parent * 4] => 0
            else if geo[parent * 4 + 1] != old_geo[parent * 4 + 1] => 0
            else => 1
        keep = col.set(keep, node, same)
    }
    keep
}
