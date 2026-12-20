//! diff — a frame as the engine's patch, sending only what changed.
//!
//! Each placed node becomes one `gui.apply` operation: its engine key,
//! its parent, its index among its siblings, its box relative to the
//! parent, and its fields (role, text, style, edit, states). The previous
//! frame's operations are kept by key; a node whose operation is equal to
//! last frame's is not sent, and a key that left is removed — after the
//! rest, since the engine removes a node with all it holds: a node that
//! moved out of a parent leaving the view must be moved first.
//!
//! A node that only moved among its siblings (a row inserted above it, one
//! removed, a list sorted) is sent only when it must be: of the children
//! that stay with their parent, the longest run already in order (the
//! longest increasing subsequence of their places last frame) stays where
//! it is, and the others are moved into place, each just after the sibling
//! before it. A row inserted at the top of a list sends that row alone,
//! not every row under it.

/// The engine operation of a placed node (built once, by the layout).
share fn engine_operation_of(placement) = placement.gop

// The engine compares a frame's operations with last frame's itself
// (`gui.flat_diff`: what follows, up to the children's order); an older
// one leaves it to frame_patch_in_olang below.
let HAS_ENGINE_FLAT_DIFF = gui.platform().flat_diff == true

/// `(patch, ops)`: the operations to send, given the previous frame's
/// operations by key (`#{}` for a first frame), and this frame's.
share fn frame_patch_of(prev, frame) = if HAS_ENGINE_FLAT_DIFF => frame_patch_by_engine(prev, frame) else => frame_patch_in_olang(prev, frame)

// patch_of through the engine: the order of children that moved among
// their siblings worked out here, as below.
fn frame_patch_by_engine(prev, frame) = {
    let engine_diff = gui.flat_diff(prev, frame.nodes)
    if map_len(engine_diff.moved) == 0 => (engine_diff.out + engine_diff.removes, engine_diff.next) else => (patch_with_child_moves(frame.nodes, prev, engine_diff.next, engine_diff.moved, engine_diff.idx, engine_diff.out, engine_diff.removes) + engine_diff.removes, engine_diff.next)
}

/// patch_of in olang (an engine without `gui.flat_diff`, and the tests
/// that hold the two alike).
share fn frame_patch_in_olang(prev, frame) = {
    let nodes = frame.nodes
    let mut next = #{}
    let mut changed_ops = []
    // the parents with a child that kept its parent but not its index, by
    // where the first such child is in the frame: their children's order
    // is worked out (patch_with_child_moves)
    let mut moved = #{}
    // those the same but for their index
    let mut index_only = #{}
    let mut place = 0
    for placement in nodes {
        let op = engine_operation_of(placement)
        let key = placement.gkey
        next = map_set(next, key, op)
        let old = map_get(prev, key)
        if old != op => {
            if old != () && old.index != op.index && op.parent != () && old.parent == op.parent => {
                if !map_has_key(moved, op.parent) => { moved = map_set(moved, op.parent, place) }
                // the same but for its index: sent only if it must move
                if map_set(old, "index", op.index) != op => { changed_ops = changed_ops + [op] } else => { index_only = map_set(index_only, key, true) }
            } else => { changed_ops = changed_ops + [op] }
        }
        place = place + 1
    }
    let mut removes = []
    for key in map_keys(prev) {
        if !map_has_key(next, key) => { removes = removes + [{ op: "remove", key: key }] }
    }
    // no child moved among its siblings: every operation as it is
    if map_len(moved) == 0 => (changed_ops + removes, next) else => (patch_with_child_moves(nodes, prev, next, moved, index_only, changed_ops, removes) + removes, next)
}

// The patch of a frame in which some children moved among their siblings
// (their parents in `moved`): each such parent's children first, in their
// order, each sent with the index that puts it in place — those changed
// otherwise always, the others only if they must move (all but the
// longest run of them already in order) — then the rest of `changed_ops`. The
// engine applies the patch in order: a child sent is taken out of where
// it is and put at its index among the children its parent holds then,
// which still hold those removed at the end and those leaving for another
// parent (their operations come later), so the indexes are worked out on
// the children as the engine holds them. A parent with many children, or
// one trading children with another such parent, has every child sent at
// its own index instead (each in turn put in place: right however the
// engine held them).
fn patch_with_child_moves(nodes, prev, next, moved, index_only, changed_ops, removes) = {
    let node_count = len(nodes)
    let mut kids_of = #{}
    for parent in map_keys(moved) {
        // the parent: before its first child that moved; its children: up
        // to the first node whose parent is an ancestor of it
        let mut parent_place = map_get(moved, parent) - 1
        while parent_place >= 0 && nodes[parent_place].gkey != parent { parent_place = parent_place - 1 }
        let mut ancestors = #{}
        let mut ancestor = (map_get(next, parent) ?? #{}).parent
        while ancestor != () && !map_has_key(ancestors, ancestor) {
            ancestors = map_set(ancestors, ancestor, true)
            ancestor = (map_get(next, ancestor) ?? #{}).parent
        }
        let mut kids = []
        let mut unsent = false
        let mut place = parent_place + 1
        let mut inside = true
        while place < node_count && inside {
            let placement = nodes[place]
            let node_parent = placement.gop.parent
            inside = node_parent != () && !map_has_key(ancestors, node_parent)
            if inside && node_parent == parent => {
                // sent anyway: changed, and not only in its index
                let sent_anyway = !map_has_key(index_only, placement.gkey) && map_get(prev, placement.gkey) != placement.gop
                if !sent_anyway => { unsent = true }
                kids = kids + [(placement.gkey, place, sent_anyway)]
            }
            place = place + 1
        }
        // every child sent anyway, each at its index: in place in turn
        if unsent => { kids_of = map_set(kids_of, parent, kids) }
    }
    if map_len(kids_of) == 0 => return changed_ops
    // last frame's children of each: `(index then, key)`, those that stay,
    // those removed, and those leaving (for another parent: if that one is
    // in `moved` too, both send every child)
    let mut then = #{}
    let mut whole = #{}
    for parent in map_keys(kids_of) {
        for kid in map_get(kids_of, parent) {
            let old = map_get(prev, kid[0])
            if old != () && old.parent == parent => { then = map_with_list_item_added(then, parent, (old.index ?? 0, kid[0])) }
            else if old.parent != () && map_has_key(kids_of, old.parent) => {
                whole = map_set(map_set(whole, parent, true), old.parent, true)
            }
        }
    }
    for op in changed_ops {
        let old = map_get(prev, op.key)
        if old.parent != () && old.parent != op.parent && map_has_key(kids_of, old.parent) => { then = map_with_list_item_added(then, old.parent, (old.index ?? 0, op.key)) }
    }
    for removal in removes {
        let old = map_get(prev, removal.key)
        if old.parent != () && map_has_key(kids_of, old.parent) => { then = map_with_list_item_added(then, old.parent, (old.index ?? 0, removal.key)) }
    }
    let mut blocks = []
    let mut taken = #{}
    for parent in map_keys(kids_of) {
        let kids = map_get(kids_of, parent)
        let all = map_has_key(whole, parent) || len(kids) > MAX_CHILDREN_ORDERED_BY_MOVES
        let wanted_indexes = if all => #{} else => child_order_indexes(#{}, kids, map(sort(map_get(then, parent) ?? []), (h) => h[1]), [], prev, parent)
        for kid in kids {
            let (key, place, changed) = kid
            let op = nodes[place].gop
            let wanted_index = map_get(wanted_indexes, key)
            if all || changed || wanted_index != () => {
                blocks = blocks + [if all || wanted_index == () || wanted_index == op.index => op else => map_set(op, "index", wanted_index)]
                taken = map_set(taken, key, true)
            }
        }
    }
    blocks + filter(changed_ops, (op) => !map_has_key(taken, op.key))
}

// A parent with more children than this that moved among themselves has
// them all sent, each at its own index, rather than its order worked out
// child by child.
let MAX_CHILDREN_ORDERED_BY_MOVES = 200

// `lists_by_key` with `item` added to the list under `key`.
fn map_with_list_item_added(lists_by_key, key, item) = {
    let items = map_get(lists_by_key, key) ?? []
    map_set(map_set(lists_by_key, key, ()), key, items + [item])
}

// The indexes for one parent's children `kids` (`(key, place in the
// patch)`, in order), the engine holding `held` (last frame's children,
// in order) and taking out `gone` (`(place, key)`) as their turns come.
fn child_order_indexes(wanted_before, kids, held, gone, prev, parent) = {
    let mut wanted_indexes = wanted_before
    // the children that were this parent's: their places last frame, in
    // the order they have now; the longest run in order stays
    let mut old_places = []
    for kid in kids {
        let old = map_get(prev, kid[0])
        old_places = old_places + [if old != () && old.parent == parent => old.index ?? 0 else => -1]
    }
    let stay = longest_increasing_run_flags(old_places)
    let mut current = held
    let mut gone_turn = 0
    for (turn, kid) in enumerate(kids) {
        let (key, place, changed) = kid
        // those that left for another parent before this turn are out
        while gone_turn < len(gone) && gone[gone_turn][0] < place {
            let gone_index = col.index_of(current, gone[gone_turn][1])
            if gone_index != () => { current = col.splice(current, gone_index, 1, []) }
            gone_turn = gone_turn + 1
        }
        if !stay[turn] || changed => {
            let current_index = col.index_of(current, key)
            let rest = if current_index == () => current else => col.splice(current, current_index, 1, [])
            // in place: where it is; else just after the child before it
            let wanted_index = if stay[turn] => current_index ?? 0
                else if turn == 0 => 0
                else => (col.index_of(rest, kids[turn - 1][0]) ?? -1) + 1
            current = col.splice(rest, wanted_index, 0, [key])
            wanted_indexes = map_set(wanted_indexes, key, wanted_index)
        }
    }
    wanted_indexes
}

// Which entries of `places` are in a longest strictly increasing
// subsequence of its entries that are not -1 (the children new to their
// parent are never in it): a list of booleans.
fn longest_increasing_run_flags(places) = {
    let count = len(places)
    // tails[l]: the index in places ending the best run of length l + 1
    let mut tails = []
    let mut back = col.filled(max(count, 1), -1)
    for i in 0..count {
        let this_place = places[i]
        if this_place >= 0 => {
            let mut low = 0
            let mut high = len(tails)
            while low < high {
                let middle = (low + high) / 2
                if places[tails[middle]] < this_place => { low = middle + 1 } else => { high = middle }
            }
            if low > 0 => { back = col.set(back, i, tails[low - 1]) }
            tails = if low == len(tails) => tails + [i] else => col.set(tails, low, i)
        }
    }
    let mut keep = col.filled(count, false)
    let mut at = if len(tails) == 0 => -1 else => tails[len(tails) - 1]
    while at >= 0 {
        keep = col.set(keep, at, true)
        at = back[at]
    }
    keep
}

test "a node moved out of a parent that leaves is moved before the parent goes" {
    let at = (key, parent, index) => { gkey: key, gop: { key: key, parent: parent, index: index } }
    let before = frame_patch_of(#{}, { nodes: [at("root", (), 0), at("wrap", "root", 0), at("table", "wrap", 0), at("cell", "table", 0)] })
    let (patch, _n) = frame_patch_of(before[1], { nodes: [at("root", (), 0), at("table", "root", 0), at("cell", "table", 0)] })
    assert_eq(map(patch, (o) => (o.op, o.key)), [((), "table"), ("remove", "wrap")])
}

test "the longest run in order stays" {
    assert_eq(longest_increasing_run_flags([0, 1, 2]), [true, true, true])
    assert_eq(longest_increasing_run_flags([2, 0, 1]), [false, true, true])
    assert_eq(longest_increasing_run_flags([-1, 0, 1, 2]), [false, true, true, true])
    assert_eq(longest_increasing_run_flags([3, 2, 1, 0]), [false, false, false, true])
    assert_eq(longest_increasing_run_flags([]), [])
}
