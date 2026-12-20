// The inspector (LOOM_DEBUG=inspect, lib/inspector.ol): its layer's
// drawing from a frame, a pointer and the accessibility tree, and a
// driven window under it.
use lib.inspector { inspector_canvas_ops, INSPECTOR_ON }

fn drawn_texts(ops) = join(map(filter(ops, (o) => o.op == "text"), (o) => o.text), " | ")

// a frame's placements as the layout makes them (what the layer reads)
let NODES = [
    { gkey: "w", parent: (), abs: (0.0, 0.0, 640.0, 400.0), op: { role: "group" }, node: () },
    { gkey: "bar", parent: "w", abs: (12.0, 40.0, 300.0, 32.0), op: { role: "group", style: { pad: (4, 8, 4, 8) } },
       node: { role: "row", key: "bar", props: { gap: 4, pad: (4, 8, 4, 8) }, children: [] } },
    { gkey: "go", parent: "bar", abs: (20.0, 44.0, 80.0, 24.0), op: { role: "button" },
       node: { role: "button", key: "go", props: { label: "Go", msg: "go" }, children: [] } },
    { gkey: "go:icon", parent: "go", abs: (22.0, 46.0, 16.0, 16.0), op: { role: "group", decorative: true }, node: () }
]

test "the inspector outlines the node under the pointer, its padding and parent, and tags it" {
    let ops = inspector_canvas_ops(NODES, (30.0, 50.0, "go"), (20.0, 44.0, 80.0, 24.0), (), "nodes", 640.0, 400.0, false)
    let rects = filter(ops, (o) => o.op == "rect")
    // the parent faintly, the box filled and outlined
    assert(len(filter(rects, (r) => r.x == 12.5 && r.stroke == "muted/50")) == 1, show(rects))
    assert(len(filter(rects, (r) => r.x == 20.0 && r.w == 80.0 && r.fill == "accent/12")) == 1, show(rects))
    let said = drawn_texts(ops)
    assert(str.contains(said, "button  go  80×24"), said)
    // the panel: its ancestors from the window down, then its props
    assert(str.contains(said, "Inspector · nodes"), said)
    assert(str.contains(said, "group  w  640×400 | " + "  group  bar  300×32 | " + "    button  go  80×24"), said)
    assert(str.contains(said, "label: Go") && str.contains(said, "msg: go"), said)
    assert(str.contains(said, "⌃⌥⌘R repaint rainbow"), said)
}

test "a node with padding shows its content box; none under the pointer says so" {
    let ops = inspector_canvas_ops(NODES, (13.0, 41.0, "bar"), (), (), "nodes", 640.0, 400.0, ())
    assert(len(filter(ops, (o) => o.op == "rect" && o.stroke == "warn/70" && o.x == 20.5 && o.w == 283.0)) == 1, show(ops))
    assert(str.contains(drawn_texts(ops), "no repaint rainbow on this engine"), drawn_texts(ops))
    let none = inspector_canvas_ops(NODES, (600.0, 390.0, ()), (), (), "nodes", 640.0, 400.0, false)
    assert(str.contains(drawn_texts(none), "the pointer is over no node"), drawn_texts(none))
    // the panel keeps out from under the pointer: its lower right corner,
    // else the lower left
    let panel = (ops) => first(filter(ops, (o) => o.op == "rect" && o.fill == "raised"))
    assert_eq(panel(none).x, 12.0)
    assert_eq(panel(inspector_canvas_ops(NODES, (30.0, 50.0, "go"), (), (), "nodes", 640.0, 400.0, false)).x, 640.0 - 340.0 - 12.0)
}

test "the accessibility panel says what a screen reader is given, and what stands for a decorative part" {
    let a11y = [
        { key: "w", role: "Window", name: "App", bounds: (0.0, 0.0, 640.0, 400.0), actions: [], custom: [] },
        { key: "bar", role: "Toolbar", name: "Actions", bounds: (12.0, 40.0, 300.0, 32.0), actions: [], custom: [] },
        { key: "go", role: "Button", name: "Go", value: (), in_set: (2, 5), focused: true, disabled: false,
           actions: ["focus", "click"], custom: ["Move left"], bounds: (20.0, 44.0, 80.0, 24.0), live: "polite" }
    ]
    let said = drawn_texts(inspector_canvas_ops(NODES, (30.0, 50.0, "go"), (), a11y, "a11y", 640.0, 400.0, false))
    assert(str.contains(said, "Inspector · accessibility | Button  “Go”"), said)
    assert(str.contains(said, "item 3 of 5") && str.contains(said, "live  polite") && str.contains(said, "focused"), said)
    assert(str.contains(said, "actions  focus, click, Move left") && str.contains(said, "box  20, 44  80×24"), said)
    assert(str.contains(said, "in  Toolbar “Actions” ‹ Window “App”"), said)
    // a decorative icon: its button speaks for it
    let icon = drawn_texts(inspector_canvas_ops(NODES, (24.0, 48.0, "go:icon"), (), a11y, "a11y", 640.0, 400.0, false))
    assert(str.contains(icon, "(said by go: go:icon is decorative)"), icon)
    let older = drawn_texts(inspector_canvas_ops(NODES, (30.0, 50.0, "go"), (), (), "a11y", 640.0, 400.0, false))
    assert(str.contains(older, "no accessibility tree"), older)
}

test "LOOM_DEBUG=inspect: the layer over a driven window follows the pointer; ⌃⌥⌘T switches the panel, ⌃⌥⌘I hides it" {
    // this suite runs without it: no layer, at no cost
    assert(!INSPECTOR_ON)
    let root = unwrap(fs.abs_path(fs.join(testing.snapshot_dir(), "..", "..")))
    let inspect_run = unwrap(os.exec([unwrap(os.exe_path()), "tests/fixtures/debug_inspect.ol"], { env: #{ "LOOM_DEBUG": "inspect" }, cwd: root }))
    assert_eq(inspect_run.code, 0, inspect_run.stderr + inspect_run.stdout)
    assert(str.contains(inspect_run.stdout, "shown true"), inspect_run.stdout)
    assert(str.contains(inspect_run.stdout, "button  up  "), inspect_run.stdout)
    assert(str.contains(inspect_run.stdout, "Inspector · nodes"), inspect_run.stdout)
    assert(str.contains(inspect_run.stdout, "Inspector · accessibility | Button  “Up”"), inspect_run.stdout)
    assert(str.contains(inspect_run.stdout, "hidden true"), inspect_run.stdout)
}
