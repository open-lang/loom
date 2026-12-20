//! notes — a markdown note in Loom's styled editor (lib/editor.ol with
//! lib/markdown.ol's mode): the source styled as it is typed, the formats
//! by key and menu, lists that continue, `@` people and `#` issues
//! suggested at the caret, undo in steps, and the input method.
use lib.view { window, column, row, text }
use lib.commands { command }
use lib.editor { editor_state, editor, editor_popover, editor_update, editor_query, editor_suggest, editor_text, editor_undo, editor_redo }
use lib.markdown { MARKDOWN, toggle_markdown_bold, toggle_markdown_italic, toggle_markdown_code, insert_markdown_link, toggle_markdown_bullets, toggle_markdown_numbers, toggle_markdown_task }

share let PEOPLE = ["ann", "bob", "carol", "dmitri", "eve"]
share let ISSUES = [("NT-1", "Fix the login"), ("NT-2", "Write the docs"), ("NT-12", "Ship the editor")]

share let COMMANDS = [
    command("bold", "Bold", "fmt:bold", { keys: ["mod+b"], menu: "Format", context: "textarea" }),
    command("italic", "Italic", "fmt:italic", { keys: ["mod+i"], menu: "Format", context: "textarea" }),
    command("code", "Code", "fmt:code", { keys: ["mod+e"], menu: "Format", context: "textarea" }),
    command("link", "Link", "fmt:link", { keys: ["mod+k"], menu: "Format", context: "textarea" }),
    command("numbers", "Numbered List", "fmt:numbers", { keys: ["mod+shift+7"], menu: "Format", context: "textarea" }),
    command("bullets", "Bulleted List", "fmt:bullets", { keys: ["mod+shift+8"], menu: "Format", context: "textarea" }),
    command("task", "Task", "fmt:task", { keys: ["mod+shift+x"], menu: "Format", context: "textarea" })
]

share fn init(args) = ({ note: editor_state(if len(args) > 0 => args[0] else => "", MARKDOWN) }, [])

// What the open suggestions offer for what was typed after `@` or `#`.
fn suggestions(q) = {
    if q == () => [] else => {
        let s = str.to_lower(q.query)
        if q.trigger == "@" => map(filter(PEOPLE, (p) => str.starts_with(p, s)), (p) => { label: p, detail: "", insert: "@" + p })
        else => map(filter(ISSUES, (i) => str.contains(str.to_lower(i[0] + " " + i[1]), s)), (i) => { label: i[0], detail: i[1], insert: i[0] })
    }
}

fn fmt(st, name) = match name {
    "bold" => toggle_markdown_bold(st),
    "italic" => toggle_markdown_italic(st),
    "code" => toggle_markdown_code(st),
    "link" => insert_markdown_link(st),
    "numbers" => toggle_markdown_numbers(st),
    "bullets" => toggle_markdown_bullets(st),
    "task" => toggle_markdown_task(st),
    "undo" => editor_undo(st),
    "redo" => editor_redo(st),
    _ => st
}

share fn update(m, msg) = match msg.tag {
    "note" => {
        let (st, fx) = editor_update(m.note, msg)
        (map_set(m, "note", editor_suggest(st, suggestions(editor_query(st)))), fx)
    },
    "fmt" => (map_set(m, "note", fmt(m.note, msg.arg)), []),
    _ => (m, [])
}

fn words(t) = len(filter(str.split(str.replace(t, "\n", " "), " "), (w) => w != ""))

share fn view(m) = {
    let st = m.note
    window("main", { title: "Notes", size: (720, 520), min: (420, 300) },
        column({ pad: 16, gap: 8 }, [
            editor("note", st, "note", { height: "fill", name: "Note", placeholder: "Write in markdown" }),
            editor_popover("note", st, "note"),
            row({ gap: 8 }, [text("words", to_string(words(editor_text(st))) + " words", { muted: true, size: 12 })])
        ]))
}

share let PROGRAM = { name: "Notes", module: "examples.notes.app", init: init, update: update, view: view, commands: COMMANDS, handles: ["note", "fmt"] }
