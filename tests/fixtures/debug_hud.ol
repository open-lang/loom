// Run by tests/debug_test.ol with LOOM_DEBUG=hud: the overlay over a
// driven window, and in the real loop (headless, from a script) ⌃⌥⌘H
// hiding it.
use lib.view { window, column, text, button }
use lib.commands { command }
use lib.test { drive, press, find, node, pixels }
use lib.run { run }
use lib.replay { read_recording }

let p = #{ "name": "Hud", "init": (a) => (0, []), "update": (m, x) => if x.tag == "up" => (m + 1, []) else => (m, []),
    "view": (m) => window("w", #{ "size": (640, 400) }, column(#{ "pad": 12 }, [text("n", "n " + to_string(m)), button("up", "Up", "up")])),
    "commands": [command("up", "Up", "up", #{ "keys": ["mod+u"] })], "handles": ["up"] }
let s = drive(p, #{ "size": (640, 400) }) |> press("mod+u") |> press("mod+u")
let hud = find(s, "loom:hud:c")
println("hud " + show(hud != ()) + " at " + show(hud.abs))
let said = join(map(filter(hud.node.props.ops, (o) => o.op == "text"), (o) => o.text), " | ")
println("says " + said)
// a picture of it, when asked for (a path)
let out = os.args()
if len(out) > 1 => { let _w = fs.write_bytes(out[1], pixels(s)) }
fn none(req, inbox, handles) = handles
let dir = fs.join("tests", ".recordings")
let _d = fs.create_dir_all(dir)
let rec = fs.join(dir, "debug-hud.lmr")
let key = (k, mods) => #{ "kind": "key", "key": k, "mods": mods, "wait": 0 }
let code = run(p, #{ "headless": (640, 400), "script": [key("u", #{ "mod": true }), key("h", #{ "mod": true, "ctrl": true, "alt": true }), #{ "kind": "end" }], "record": rec, "exit": false, "max_ms": 10000, "perform": none })
let r = read_recording(rec)
println("after the chord " + show(str.contains(r.end.frames.w, "loom:hud")) + " model " + r.end.model)
