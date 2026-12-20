// Run by tests/inspector_test.ol with LOOM_DEBUG=inspect: the inspector
// over a driven window — the pointer over a button outlines it and the
// panel says its ancestors; ⌃⌥⌘T says what a screen reader is given;
// ⌃⌥⌘I hides it.
use lib.view { window, column, row, text, button }
use lib.test { drive, press, find, pointer_at, node }

let p = #{ "name": "Inspect", "init": (a) => (0, []), "update": (m, x) => if x.tag == "up" => (m + 1, []) else => (m, []),
    "view": (m) => window("w", #{ "size": (640, 400) }, column(#{ "key": "col", "pad": 12, "gap": 8 },
        [text("n", "n " + to_string(m)), row(#{ "key": "bar", "gap": 4 }, [button("up", "Up", "up")])])),
    "handles": ["up"] }
let texts = (s) => {
    let c = find(s, "loom:inspect:c")
    if c == () => "no layer" else => join(map(filter(c.node.props.ops, (o) => o.op == "text"), (o) => o.text), " | ")
}
let s0 = drive(p, #{ "size": (640, 400) })
println("shown " + show(find(s0, "loom:inspect:c") != ()))
let up = find(s0, "up")
let s1 = pointer_at(s0, "move", up.abs[0] + 4.0, up.abs[1] + 4.0)
println("nodes " + texts(s1))
let s2 = press(s1, "mod+ctrl+alt+t")
println("a11y " + texts(s2))
let s3 = press(s2, "mod+ctrl+alt+i")
println("hidden " + show(find(s3, "loom:inspect:c") == ()))
