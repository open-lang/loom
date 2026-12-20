//! compare — two values side by side for a person: what differs between
//! two texts (by line, and within a changed line by character), shown as
//! a unified diff that folds what is the same; and two pictures (a
//! snapshot's baseline and what was drawn now) side by side, one swept
//! over the other, or as their difference. A test runner's failure view
//! is built from these.
//!
//!     let ops = diff_lines(str.split(expected, "\n"), str.split(actual, "\n"))
//!     let rows = diff_fold(ops, 3)                    // same runs folded
//!     diff_view("d", expected, actual, #{ "max_rows": 40 })
//!     image_compare("cmp", base_png, actual_png, diff_png, "swipe", 0.5, #{ "on_pointer": "cmp.at" })

use lib.view { row, column, text, canvas }

// An op's and a row's `kind`.
let KIND_SAME = "same"
let KIND_DELETED = "del"
let KIND_ADDED = "add"
let KIND_FOLD = "fold"

// Past this many edits `diff_lines` stops looking for the shortest one.
let DEFAULT_MAX_EDITS = 400
// Two lines of more characters than this together are compared by their
// common head and tail only.
let MAX_CHARACTERS_COMPARED = 2000
let MAX_CHARACTER_EDITS = 200

// What `diff_view` shows when its props do not say.
let DEFAULT_CONTEXT_LINES = 3
let DEFAULT_MAX_ROWS = 60
let DEFAULT_DIFF_TEXT_SIZE = 12
// Between the two labels of a diff's legend.
let LEGEND_SEPARATOR = "   "
let LEGEND_SEPARATOR_LENGTH = 3

// A PNG's header: the letters P, N, G after its first byte, then the
// width and the height as four bytes each, the highest first.
let PNG_HEADER_LENGTH = 24
let PNG_LETTER_P = 80
let PNG_LETTER_N = 78
let PNG_LETTER_G = 71
let PNG_WIDTH_OFFSET = 16
let PNG_HEIGHT_OFFSET = 20
let BYTE_SPAN = 256

// A compare's modes that are asked about (the third is "swipe").
let MODE_SIDE = "side"
let MODE_DIFFERENCE = "diff"
// The room above the pictures of a compare, for their labels.
let COMPARE_LABEL_HEIGHT = 22.0
// A label is drawn this far above its picture, never higher than the least.
let COMPARE_LABEL_RISE = 20.0
let COMPARE_LABEL_LEAST_Y = 2.0
// Between the two pictures side by side.
let COMPARE_SIDE_GAP = 16.0
// About how wide one character of a label is drawn.
let COMPARE_LABEL_CHARACTER_WIDTH = 6.8
// What a compare's height adds to its picture's, for the labels.
let COMPARE_LABEL_ROOM = 30.0
let DEFAULT_COMPARE_WIDTH = 640
let DEFAULT_COMPARE_HEIGHT = 400

// ── texts ────────────────────────────────────────────────────────────

/// One step of an edit (`diff_lines`): `kind` `"same"`, `"del"` (in the
/// old list only) or `"add"` (in the new list only), its `text`, and its
/// 0-based places `a` in the old list and `b` in the new (`()` where it
/// has none).
share type DiffOp = { kind: String, text: String, a: Int | (), b: Int | () }

// A diagonal Myers' forward pass has not reached yet. Every place it
// reaches is 0 or more.
let MYERS_UNREACHED = -1

/// The shortest edit from the list `old_lines` to the list `new_lines`
/// (Myers): a list of `DiffOp`s `#{ kind, text, a, b }`: `kind` `"same"`, `"del"`
/// (in `old_lines` only) or `"add"` (in `new_lines` only), `a` and `b` the
/// 0-based places in each (`()` where it has none). Past `max_d` edits
/// (`options`, 400) the middle is said as all of `old_lines`' lines gone
/// and all of `new_lines`' come.
share fn diff_lines(old_lines: [String], new_lines: [String], options = #{}) -> [DiffOp] = {
    let old_count = len(old_lines)
    let new_count = len(new_lines)
    // the common head and tail cost nothing to find
    let head_length = common_head_length(old_lines, new_lines)
    let tail_length = common_tail_length(old_lines, new_lines, head_length)
    let middle_of_old = take(skip(old_lines, head_length), old_count - head_length - tail_length)
    let middle_of_new = take(skip(new_lines, head_length), new_count - head_length - tail_length)
    let head = map(range(0, head_length), (i) => { kind: KIND_SAME, text: old_lines[i], a: i, b: i })
    let tail = map(range(0, tail_length), (i) => { kind: KIND_SAME, text: old_lines[old_count - tail_length + i], a: old_count - tail_length + i, b: new_count - tail_length + i })
    let middle = diff_middle_edit(middle_of_old, middle_of_new, head_length, options.max_d ?? DEFAULT_MAX_EDITS)
    head + middle + tail
}

// How many items the two lists begin with alike.
fn common_head_length(a: [String], b: [String]) -> Int = {
    let a_count = len(a)
    let b_count = len(b)
    let mut head_length = 0
    while head_length < a_count && head_length < b_count && a[head_length] == b[head_length] { head_length = head_length + 1 }
    head_length
}

// How many items the two lists end with alike, past their first
// `head_length` (which are alike already).
fn common_tail_length(a: [String], b: [String], head_length: Int) -> Int = {
    let a_count = len(a)
    let b_count = len(b)
    let mut tail_length = 0
    while tail_length < a_count - head_length && tail_length < b_count - head_length
        && a[a_count - 1 - tail_length] == b[b_count - 1 - tail_length] { tail_length = tail_length + 1 }
    tail_length
}

// The edit between two middles (no common head or tail), its places
// offset by `offset`.
fn diff_middle_edit(a: [String], b: [String], offset: Int, max_edits: Int) -> [DiffOp] = {
    let a_count = len(a)
    let b_count = len(b)
    if a_count == 0 => return map(range(0, b_count), (j) => { kind: KIND_ADDED, text: b[j], a: (), b: offset + j })
    if b_count == 0 => return map(range(0, a_count), (i) => { kind: KIND_DELETED, text: a[i], a: offset + i, b: () })
    let trace = myers_forward_trace(a, b, max_edits)
    if trace == () => return map(range(0, a_count), (i) => { kind: KIND_DELETED, text: a[i], a: offset + i, b: () }) +
        map(range(0, b_count), (j) => { kind: KIND_ADDED, text: b[j], a: (), b: offset + j })
    myers_backtrack_edit(a, b, trace, offset)
}

// Myers' forward pass: the frontier before each round, to the round that
// reaches the end; `()` past `max_edits` rounds. A frontier is a list by
// diagonal: diagonal `k` at `centre + k`, the furthest `x` on it, or
// `MYERS_UNREACHED`. No edit takes more rounds than the two lists have
// items, so the diagonals span no further than that.
fn myers_forward_trace(a: [String], b: [String], max_edits: Int) -> [[Int]] | () = {
    let a_count = len(a)
    let b_count = len(b)
    let reach = min(max_edits, a_count + b_count)
    let centre = reach + 1
    let mut frontier = col.filled(2 * reach + 3, MYERS_UNREACHED)
    frontier[centre + 1] = 0
    let mut trace = []
    let mut edit_round = 0
    let mut done = false
    while !done && edit_round <= max_edits {
        trace = trace + [frontier]
        let mut diagonal = 0 - edit_round
        while !done && diagonal <= edit_round {
            let at = centre + diagonal
            let down = diagonal == 0 - edit_round || (diagonal != edit_round && frontier[at - 1] < frontier[at + 1])
            // the diagonal stepped from was reached the round before
            let mut x = if down => frontier[at + 1] else => frontier[at - 1] + 1
            let mut y = x - diagonal
            while x < a_count && y < b_count && a[x] == b[y] {
                x = x + 1
                y = y + 1
            }
            frontier[at] = x
            if x >= a_count && y >= b_count => { done = true }
            diagonal = diagonal + 2
        }
        edit_round = edit_round + 1
    }
    if done => trace else => ()
}

// Back from the end along the trace: the edit, first to last.
fn myers_backtrack_edit(a: [String], b: [String], trace: [[Int]], offset: Int) -> [DiffOp] = {
    let centre = (len(trace[0]) - 1) / 2
    let mut x = len(a)
    let mut y = len(b)
    let mut edit_backwards = []
    let mut edit_round = len(trace) - 1
    while edit_round >= 0 {
        let frontier = trace[edit_round]
        let diagonal = x - y
        let at = centre + diagonal
        let down = diagonal == 0 - edit_round || (diagonal != edit_round && frontier[at - 1] < frontier[at + 1])
        let previous_diagonal = if down => diagonal + 1 else => diagonal - 1
        let previous_x = frontier[centre + previous_diagonal]
        let previous_y = previous_x - previous_diagonal
        while x > previous_x && y > previous_y {
            edit_backwards = edit_backwards + [{ kind: KIND_SAME, text: a[x - 1], a: offset + x - 1, b: offset + y - 1 }]
            x = x - 1
            y = y - 1
        }
        if edit_round > 0 => {
            if x == previous_x => {
                edit_backwards = edit_backwards + [{ kind: KIND_ADDED, text: b[y - 1], a: (), b: offset + y - 1 }]
                y = y - 1
            } else => {
                edit_backwards = edit_backwards + [{ kind: KIND_DELETED, text: a[x - 1], a: offset + x - 1, b: () }]
                x = x - 1
            }
        }
        edit_round = edit_round - 1
    }
    col.reverse(edit_backwards)
}

/// What differs within one line: `(old_spans, new_spans)`, each a list of
/// `(start, end)` character ranges of `old_text` and `new_text` that the
/// other does not have (by character, Myers; past 2,000 characters by the common head
/// and tail only).
share fn diff_chars(old_text: String, new_text: String) -> ([(Int, Int)], [(Int, Int)]) = {
    let old_chars = str.chars(old_text)
    let new_chars = str.chars(new_text)
    let old_count = len(old_chars)
    let new_count = len(new_chars)
    if old_count + new_count > MAX_CHARACTERS_COMPARED => {
        let head_length = common_head_length(old_chars, new_chars)
        let tail_length = common_tail_length(old_chars, new_chars, head_length)
        let old_spans = if old_count - tail_length > head_length => [(head_length, old_count - tail_length)] else => []
        let new_spans = if new_count - tail_length > head_length => [(head_length, new_count - tail_length)] else => []
        return (old_spans, new_spans)
    }
    let ops = diff_lines(old_chars, new_chars, { max_d: MAX_CHARACTER_EDITS })
    (diff_places_to_runs(map(filter(ops, (o) => o.kind == KIND_DELETED), (o) => o.a)),
     diff_places_to_runs(map(filter(ops, (o) => o.kind == KIND_ADDED), (o) => o.b)))
}

// Places, rising, as runs `(start, end)`.
fn diff_places_to_runs(places: [Int]) -> [(Int, Int)] = {
    let mut runs = []
    let mut run_start = -1
    let mut run_end = -1
    for place in places {
        if run_start >= 0 && place == run_end => { run_end = place + 1 }
        else => {
            if run_start >= 0 => { runs = runs + [(run_start, run_end)] }
            run_start = place
            run_end = place + 1
        }
    }
    if run_start >= 0 => runs + [(run_start, run_end)] else => runs
}

/// An edit's rows with each run of more than `2 × context` same lines
/// folded to its `context` either side and a row `#{ kind: "fold", n }`
/// for the lines between.
share fn diff_fold(ops, context = 3) = {
    let mut rows = []
    let mut same_run = []
    let fold_run = (run_rows, at_start, at_end) => {
        let keep_head = if at_start => 0 else => context
        let keep_tail = if at_end => 0 else => context
        if len(run_rows) <= keep_head + keep_tail + 1 => run_rows
        else => take(run_rows, keep_head) + [{ kind: KIND_FOLD, n: len(run_rows) - keep_head - keep_tail }] + skip(run_rows, len(run_rows) - keep_tail)
    }
    let mut nothing_changed_yet = true
    for op in ops {
        if op.kind == KIND_SAME => { same_run = same_run + [op] }
        else => {
            if len(same_run) > 0 => { rows = rows + fold_run(same_run, nothing_changed_yet, false) }
            same_run = []
            nothing_changed_yet = false
            rows = rows + [op]
        }
    }
    if len(same_run) > 0 => { rows = rows + fold_run(same_run, nothing_changed_yet, true) }
    rows
}

/// A pair of changed lines' character spans, for the rows of `diff_fold`:
/// each `del` row directly followed by an `add` row (one line replaced by
/// one) gets `spans`, the characters that changed.
share fn diff_marked(rows) = {
    let mut marked = []
    let mut index = 0
    while index < len(rows) {
        let this_row = rows[index]
        let next_row = if index + 1 < len(rows) => rows[index + 1] else => ()
        let previous_row = if index > 0 => rows[index - 1] else => ()
        let lone_del = this_row.kind == KIND_DELETED && next_row.kind == KIND_ADDED && (previous_row.kind != KIND_DELETED)
            && (index + 2 >= len(rows) || rows[index + 2].kind != KIND_ADDED)
        if lone_del => {
            let (deleted_spans, added_spans) = diff_chars(this_row.text, next_row.text)
            marked = marked + [map_set(this_row, "spans", deleted_spans), map_set(next_row, "spans", added_spans)]
            index = index + 2
        } else => {
            marked = marked + [this_row]
            index = index + 1
        }
    }
    marked
}

/// A unified diff of two texts as nodes: a row a line, `−` for what only
/// `expected` has (on the danger tint), `+` for what only `actual` has
/// (on the ok tint), the characters that changed in a replaced line
/// marked, runs of the same lines folded. `props`: `context` (3),
/// `max_rows` (60: "n more lines" past it), `size` (12), `labels`
/// (`("expected", "actual")`).
share fn diff_view(key, expected, actual, props = #{}) = {
    let ops = diff_lines(str.split(expected, "\n"), str.split(actual, "\n"))
    let rows = diff_marked(diff_fold(ops, props.context ?? DEFAULT_CONTEXT_LINES))
    let limit = props.max_rows ?? DEFAULT_MAX_ROWS
    let size = props.size ?? DEFAULT_DIFF_TEXT_SIZE
    let shown = take(rows, limit)
    let labels = props.labels ?? ("expected", "actual")
    // one text, so a narrow column (or larger text) wraps it rather than
    // drawing one half over the other
    let expected_label = "− " + labels[0]
    let actual_label = "+ " + labels[1]
    let expected_length = str.length(expected_label)
    let legend = text(key + ":legend", expected_label + LEGEND_SEPARATOR + actual_label, { size: 11, font: "mono", wrap: true, width: "fill", pad: (0, 0, 4, 0),
        spans: [(0, expected_length, { color: "danger" }), (expected_length + LEGEND_SEPARATOR_LENGTH, expected_length + LEGEND_SEPARATOR_LENGTH + str.length(actual_label), { color: "ok" })] })
    let lines = map(enumerate(shown), (index_and_row) => cx_row(key + ":r" + to_string(index_and_row[0]), index_and_row[1], size))
    let more = if len(rows) > limit => [text(key + ":more", to_string(len(rows) - limit) + " more lines", { size: 11, color: "muted", pad: (4, 0, 0, 22) })] else => []
    column({ key: key, width: "fill", gap: 0 }, [legend] + lines + more)
}

fn cx_row(key, diff_row, size) = {
    let kind = diff_row.kind
    if kind == KIND_FOLD => return row({ key: key, height: 20, align: "center", pad: (0, 0, 0, 22) }, [
        text(key + ":t", "⋯ " + to_string(diff_row.n) + " unchanged line" + (if diff_row.n == 1 => "" else => "s"), { size: 11, color: "muted" })])
    let sign = if kind == KIND_DELETED => "−" else if kind == KIND_ADDED => "+" else => " "
    let tone = if kind == KIND_DELETED => "danger" else if kind == KIND_ADDED => "ok" else => ()
    let spans = map(diff_row.spans ?? [], (span) => (span[0], span[1], { bg: tone + "/30", color: tone, weight: 700 }))
    let line_text = diff_row.text
    row({ key: key, width: "fill", pad: (1, 6, 1, 6), gap: 8, style: if tone == () => #{} else => { bg: tone + "/6", radius: 3 } }, [
        text(key + ":s", sign, { size: size, font: "mono", color: tone ?? "subtle", width: 10 }),
        text(key + ":t", if line_text == "" => " " else => line_text, { size: size, font: "mono", color: if tone == () => "muted" else => "fg", wrap: true, width: "fill", spans: spans })])
}

// ── pictures ─────────────────────────────────────────────────────────

/// A PNG's size in pixels, `(w, h)`, from its header (`()` when the Bytes
/// are not a PNG).
share fn png_size(png) = {
    if png == () || bytes.len(png) < PNG_HEADER_LENGTH => return ()
    let header = bytes.to_list(bytes.slice(png, 0, PNG_HEADER_LENGTH))
    if header[1] != PNG_LETTER_P || header[2] != PNG_LETTER_N || header[3] != PNG_LETTER_G => return ()
    let four_bytes_at = (i) => ((header[i] * BYTE_SPAN + header[i + 1]) * BYTE_SPAN + header[i + 2]) * BYTE_SPAN + header[i + 3]
    (four_bytes_at(PNG_WIDTH_OFFSET), four_bytes_at(PNG_HEIGHT_OFFSET))
}

/// Where a picture of `size` (pixels, at `scale` pixels a point) sits
/// fitted in the box `(x, y, w, h)`, centred, at most `zoom` times its
/// own size (1: never larger): `(x, y, w, h)`.
share fn image_fit(size, box, scale = 2.0, zoom = 1.0) = {
    let (box_x, box_y, box_width, box_height) = box
    if size == () => return box
    let image_width = to_float(size[0]) / scale
    let image_height = to_float(size[1]) / scale
    let factor = min(to_float(zoom), min(to_float(box_width) / max(image_width, 1.0), to_float(box_height) / max(image_height, 1.0)))
    let width = image_width * factor
    let height = image_height * factor
    (to_float(box_x) + (to_float(box_width) - width) / 2.0, to_float(box_y) + (to_float(box_height) - height) / 2.0, width, height)
}

/// Two pictures compared on a canvas of `(width, height)` points: `mode` `"side"`
/// (the baseline at the left, now at the right, each labelled), `"swipe"`
/// (now over the baseline, shown left of the handle at `at`, 0 to 1 of
/// the width — drag it), or `"diff"` (the difference: what changed in
/// red over a faded baseline). `base`, `now` and `diff` are PNG Bytes (or
/// paths, with `sizes` given); `props`: `scale` (the pictures' pixels a
/// point, 2), `zoom` (how much larger than its own size a small picture
/// may be drawn, 1), `sizes` (`(base, now)` sizes when not Bytes), `labels`
/// (`("Baseline", "Now")`). Returns the canvas operations; a press or
/// drag on a swipe reports through the canvas's `on_pointer`.
share fn image_compare_ops(base, now, diff, mode, at, width, height, props = #{}) = {
    let scale = props.scale ?? 2.0
    let zoom = props.zoom ?? 1.0
    let sizes = map_get_or(props, "sizes", (image_source_size(base), image_source_size(now)))
    let labels = props.labels ?? ("Baseline", "Now")
    let frame = (rect) => { op: "rect", x: rect[0] - 0.5, y: rect[1] - 0.5, w: rect[2] + 1.0, h: rect[3] + 1.0, stroke: "hairline", width: 1 }
    let picture = (source, rect) => { op: "image", src: source, x: rect[0], y: rect[1], w: rect[2], h: rect[3], fit: "fill" }
    if mode == MODE_SIDE => {
        let half = (to_float(width) - COMPARE_SIDE_GAP) / 2.0
        let base_rect = image_fit(sizes[0], (0.0, COMPARE_LABEL_HEIGHT, half, to_float(height) - COMPARE_LABEL_HEIGHT), scale, zoom)
        let now_rect = image_fit(sizes[1], (half + COMPARE_SIDE_GAP, COMPARE_LABEL_HEIGHT, half, to_float(height) - COMPARE_LABEL_HEIGHT), scale, zoom)
        return [{ op: "text", x: base_rect[0], y: max(COMPARE_LABEL_LEAST_Y, base_rect[1] - COMPARE_LABEL_RISE), text: labels[0], size: 11, color: "muted", weight: 600 },
                { op: "text", x: now_rect[0], y: max(COMPARE_LABEL_LEAST_Y, now_rect[1] - COMPARE_LABEL_RISE), text: labels[1], size: 11, color: "muted", weight: 600 },
                picture(base, base_rect), frame(base_rect), picture(now, now_rect), frame(now_rect)]
    }
    let rect = image_fit(sizes[0], (0.0, COMPARE_LABEL_HEIGHT, to_float(width), to_float(height) - COMPARE_LABEL_HEIGHT), scale, zoom)
    let label_y = max(COMPARE_LABEL_LEAST_Y, rect[1] - COMPARE_LABEL_RISE)
    if mode == MODE_DIFFERENCE => return [{ op: "text", x: rect[0], y: label_y, text: "Difference: what changed, in red", size: 11, color: "muted", weight: 600 },
                                 picture(diff ?? base, rect), frame(rect)]
    let cut_width = rect[2] * clamp(to_float(at), 0.0, 1.0)
    let handle_x = rect[0] + cut_width
    [{ op: "text", x: rect[0], y: label_y, text: "← " + labels[1], size: 11, color: "muted", weight: 600 },
     { op: "text", x: rect[0] + rect[2] - to_float(str.length(labels[0]) + 2) * COMPARE_LABEL_CHARACTER_WIDTH, y: label_y, text: labels[0] + " →", size: 11, color: "muted", weight: 600 },
     picture(base, rect),
     { op: "push", clip: (rect[0], rect[1], cut_width, rect[3]) }, picture(now, rect), { op: "pop" },
     frame(rect),
     { op: "line", x1: handle_x, y1: rect[1], x2: handle_x, y2: rect[1] + rect[3], color: "accent", width: 2 },
     { op: "circle", cx: handle_x, cy: rect[1] + rect[3] / 2.0, r: 9.0, fill: "accent" },
     { op: "path", points: [(handle_x - 3.5, rect[1] + rect[3] / 2.0 - 3.5), (handle_x - 6.5, rect[1] + rect[3] / 2.0), (handle_x - 3.5, rect[1] + rect[3] / 2.0 + 3.5)], stroke: "on_accent", width: 1.5 },
     { op: "path", points: [(handle_x + 3.5, rect[1] + rect[3] / 2.0 - 3.5), (handle_x + 6.5, rect[1] + rect[3] / 2.0), (handle_x + 3.5, rect[1] + rect[3] / 2.0 + 3.5)], stroke: "on_accent", width: 1.5 }]
}

fn image_source_size(source) = if source != () && typeof(source) != "String" => png_size(source) else => ()

/// Where a pointer at `pointer_x` (the canvas's own) puts a swipe's handle
/// on a canvas `width` × `height` showing a picture of `size` (`scale`, `zoom` as the
/// compare was drawn): 0 to 1.
share fn image_swipe_at(pointer_x, width, height, size, scale = 2.0, zoom = 1.0) = {
    let rect = image_fit(size, (0.0, COMPARE_LABEL_HEIGHT, to_float(width), to_float(height) - COMPARE_LABEL_HEIGHT), scale, zoom)
    clamp((to_float(pointer_x) - rect[0]) / max(rect[2], 1.0), 0.0, 1.0)
}

/// How tall a compare of pictures of `size` is drawn `width` wide in `mode`
/// (`scale`, `zoom` as `image_compare_ops` takes them): the pictures and
/// their labels, at least `least`, at most `most`.
share fn image_compare_height(size, width, mode, scale = 2.0, zoom = 1.0, least = 120, most = 480) = {
    if size == () => return most
    let room = if mode == MODE_SIDE => (to_float(width) - COMPARE_SIDE_GAP) / 2.0 else => to_float(width)
    let image_width = to_float(size[0]) / scale
    let image_height = to_float(size[1]) / scale
    let factor = min(to_float(zoom), room / max(image_width, 1.0))
    clamp(to_int(image_height * factor + COMPARE_LABEL_ROOM), least, most)
}

/// The compare as a node: a canvas `props.width` × `props.height`
/// (`on_pointer` to drag a swipe's handle; `name` said to a screen reader).
share fn image_compare(key, base, now, diff, mode, at, props = #{}) = {
    let width = props.width ?? DEFAULT_COMPARE_WIDTH
    let height = props.height ?? DEFAULT_COMPARE_HEIGHT
    canvas(key, image_compare_ops(base, now, diff, mode, at, width, height, props),
        map_merge({ width: width, height: height, label: props.name ?? "The snapshot compared with its baseline" },
                  if props.on_pointer == () => #{} else => { on_pointer: props.on_pointer }))
}

test "lines: the shortest edit, the same head and tail kept" {
    let ops = diff_lines(["a", "b", "c", "d"], ["a", "x", "c", "d", "e"])
    assert_eq(map(ops, (o) => o.kind), ["same", "del", "add", "same", "same", "add"])
    assert_eq(map(filter(ops, (o) => o.kind != "add"), (o) => o.a), [0, 1, 2, 3])
    assert_eq(diff_lines(["a"], ["a"]), [{ kind: "same", text: "a", a: 0, b: 0 }])
    assert_eq(map(diff_lines([], ["z"]), (o) => o.kind), ["add"])
    let big = diff_lines(map(range(0, 300), (i) => to_string(i)), map(range(0, 300), (i) => if i % 50 == 7 => "x" + to_string(i) else => to_string(i)))
    assert_eq(len(filter(big, (o) => o.kind == "del")), 6)
    assert_eq(len(filter(big, (o) => o.kind == "same")), 294)
}

test "lines: every edit spells both lists, and one past its limit says the whole middle" {
    let old_lines = map(range(0, 120), (i) => to_string(i % 7))
    let new_lines = map(range(0, 140), (i) => to_string((i * 3) % 5))
    let ops = diff_lines(old_lines, new_lines)
    assert_eq(map(filter(ops, (o) => o.kind != "add"), (o) => o.text), old_lines)
    assert_eq(map(filter(ops, (o) => o.kind != "del"), (o) => o.text), new_lines)
    assert_eq(map(filter(ops, (o) => o.kind != "add"), (o) => o.a), range(0, 120))
    assert_eq(map(filter(ops, (o) => o.kind != "del"), (o) => o.b), range(0, 140))
    let capped = diff_lines(["a", "b", "c"], ["x", "y", "z"], { max_d: 2 })
    assert_eq(map(capped, (o) => o.kind), ["del", "del", "del", "add", "add", "add"])
    assert_eq(map(diff_lines(["a", "b"], ["b", "a"]), (o) => o.kind), ["del", "same", "add"])
}

test "characters: what changed within a line" {
    let (a, b) = diff_chars("hello world", "hello there")
    assert(len(a) > 0 && len(b) > 0)
    assert_eq(a[0][0], 6)
    assert_eq(diff_chars("same", "same"), ([], []))
    assert_eq(diff_chars("ab", "abc"), ([], [(2, 3)]))
}

test "a long same run folds to its context" {
    let ops = diff_lines(map(range(0, 20), (i) => to_string(i)), map(range(0, 20), (i) => if i == 10 => "ten" else => to_string(i)))
    let rows = diff_fold(ops, 2)
    let kinds = map(rows, (r) => r.kind)
    assert_eq(kinds, ["fold", "same", "same", "del", "add", "same", "same", "fold"])
    let marked = diff_marked(rows)
    assert_eq(marked[3].spans, [(0, 2)])
}

test "a picture fits its box, never larger than its own size" {
    assert_eq(image_fit((200, 100), (0, 0, 400, 400), 2.0), (150.0, 175.0, 100.0, 50.0))
    let r = image_fit((2000, 1000), (0, 0, 500, 500), 2.0)
    assert_eq(r[2], 500.0)
    assert_eq(image_swipe_at(250.0, 500, 522, (2000, 1000), 2.0), 0.5)
}
