//! The flame graph's call tree (lib/flame.ol): a profile's stacks made a
//! tree, each frame's samples, its own and by tier, its children
//! heaviest first, and a baseline's samples at the same paths.
use lib.flame { flame_tree }

// A profile of three functions: main calls work and wait, work calls leaf.
fn profile_of(stacks) = { frames: [{ name: "main", file: "a.ol" }, { name: "work", file: "a.ol" }, { name: "wait", file: "b.ol" }, { name: "leaf", file: "a.ol" }],
    stacks: map(stacks, (stack) => { f: stack[0], t: stack[1], n: stack[2] }) }

// A frame's index in `tree` by its names from the root.
fn frame_at(tree, names) = fold(names, 0, (at, name) => if at == () => () else => first(filter(tree.kids[at], (kid) => tree.names[kid] == name)))

test "a profile's stacks are a tree: each frame its samples, its own, its tier, its children heaviest first, ties the later first" {
    let tree = flame_tree(profile_of([([0, 1, 3], [1, 2, 3], 5), ([0, 2], [1, 1], 7), ([0, 1], [1, 1], 2), ([0, 1, 3], [1, 2, 3], 1)]))
    assert_eq((tree.total, tree.n[0]), (15, 15))
    let (main, work, wait, leaf) = (frame_at(tree, ["main"]), frame_at(tree, ["main", "work"]), frame_at(tree, ["main", "wait"]), frame_at(tree, ["main", "work", "leaf"]))
    assert_eq(map([main, work, wait, leaf], (frame) => (tree.n[frame], tree.self[frame], tree.depth[frame])), [(15, 0, 1), (8, 2, 2), (7, 7, 2), (6, 6, 3)])
    // work (8) before wait (7) under main
    assert_eq(map(tree.kids[main], (kid) => tree.names[kid]), ["work", "wait"])
    // a tie: the later frame first
    let tied = flame_tree(profile_of([([0, 1], [1, 1], 4), ([0, 2], [1, 1], 4)]))
    assert_eq(map(tied.kids[frame_at(tied, ["main"])], (kid) => tied.names[kid]), ["wait", "work"])
    // the same function under two callers is two frames of the tree
    let twice = flame_tree(profile_of([([0, 1, 3], [1, 1, 1], 1), ([0, 2, 3], [1, 1, 1], 1)]))
    assert(frame_at(twice, ["main", "work", "leaf"]) != frame_at(twice, ["main", "wait", "leaf"]))
}

test "a baseline's samples land on the frames at the same paths, by name and file, whatever its frames' numbers; a path the tree lacks counts nowhere below it" {
    let tree_profile = profile_of([([0, 1, 3], [1, 1, 1], 5), ([0, 2], [1, 1], 7)])
    // the baseline numbers its frames otherwise, and has a path the tree does not (main > leaf > work)
    let base = { frames: [{ name: "leaf", file: "a.ol" }, { name: "main", file: "a.ol" }, { name: "work", file: "a.ol" }],
        stacks: [{ f: [1, 2, 0], t: [1, 1, 1], n: 3 }, { f: [1, 0, 2], t: [1, 1, 1], n: 4 }] }
    let tree = flame_tree(tree_profile, false, base)
    assert_eq(tree.base_total, 7)
    let (main, work, leaf, wait) = (frame_at(tree, ["main"]), frame_at(tree, ["main", "work"]), frame_at(tree, ["main", "work", "leaf"]), frame_at(tree, ["main", "wait"]))
    assert_eq(map([main, work, leaf, wait], (frame) => tree.base[frame]), [7, 3, 3, 0])
}
