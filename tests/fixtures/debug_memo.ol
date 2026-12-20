// Run by tests/debug_test.ol with LOOM_DEBUG set (it is read once a
// process): a memo whose inputs hold the count but whose build reads the
// label too, and one whose inputs hold what it reads.
use lib.view { window, column, text, memo }
use lib.commands { command }
use lib.test { drive, press, text_of }

let p = #{ "init": (a) => (#{ "n": 0, "label": "first" }, []),
    "update": (m, x) => if x.tag == "relabel" => (map_set(m, "label", "second"), []) else if x.tag == "up" => (map_set(m, "n", m.n + 1), []) else => (m, []),
    "view": (m) => window("w", #{ "size": (240, 120) }, column(#{}, [
        memo("good", [m.n], () => text("n", "n " + to_string(m.n))),
        memo("bad", [m.n], () => text("l", m.label))])),
    "commands": [command("relabel", "Relabel", "relabel", #{ "keys": ["mod+l"] }), command("up", "Up", "up", #{ "keys": ["mod+u"] })],
    "handles": ["relabel", "up"] }
let s = drive(p, #{ "size": (240, 120) }) |> press("mod+u") |> press("mod+l") |> press("mod+u")
println("label shown: " + text_of(s, "l"))
