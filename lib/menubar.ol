//! menubar — the menu bar drawn in a window, where the platform has none
//! of its own (Linux, Windows: `gui.platform().native_menu` is false).
//!
//! The menus are the ones a Mac's bar is given (lib/commands.ol's
//! `menu_checked`, from the command table): a row of titles across the
//! top of each window, the application's own first. A press on a title
//! opens its menu under it; while one is open the pointer over another
//! title opens that one, ← and → walk the titles, ↑ and ↓ the items,
//! Enter chooses, Escape or a press outside closes; F10 opens the first
//! from the keyboard (the titles are not in the window's focus order). An item shows its
//! check, its label and its keys as the platform spells them (Ctrl+S),
//! and is greyed while its command's `when` does not hold. Choosing one
//! is the `menu` event a native bar sends (lib/engine.ol's `apply_input_event`).
//!
//! Everything here is a value. The engine keeps which menu is open
//! (`runtime.menu_bar`), puts the bar over each window's content and hears the
//! messages named below; `run` says the mode (lib/run.ol's `menu_bar_mode`).

use lib.view { row, column, text, spacer, separator, popover }
use lib.commands { command_by_id }

/// The bar's height, and the hairline under it.
share let MENU_BAR_HEIGHT = 28
share let MENU_BAR_RULE = 1
/// What a window's content loses to the bar.
share let MENU_BAR_ROOM = MENU_BAR_HEIGHT + MENU_BAR_RULE

/// The bar's own key, and its open menu's.
share let MENU_BAR_KEY = "loom:menubar"
share let MENU_BAR_MENU_KEY = "loom:menubar:menu"

/// The messages the bar sends the engine: a title pressed (`arg` its
/// index), the pointer over a title, an item chosen (`arg` its row);
/// `MENU_BAR_CLOSE` closes the open menu (a program may send it).
share let MENU_BAR_OPEN = "loom.menubar.open"
share let MENU_BAR_HOVER = "loom.menubar.hover"
share let MENU_BAR_PICK = "loom.menubar.pick"
share let MENU_BAR_CLOSE = "loom.menubar.close"

let MENU_BAR_ITEM_HEIGHT = 26
let MENU_BAR_MENU_MIN_WIDTH = 220
let MENU_BAR_MENU_MAX_WIDTH = 520
let MENU_BAR_CHECK_WIDTH = 16
let MENU_BAR_LABEL_SIZE = 13
let MENU_BAR_KEYS_SIZE = 12
// between a row's label and its keys, at the least
let MENU_BAR_KEYS_GAP = 28
// a row's own pads and gaps around its words, and the menu's pad
let MENU_BAR_ROW_CHROME = 12 + 6 + MENU_BAR_CHECK_WIDTH + 6 + 8
let MENU_BAR_CHECK_MARK = "✓"

/// The key of title `index`, and of row `index` of the open menu.
share fn menu_bar_title_key(index) = MENU_BAR_KEY + ":t" + to_string(index)
share fn menu_bar_item_key(index) = MENU_BAR_MENU_KEY + ":i" + to_string(index)

// ── a chord as the platform writes it ────────────────────────────────

let MENU_BAR_MAC_MODIFIERS = [("ctrl", "⌃"), ("alt", "⌥"), ("shift", "⇧"), ("mod", "⌘"), ("super", "⌘")]
let MENU_BAR_PC_MODIFIERS = [("mod", "Ctrl"), ("ctrl", "Ctrl"), ("alt", "Alt"), ("shift", "Shift"), ("super", "Super")]
let MENU_BAR_MAC_KEY_NAMES = { up: "↑", down: "↓", left: "←", right: "→", enter: "↩", "return": "↩", escape: "⎋",
                              backspace: "⌫", delete: "⌦", tab: "⇥", space: "Space" }
let MENU_BAR_PC_KEY_NAMES = { up: "Up", down: "Down", left: "Left", right: "Right", enter: "Enter", "return": "Enter",
                             escape: "Esc", backspace: "Backspace", delete: "Del", tab: "Tab", space: "Space",
                             pageup: "PgUp", pagedown: "PgDn", home: "Home", end: "End" }
let MENU_BAR_SIGN_NAMES = { comma: ",", period: ".", minus: "-", equal: "=", slash: "/", backslash: "\\" }

/// A chord (`"mod+shift+p"`) as `os` writes it on a menu: `⇧⌘P` on
/// macOS, `Ctrl+Shift+P` elsewhere (`mod` is the control key there).
share fn menu_chord_text(chord, os_name) = {
    let parts = str.split(str.to_lower(show(chord)), "+")
    let key = last(parts)
    let held = take(parts, len(parts) - 1)
    let mac = os_name == "macos"
    let modifiers = if mac => MENU_BAR_MAC_MODIFIERS else => MENU_BAR_PC_MODIFIERS
    let said = fold(modifiers, [], (words, pair) => if contains(held, pair[0]) && !contains(words, pair[1]) => words + [pair[1]] else => words)
    let names = if mac => MENU_BAR_MAC_KEY_NAMES else => MENU_BAR_PC_KEY_NAMES
    let key_text = map_get(names, key) ?? map_get(MENU_BAR_SIGN_NAMES, key) ?? (if str.length(key) == 1 => str.to_upper(key) else => str.to_upper(str.substring(key, 0, 1)) + str.substring(key, 1, str.length(key)))
    if mac => join(said, "") + key_text else => join(said + [key_text], "+")
}

// ── the Edit menu's own rows ─────────────────────────────────────────
// On a Mac, Undo, Redo, Cut, Copy, Paste and Select All are AppKit's
// items. Where Loom draws the bar there is no AppKit, so the bar has
// them itself: each row is its chord, pressed in the window that had the
// focus (a field takes it as it takes the key; else the program does).

/// The title of the menu that holds them.
share let EDIT_MENU_TITLE_ON_BAR = "Edit"
let EDIT_ROW_ID_PREFIX = "loom.edit."
let DRAWN_EDIT_ROWS = [("undo", "Undo", "mod+z"), ("redo", "Redo", "mod+shift+z"), "separator", ("cut", "Cut", "mod+x"), ("copy", "Copy", "mod+c"),
                       ("paste", "Paste", "mod+v"), "separator", ("select_all", "Select All", "mod+a")]

/// The drawn bar's own Edit rows, as `menu_bar_rows` answers a row, each
/// with the `chord` it presses.
share fn drawn_edit_rows(os_name) = map(DRAWN_EDIT_ROWS, (row) => if typeof(row) == "String" => row else => {
    let (role, label, chord) = row
    { id: EDIT_ROW_ID_PREFIX + role, label: label, keys: menu_chord_text(chord, os_name), checked: false, enabled: true, chord: chord }
})

/// A chord (`"mod+shift+z"`) as the key event a window is given (`gui.input`'s).
share fn key_input_of_chord(chord) = {
    let parts = str.split(str.to_lower(show(chord)), "+")
    let held = take(parts, len(parts) - 1)
    { kind: "key", key: last(parts), text: (),
       mods: { mod: contains(held, "mod"), ctrl: contains(held, "ctrl"), alt: contains(held, "alt"), shift: contains(held, "shift"), super: contains(held, "super") } }
}

// ── a menu's rows ────────────────────────────────────────────────────

// One item of a menu's spec as rows: itself, or (a submenu) its items
// one after another, each said after the submenu's name.
fn rows_of_menu_item(item, lead, table, model, os_name) = {
    if item.submenu != () => return fold(item.submenu, [], (rows, inner) =>
        if typeof(inner) == "String" => rows else => rows + rows_of_menu_item(inner, lead + show(item.label) + " › ", table, model, os_name))
    // one of the Mac's standard Edit items: AppKit's, with no command here
    if item.standard != () => return []
    let command = command_by_id(table, item.id)
    let applies = command == () || command.when == () || (command.when)(model) == true
    [{ id: item.id, label: lead + show(item.label), keys: if item.keys == () => () else => menu_chord_text(item.keys, os_name),
        checked: item.checked == true, enabled: item.enabled != false && applies }]
}

/// The rows of `menu` (one of `menu_checked`'s) as the bar shows them:
/// `"separator"`, or `{ id, label, keys, checked, enabled }` — `keys` as
/// `os_name` writes them, `enabled` false while the item's command (in
/// `table`) does not apply to `model`. Separators only between rows.
share fn menu_bar_rows(menu, table, model, os_name) = {
    let rows = fold(menu.items ?? [], [], (rows, item) =>
        if typeof(item) == "String" => (if len(rows) > 0 && last(rows) != "separator" => rows + ["separator"] else => rows)
        else => rows + rows_of_menu_item(item, "", table, model, os_name))
    let own_rows = if len(rows) > 0 && last(rows) == "separator" => take(rows, len(rows) - 1) else => rows
    // the Edit menu: the bar's own rows first, then the program's
    if menu.title != EDIT_MENU_TITLE_ON_BAR => own_rows else => drawn_edit_rows(os_name) + (if len(own_rows) == 0 => [] else => ["separator"] + own_rows)
}

/// Whether `menu` has anything the bar can show: an item that is not a
/// separator nor one of the Mac's standard Edit items; the Edit menu
/// always has (the bar's own rows).
share fn menu_has_rows(menu) = menu.title == EDIT_MENU_TITLE_ON_BAR || len(filter(menu.items ?? [], (item) => typeof(item) != "String" && item.standard == ())) > 0

/// `menus` with an Edit menu among them: where the program names none, an
/// empty one after File (after the first, with no File), for the bar's own rows.
share fn menus_with_edit(menus) = {
    if len(filter(menus, (menu) => menu.title == EDIT_MENU_TITLE_ON_BAR)) > 0 || len(menus) == 0 => return menus
    let file_at = first(filter(range(0, len(menus)), (index) => menus[index].title == "File")) ?? 0
    take(menus, file_at + 1) + [{ title: EDIT_MENU_TITLE_ON_BAR, items: [] }] + drop(menus, file_at + 1)
}

/// The row `step` (1 or -1) enabled rows from row `from` in `rows`,
/// going round; `from` `()` starts before the first (or after the last).
/// `()` when no row can be chosen.
share fn next_choosable_row(rows, from, step) = {
    let choosable = filter(range(0, len(rows)), (index) => rows[index] != "separator" && rows[index].enabled)
    if len(choosable) == 0 => return ()
    let place = if from == () => () else => col.index_of(choosable, from)
    if place == () => (if step > 0 => first(choosable) else => last(choosable))
    else => choosable[((place + step) % len(choosable) + len(choosable)) % len(choosable)]
}

/// The title `step` titles from `index` among `count`, going round.
share fn next_menu_title(index, count, step) = if count <= 0 => 0 else => ((index + step) % count + count) % count

// ── the letters that open a menu ─────────────────────────────────────
// Alt with a title's letter opens its menu, as GTK's and Qt's bars do.
// A title's letter is its first that no title before it took: File is
// F, Format after it is o, Go is G and Git after it is i.

let MNEMONIC_CHORD_START = "alt+"

/// Each title's letter: `[(the letter's place in the title, the letter
/// in lower case)]`, or `()` for a title with no letter left to take.
share fn menu_bar_mnemonics(titles) = fold(titles, [], (given, title) => {
    let taken = map(filter(given, (mnemonic) => mnemonic != ()), (mnemonic) => mnemonic[1])
    let characters = str.chars(show(title))
    let free_places = filter(range(0, len(characters)), (place) => {
        let letter = str.to_lower(characters[place])
        letter != str.to_upper(letter) && !contains(taken, letter)
    })
    given + [if len(free_places) == 0 => () else => (first(free_places), str.to_lower(characters[first(free_places)]))]
})

/// The menu a chord opens by its letter (`"alt+f"` among `menus`, the
/// bar's own): its place in the bar, or `()` when the chord is no title's.
share fn menu_bar_menu_for_chord(menus, chord) = {
    let pressed = str.to_lower(show(chord))
    if !str.starts_with(pressed, MNEMONIC_CHORD_START) => return ()
    let letter = str.substring(pressed, str.length(MNEMONIC_CHORD_START), str.length(pressed))
    let mnemonics = menu_bar_mnemonics(map(menus, (menu) => menu.title))
    first(filter(range(0, len(mnemonics)), (index) => mnemonics[index] != () && mnemonics[index][1] == letter))
}

// ── the nodes ────────────────────────────────────────────────────────

// A title; `mnemonic` its letter's place when the letters are shown
// (underlined: the bar is being walked by the keyboard), else `()`.
fn menu_bar_title(index, title, open, mnemonic) = row({
    key: menu_bar_title_key(index), msg: { tag: MENU_BAR_OPEN, arg: index }, on_hover: { tag: MENU_BAR_HOVER, arg: index },
    height: MENU_BAR_HEIGHT - 6, pad: (0, 8, 0, 8), align: "center", a11y_role: "menuitem", name: title, expanded: open,
    style: { bg: if open => "sel_row" else => "transparent", radius: 4, hover: { bg: if open => "sel_row" else => "row_hover" } }
}, [text(menu_bar_title_key(index) + ":l", title, if mnemonic == () => { size: 13, color: if open => "on_sel_row" else => "fg" }
    else => { size: 13, color: if open => "on_sel_row" else => "fg", spans: [(mnemonic, mnemonic + 1, { underline: true })] })])

/// The bar: `menus` (`menu_checked`'s) as a row of titles on the window's
/// own background over a hairline, title `open_index` (or `()`) shown
/// open. With `letters_shown` each title's letter is underlined (the
/// one Alt opens it with): while the keyboard walks the bar.
share fn menu_bar_view(menus, open_index, letters_shown = false) = {
    let mnemonics = if letters_shown => menu_bar_mnemonics(map(menus, (menu) => menu.title)) else => []
    column({ key: MENU_BAR_KEY + ":w", width: "fill", style: { bg: "bg" } }, [
        row({ key: MENU_BAR_KEY, width: "fill", height: MENU_BAR_HEIGHT, pad: (0, 6, 0, 6), gap: 2, align: "center", a11y_role: "toolbar", name: "Menu Bar" },
            map(enumerate(menus), (pair) => menu_bar_title(pair[0], pair[1].title, pair[0] == open_index,
                if !letters_shown || mnemonics[pair[0]] == () => () else => mnemonics[pair[0]][0]))),
        separator({ key: MENU_BAR_KEY + ":edge" })])
}

// A row: its focus drawn (`shown`) once the keyboard moves through the
// menu; under the pointer alone it is the hover's.
fn menu_bar_row(index, item, shown) = {
    let key = menu_bar_item_key(index)
    let words = if item.enabled => "fg" else => "subtle"
    row({ key: key, msg: if item.enabled => { tag: MENU_BAR_PICK, arg: index } else => (), disabled: !item.enabled,
           height: MENU_BAR_ITEM_HEIGHT, width: "fill", pad: (0, 12, 0, 6), gap: 6, align: "center", a11y_role: "menuitem",
           name: item.label + (if item.keys == () => "" else => ", " + item.keys) + (if item.checked => ", checked" else => ""),
           style: { bg: "transparent", radius: 4, focus_ring: false, hover: { bg: if item.enabled => "row_hover" else => "transparent" }, focus: { bg: if shown => "sel_row" else => "transparent" } } }, [
        text(key + ":c", if item.checked => MENU_BAR_CHECK_MARK else => "", { size: 12, width: MENU_BAR_CHECK_WIDTH, color: words }),
        text(key + ":l", item.label, { size: MENU_BAR_LABEL_SIZE, color: words }),
        spacer(),
        if item.keys == () => () else => text(key + ":k", item.keys, { size: MENU_BAR_KEYS_SIZE, color: if item.enabled => "muted" else => "subtle" })])
}

// How wide a text is drawn at `size`.
fn drawn_text_width(words, size) = to_float(gui.measure(words, { size: size }, #{}).width)

/// The width of a menu holding `rows`: its widest row (the label, room,
/// the keys), no narrower than a menu is and no wider than a window
/// takes.
share fn menu_bar_menu_width(rows) = {
    let widest = fold(rows, 0.0, (most, item) => if item == "separator" => most else =>
        max(most, drawn_text_width(item.label, MENU_BAR_LABEL_SIZE) + (if item.keys == () => 0.0 else => MENU_BAR_KEYS_GAP + drawn_text_width(item.keys, MENU_BAR_KEYS_SIZE))))
    clamp(math.ceil(widest) + MENU_BAR_ROW_CHROME, MENU_BAR_MENU_MIN_WIDTH, MENU_BAR_MENU_MAX_WIDTH)
}

/// The open menu: `rows` (`menu_bar_rows`) under title `index`, named
/// `title`. `by_keys`: the keyboard is moving through it (the row with
/// the focus is drawn). It is not modal — the titles beside it still
/// hear the pointer — so the engine closes it: Escape, a press outside,
/// its window left.
share fn menu_bar_menu_view(index, title, rows, by_keys = false) = popover(MENU_BAR_MENU_KEY, menu_bar_title_key(index),
    column({ key: MENU_BAR_MENU_KEY + ":rows", pad: (4, 4, 4, 4), width: "fill" },
        map(enumerate(rows), (pair) => if pair[1] == "separator" => column({ key: MENU_BAR_MENU_KEY + ":s" + to_string(pair[0]), width: "fill", pad: (4, 8, 4, 8) }, [separator()])
            else => menu_bar_row(pair[0], pair[1], by_keys))),
    { modal: false, width: menu_bar_menu_width(rows), name: title })
