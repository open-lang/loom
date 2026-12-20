//! commands — the one table (SPEC §9): shortcuts, the menu bar, and the
//! boot check, from one declaration.
//!
//!   command(id, label, message, #{ keys, menu, context, when, checked,
//!                                  hidden, override })
//!
//! `keys` are chords: `"mod+s"` (command on macOS, ctrl elsewhere),
//! `"ctrl+shift+p"`, `"f5"`, `"alt+enter"`. `menu` places the command in
//! the menu bar: `"app"`, `"File"`, `"Edit"`, a custom title. `context`
//! narrows where its keys apply: a role of the focused node (`"input"`,
//! `"list"`, `"button"`) or `"global"` (the default). `when` is a
//! function of the model; the command applies only while it answers
//! true. `checked` (a function of the model) makes a toggle item;
//! `relabel` (a function of the model answering a label, or `()`) says
//! the item as the model stands — "Show as Text", "Show as Notebook".
//!
//! The boot check refuses: two commands with one id; one chord bound
//! twice in one context (unless every command binding it says `when`:
//! they take turns, the one whose `when` holds runs); a chord the platform's editing needs (copy,
//! paste, cut, select all, undo, redo, tab) bound without `override:
//! true`; a command whose message no arm handles; a key sequence (they
//! arrive with milestone L2).

use lib.message { message_of }

// The context of a command whose keys apply wherever the focus is.
let GLOBAL_CONTEXT = "global"
// The `menu` of a command in the application menu.
let APP_MENU = "app"
let EDIT_MENU_TITLE = "Edit"
// A menu item that is a line between groups.
let MENU_SEPARATOR = "separator"
// A rank no context has: any command that applies ranks below it.
let NO_MATCH_RANK = 1000
// A chord's slot in the boot check: `(the command binding it, whether that command has no when)`.
let SLOT_COMMAND_ID = 0
let SLOT_IS_UNCONDITIONAL = 1

fn command_options_or_empty(options) = options ?? #{}

/// A command: `id`, its `label` (the menu's and the help's), the
/// `message` it sends, and `options` (above).
share fn command(id, label, message, options = #{}) = {
    let options = command_options_or_empty(options)
    let keys = options.keys ?? []
    { id: id, label: label, msg: message_of(message), keys: if typeof(keys) == "String" => [keys] else => keys,
       menu: options.menu, section: options.section, context: options.context ?? GLOBAL_CONTEXT, when: options.when,
       checked: options.checked, relabel: options.relabel, hidden: options.hidden == true, override: options.override == true }
}

/// A command's label as `model` stands (its `relabel`'s, else its own).
share fn command_label(entry, model) = {
    let relabel = entry.relabel
    if relabel == () => entry.label else => relabel(model) ?? entry.label
}

let CHORD_MODIFIER_ORDER = ["ctrl", "alt", "shift", "super"]

/// A chord in one spelling: `mod` first, then ctrl, alt, shift, super,
/// then the key, lower-cased (`"Shift+Mod+P"` → `"mod+shift+p"`).
share fn chord_of(spec) = {
    // the same few dozen spellings, over and over (the boot check, the
    // menus, each key's dispatch): each read once a process
    let cached = map_get(cell.get(CHORD_SPELLING_CACHE), spec)
    if cached != () => return cached
    let chord = normalize_chord_spelling(spec)
    cell.set(CHORD_SPELLING_CACHE, map_set(cell.get(CHORD_SPELLING_CACHE), spec, chord))
    chord
}

let CHORD_SPELLING_CACHE = cell(#{})

fn normalize_chord_spelling(spec) = {
    let parts = map(str.split(str.to_lower(str.trim(spec)), "+"), (part) => str.trim(part))
    let key = parts[len(parts) - 1]
    let modifiers = take(parts, len(parts) - 1)
    let named = map(modifiers, (modifier) => if modifier == "cmd" || modifier == "command" => "super" else if modifier == "control" => "ctrl" else if modifier == "option" || modifier == "opt" => "alt" else => modifier)
    let ordered = filter(CHORD_MODIFIER_ORDER, (modifier) => contains(named, modifier))
    let head = if contains(named, "mod") => ["mod"] else => []
    join(head + ordered + [key], "+")
}

// The chords a key event can match: its `mod_chord` (the command key as
// `mod`) and its literal `chord`.
fn key_event_chords(event) = {
    let mod_chord = event.mod_chord
    let literal_chord = event.chord
    filter([if mod_chord == () => () else => chord_of(mod_chord), if literal_chord == () => () else => chord_of(literal_chord)], (chord) => chord != ())
}

/// The runtime's own commands: quit, and the text size (SPEC §11).
share let BUILTIN_COMMANDS = [
    command("loom.quit", "Quit", "loom.quit", { keys: ["mod+q"], menu: "app" }),
    command("loom.larger", "Larger Text", "loom.larger", { keys: ["mod+=", "mod+shift+="], menu: "View" }),
    command("loom.smaller", "Smaller Text", "loom.smaller", { keys: ["mod+-"], menu: "View" }),
    command("loom.actual_size", "Actual Size", "loom.actual_size", { keys: ["mod+0"], menu: "View" })
]

/// The command table a program runs with: its own, then the runtime's
/// whose id and chords it did not take.
share fn command_table_of(commands, builtins = true) = {
    let own = commands ?? []
    if !builtins => return own
    // the ids and chords taken, as sets: a program's few hundred commands
    // read once at every boot (lists and `contains` were quadratic)
    let mut ids = #{}
    let mut taken = #{}
    for entry in own {
        ids = map_set(ids, entry.id, true)
        for key in entry.keys { taken = map_set(taken, chord_of(key), true) }
    }
    let extra = filter(BUILTIN_COMMANDS, (builtin) => !map_has_key(ids, builtin.id) && len(filter(builtin.keys, (key) => map_has_key(taken, chord_of(key)))) == 0)
    own + extra
}

/// The command a key event triggers in `contexts` (the focused node's
/// role, then `"global"`), given the model: the most specific match, or `()`.
share fn command_for_key_event(table, event, contexts, model) = {
    let chords = key_event_chords(event)
    let mut found = ()
    let mut rank = NO_MATCH_RANK
    for entry in table {
        let context = entry.context
        let at = if context == GLOBAL_CONTEXT => len(contexts) else => col.index_of(contexts, context)
        let applies = at != () && (entry.when == () || (entry.when)(model) == true)
        if applies && at < rank && len(filter(entry.keys, (key) => contains(chords, chord_of(key)))) > 0 => {
            found = entry
            rank = at
        }
    }
    found
}

/// The command bound to `chord` in the global context whose `when` holds
/// for `model` (commands that take turns at one chord), or `()`: the one
/// the window's key runs.
share fn command_at_chord(table, chord, model) = {
    let wanted = chord_of(chord)
    for entry in table {
        if entry.context == GLOBAL_CONTEXT && (entry.when == () || (entry.when)(model) == true) && len(filter(entry.keys, (key) => chord_of(key) == wanted)) > 0 => return entry
    }
    ()
}

/// The command with `id`, or `()`.
share fn command_by_id(table, id) = {
    for entry in table { if entry.id == id => return entry }
    ()
}

/// The chords the platform's text editing and focus movement own.
share let RESERVED_CHORDS = ["mod+c", "mod+v", "mod+x", "mod+a", "mod+z", "mod+shift+z", "tab", "shift+tab"]

/// Every reason the table must not start the program, as text. `tags`
/// is the list of message tags the program handles, or `()` to skip that
/// check.
share fn check_commands(table, tags) = {
    let mut problems = []
    // the ids seen and the tags handled as sets: a table of a hundred
    // commands against a program of hundreds of arms, at every boot
    let mut ids = #{}
    let mut seen = #{}
    let handled = if tags == () => () else => fold(tags, #{}, (handled_so_far, tag) => map_set(handled_so_far, show(tag), true))
    for entry in table {
        let id = entry.id
        if map_has_key(ids, show(id)) => { problems = problems + ["two commands have the id \"" + show(id) + "\""] }
        ids = map_set(ids, show(id), true)
        for key in entry.keys {
            if str.contains(str.trim(key), " ") => { problems = problems + ["command \"" + show(id) + "\": the key sequence \"" + key + "\" is not supported yet (one chord per key)"] }
            let chord = chord_of(key)
            let slot = entry.context + " " + chord
            let other = map_get(seen, slot)
            // commands that take turns at a chord each say when they apply
            if other != () && (other[SLOT_IS_UNCONDITIONAL] || entry.when == ()) => { problems = problems + ["\"" + chord + "\" is bound twice in the " + entry.context + " context: by \"" + show(other[SLOT_COMMAND_ID]) + "\" and \"" + show(id) + "\""] }
            else if other == () => { seen = map_set(seen, slot, (id, entry.when == ())) }
            if contains(RESERVED_CHORDS, chord) && !entry.override && (entry.context == GLOBAL_CONTEXT || entry.context == "input" || entry.context == "textarea") => {
                problems = problems + ["command \"" + show(id) + "\" binds \"" + chord + "\", which text editing and focus need; say override: true to take it anyway"]
            }
        }
        let tag = entry.msg.tag
        if handled != () && !starts_with(show(tag), "loom.") && !map_has_key(handled, show(tag)) => {
            problems = problems + ["command \"" + show(id) + "\" sends \"" + show(tag) + "\", which no arm handles"]
        }
    }
    problems
}

/// The macOS menu bar as `gui.menu`'s spec: the application menu first
/// (titled `app_name`), then each menu in the order its first command
/// appears. Labels carry no shortcut text: the menu shows the keys.
share fn menu_spec(table, app_name, model, standard = has_standard_edit_menu()) = menu_checked(menu_base(table, app_name, standard), model)

// The Mac's standard Edit items (`gui.menu`'s `standard`) and the chords
// they answer to: AppKit's own items, sent to the focused field, else to
// the program as their chord.
let STANDARD_EDIT_MENU_ITEMS = [("undo", "mod+z"), ("redo", "mod+shift+z"), MENU_SEPARATOR, ("cut", "mod+x"), ("copy", "mod+c"),
                        ("paste", "mod+v"), ("paste_plain", ()), ("delete", ()), ("select_all", "mod+a")]
let STANDARD_EDIT_CHORDS = ["mod+z", "mod+shift+z", "mod+x", "mod+c", "mod+v", "mod+a"]

// The chords of a Find submenu's commands (Find, Find and Replace, Find
// Next, Find Previous, Use Selection for Find).
let FIND_MENU_CHORDS = ["mod+f", "mod+alt+f", "mod+g", "mod+shift+g", "mod+e"]

// Whether the menus are a real window's (`run` says so): headless
// windows (tests) keep the program's own menus on every platform.
let STANDARD_EDIT_MENU_WANTED = cell(false)

/// The menus are made for real windows (`on`): the Mac's standard Edit
/// items come in where the engine makes them. `run` says so for a real
/// window; headless runs keep the program's own menus.
share fn use_standard_edit(on) = cell.set(STANDARD_EDIT_MENU_WANTED, on == true)

/// Whether the menus get the Mac's standard Edit items: real windows
/// (`use_standard_edit`) on an engine that makes them (`gui.platform()`'s
/// `edit_menu`); an older olang, or one without `gui`, gets the program's
/// own items only.
share fn has_standard_edit_menu() = cell.get(STANDARD_EDIT_MENU_WANTED) && match attempt(() => gui.platform()) { Ok(platform) => platform.edit_menu == true, Err(failure) => false }

// The contexts the table binds `chord` in (a standard item is enabled in
// a context the focus is in).
fn contexts_binding_chord(table, chord) = fold(table, [], (contexts, entry) =>
    if !contains(contexts, entry.context) && len(filter(entry.keys, (key) => chord_of(key) == chord)) > 0 => contexts + [entry.context] else => contexts)

// A command the Find submenu holds: a plain item (no toggle, no label of
// the model's, no turns) whose menu key is a find chord.
fn is_find_menu_command(entry, bound) = {
    let menu_key = menu_key_of_command(entry)
    menu_key != () && contains(FIND_MENU_CHORDS, menu_key) && entry.checked == () && entry.relabel == () && !is_menu_key_taken_in_turns(entry, bound)
}

// The Edit menu's items with the standard ones first: Undo, Redo, Cut,
// Copy, Paste, Paste and Match Style, Delete, Select All; then the Find
// submenu when the program has find commands; then its other commands.
// A command whose key is a standard item's is reached by that item.
fn edit_menu_items_with_standard(table, commands, bound) = {
    let own = filter(commands, (entry) => !contains(STANDARD_EDIT_CHORDS, menu_key_of_command(entry) ?? ""))
    let finds = filter(own, (entry) => is_find_menu_command(entry, bound))
    let rest = filter(own, (entry) => !is_find_menu_command(entry, bound))
    let standard_items = map(STANDARD_EDIT_MENU_ITEMS, (item) => if typeof(item) == "String" => item else => {
        let (role, chord) = item
        { id: "loom.edit." + role, standard: role, contexts: if chord == () => [] else => contexts_binding_chord(table, chord) }
    })
    let find = if len(finds) == 0 => [] else => [{ id: "loom.edit.find", label: "Find", submenu: map(finds, (entry) => command_to_menu_item(entry, bound, true)) }]
    let others = menu_items_by_section(rest, bound, true)
    standard_items + (if len(find) > 0 => [MENU_SEPARATOR] + find else => []) + (if len(others) > 0 => [MENU_SEPARATOR] + others else => [])
}

// Commands as a menu's items, a separator where a command's section
// differs from the one before (a menu that holds what used to be menus
// of their own).
fn menu_items_by_section(commands, bound, standard = false) = fold(commands, ([], ()), (items_and_section, entry) => {
    let (items, section) = items_and_section
    let parted = len(items) > 0 && entry.section != section
    (items + (if parted => [MENU_SEPARATOR] else => []) + [command_to_menu_item(entry, bound, standard)], entry.section)
})[0]

/// The menu bar's spec as far as the table says it (titles, items, keys),
/// with each toggle's `checked` still a function: made once a table,
/// then `menu_checked` reads the model a frame.
///
/// `standard` (an engine with `edit_menu`, by default the running one's):
/// the Edit menu starts with the Mac's standard items and holds the find
/// commands in a Find submenu, and is there even when no command asks
/// for it; a key a standard item has is left off any other item.
share fn menu_base(table, app_name, standard = has_standard_edit_menu()) = {
    // one pass: the menus in the order their first command appears, and
    // each menu's commands (a table's hundred, at every boot)
    let mut found = []
    let mut commands_by_menu = #{}
    // the global chords more than one command binds (commands taking
    // turns): such an item is enabled only while its own command applies,
    // and carries its key only then, so the key reaches the window and
    // runs whichever applies, and a click runs the item's own command
    let mut bound = #{}
    for entry in table {
        if entry.context == GLOBAL_CONTEXT => { for key in entry.keys { let chord = chord_of(key); bound = map_set(bound, chord, (map_get(bound, chord) ?? 0) + 1) } }
    }
    for entry in table {
        let menu = entry.menu
        if menu != () && menu != APP_MENU && !map_has_key(commands_by_menu, menu) => { found = found + [menu] }
        if menu != () && !entry.hidden => { commands_by_menu = map_set(commands_by_menu, menu, map_get_or(commands_by_menu, menu, []) + [entry]) }
        else if menu != () && !map_has_key(commands_by_menu, menu) => { commands_by_menu = map_set(commands_by_menu, menu, []) }
    }
    // the platform's order: the app's, File, Edit, View, the program's own,
    // Window, Help
    let head = filter(["File", "Edit", "View"], (title) => contains(found, title) || (standard && title == EDIT_MENU_TITLE))
    let tail = filter(["Window", "Help"], (title) => contains(found, title))
    let titles = [APP_MENU] + head + filter(found, (title) => !contains(head, title) && !contains(tail, title)) + tail
    map(titles, (title) => {
        let commands = map_get_or(commands_by_menu, title, [])
        { title: if title == APP_MENU => app_name else => title,
           items: if standard && title == EDIT_MENU_TITLE => edit_menu_items_with_standard(table, commands, bound) else => menu_items_by_section(commands, bound, standard),
           toggles: len(filter(commands, (entry) => entry.checked != () || entry.relabel != () || is_menu_key_taken_in_turns(entry, bound))) > 0 }
    })
}

// A menu item's key: a menu's key works everywhere in the app, so only a
// chord with a modifier, for a command that is not tied to a focused
// role, becomes one (a plain "j" would never reach a text field).
fn menu_key_of_command(entry) = {
    let keys = filter(map(entry.keys, chord_of), (chord) => str.contains(chord, "+") && !str.starts_with(chord, "shift+"))
    if len(keys) > 0 && entry.context == GLOBAL_CONTEXT => first(keys) else => ()
}

// Whether a command's menu key is a chord another command takes turns at.
fn is_menu_key_taken_in_turns(entry, bound) = {
    let menu_key = menu_key_of_command(entry)
    menu_key != () && entry.when != () && (map_get(bound, menu_key) ?? 0) > 1
}

// A command as a menu bar's item: its id, label, key and toggle; an item
// whose chord commands take turns at is enabled by its own `when`.
fn command_to_menu_item(entry, bound, standard = false) = {
               let base = { id: entry.id, label: entry.label }
               let own_key = menu_key_of_command(entry)
               // a standard Edit item's key is that item's alone
               let key = if own_key != () && standard && contains(STANDARD_EDIT_CHORDS, own_key) => () else => own_key
               let with_key = if key != () => map_set(base, "keys", key) else => base
               let check = entry.checked
               let with_label = if entry.relabel == () => with_key else => with_key |> map_set("label_fn", entry.relabel) |> map_set("label0", entry.label)
               let with_enabled = if is_menu_key_taken_in_turns(entry, bound) => map_set(with_label, "enabled_fn", entry.when) else => with_label
               if check == () => with_enabled else => map_set(with_enabled, "check_fn", check)
}

/// A menu base's toggles, in order: each item's check and relabel
/// functions (`#{ f, lf, l0 }`), found once a base so a frame reads only
/// them, never every menu's items.
share fn menu_toggles(base) = fold(base, [], (toggles, menu) => if menu.toggles != true => toggles else =>
    fold(menu.items, toggles, (found, item) => {
        let check_fn = if typeof(item) == "String" => () else => item.check_fn
        let label_fn = if typeof(item) == "String" => () else => item.label_fn
        let enabled_fn = if typeof(item) == "String" => () else => item.enabled_fn
        if check_fn == () && label_fn == () && enabled_fn == () => found else => found + [{ f: check_fn, lf: label_fn, l0: item.label0, ef: enabled_fn }]
    }))

/// The toggles (`menu_toggles`'s) as `model` says them, in order: what
/// `menu_checked` would make differs only when these do.
share fn menu_checks(toggles, model) = fold(toggles, [], (checks, toggle) => {
    let check_fn = toggle.f
    let label_fn = toggle.lf
    let enabled_fn = toggle.ef
    (if check_fn == () => checks else => checks + [check_fn(model) == true]) + (if label_fn == () => [] else => [label_fn(model) ?? toggle.l0]) + (if enabled_fn == () => [] else => [enabled_fn(model) == true])
})

/// A menu base with its toggles read from `model`.
share fn menu_checked(base, model) = map(base, (menu) => if menu.toggles != true => map_remove(menu, "toggles") else => map_remove(menu, "toggles") |> map_set("items",
    map(menu.items, (item) => {
        let check_fn = if typeof(item) == "String" => () else => item.check_fn
        let label_fn = if typeof(item) == "String" => () else => item.label_fn
        let enabled_fn = if typeof(item) == "String" => () else => item.enabled_fn
        let with_label = if label_fn == () => item else => item |> map_remove("label_fn") |> map_remove("label0") |> map_set("label", label_fn(model) ?? item.label0)
        // a chord's item while another command takes its turn there: greyed
        // and without the key, which the window hears instead
        let with_enabled = if enabled_fn == () => with_label else if enabled_fn(model) == true => map_remove(with_label, "enabled_fn") else => with_label |> map_remove("enabled_fn") |> map_remove("keys") |> map_set("enabled", false)
        if check_fn == () => with_enabled else => map_set(map_remove(with_enabled, "check_fn"), "checked", check_fn(model) == true)
    })))
