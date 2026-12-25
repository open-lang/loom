//! workspace — a sidebar and a main pane in a split, tabs in the main
//! pane, and a build log that follows its end.
use lib.view { window, column, row, heading, text, button, list_view, tabs, split, log_view }
use lib.effects { every }

share let FILES = ["main.ol", "lib/app.ol", "lib/view.ol", "tests/app_test.ol", "README.md"]

share fn init(args) = ({ ratio: 0.3, file: 0, tab: 0, log: ["build started"], building: false }, [])

share fn update(m, msg) = match msg.tag {
    "resize" => (map_set(m, "ratio", msg.arg), []),
    "file" => (map_set(m, "file", msg.arg), []),
    "tab" => (map_set(m, "tab", msg.arg), []),
    "build" => (map_set(m, "building", true), []),
    "stop" => (map_set(m, "building", false), []),
    "tick" => (map_set(m, "log", m.log + ["compiled " + FILES[len(m.log) % len(FILES)] + " (" + to_string(len(m.log)) + ")"]), []),
    _ => (m, [])
}

share fn subscriptions(m) = if m.building => [every(250, "tick")] else => []

fn panel(m) = if m.tab == 0 =>
        column({ gap: 8 }, [heading(2, FILES[m.file]), text("preview", "The file's contents would show here.", { muted: true })])
    else => column({ gap: 8, height: "fill" }, [
        row({ gap: 8 }, [button("build", "Build", "build", { primary: true, disabled: m.building }),
                           button("stop", "Stop", "stop", { disabled: !m.building })]),
        log_view("log", m.log, { name: "Build log" })
    ])

share fn view(m) = window("main", { title: "Workspace", size: (760, 480), min: (640, 400) },
    split("split", m.ratio, "resize",
        column({ pad: 12, gap: 8 }, [text((), "Files", { muted: true, size: 12 }), list_view("files", FILES, m.file, "file", { name: "Files" })]),
        column({ pad: 16 }, [tabs("tabs", ["Preview", "Build"], m.tab, "tab", panel(m), { name: "Views" })]),
        { min: 200 }))

share let PROGRAM = { name: "Workspace", module: "examples.workspace.app", rtl: true, faces: ["window", "terminal"], init: init, update: update, view: view, subscriptions: subscriptions,
                       handles: ["resize", "file", "tab", "build", "stop", "tick"] }
