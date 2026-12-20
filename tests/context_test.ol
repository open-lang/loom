//! Context menus: a node's `context` (a list, or a function of the model
//! and the row under the pointer) opened by a right click, Shift-F10 or
//! `show_context`; commands' labels, keys and `when` in it; submenus;
//! separators tidied; the item chosen sends its message; a list's
//! labelled items as assistive actions; what the platform is asked to
//! show; Loom's own menu on an engine without one.
use lib.view { window, column, row, text, button, tree_view, list_view, popover, textarea }
use lib.kit { kit_field }
use lib.effects { show_context, focus }
use lib.commands { command }
use lib.message { msg }
use lib.test { drive, click, press, model, find, settle, right_click, context_items, context_shown, choose, dismiss_context, act, actions_of, focused, bounds, selection_of, caret_at }

fn tree_context_menu(state, row_id) = {
    let is_folder = row_id == "src" || row_id == "docs"
    [if is_folder => { label: "New File…", msg: msg("new_file", row_id) } else => { label: "Open", msg: msg("open", row_id) },
     "separator",
     { label: "Rename…", msg: msg("rename", row_id) },
     { label: "Move to Trash", msg: msg("trash", row_id), enabled: state.locked != true },
     "separator", "separator",
     { command: "save" },
     { label: "Copy", submenu: [{ label: "Path", msg: msg("copy", "abs:" + row_id) }, { label: "Relative Path", msg: msg("copy", "rel:" + row_id) }] },
     "separator"]
}

let TREE_ROOTS = [{ id: "src", label: "src", children: [{ id: "main", label: "main.ol" }] },
                { id: "docs", label: "docs", children: [] , branch: true },
                { id: "readme", label: "README.md" }]

fn context_menu_view(state) = window("w", { size: (520, 360) }, row({ gap: 8, pad: 8 }, [
    tree_view("tree", TREE_ROOTS, ["src"], state.sel, "sel", "toggle", { width: 200, height: 300, name: "Files", context: tree_context_menu }),
    column({ gap: 8 }, [
        button("btn", "Thing", "noop", { context: [{ label: "Cut", msg: "cut", keys: "mod+x" }, { label: "Off", msg: "off", enabled: false },
                                                    { label: "Wrap", msg: "wrap", checked: true }, (), { label: "Gone", msg: () }] }),
        list_view("list", ["one", "two", "three"], 0, "pick", { width: 160, height: 120, context: [{ label: "Remove", msg: "remove" }] }),
        button("plain", "Plain", "noop")])]))

fn context_menu_update(state, message) = match message.tag {
    "sel" => (map_set(state, "sel", message.arg), []),
    "pick" => (map_set(state, "pick", message.arg), []),
    "menu" => (state, [show_context("tree")]),
    "noop" | "toggle" | "save" | "cut" | "off" | "wrap" => (map_set(state, "got", state.got + [message.tag]), []),
    _ => (state |> map_set("got", state.got + [message.tag + ":" + show(message.arg)]) |> map_set("sources", (state.sources ?? []) + [message.source]), [])
}

let CONTEXT_MENU_PROGRAM = { init: (args) => ({ sel: "readme", got: [], locked: false }, []), update: context_menu_update, view: context_menu_view,
            commands: [command("save", "Save", "save", { keys: ["mod+s"], menu: "File" }), command("menu", "Context Menu", "menu", { keys: ["mod+."] })],
            handles: ["sel", "pick", "menu", "noop", "toggle", "save", "cut", "off", "wrap", "new_file", "open", "rename", "trash", "copy", "remove"] }

fn menu_labels(items) = map(items, (item) => if item == "separator" => "-" else => item.label)

fn tree_row_key(session, label) = {
    // a tree's rows are placed as `tree:<i>`: the one showing `label`
    let mut row_key = ()
    for i in range(0, 8) {
        let placed = find(session, "tree:" + to_string(i))
        if row_key == () && placed != () && placed.gop.text == label => { row_key = "tree:" + to_string(i) }
    }
    row_key
}

test "a tree's menu is the function's for the row under the pointer" {
    let session = drive(CONTEXT_MENU_PROGRAM)
    let folder = context_items(session, tree_row_key(session, "src"))
    // separators only between items, a command's label and keys, a submenu
    assert_eq(menu_labels(folder), ["New File…", "-", "Rename…", "Move to Trash", "-", "Save", "Copy"])
    let save = filter(folder, (item) => item != "separator" && item.label == "Save")[0]
    assert_eq(save.keys, "mod+s")
    assert_eq(menu_labels(filter(folder, (item) => item != "separator" && item.label == "Copy")[0] |> map_get("submenu")), ["Path", "Relative Path"])
    let file = context_items(session, tree_row_key(session, "main.ol"))
    assert_eq(menu_labels(file)[0], "Open")
    // the item chosen sends its message, the row's id in it
    let after_rename = choose(session, tree_row_key(session, "main.ol"), "Rename…")
    assert_eq(model(after_rename).got, ["rename:main"])
    let after_copy = choose(after_rename, tree_row_key(after_rename, "docs"), "Copy > Relative Path")
    assert_eq(model(after_copy).got[1], "copy:rel:docs")
    assert_eq(context_shown(after_copy), ())
    // a command's item sends the command's message
    let after_save = choose(after_copy, tree_row_key(after_copy, "README.md"), "Save")
    assert_eq(model(after_save).got[2], "save")
    // the right click selected nothing
    assert_eq(model(after_save).sel, "readme")
}

test "an item the model disables is disabled; choosing it fails, dismissing sends nothing" {
    let session = drive(CONTEXT_MENU_PROGRAM) |> (started) => map_set(started, "rt", map_set(started.rt, "model", map_set(model(started), "locked", true)))
    let items = context_items(session, tree_row_key(session, "README.md"))
    let trash = filter(items, (item) => item != "separator" && item.label == "Move to Trash")[0]
    assert_eq(trash.enabled, false)
    let after_dismiss = dismiss_context(right_click(session, tree_row_key(session, "README.md")))
    assert_eq(context_shown(after_dismiss), ())
    assert_eq(model(after_dismiss).got, [])
}

test "a list given as the context: its states, its labelled items the node's assistive actions" {
    let session = drive(CONTEXT_MENU_PROGRAM)
    let items = context_items(session, "btn")
    // an item with no message is disabled; () items are left out
    assert_eq(map(items, (item) => (item.label, item.enabled, item.keys, item.checked)),
              [("Cut", true, "mod+x", ()), ("Off", false, (), ()), ("Wrap", true, (), true), ("Gone", false, (), ())])
    assert_eq(model(choose(session, "btn", "Wrap")).got, ["wrap"])
    assert_eq(actions_of(session, "btn"), ["Cut", "Off", "Wrap", "Gone"])
    let after_cut = act(session, "btn", "Cut")
    assert_eq(model(after_cut).got, ["cut"])
    // a disabled one does nothing
    assert_eq(model(act(after_cut, "btn", "Off")).got, ["cut"])
    // a list's item takes the row under the pointer
    let after_remove = choose(session, "list:2", "Remove")
    assert_eq(model(after_remove).got, ["remove:2"])
    // a node with no context and no actions: nothing opens
    assert_eq(context_items(session, "plain"), [])
}

test "Shift-F10 and show_context open the menu for the selected row" {
    let session = drive(CONTEXT_MENU_PROGRAM)
    let with_menu = press(click(session, tree_row_key(session, "README.md")), "shift+f10")
    assert_eq(model(with_menu).sel, "readme")
    assert_eq(menu_labels(context_shown(with_menu))[0], "Open")
    let after_rename = choose(with_menu, (), "Rename…")
    assert_eq(model(after_rename).got, ["rename:readme"])
    let after_command = press(after_rename, "mod+.")
    assert_eq(menu_labels(context_shown(after_command))[0], "Open")
}

test "a native menu is asked of the platform without messages, and its choice comes back" {
    let session = drive(CONTEXT_MENU_PROGRAM, { context_menus: "native" })
    let after_right_click = right_click(session, tree_row_key(session, "src"))
    let asked = after_right_click.natives
    assert_eq(len(asked), 1)
    let (window_key, menu_spec, pointer_x, pointer_y) = asked[0]
    assert_eq(window_key, "w")
    assert(pointer_x > 8.0 && pointer_y > 8.0, show((pointer_x, pointer_y)))
    assert_eq(map(menu_spec, (item) => if item == "separator" => "-" else => item.id), ["0", "-", "2", "3", "-", "6", "7"])
    assert_eq(menu_spec[5].keys, "mod+s")
    assert_eq(menu_spec[0].msg, ())
    assert_eq(map(menu_spec[6].submenu, (item) => item.id), ["7.0", "7.1"])
    let after_choice = choose(after_right_click, (), "Path")
    assert_eq(model(after_choice).got, ["copy:abs:src"])
}

// A styled field with a menu, its caret moved by keys.
fn styled_field_view(state) = window("w", { size: (420, 300) }, column({ pad: 8, gap: 8 }, [
    button("top", "Top", "noop"),
    textarea("note", state.text, "text", { rich: true, width: 360, height: 200, context: [{ label: "Cut", msg: "cut", keys: "mod+x" }] })]))
let STYLED_FIELD_PROGRAM = { init: (args) => ({ text: "one\ntwo\nthree words here\nfour", got: [] }, []), view: styled_field_view,
            update: (state, message) => if message.tag == "text" => (map_set(state, "text", if typeof(message.arg) == "String" => message.arg else => state.text), []) else => (map_set(state, "got", state.got + [message.tag]), []),
            handles: ["text", "noop", "cut"] }

test "a native menu is asked for at the pointer, in the window's points" {
    let session = drive(CONTEXT_MENU_PROGRAM, { context_menus: "native" })
    let button_box = bounds(session, "btn")
    // right_click presses a node's middle
    let middle = (to_float(button_box[0]) + to_float(button_box[2]) / 2.0, to_float(button_box[1]) + to_float(button_box[3]) / 2.0)
    let after_right_click = right_click(session, "btn")
    let asked = after_right_click.natives
    assert_eq(len(asked), 1)
    let (window_key, menu_spec, pointer_x, pointer_y) = asked[0]
    assert_eq((pointer_x, pointer_y), middle)
}

test "Shift-F10 in a styled field opens its menu under the caret, not at the field's corner" {
    let started = drive(STYLED_FIELD_PROGRAM, { context_menus: "native" })
    let session = press(press(press(click(started, "note"), "down"), "down"), "end")
    let caret = caret_at(session)
    assert(caret != (), "the caret is known")
    let with_menu = press(session, "shift+f10")
    let asked = with_menu.natives
    assert_eq(len(asked), 1)
    let (window_key, menu_spec, pointer_x, pointer_y) = asked[0]
    let field_box = bounds(session, "note")
    // the third line's end, well right of and below the field's corner
    assert(pointer_x > to_float(field_box[0]) + 24.0 && pointer_y > to_float(field_box[1]) + 40.0, "at the caret: " + show((pointer_x, pointer_y)) + " field " + show(field_box) + " caret " + show(caret))
    assert(pointer_y >= to_float(caret[1]) + to_float(caret[3]) - 1.0 && pointer_y <= to_float(caret[1]) + to_float(caret[3]) + 1.0, "under the caret: " + show((pointer_x, pointer_y)) + " caret " + show(caret))
}

test "an engine without native menus draws Loom's action menu" {
    let session = drive(CONTEXT_MENU_PROGRAM, { context_menus: "drawn" })
    let after_right_click = right_click(session, tree_row_key(session, "src"))
    assert(find(after_right_click, "loom:actions") != (), "the drawn menu opens")
    // at the pointer (the row's middle), not under the whole tree
    let row_box = bounds(session, tree_row_key(session, "src"))
    let menu_box = bounds(after_right_click, "loom:actions")
    assert(menu_box[0] >= row_box[0] + row_box[2] / 2.0 - 1.0 && menu_box[0] <= row_box[0] + row_box[2] / 2.0 + 1.0 && menu_box[1] >= row_box[1] + row_box[3] / 2.0 && menu_box[1] <= row_box[1] + row_box[3] / 2.0 + 6.0,
           "the drawn menu at the pointer: " + show(menu_box) + " row " + show(row_box))
    assert_eq(context_shown(after_right_click), ())
    // its items flattened: a submenu's under its name, no separators
    let after_keys = press(press(press(press(press(press(after_right_click, "down"), "down"), "down"), "down"), "down"), "enter")
    assert_eq(model(after_keys).got, ["copy:rel:src"])
    // the item's message says it came from a context menu, as a native menu's does (not from a key)
    assert_eq(model(after_keys).sources, ["context"])
}

// A rename's field over a tree's row: the popover `over` it, from an
// inset to the row's end; the name before its extension selected.
fn rename_field_view(state) = window("w", { size: (400, 300) }, column({ pad: 8 }, [
    tree_view("tree", TREE_ROOTS, ["src"], "main", "sel", "toggle", { width: 240, height: 260, name: "Files" }),
    popover("ren", "tree:1", row({ key: "ren:w", height: 24, width: "fill" }, [kit_field("ren:f", state.name, "name", { width: "fill", select: (0, 4, 1), on_submit: "ok" })]),
            { over: true, inset: 36, on_close: "cancel", name: "Rename" })]))

let RENAME_FIELD_PROGRAM = { init: (args) => ({ name: "main.ol", got: [] }, [focus("ren:f")]), view: rename_field_view,
            update: (state, message) => if message.tag == "name" => (map_set(state, "name", message.arg), []) else => (map_set(state, "got", state.got + [message.tag]), []),
            handles: ["name", "ok", "cancel", "sel", "toggle"] }

test "a field over a row: placed on it, its name selected, Enter and Escape heard" {
    let session = drive(RENAME_FIELD_PROGRAM)
    let row_box = bounds(session, "tree:1")
    let field_box = bounds(session, "ren:f")
    assert(field_box[1] >= row_box[1] - 0.5 && field_box[1] + field_box[3] <= row_box[1] + row_box[3] + 0.5, show((row_box, field_box)))
    assert_eq(to_int(field_box[0]), to_int(row_box[0] + 36.0))
    assert_eq(to_int(field_box[0] + field_box[2]), to_int(row_box[0] + row_box[2]))
    assert_eq(selection_of(session, "ren:f"), (0, 4))
    assert_eq(model(press(session, "enter")).got, ["ok"])
    assert_eq(model(press(session, "escape")).got, ["cancel"])
}
