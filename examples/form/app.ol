//! form — fields, a list, a checkbox, validation on save, and a second
//! window the model opens and closes (Help › About).
use lib.view { window, column, row, heading, text, button, input, textarea, checkbox, list_view, separator, spacer }
use lib.commands { command }

share let ROLES = ["Engineering", "Design", "Product", "Research", "Operations"]

share let COMMANDS = [
    command("save", "Save", "save", { keys: ["mod+s"], menu: "File" }),
    command("about", "About Profile", "about", { keys: ["f1"], menu: "Help" })
]

share fn init(args) = ({ name: "", email: "", role: 0, updates: true, notes: "",
                         errors: [], saved: (), about: false }, [])

fn validate(m) = {
    let name = str.trim(m.name)
    let email = str.trim(m.email)
    let e1 = if name == "" => ["Name is required."] else => []
    let e2 = if email == "" => ["Email is required."] else if !str.contains(email, "@") => ["Email needs an @."] else => []
    e1 + e2
}

fn save(m) = {
    let errors = validate(m)
    if len(errors) > 0 => #{ ...m, "errors": errors, "saved": () }
    else => #{ ...m, "errors": [], "saved": str.trim(m.name) }
}

share fn update(m, msg) = match msg.tag {
    "name" => (map_set(m, "name", msg.arg), []),
    "email" => (map_set(m, "email", msg.arg), []),
    "notes" => (map_set(m, "notes", msg.arg), []),
    "role" => (map_set(m, "role", msg.arg), []),
    "updates" => (map_set(m, "updates", msg.arg), []),
    "save" => (save(m), []),
    "about" => (map_set(m, "about", true), []),
    "close_about" => (map_set(m, "about", false), []),
    _ => (m, [])
}

fn status(m) = {
    let errors = m.errors
    if len(errors) > 0 => text("status", join(errors, " "), { color: "danger", wrap: true })
    else if m.saved != () => text("status", "Saved " + m.saved + "'s profile.", { color: "ok", wrap: true })
    else => text("status", "Changes are not saved yet.", { muted: true, wrap: true })
}

fn field(label, control) = column({ gap: 6, width: "fill" }, [text((), label, { size: 13, weight: 500, muted: true }), control])

fn main_window(m) = window("main", { title: "Profile", size: (560, 600), min: (420, 520) },
    column({ pad: 24, gap: 16 }, [
        heading(1, "Profile"),
        row({ gap: 12 }, [
            field("Name", input("name", m.name, "name", { placeholder: "Ada Lovelace", name: "Name", on_submit: "save" })),
            field("Email", input("email", m.email, "email", { placeholder: "ada@example.com", name: "Email", on_submit: "save" }))
        ]),
        field("Team", list_view("role", ROLES, m.role, "role", { name: "Team", height: 162 })),
        checkbox("updates", "Send me product updates", m.updates, "updates"),
        field("Notes", textarea("notes", m.notes, "notes", { name: "Notes", height: 88 })),
        separator(),
        row({ gap: 8, align: "center" }, [
            status(m),
            spacer(),
            button("save", "Save", "save", { primary: true })
        ])
    ]))

fn about_window(m) = window("about", { title: "About Profile", size: (320, 180), resizable: false, on_close: "close_about" },
    column({ pad: 24, gap: 12 }, [
        heading(2, "Profile"),
        text("about_text", "A Loom example: fields, a list, a checkbox, and this window, opened and closed by the model.", { wrap: true, muted: true }),
        row({ justify: "end" }, [button("close", "Close", "close_about")])
    ]))

share fn view(m) = if m.about => [main_window(m), about_window(m)] else => [main_window(m)]

share let PROGRAM = { name: "Profile", module: "examples.form.app", rtl: true, faces: ["window", "terminal"], init: init, update: update, view: view, commands: COMMANDS,
                       handles: ["name", "email", "notes", "role", "updates", "save", "about", "close_about"] }
