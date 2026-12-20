//! counter — the smallest Loom program: a model, three messages, one
//! window, and the command table behind its keys and menu.
use lib.view { window, column, row, heading, text, button }
use lib.commands { command }

share let COMMANDS = [
    command("inc", "Add one", "inc", { keys: ["mod+up", "="], menu: "Count" }),
    command("dec", "Take one", "dec", { keys: ["mod+down", "-"], menu: "Count" }),
    command("reset", "Reset", "reset", { keys: ["mod+r"], menu: "Count" })
]

share fn init(args) = (0, [])

share fn update(m, msg) = match msg.tag {
    "inc" => (m + 1, []),
    "dec" => (m - 1, []),
    "reset" => (0, []),
    _ => (m, [])
}

share fn view(m) = window("main", { title: "Counter", size: (360, 220), min: (280, 200) },
    column({ pad: 24, gap: 16 }, [
        heading(1, "Counter"),
        text("count", "The count is " + to_string(m) + ".", { size: 16 }),
        row({ gap: 8 }, [
            button("dec", "Take one", "dec"),
            button("inc", "Add one", "inc", { primary: true }),
            button("reset", "Reset", "reset", { disabled: m == 0 })
        ])
    ]))

share let PROGRAM = { name: "Counter", module: "examples.counter.app", rtl: true, faces: ["window", "terminal"], init: init, update: update, view: view, commands: COMMANDS, handles: ["inc", "dec", "reset"] }

