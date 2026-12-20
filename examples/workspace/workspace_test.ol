//! Tabs, a split, and a following log, driven headless.
use examples.workspace.app { PROGRAM }
use lib.test { drive, click, press, model, focused, find, advance, rows_shown, scroll_by, tree_snapshot, tree_text, gui_window, settle }
use lib.fuzz { fuzz }
use lib.sweep { sweep }

test "tabs switch by pointer and by arrows" {
    let s = drive(PROGRAM, { size: (760, 480) })
    let s2 = s |> click("tabs:tab:1")
    assert_eq(model(s2).tab, 1)
    let s3 = s2 |> press("left")
    assert_eq(model(s3).tab, 0)
    assert_eq(focused(s3), "tabs:tab:0")
}

test "the divider drags, and moves by keys" {
    let s = drive(PROGRAM, { size: (760, 480) })
    let d = find(s, "split:divider").abs
    let w = gui_window(s)
    gui.input(w, { kind: "pointer", action: "down", x: d[0] + 4.0, y: 200 })
    gui.input(w, { kind: "pointer", action: "move", x: 380, y: 200 })
    gui.input(w, { kind: "pointer", action: "up", x: 380, y: 200 })
    let s2 = settle(s)
    let r = model(s2).ratio
    assert(r > 0.45 && r < 0.55)
    let s3 = s2 |> click("split:divider") |> press("right")
    assert(model(s3).ratio > r)
}

test "the log follows its end, stops when scrolled up, and follows again at the end" {
    let s = drive(PROGRAM, { size: (760, 480) }) |> click("tabs:tab:1") |> click("build")
    let s2 = advance(s, 250 * 40)
    let n = len(model(s2).log)
    assert(n > 30)
    assert(contains(rows_shown(s2, "log"), n - 1))
    let s3 = scroll_by(s2, "log", -2000)
    let s4 = advance(s3, 250 * 8)
    let n2 = len(model(s4).log)
    assert(!contains(rows_shown(s4, "log"), n2 - 1))
    let s5 = scroll_by(s4, "log", 100000)
    let s6 = advance(s5, 250 * 4)
    assert(contains(rows_shown(s6, "log"), len(model(s6).log) - 1))
}

test "what a screen reader is told, pinned" {
    let s = drive(PROGRAM, { size: (760, 480) })
    tree_snapshot(s, "workspace_preview")
    tree_snapshot(s |> click("tabs:tab:1"), "workspace_build")
}

test "the workspace holds up to the fuzzer and the sweep" {
    fuzz(PROGRAM, { rounds: 8, steps: 40, size: (760, 480) })
    let (m0, _fx) = map_get(PROGRAM, "init")([])
    let long_log = map(range(0, 400), (i) => "compiled file " + to_string(i))
    sweep(PROGRAM, [m0, map_merge(m0, { tab: 1, building: true, log: long_log }), map_merge(m0, { ratio: 0.9, file: 4 })])
}
