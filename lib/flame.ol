//! flame — a CPU profile drawn as a flame graph (an icicle: the roots at
//! the top, callees below) on a canvas: built once from a profile, laid
//! out under a zoom (the frame in focus spans the width, its ancestors
//! above it), drawn by tier or as a difference from a baseline, with the
//! frames a search matches lit and the rest dimmed.
//!
//!   let t = flame_tree(doc)                      // `olang profile --format json`
//!   let t2 = flame_tree(doc, true)               // inverted: who called the hot leaves
//!   let d = flame_tree(doc, false, base_doc)     // each frame's share against a baseline's
//!   let rects = flame_layout(t, focus, w)        // what shows at width `w`
//!   canvas("fl", flame_ops(t, rects, #{ "mode": "tier", "match": "parse" }), …)
//!   canvas over it: flame_overlay_ops(t, rects, hover, sel)
//!
//! A tree is columns, one entry a frame (index `i`): `names`, `files`,
//! `lines`, `depth`, `parent`, `n` (its samples, callees included),
//! `self`, `tier` (the tier that ran it most: 0 tree-walker, 1 bytecode,
//! 2 native, 3 builtin), `base` (the baseline's samples at the same path,
//! or 0), `kids` (indices, heaviest first); `total` and `base_total`. A
//! rect is `(i, x, w, depth)`. A frame's identity across two profiles is
//! its path of names and files, so a baseline lines up with a run.
//! The tree is built once a profile and the layout once a zoom or a
//! width: neither belongs in a view.

share let FLAME_ROW_HEIGHT = 20.0
let FLAME_MIN_FRAME_WIDTH = 0.6
let FLAME_TIER_COLORS = ["warn", "accent", "ok", "muted"]
let FLAME_TIER_NAMES = ["tree-walker", "bytecode", "native", "builtin"]

// The tier codes a profile's stacks carry (3, the builtins, is the rest).
let TIER_TREE_WALKER = 0
let TIER_BYTECODE = 1
let TIER_NATIVE = 2
let TIER_BUILTIN = 3

// The root frame's name, and what joins a frame's name to its file and
// one frame's identity to the next in a path's key.
let FLAME_ROOT_NAME = "all"
let IDENTITY_SEPARATOR = "@"
let PATH_SEPARATOR = "\u{1}"

// A rect's fields: `(frame index, x, width, depth)`.
let RECT_FRAME = 0
let RECT_X = 1
let RECT_WIDTH = 2
let RECT_DEPTH = 3

// A difference's fill: no colour under a change of this share of the
// profile or this much of the frame's own share, then a strength from
// the base to the most, growing with the relative change.
let DIFF_QUIET_SHARE = 0.002
let DIFF_QUIET_RELATIVE = 0.05
let DIFF_BASE_STRENGTH = 18.0
let DIFF_STRENGTH_PER_RELATIVE = 60.0
let DIFF_MOST_STRENGTH = 70.0

// A frame narrower than this is drawn without its name.
let FLAME_MIN_LABEL_WIDTH = 26.0

fn sample_count_to_int(value) = if typeof(value) == "Int" => value else if typeof(value) == "Float" => to_int(value) else => 0

/// The call tree of profile `doc` (its `frames` and `stacks`); `inverted`
/// puts the leaves at the roots (the callers of what ran); `base` a
/// baseline profile whose samples at each path are kept beside.
share fn flame_tree(doc, inverted = false, base = ()) = {
    let frames = doc.frames ?? []
    let stacks = doc.stacks ?? []
    let identities = map(frames, (frame) => show(frame.name) + IDENTITY_SEPARATOR + show(frame.file))
    let mut frame_by_path = #{ "": 0 }
    let mut names = [FLAME_ROOT_NAME]
    let mut files = [()]
    let mut lines = [()]
    let mut depth = [0]
    let mut parent = [-1]
    let mut samples = [0]
    let mut own_samples = [0]
    let mut tree_walker_samples = [0]
    let mut bytecode_samples = [0]
    let mut native_samples = [0]
    let mut builtin_samples = [0]
    let mut total = 0
    for stack in stacks {
        let stack_samples = sample_count_to_int(stack.n)
        let recorded_frames = stack.f ?? []
        let recorded_tiers = stack.t ?? []
        let stack_frames = if inverted => reverse(recorded_frames) else => recorded_frames
        let stack_tiers = if inverted => reverse(recorded_tiers) else => recorded_tiers
        total = total + stack_samples
        samples = col.set(samples, 0, samples[0] + stack_samples)
        let mut parent_index = 0
        let stack_depth = len(stack_frames)
        for level in range(0, stack_depth) {
            let frame_id = stack_frames[level]
            // a frame of the tree is its parent's and its own identity: the key is as long as one name, not the whole
            // path (built up a level at a time, each key copied the path above it: a stack's keys cost its depth squared)
            let path_key = to_string(parent_index) + PATH_SEPARATOR + identities[frame_id]
            let known = map_get(frame_by_path, path_key)
            let frame_index = if known != () => known else => {
                let fresh = len(names)
                frame_by_path = map_set(frame_by_path, path_key, fresh)
                let frame = frames[frame_id]
                names = names + [show(frame.name)]
                files = files + [frame.file]
                lines = lines + [frame.line]
                depth = depth + [level + 1]
                parent = parent + [parent_index]
                samples = samples + [0]
                own_samples = own_samples + [0]
                tree_walker_samples = tree_walker_samples + [0]
                bytecode_samples = bytecode_samples + [0]
                native_samples = native_samples + [0]
                builtin_samples = builtin_samples + [0]
                fresh
            }
            samples = col.set(samples, frame_index, samples[frame_index] + stack_samples)
            let tier = if level < len(stack_tiers) => sample_count_to_int(stack_tiers[level]) else => TIER_TREE_WALKER
            if tier == TIER_TREE_WALKER => { tree_walker_samples = col.set(tree_walker_samples, frame_index, tree_walker_samples[frame_index] + stack_samples) }
            else if tier == TIER_BYTECODE => { bytecode_samples = col.set(bytecode_samples, frame_index, bytecode_samples[frame_index] + stack_samples) }
            else if tier == TIER_NATIVE => { native_samples = col.set(native_samples, frame_index, native_samples[frame_index] + stack_samples) }
            else => { builtin_samples = col.set(builtin_samples, frame_index, builtin_samples[frame_index] + stack_samples) }
            if level == stack_depth - 1 => { own_samples = col.set(own_samples, frame_index, own_samples[frame_index] + stack_samples) }
            parent_index = frame_index
        }
    }
    let count = len(names)
    let dominant_tiers = map(range(0, count), (i) => dominant_tier(tree_walker_samples[i], bytecode_samples[i], native_samples[i], builtin_samples[i]))
    // the kids of each frame, heaviest first
    let mut kids = map(range(0, count), (i) => [])
    for i in range(1, count) {
        let parent_of_frame = parent[i]
        kids = col.set(kids, parent_of_frame, kids[parent_of_frame] + [i])
    }
    let kids_heaviest_first = map(kids, (frame_kids) => if len(frame_kids) < 2 => frame_kids else => frames_heaviest_first(frame_kids, samples))
    // the baseline's samples at the same paths
    let (base_samples, base_total) = if base == () => (map(range(0, count), (i) => 0), 0)
        else => baseline_samples_by_frame(base, inverted, frame_by_path, count)
    { names: names, files: files, lines: lines, depth: depth, parent: parent, n: samples, self: own_samples, tier: dominant_tiers,
       kids: kids_heaviest_first, total: total, base: base_samples, base_total: base_total, inverted: inverted, index: frame_by_path }
}

// `frames` (indices, in increasing order) heaviest first by `samples`, a
// tie the later first. A sort of `(samples, frame)` pairs, not
// `col.sort_by` with a key: a key handed to `sort_by` is called through
// olang's bridge, and one made again for each frame's children, holding
// the list of samples, ran on the tree-walker (a 7,671-frame profile:
// 512 ms a tree).
fn frames_heaviest_first(frames, samples) = map(reverse(sort(map(frames, (frame) => (samples[frame], frame)))), (weighed) => weighed[1])

fn dominant_tier(tree_walker, bytecode, native, builtin) =
    if tree_walker + bytecode + native + builtin == 0 => TIER_TREE_WALKER
    else if native >= bytecode && native >= tree_walker && native >= builtin => TIER_NATIVE
    else if bytecode >= tree_walker && bytecode >= builtin => TIER_BYTECODE
    else if tree_walker >= builtin => TIER_TREE_WALKER
    else => TIER_BUILTIN

fn baseline_samples_by_frame(base, inverted, frame_by_path, count) = {
    let frames = base.frames ?? []
    let identities = map(frames, (frame) => show(frame.name) + IDENTITY_SEPARATOR + show(frame.file))
    let mut samples = map(range(0, count), (i) => 0)
    let mut total = 0
    for stack in base.stacks ?? [] {
        let stack_samples = sample_count_to_int(stack.n)
        let recorded_frames = stack.f ?? []
        let stack_frames = if inverted => reverse(recorded_frames) else => recorded_frames
        total = total + stack_samples
        samples = col.set(samples, 0, samples[0] + stack_samples)
        // down the tree from its root while the baseline's path is one of the tree's
        let mut at = 0
        for frame_id in stack_frames {
            let frame_index = if at == () => () else => map_get(frame_by_path, to_string(at) + PATH_SEPARATOR + identities[frame_id])
            if frame_index != () => { samples = col.set(samples, frame_index, samples[frame_index] + stack_samples) }
            at = frame_index
        }
    }
    (samples, total)
}

/// The frames that show at width `width` with frame `focus` (an index, 0 the
/// whole profile) spanning it: `(i, x, w, depth)` each, its ancestors
/// first at full width, then everything under it at least `FLAME_MIN_FRAME_WIDTH`
/// wide.
share fn flame_layout(tree, focus, width) = {
    let focused = if focus == () || focus < 0 || focus >= len(tree.n) => 0 else => focus
    let samples = tree.n
    let kids = tree.kids
    let depth = tree.depth
    let parent = tree.parent
    let width = to_float(width)
    let mut rects = []
    // the ancestors, each the whole width
    let mut ancestors = []
    let mut ancestor = parent[focused]
    while ancestor >= 0 {
        ancestors = ancestors + [ancestor]
        ancestor = parent[ancestor]
    }
    for frame_index in reverse(ancestors) { rects = rects + [(frame_index, 0.0, width, depth[frame_index])] }
    if samples[focused] <= 0 => rects else => {
        let width_per_sample = width / to_float(samples[focused])
        let mut pending = [(focused, 0.0)]
        while len(pending) > 0 {
            let top = pending[len(pending) - 1]
            pending = take(pending, len(pending) - 1)
            let (frame_index, x) = (top[0], top[1])
            let frame_width = to_float(samples[frame_index]) * width_per_sample
            if frame_width >= FLAME_MIN_FRAME_WIDTH => {
                rects = rects + [(frame_index, x, frame_width, depth[frame_index])]
                let mut kid_x = x
                let mut kids_to_visit = []
                for kid in kids[frame_index] {
                    let kid_width = to_float(samples[kid]) * width_per_sample
                    if kid_width >= FLAME_MIN_FRAME_WIDTH => { kids_to_visit = kids_to_visit + [(kid, kid_x)] }
                    kid_x = kid_x + kid_width
                }
                pending = pending + reverse(kids_to_visit)
            }
        }
        rects
    }
}

/// How deep the layout goes (rows).
share fn flame_rows(rects) = fold(rects, 0, (rows, rect) => max(rows, rect[RECT_DEPTH] + 1))

/// The frames whose name contains `query` (lower case), as a set, and their
/// samples (a frame under another match counted once).
share fn flame_match(tree, query) = {
    if query == () || query == "" => (#{}, 0) else => {
        let names = tree.names
        let parent = tree.parent
        let samples_by_frame = tree.n
        let mut hits = #{}
        let mut samples = 0
        for frame_index in range(1, len(names)) {
            if str.contains(str.to_lower(names[frame_index]), query) => {
                hits = map_set(hits, to_string(frame_index), true)
                // counted unless an ancestor matched already
                let mut ancestor = parent[frame_index]
                let mut under = false
                while ancestor > 0 && !under {
                    if str.contains(str.to_lower(names[ancestor]), query) => { under = true }
                    ancestor = parent[ancestor]
                }
                if !under => { samples = samples + samples_by_frame[frame_index] }
            }
        }
        (hits, samples)
    }
}

// A frame's fill: its tier's colour, or (`diff`) its share against the
// baseline's — more time is the danger colour, less the ok colour, the
// stronger the larger the change.
fn flame_frame_fill(tree, frame_index, mode) = {
    if mode == "diff" => {
        let total_samples = math.max(1.0, to_float(tree.total))
        let base_total_samples = to_float(tree.base_total)
        let now = to_float(tree.n[frame_index]) / total_samples
        let was = if base_total_samples <= 0.0 => now else => to_float(tree.base[frame_index]) / base_total_samples
        let change = now - was
        let relative_change = if was <= 0.0 => (if now > 0.0 => 1.0 else => 0.0) else => change / was
        let strength = to_int(math.min(DIFF_MOST_STRENGTH, DIFF_BASE_STRENGTH + math.abs(relative_change) * DIFF_STRENGTH_PER_RELATIVE))
        if math.abs(change) < DIFF_QUIET_SHARE || math.abs(relative_change) < DIFF_QUIET_RELATIVE => "muted/22"
        else if change > 0.0 => "danger/" + to_string(strength)
        else => "ok/" + to_string(strength)
    } else => FLAME_TIER_COLORS[tree.tier[frame_index]] + "/45"
}

/// The flame graph's operations for `rects` (from `flame_layout`):
/// `options` — `mode` (`"tier"` or `"diff"`), `match` (a set from
/// `flame_match`: the rest is dimmed), `row` (height), `focus` (the
/// frame zoomed to: its ancestors are drawn quieter), `flame` (true: the
/// roots at the bottom, `h` tall). Each frame's rectangle is a hit
/// region carrying its index.
share fn flame_ops(tree, rects, options = #{}) = {
    let mode = options.mode ?? "tier"
    let hits = map_get_or(options, "match", #{})
    let searching = map_len(hits) > 0
    let row = options.row ?? FLAME_ROW_HEIGHT
    let focus = options.focus ?? 0
    let roots_at_bottom = options.flame ?? false
    let height = to_float(options.h ?? 0)
    let names = tree.names
    let focus_depth = tree.depth[(focus ?? 0)]
    let mut ops = []
    for rect in rects {
        let (frame_index, x, width, depth) = (rect[RECT_FRAME], rect[RECT_X], rect[RECT_WIDTH], rect[RECT_DEPTH])
        let y = if roots_at_bottom => height - to_float(depth + 1) * row else => to_float(depth) * row
        let lit = !searching || map_get(hits, to_string(frame_index)) == true
        let fill = if frame_index == 0 => "muted/18" else if depth < focus_depth => "muted/24" else if !lit => "muted/12"
            else => flame_frame_fill(tree, frame_index, mode)
        ops = ops + [{ op: "rect", x: x + 0.5, y: y + 0.5, w: math.max(0.5, width - 1.0), h: row - 1.0, radius: 2, fill: fill, hit: frame_index }]
        if width >= FLAME_MIN_LABEL_WIDTH => {
            ops = ops + [{ op: "text", x: x + 5.0, y: y + (row - 13.0) / 2.0, text: if frame_index == 0 => FLAME_ROOT_NAME else => names[frame_index], size: 11,
                            max_w: width - 9.0, color: if lit => "fg" else => "muted" }]
        }
    }
    ops
}

/// What goes over the graph: the frame under the pointer outlined and
/// the frame chosen outlined in the accent (cheap, drawn every move).
share fn flame_overlay_ops(tree, rects, hover, selected, options = #{}) = {
    let row = options.row ?? FLAME_ROW_HEIGHT
    let roots_at_bottom = options.flame ?? false
    let height = to_float(options.h ?? 0)
    fold(rects, [], (ops, rect) => {
        let frame_index = rect[RECT_FRAME]
        if frame_index != hover && frame_index != selected => ops else => {
            let y = if roots_at_bottom => height - to_float(rect[RECT_DEPTH] + 1) * row else => to_float(rect[RECT_DEPTH]) * row
            ops + [{ op: "rect", x: rect[RECT_X] + 0.5, y: y + 0.5, w: math.max(1.0, rect[RECT_WIDTH] - 1.0), h: row - 1.0, radius: 2,
                      stroke: if frame_index == selected => "accent" else => "fg/60", width: if frame_index == selected => 2 else => 1 }]
        }
    })
}

/// A frame's facts: `#{ name, file, line, n, self, share, self_share,
/// tier, base_share, path }` (`path` the names from the root).
share fn flame_frame(tree, frame_index) = {
    let samples = tree.n
    let total_samples = math.max(1.0, to_float(tree.total))
    let base_total_samples = to_float(tree.base_total)
    let mut names_from_frame = []
    let mut ancestor = frame_index
    while ancestor > 0 {
        names_from_frame = names_from_frame + [tree.names[ancestor]]
        ancestor = tree.parent[ancestor]
    }
    let path = reverse(names_from_frame)
    { index: frame_index, name: tree.names[frame_index], file: tree.files[frame_index], line: tree.lines[frame_index], n: samples[frame_index], self: tree.self[frame_index],
       share: to_float(samples[frame_index]) / total_samples, self_share: to_float(tree.self[frame_index]) / total_samples, tier: FLAME_TIER_NAMES[tree.tier[frame_index]],
       base_share: if base_total_samples <= 0.0 => () else => to_float(tree.base[frame_index]) / base_total_samples, path: path }
}

/// The name of a tier code (0–3) and its colour token.
share fn flame_tier_name(tier_code) = FLAME_TIER_NAMES[tier_code]
share fn flame_tier_color(tier_code) = FLAME_TIER_COLORS[tier_code]

fn sample_flame_profile() = { frames: [{ name: "main", file: "/a.ol", line: 1 }, { name: "parse", file: "/a.ol", line: 5 }, { name: "eval", file: "/a.ol", line: 9 }],
                 stacks: [{ f: [0, 1], t: [0, 2], n: 30 }, { f: [0, 2], t: [0, 1], n: 10 }, { f: [0], t: [0], n: 2 }] }

test "a profile's stacks become a tree, heaviest callee first" {
    let t = flame_tree(sample_flame_profile())
    assert_eq(t.total, 42)
    assert_eq(t.names, ["all", "main", "parse", "eval"])
    assert_eq(t.n, [42, 42, 30, 10])
    assert_eq(t.self, [0, 2, 30, 10])
    assert_eq(t.kids[1], [2, 3])
    assert_eq(t.tier, [0, 0, 2, 1])
}

test "inverted, the leaves are the roots" {
    let t = flame_tree(sample_flame_profile(), true)
    assert_eq(map(t.kids[0], (i) => t.names[i]), ["parse", "eval", "main"])
}

test "the layout spans the width from the focus, its ancestors full width" {
    let t = flame_tree(sample_flame_profile())
    let all = flame_layout(t, 0, 420)
    assert_eq(len(all), 4)
    assert_eq(all[2], (2, 0.0, 300.0, 2))
    let z = flame_layout(t, 3, 100)
    assert_eq(map(z, (r) => (r[0], r[2])), [(0, 100.0), (1, 100.0), (3, 100.0)])
}

test "a search lights its frames and counts their samples once" {
    let t = flame_tree(sample_flame_profile())
    let (hits, n) = flame_match(t, "a")
    assert_eq(n, 42)
    assert_eq(map_has_key(hits, "1"), true)
    let ops = flame_ops(t, flame_layout(t, 0, 420), { "match": flame_match(t, "parse")[0] })
    let fills = map(filter(ops, (o) => o.op == "rect"), (o) => o.fill)
    assert_eq(fills, ["muted/18", "muted/12", "ok/45", "muted/12"])
}

test "a difference colours what grew and what shrank" {
    let base = { frames: sample_flame_profile().frames, stacks: [{ f: [0, 1], t: [0, 2], n: 10 }, { f: [0, 2], t: [0, 1], n: 30 }] }
    let t = flame_tree(sample_flame_profile(), false, base)
    assert_eq(t.base, [40, 40, 10, 30])
    let ops = flame_ops(t, flame_layout(t, 0, 420), { mode: "diff" })
    let fills = map(filter(ops, (o) => o.op == "rect"), (o) => o.fill)
    assert_eq(str.starts_with(fills[2], "danger/"), true)
    assert_eq(str.starts_with(fills[3], "ok/"), true)
    assert_eq(flame_frame(t, 2).path, ["main", "parse"])
}
