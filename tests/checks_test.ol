//! The fuzzer, the sweep, and the invariants they share: each must find
//! what is wrong, and say where.
use lib.view { window, column, row, text, button, input, canvas, dialog }
use lib.commands { command }
use lib.message { refuse }
use lib.test { drive, click, press, set_model, find, resize }
use lib.invariants { invariants, contrast, rgba }
use lib.fuzz { fuzz_report, fuzz }
use lib.sweep { sweep_report, sweep, sweep_sizes }
use lib.compare { diff_view }
use lib.test { set_context }

fn problem_kinds(problems) = sort(col.unique(map(problems, (p) => p.kind)))

let BROKEN = {
    name: "Broken",
    init: (args) => (0, []),
    update: (state, message) => (state, []),
    view: (state) => window("w", { size: (400, 300), min: (300, 200) }, column({ pad: 12, gap: 8 }, [
        text("faint", "Hard to read", { color: "#cbd5e1" }),
        button("tiny", "x", "noop", { width: 16, height: 16, name: "Close" }),
        text("cut", "A line of text with no room", { height: 6 }),
        canvas("chart", [{ op: "rect", x: 0, y: 0, w: 10, h: 10, fill: "accent" }], { width: 40, height: 20 })
    ])),
    handles: ["noop"]
}

test "contrast is WCAG's" {
    assert_eq(str.fixed(contrast(rgba("#000000"), rgba("#ffffff")), 1), "21.0")
    assert_eq(str.fixed(contrast(rgba("#777"), rgba("#ffffff")), 2), "4.48")
    assert_eq(rgba((1, 2, 3)), [1, 2, 3, 255])
}

test "the invariants find what is wrong with a view" {
    let session = drive(BROKEN, { size: (400, 300) })
    assert_eq(problem_kinds(invariants(session)), ["cut", "unnamed"])
    let full = invariants(session, { full: true })
    assert_eq(problem_kinds(full), ["contrast", "cut", "target", "unnamed"])
    let contrast_problem = filter(full, (p) => p.kind == "contrast")[0]
    assert(str.contains(contrast_problem.detail, "\"Hard to read\""))
}

// A row of controls too narrow for them: the line of text in it gets
// less than it needs and is drawn past its box (a notebook header's list
// param ran under the select beside it); one that truncates is fine.
let CROWDED = {
    name: "Crowded",
    init: (args) => (0, []),
    update: (state, message) => (state, []),
    view: (state) => window("w", { size: (300, 120) }, column({ pad: 12, gap: 8 }, [
        row({ gap: 8, width: 200 }, [
            text("long", "[\"olang\", \"loom\", \"studio\", \"heddle\"]", { size: 12, font: "mono" }),
            button("pick", "30 days ago", "noop", { width: 120 })]),
        row({ gap: 8, width: 200 }, [
            text("cut2", "[\"olang\", \"loom\", \"studio\", \"heddle\"]", { size: 12, font: "mono", truncate: true }),
            button("pick2", "30 days ago", "noop", { width: 120 })]),
        row({ gap: 8, width: 200, pad: (0, 6, 0, 6) }, [text("fits", "fits", { pad: (0, 8, 0, 8) })])])),
    handles: ["noop"]
}

test "text drawn past its box is found, said with its width" {
    let session = drive(CROWDED, { size: (300, 120) })
    let over = filter(invariants(session, { full: true }), (p) => p.kind == "overflow")
    assert_eq(len(over), 1)
    assert(str.contains(over[0].detail, "olang"))
    assert(str.contains(over[0].detail, "px of width and has"))
}

// A head with more rigid buttons than its width holds.
let SPILLED = {
    name: "Spilled",
    init: (args) => (220, []),
    update: (state, message) => (state, []),
    view: (state) => window("w", { size: (state, 120) }, column({ pad: 8 }, [
        row({ key: "head", gap: 8, width: "fill" }, [
            text("title", "A long title for a head", { truncate: true, width: "fill" }),
            button("copy", "Copy", "noop"), button("export", "Export…", "noop"), button("clear", "Clear All", "noop")])])),
    handles: ["noop"]
}

test "a row's controls past its end, or squeezed to nothing, are found when asked (spill)" {
    let session = drive(SPILLED, { size: (220, 120) })
    assert_eq(filter(invariants(session, { full: true }), (p) => p.kind == "spill"), [])
    let spills = filter(invariants(session, { full: true, spill: true }), (p) => p.kind == "spill")
    assert(len(spills) > 0)
    assert(len(filter(spills, (p) => str.contains(p.detail, "(title) is squeezed to nothing"))) > 0)
    // with room, nothing
    // (a window opened at a size keeps it: the room is the window's, given)
    let wide = resize(set_model(drive(SPILLED, { size: (220, 120) }), 560), 560, 120)
    assert_eq(filter(invariants(wide, { full: true, spill: true }), (p) => p.kind == "spill"), [])
}

let ENDCUT = {
    name: "End cut",
    init: (args) => (0, []),
    update: (state, message) => (state, []),
    view: (state) => window("w", { size: (240, 120) }, column({ pad: 8 }, [
        text("long", "A long notice said at the end of a status bar, cut", { truncate: true, align: "end", width: "fill", size: 11 }),
        text("over", "A long notice said at the end of a status bar, not cut", { align: "end", width: "fill", size: 11 })])),
    handles: []
}

test "a line aligned to its end is one line: cut when it is truncate (nothing to find), drawn across its box when it is not" {
    let session = drive(ENDCUT, { size: (240, 120) })
    let over = filter(invariants(session, { full: true }), (p) => p.kind == "overflow")
    assert_eq(len(over), 1)
    assert(str.contains(over[0].detail, "(over)"))
    assert(str.contains(over[0].detail, "px of width and has"))
}

test "the sweep reports each kind once with where it showed, and passes a sound program" {
    let outcome = attempt(() => sweep(BROKEN, [0], { sizes: [(300, 200), (800, 600)], scales: [1.0] }))
    assert(is_err(outcome))
    let message = show(outcome)
    assert(str.contains(message, "contrast ×"))
    assert(str.contains(message, "at 300×200 ×1.0 (light)"))
    let fine = map_set(BROKEN, "view", (state) => window("w", { size: (400, 300) }, column({ pad: 12 }, [text("t", "Fine"), button("b", "Fine", "noop")])))
    assert_eq(sweep(fine, [0], { sizes: [(320, 240), (1024, 768)] }), 1)
}

test "the sweep's sizes run from the declared minimum to 2560×1600" {
    let sizes = sweep_sizes(#{}, (300, 200))
    assert_eq(sizes[0], (300, 200))
    assert_eq(sizes[len(sizes) - 1], (2560, 1600))
    assert_eq(len(sizes), 25)
}

test "a theme is swept as the program would draw it" {
    let fine = map_set(BROKEN, "view", (state) => window("w", { size: (400, 300) }, column({ pad: 12 }, [text("t", "Muted", { muted: true })])))
    assert_eq(sweep_report(fine, [0], { sizes: [(400, 300)], scales: [1.0] }), [])
    let pale = sweep_report(fine, [0], { sizes: [(400, 300)], scales: [1.0], themes: { pale: { muted: "#d4d4d8" } } })
    assert_eq(problem_kinds(pale), ["contrast"])
    assert_eq(col.unique(map(pale, (p) => p.theme)), ["pale"])
}

test "two windows with a modal dialog each are caught" {
    let two = map_set(BROKEN, "view", (state) => [
        window("a", { size: (300, 200) }, dialog("d1", "One", text("x", "One"), [button("ok1", "OK", "noop")])),
        window("b", { size: (300, 200) }, dialog("d2", "Two", text("y", "Two"), [button("ok2", "OK", "noop")]))
    ])
    assert_eq(problem_kinds(invariants(drive(two, { size: (300, 200) }))), ["modal"])
}

// Raises on the third increment, wherever the increments come from.
let FRAGILE = {
    name: "Fragile",
    init: (args) => (0, []),
    update: (state, message) => match message.tag {
        "inc" => { if state >= 2 => refuse("the count broke at 3"); (state + 1, []) },
        _ => (state, [])
    },
    view: (state) => window("w", { size: (300, 200) }, column({ pad: 12, gap: 8 }, [text("n", to_string(state)), button("inc", "Add", "inc")])),
    commands: [command("inc", "Add", "inc", { keys: ["="] })],
    handles: ["inc"]
}

test "the fuzzer finds a raise and shrinks it to what causes it" {
    let report = fuzz_report(FRAGILE, { rounds: 10, steps: 40, seed: 3 })
    assert(!report.ok)
    let failure = report.failure
    assert_eq(failure.kind, "raise")
    assert(str.contains(failure.message, "the count broke at 3"))
    assert(len(failure.steps) <= 4)
    assert(len(failure.steps) < failure.shrunk_from)
    assert(str.starts_with(failure.code, "drive(PROGRAM"))
}

test "the same seed gives the same sessions; a sound program passes" {
    let first_report = fuzz_report(FRAGILE, { rounds: 4, steps: 30, seed: 9 })
    let second_report = fuzz_report(FRAGILE, { rounds: 4, steps: 30, seed: 9 })
    assert_eq(first_report.failure, second_report.failure)
    let sound = map_set(FRAGILE, "update", (state, message) => (if message.tag == "inc" => state + 1 else => state, []))
    assert_eq(fuzz(sound, { rounds: 3, steps: 30 }), 90)
}

test "the fuzzer lets the world outside answer after each step (`after`)" {
    let calls = cell(0)
    let sound = map_set(FRAGILE, "update", (state, message) => (if message.tag == "inc" => state + 1 else => state, []))
    let report = fuzz_report(sound, { rounds: 1, steps: 12, seed: 4, after: (session) => { cell.set(calls, cell.get(calls) + 1); session } })
    assert(report.ok)
    assert(cell.get(calls) >= 12)
    // a raise in it fails the step
    let bad = fuzz_report(sound, { rounds: 1, steps: 5, seed: 4, after: (session) => raise("the child ended") })
    assert(!bad.ok)
    assert(str.contains(bad.failure.message, "the child ended"))
}

// A diff's legend in a narrow column at twice the text: wrapped, never
// one half over the other; its signs and folds readable in light and dark.
test "a diff holds the invariants when narrow, light and dark" {
    let program = { init: (args) => (0, []), update: (state, message) => (state, []),
        view: (state) => window("w", { size: (220, 300) }, column({ pad: 8 }, [
            diff_view("d", "a\nb\nc\nd\ne\nf\ng\nh\ni\nj", "a\nb\nc\nd\ne\nf\ng\nh\ni\nj\nk = 1", { labels: ("this version", "the file now") })])) }
    // the window as narrow as it asks; at 200% text, one 800×600 (400×300 in its units)
    for context in [{ dark: false }, { dark: true }, { dark: false, text: 2.0 }] {
        let session = set_context(drive(program, { size: if context.text == 2.0 => (800, 600) else => (220, 300) }), context)
        assert_eq(map(invariants(session, { full: true, spill: true }), (p) => p.kind + " " + show(p.detail)), [])
    }
}
