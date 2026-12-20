// The patch moves only what it must, and the engine ends with the tree
// the frame says: a window patched from one frame to the next holds what a
// window given the second frame whole holds.
use lib.diff { frame_patch_of, frame_patch_in_olang }

// The linear congruential sequence the shuffles and the random trees draw from.
let LCG_MULTIPLIER = 1103515245
let LCG_INCREMENT = 12345
let LCG_MODULUS = 2147483648

// A frame from a tree `(key, [children])`: each node a group at its index
// under its parent, named by its key (the engine's tree says the names in
// its order).
fn frame_of_tree(tree) = { nodes: nodes_of_tree(tree, (), 0) }

fn nodes_of_tree(tree, parent, index) = {
    let (key, children) = tree
    let base_operation = { key: key, box: (0.0, 0.0, 10.0, 10.0), role: "group", name: key }
    let operation = if parent == () => base_operation else => #{ ...base_operation, "parent": parent, "index": index }
    let mut nodes = [{ gkey: key, gop: operation }]
    for (i, child) in enumerate(children) { nodes = nodes + nodes_of_tree(child, key, i) }
    nodes
}

// What a window holds: its nodes' names, in order, with their depths.
fn held_names_and_depths(window) = map(gui.read(window, "a11y"), (n) => (n.name, n.depth))

fn new_headless_window() = gui.headless({ size: (200, 200) })

// The patch from `before_tree` to `after_tree`, and whether the window it was applied to
// holds what a window given `after_tree` whole holds.
fn check_patch_between(before_tree, after_tree) = {
    let patched_window = new_headless_window()
    let (first_patch, operations) = frame_patch_of(#{}, frame_of_tree(before_tree))
    unwrap(gui.apply(patched_window, first_patch))
    let (second_patch, next_operations) = frame_patch_of(operations, frame_of_tree(after_tree))
    // the engine's patch (gui.flat_diff, where it has one) is Loom's own
    let (olang_patch, olang_operations) = frame_patch_in_olang(operations, frame_of_tree(after_tree))
    assert_eq(second_patch, olang_patch)
    assert_eq(next_operations, olang_operations)
    assert_eq(frame_patch_of(#{}, frame_of_tree(before_tree)), frame_patch_in_olang(#{}, frame_of_tree(before_tree)))
    unwrap(gui.apply(patched_window, second_patch))
    let whole_window = new_headless_window()
    unwrap(gui.apply(whole_window, frame_patch_of(#{}, frame_of_tree(after_tree))[0]))
    assert_eq(held_names_and_depths(patched_window), held_names_and_depths(whole_window))
    second_patch
}

fn leaf_node(key) = (key, [])
fn list_of_rows(row_keys) = ("list", map(row_keys, leaf_node))
fn sent_keys(patch) = map(filter(patch, (o) => o.op == ()), (o) => o.key)

test "a row inserted at the top sends that row alone" {
    let patch = check_patch_between(("root", [list_of_rows(["a", "b", "c", "d", "e"])]), ("root", [list_of_rows(["x", "a", "b", "c", "d", "e"])]))
    assert_eq(sent_keys(patch), ["x"])
}

test "a row removed from the top sends only its removal" {
    let patch = check_patch_between(("root", [list_of_rows(["a", "b", "c", "d", "e"])]), ("root", [list_of_rows(["b", "c", "d", "e"])]))
    assert_eq(sent_keys(patch), [])
    assert_eq(map(patch, (o) => o.op), ["remove"])
}

test "a row moved to the top sends that row alone" {
    let patch = check_patch_between(("root", [list_of_rows(["a", "b", "c", "d", "e"])]), ("root", [list_of_rows(["e", "a", "b", "c", "d"])]))
    assert_eq(sent_keys(patch), ["e"])
}

test "two rows swapped send one of them" {
    let patch = check_patch_between(("root", [list_of_rows(["a", "b", "c", "d"])]), ("root", [list_of_rows(["a", "c", "b", "d"])]))
    assert_eq(len(sent_keys(patch)), 1)
}

test "a list reversed sends all but one" {
    let patch = check_patch_between(("root", [list_of_rows(["a", "b", "c", "d", "e"])]), ("root", [list_of_rows(["e", "d", "c", "b", "a"])]))
    assert_eq(len(sent_keys(patch)), 4)
}

test "rows moving between parents, new rows and gone rows, end as the frame says" {
    let before_tree = ("root", [("l", [leaf_node("a"), leaf_node("b"), ("c", [leaf_node("c1"), leaf_node("c2")])]), ("r", [leaf_node("d"), leaf_node("e")])])
    let after_tree = ("root", [("r", [leaf_node("b"), leaf_node("e"), leaf_node("d"), ("c", [leaf_node("c2"), leaf_node("c1")])]), ("l", [leaf_node("n"), leaf_node("a")])])
    let _p = check_patch_between(before_tree, after_tree)
    let _q = check_patch_between(after_tree, before_tree)
}

test "a parent that leaves takes nothing that moved out of it" {
    let before_tree = ("root", [("wrap", [list_of_rows(["a", "b"]), leaf_node("z")]), leaf_node("y")])
    let after_tree = ("root", [leaf_node("y"), list_of_rows(["b", "a"])])
    let _p = check_patch_between(before_tree, after_tree)
}

test "every reordering of five rows, with one new and one gone, ends as the frame says" {
    let base = ["a", "b", "c", "d", "e"]
    // permutations by a step through them: enough of them, each different
    let mut seen = 0
    for seed in 0..40 {
        let mut shuffled = base
        // a Fisher–Yates shuffle from a small linear congruential sequence
        let mut drawn = seed * 7 + 3
        for i in 0..4 {
            drawn = (drawn * LCG_MULTIPLIER + LCG_INCREMENT) % LCG_MODULUS
            let j = i + drawn % (5 - i)
            shuffled = col.swap(shuffled, i, j)
        }
        let after_keys = if seed % 3 == 0 => ["n"] + skip(shuffled, 1) else if seed % 3 == 1 => take(shuffled, 4) + ["n"] else => shuffled
        let _p = check_patch_between(("root", [list_of_rows(base)]), ("root", [list_of_rows(after_keys)]))
        seen = seen + 1
    }
    assert_eq(seen, 40)
}

// A tree of three lists under a root, from a sequence of numbers: each of
// `row_keys` in one of them (or none), in an order, some named afresh.
fn random_tree(row_keys, seed) = {
    let mut drawn = seed
    let mut lists = [[], [], []]
    for key in row_keys {
        drawn = (drawn * LCG_MULTIPLIER + LCG_INCREMENT) % LCG_MODULUS
        let which = drawn % 4
        drawn = (drawn * LCG_MULTIPLIER + LCG_INCREMENT) % LCG_MODULUS
        if which < 3 => {
            let chosen_list = lists[which]
            let position = drawn % (len(chosen_list) + 1)
            lists = col.set(lists, which, take(chosen_list, position) + [key] + skip(chosen_list, position))
        }
    }
    ("root", map(enumerate(lists), (index_and_list) => ("l" + to_string(index_and_list[0]), map(index_and_list[1], leaf_node))))
}

// Its nodes named afresh (their operations changed) where `seed` says.
fn frame_with_renamed_nodes(frame, seed) = {
    let mut drawn = seed
    let mut nodes = []
    for node in frame.nodes {
        drawn = (drawn * LCG_MULTIPLIER + LCG_INCREMENT) % LCG_MODULUS
        nodes = nodes + [if drawn % 5 == 0 && node.gop.parent != () => map_set(node, "gop", map_set(node.gop, "name", node.gkey + "!")) else => node]
    }
    { nodes: nodes }
}

test "random moves within and between lists, rows coming and going, some changed, end as the frame says" {
    let row_keys = ["a", "b", "c", "d", "e", "f", "g", "h"]
    let mut moves = 0
    for seed in 0..60 {
        // three frames in a row, each patched from the one before
        let frames = [frame_of_tree(random_tree(row_keys, seed * 31 + 1)), frame_with_renamed_nodes(frame_of_tree(random_tree(row_keys, seed * 17 + 5)), seed), frame_of_tree(random_tree(row_keys, seed * 13 + 9))]
        let patched_window = new_headless_window()
        let mut operations = #{}
        for frame in frames {
            let (patch, next_operations) = frame_patch_of(operations, frame)
            moves = moves + len(filter(patch, (op) => op.op == () && map_get(operations, op.key) != ()))
            unwrap(gui.apply(patched_window, patch))
            operations = next_operations
            let whole_window = new_headless_window()
            unwrap(gui.apply(whole_window, frame_patch_of(#{}, frame)[0]))
            assert_eq(held_names_and_depths(patched_window), held_names_and_depths(whole_window))
        }
    }
    assert_eq(moves > 100, true)
}

test "a list reversed with every row but the middle one changed ends as the frame says" {
    // no row moved by its index alone: the middle one kept its index and is
    // not sent, and the engine must still end with it in the middle
    let before_frame = frame_of_tree(("root", [list_of_rows(["a", "b", "c", "d", "e"])]))
    let after_frame = frame_with_renamed_nodes(frame_of_tree(("root", [list_of_rows(["e", "d", "c", "b", "a"])])), 0)
    let patched_window = new_headless_window()
    let (first_patch, operations) = frame_patch_of(#{}, before_frame)
    unwrap(gui.apply(patched_window, first_patch))
    let named = { nodes: map(after_frame.nodes, (node) => if node.gop.parent == "list" && node.gkey != "c" => map_set(node, "gop", map_set(node.gop, "name", node.gkey + "!")) else => node) }
    unwrap(gui.apply(patched_window, frame_patch_of(operations, named)[0]))
    let whole_window = new_headless_window()
    unwrap(gui.apply(whole_window, frame_patch_of(#{}, named)[0]))
    assert_eq(held_names_and_depths(patched_window), held_names_and_depths(whole_window))
    assert_eq(map(held_names_and_depths(patched_window), (h) => h[0]), ["root", "list", "e!", "d!", "c", "b!", "a!"])
}

test "a long list reversed, the middle row kept, ends as the frame says" {
    let row_keys = map(range(0, 301), (i) => "r" + to_string(i))
    let _p = check_patch_between(("root", [list_of_rows(row_keys)]), ("root", [list_of_rows(col.reverse(row_keys))]))
}
