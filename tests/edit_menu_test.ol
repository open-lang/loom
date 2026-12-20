//! The Mac's standard Edit menu (an engine with `edit_menu`): AppKit's own
//! items first, routed by the engine to the focused field or to the
//! program's command for their chord; find commands in a Find submenu; and
//! nothing of it on an engine without it. The engine's contained problems
//! said where a person sees them. And the menu bar where the platform has
//! none (lib/menubar.ol): Loom's own, drawn in the window.
use lib.commands { command, menu_base, menu_spec, use_standard_edit, has_standard_edit_menu }
use lib.run { report_engine_problems, menu_bar_mode }
use lib.menubar { menu_bar_mnemonics, menu_bar_menu_for_chord, MENU_BAR_ROOM, menu_chord_text, menu_bar_title_key, menu_bar_item_key, menu_has_rows, menu_bar_rows, menus_with_edit, key_input_of_chord }
use lib.view { window, column, button }
use lib.layout { focus_order }
use lib.test { drive, click, press, hover, model, focused, bounds, text_of, find }

fn edit_menu_items(menu_bar) = first(filter(menu_bar, (menu) => menu.title == "Edit")).items

let EDIT_COMMANDS = [
    command("find", "Find", "find", { keys: ["mod+f"], menu: "Edit" }),
    command("next", "Find Next", "next", { keys: ["mod+g"], menu: "Edit" }),
    command("comment", "Toggle Comment", "comment", { keys: ["mod+/"], menu: "Edit" }),
    command("undo", "Undo Delete", "undo", { keys: ["mod+z"], menu: "Edit", override: true }),
    command("tcopy", "Copy", "tcopy", { keys: ["mod+c"], context: "canvas", hidden: true }),
    command("copy_path", "Copy Path", "cp", { keys: ["mod+c"], menu: "File", context: "list" })
]

test "the standard items come first in Edit, each with the contexts its chord is bound in" {
    let items = edit_menu_items(menu_base(EDIT_COMMANDS, "App", true))
    let standard_items = filter(items, (item) => typeof(item) != "String" && item.standard != ())
    assert_eq(map(standard_items, (item) => item.standard), ["undo", "redo", "cut", "copy", "paste", "paste_plain", "delete", "select_all"])
    assert_eq(items[2], "separator")
    assert_eq(first(filter(standard_items, (item) => item.standard == "copy")).contexts, ["canvas", "list"])
    assert_eq(first(filter(standard_items, (item) => item.standard == "undo")).contexts, ["global"])
    assert_eq(first(filter(standard_items, (item) => item.standard == "paste")).contexts, [])
    // the program's Undo is the standard item's now, not an item of its own
    assert_eq(len(filter(items, (item) => typeof(item) != "String" && item.id == "undo")), 0)
}

test "find commands go in a Find submenu after the standard items, the rest after it" {
    let items = edit_menu_items(menu_base(EDIT_COMMANDS, "App", true))
    let find_submenu = first(filter(items, (item) => typeof(item) != "String" && item.submenu != ()))
    assert_eq(find_submenu.label, "Find")
    assert_eq(map(find_submenu.submenu, (item) => (item.id, item.keys)), [("find", "mod+f"), ("next", "mod+g")])
    assert_eq(show(last(items).id), "comment")
}

test "a key a standard item has is left off any other item; an engine without the items keeps the menus as they were" {
    let menu_bar = menu_base(EDIT_COMMANDS, "App", true)
    let file_items = first(filter(menu_bar, (menu) => menu.title == "File")).items
    // copy_path is in a context, so it had no menu key anyway; a global one loses its
    let global_commands = [command("dup", "Duplicate", "dup", { keys: ["mod+c"], menu: "File", override: true })]
    let global_file_items = first(filter(menu_base(global_commands, "App", true), (menu) => menu.title == "File")).items
    assert_eq(first(global_file_items).keys, ())
    assert_eq(first(filter(menu_base(global_commands, "App", false), (menu) => menu.title == "File")).items[0].keys, "mod+c")
    // no standard items: Edit is the program's own, find commands in it
    let plain_edit_items = edit_menu_items(menu_base(EDIT_COMMANDS, "App", false))
    assert_eq(map(filter(plain_edit_items, (item) => typeof(item) != "String"), (item) => item.id), ["find", "next", "comment", "undo"])
    assert_eq(len(filter(file_items, (item) => typeof(item) != "String")), 1)
}

test "Edit is there with the standard items even when no command asks for it, after File" {
    let menu_bar = menu_base([command("open", "Open", "open", { keys: ["mod+o"], menu: "File" })], "App", true)
    assert_eq(map(menu_bar, (menu) => menu.title), ["App", "File", "Edit"])
    assert_eq(len(edit_menu_items(menu_bar)), 9)
    assert_eq(map(menu_base([command("open", "Open", "open", { menu: "File" })], "App", false), (menu) => menu.title), ["App", "File"])
}

test "the spec a frame sends keeps the standard items as they are" {
    let spec = menu_spec(EDIT_COMMANDS, "App", #{}, true)
    let copy = first(filter(edit_menu_items(spec), (item) => typeof(item) != "String" && item.standard == "copy"))
    assert_eq(copy, { id: "loom.edit.copy", standard: "copy", contexts: ["canvas", "list"] })
}

test "headless menus are the program's own on every platform; a real window's take the standard items where the engine makes them" {
    let _off = use_standard_edit(false)
    assert_eq(has_standard_edit_menu(), false)
    assert_eq(len(filter(edit_menu_items(menu_base(EDIT_COMMANDS, "App")), (item) => typeof(item) != "String" && item.standard != ())), 0)
    let _on = use_standard_edit(true)
    assert_eq(has_standard_edit_menu(), gui.platform().edit_menu == true)
    let _back = use_standard_edit(false)
}

test "a problem the engine contained is said, with where" {
    let folder = fs.join(testing.snapshot_dir(), "..", ".recordings", "edit-menu")
    let _removed = fs.remove_dir_all(folder)
    let _created = fs.create_dir_all(folder)
    let log_path = fs.join(folder, "run.log")
    report_engine_problems([{ src: "gui", event: { kind: "problem", where: "render", message: "render: boom" } },
                        { src: "gui", event: { kind: "key" } }], log_path)
    let said = unwrap(fs.read_file(log_path))
    assert(str.contains(said, "the engine contained a problem in render (the program goes on): render: boom"), said)
}

// ── the menu bar drawn in the window (lib/menubar.ol) ────────────────

fn bar_view(probe_model) = window("w", { size: (640, 400) }, column({ key: "body", gap: 8, pad: 8, height: "fill" }, [
    button("one", "One", "noop"), button("two", "Two", "noop")]))

let BAR_PROGRAM = { name: "Probe", init: (args) => ({ got: [], wrap: true }, []), view: bar_view,
    update: (probe_model, message) => (#{ ...probe_model, "got": probe_model.got + [(message.tag, message.source)] }, []),
    commands: [command("save", "Save", "save", { keys: ["mod+s"], menu: "File" }),
               command("open", "Open…", "open", { keys: ["mod+shift+o"], menu: "File" }),
               command("close", "Close", "close", { keys: ["mod+w"], menu: "File", section: "closing", when: (probe_model) => false }),
               command("wrap", "Wrap Lines", "wrap", { menu: "View", checked: (probe_model) => probe_model.wrap })],
    handles: ["noop", "save", "open", "close", "wrap"] }

let FILE_TITLE_KEY = menu_bar_title_key(1)
let EDIT_TITLE_KEY = menu_bar_title_key(2)
let VIEW_TITLE_KEY = menu_bar_title_key(3)

test "the menu bar is drawn only where the platform has none, and never in a headless window" {
    assert_eq(menu_bar_mode({ native_menu: true }, ()), "off")
    assert_eq(menu_bar_mode({ native_menu: false }, ()), "drawn")
    assert_eq(menu_bar_mode({ native_menu: false }, (640, 400)), "off")
    assert_eq(find(drive(BAR_PROGRAM), "loom:menubar"), ())
}

test "a menu's keys are written as the platform writes them" {
    assert_eq(menu_chord_text("mod+shift+p", "linux"), "Ctrl+Shift+P")
    assert_eq(menu_chord_text("mod+shift+p", "macos"), "⇧⌘P")
    assert_eq(menu_chord_text("alt+down", "linux"), "Alt+Down")
    assert_eq(menu_chord_text("f5", "windows"), "F5")
    assert_eq(menu_chord_text("mod+/", "linux"), "Ctrl+/")
    // the Mac's standard Edit items are AppKit's; the drawn bar shows its own in their place, so Edit always has rows
    assert_eq(menu_has_rows({ title: "Edit", items: [{ id: "loom.edit.undo", standard: "undo" }, "separator"] }), true)
    assert_eq(menu_has_rows({ title: "Window", items: ["separator"] }), false)
    let edit_rows = menu_bar_rows({ title: "Edit", items: [{ id: "find", label: "Find" }] }, [], (), "linux")
    assert_eq(map(filter(edit_rows, (row) => row != "separator"), (row) => (row.label, row.keys)),
        [("Undo", "Ctrl+Z"), ("Redo", "Ctrl+Shift+Z"), ("Cut", "Ctrl+X"), ("Copy", "Ctrl+C"), ("Paste", "Ctrl+V"), ("Select All", "Ctrl+A"), ("Find", ())])
    assert_eq(map(menus_with_edit([{ title: "App", items: [] }, { title: "File", items: [] }, { title: "View", items: [] }]), (menu) => menu.title), ["App", "File", "Edit", "View"])
    assert_eq(key_input_of_chord("mod+shift+z").mods, { mod: true, ctrl: false, alt: false, shift: true, super: false })
    assert_eq(menu_has_rows({ title: "File", items: [{ id: "save", label: "Save" }] }), true)
}

test "the drawn bar is over the window's content, and is not in its focus order" {
    let session = drive(BAR_PROGRAM, { menu_bar: "drawn" })
    assert_eq(map(range(0, 4), (index) => text_of(session, menu_bar_title_key(index) + ":l")), ["Probe", "File", "Edit", "View"])
    assert_eq(bounds(session, "body")[1], to_float(MENU_BAR_ROOM))
    assert_eq(bounds(session, "body")[3], 400.0 - MENU_BAR_ROOM)
    // the first frame's focus is the program's first control, as without the bar
    assert_eq(focused(session), "one")
    assert_eq(map(focus_order(session.rt.windows.w.frame), (placed) => placed.gkey), ["one", "two"])
}

// A fresh session with the File menu open (a branched session shares its
// one headless window: its focus is the window's).
fn session_with_file_menu_open() = click(drive(BAR_PROGRAM, { menu_bar: "drawn" }), FILE_TITLE_KEY)

test "a title pressed opens its menu: keys, a greyed item, the arrows, Enter, and the focus back where it was" {
    let opened = session_with_file_menu_open()
    assert_eq(opened.rt.menu_bar.open.index, 1)
    assert_eq(text_of(opened, menu_bar_item_key(1) + ":l"), "Open…")
    assert(text_of(opened, menu_bar_item_key(1) + ":k") != "")
    // Close does not apply (its `when`): shown, never chosen (row 2 is the separator before it)
    assert_eq(find(opened, menu_bar_item_key(3)).node.props.disabled, true)
    // the first arrow shows the row the focus is on, the next moves; past the last row that can be chosen is the first
    let on_open_row = press(press(opened, "down"), "down")
    assert_eq(focused(on_open_row), menu_bar_item_key(1))
    let gone_round = press(press(on_open_row, "down"), "up")
    assert_eq(focused(gone_round), menu_bar_item_key(1))
    let chosen = press(gone_round, "enter")
    assert_eq(chosen.rt.menu_bar.open, ())
    assert_eq(model(chosen).got, [("open", "menu")])
    assert_eq(focused(chosen), "one")
}

test "with a menu open the pointer over another title opens that one, ← → walk them, Escape and a press outside close it" {
    assert_eq(hover(session_with_file_menu_open(), VIEW_TITLE_KEY).rt.menu_bar.open.index, 3)
    assert_eq(press(session_with_file_menu_open(), "right").rt.menu_bar.open.index, 2)
    assert_eq(press(session_with_file_menu_open(), "left").rt.menu_bar.open.index, 0)
    let escaped = press(session_with_file_menu_open(), "escape")
    assert_eq(escaped.rt.menu_bar.open, ())
    assert_eq(focused(escaped), "one")
    // a toggle's check is the model's, and F10 opens the first menu from the keyboard
    assert_eq(text_of(click(escaped, VIEW_TITLE_KEY), menu_bar_item_key(0) + ":c"), "✓")
    assert_eq(press(drive(BAR_PROGRAM, { menu_bar: "drawn" }), "f10").rt.menu_bar.open.index, 0)
    // a press outside closes the menu and is that alone: the button under it is not pressed, the next press is
    let pressed_outside = click(session_with_file_menu_open(), "two")
    assert_eq(pressed_outside.rt.menu_bar.open, ())
    assert_eq(model(pressed_outside).got, [])
    assert_eq(model(click(pressed_outside, "two")).got, [("noop", "pointer")])
}

// BAR_PROGRAM with a command on mod+a (`override`: it is one of the standard chords), to hear the Edit menu's Select All arrive as that key.
let SELECT_ALL_PROGRAM = { name: "Probe", init: (args) => ({ got: [], wrap: true }, []), view: bar_view,
    update: (probe_model, message) => (#{ ...probe_model, "got": probe_model.got + [(message.tag, message.source)] }, []),
    commands: [command("save", "Save", "save", { keys: ["mod+s"], menu: "File" }),
               command("everything", "Select Everything", "everything", { keys: ["mod+a"], menu: "View", override: true })],
    handles: ["noop", "save", "everything"] }

test "the drawn bar's own Edit rows press their chord in the window: Select All reaches the program as mod+a" {
    let opened = click(drive(SELECT_ALL_PROGRAM, { menu_bar: "drawn" }), EDIT_TITLE_KEY)
    assert_eq(text_of(opened, menu_bar_item_key(0) + ":l"), "Undo")
    // rows 0 Undo, 1 Redo, 2 a separator, 3 Cut, 4 Copy, 5 Paste, 6 a separator, 7 Select All
    let picked = click(opened, menu_bar_item_key(7))
    assert_eq(picked.rt.menu_bar.open, ())
    assert_eq(map(model(picked).got, (heard) => heard[0]), ["everything"])
}

test "the focus inside an open menu is Loom's own: the program still has it where it was" {
    let hears_focus = #{ ...BAR_PROGRAM, "runtime_messages": true,
        "update": (probe_model, message) => (if message.tag == "loom.focused" => #{ ...probe_model, "got": probe_model.got + [message.arg] } else => probe_model, []) }
    let opened = press(click(drive(hears_focus, { menu_bar: "drawn" }), FILE_TITLE_KEY), "down")
    assert_eq(focused(opened), menu_bar_item_key(0))
    assert_eq(filter(model(opened).got, (key) => key != "one"), [])
}

test "Alt with a title's letter opens its menu, and another's while one is open; the letters are underlined while the keyboard walks the bar" {
    // a title's letter is its first that no title before it took
    assert_eq(menu_bar_mnemonics(["File", "Edit", "View", "Mode", "Go", "Code", "Format", "Run", "Git", "Help"]),
        [(0, "f"), (0, "e"), (0, "v"), (0, "m"), (0, "g"), (0, "c"), (1, "o"), (0, "r"), (1, "i"), (0, "h")])
    assert_eq(menu_bar_mnemonics(["Go", "Go", "…", "2D"]), [(0, "g"), (1, "o"), (), (1, "d")])
    let bar_menus = map(["Probe", "File", "Edit", "View"], (title) => { title: title })
    assert_eq(map(["alt+f", "alt+e", "alt+v", "alt+p", "alt+x", "f", "mod+f", "alt+shift+f", "alt+left"], (chord) => menu_bar_menu_for_chord(bar_menus, chord)), [1, 2, 3, 0, (), (), (), (), ()])
    // Alt+F: File's menu, its first row focused, every title's letter underlined
    let session = drive(BAR_PROGRAM, { menu_bar: "drawn" })
    assert_eq(find(session, FILE_TITLE_KEY + ":l").node.props.spans, (), "no letters while the bar is not walked")
    let opened = press(session, "alt+f")
    assert_eq(opened.rt.menu_bar.open.index, 1)
    assert_eq(focused(opened), menu_bar_item_key(0))
    assert_eq(map([FILE_TITLE_KEY, EDIT_TITLE_KEY, VIEW_TITLE_KEY], (title_key) => find(opened, title_key + ":l").node.props.spans), [[(0, 1, { underline: true })], [(0, 1, { underline: true })], [(0, 1, { underline: true })]])
    // Alt+V with File open: View's; a letter no title has changes nothing
    let on_view = press(opened, "alt+v")
    assert_eq(on_view.rt.menu_bar.open.index, 3)
    assert_eq(press(on_view, "alt+x").rt.menu_bar.open.index, 3)
    // Escape closes it, the focus back where it was, the letters gone
    let closed = press(on_view, "escape")
    assert_eq((closed.rt.menu_bar.open, focused(closed)), ((), "one"))
    assert_eq(find(closed, FILE_TITLE_KEY + ":l").node.props.spans, ())
    // a menu opened by the pointer shows no letters; F10 does
    assert_eq(find(session_with_file_menu_open(), FILE_TITLE_KEY + ":l").node.props.spans, ())
    assert_eq(find(press(drive(BAR_PROGRAM, { menu_bar: "drawn" }), "f10"), FILE_TITLE_KEY + ":l").node.props.spans, [(0, 1, { underline: true })])
    // with no drawn bar (a Mac's own menus) Alt+F is the program's as before
    assert_eq(press(drive(BAR_PROGRAM), "alt+f").rt.menu_bar.open, ())
}
