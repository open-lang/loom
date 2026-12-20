//! A spell-checked field's misspelled word: its context menu (a right
//! press, ⇧F10) offers the speller's guesses, Ignore Spelling and Learn
//! Spelling before the field's own items; a guess replaces the word as
//! one edit its undo takes back; Learn and Ignore are the platform's (a
//! test's windows only record them). On an engine with `replace_text`;
//! the speller is a stand-in (`gui.spell("stand_in")`), so the person's
//! dictionary is never read nor written.
use lib.view { window, column, input, textarea }
use lib.test { drive, right_click, context_shown, choose, press, text_of, spelled, focused }

let SPELLING_SUPPORTED = match attempt(() => gui.platform()) { Ok(platform) => platform.replace_text == true, Err(error) => false }

fn spelling_program(has_own_menu) = {
    init: (args) => ({ t: "the cat sat on teh", u: "a plain teh" }, []),
    update: (state, message) => if show(message.tag) == "t" => (map_set(state, "t", message.arg), []) else if show(message.tag) == "u" => (map_set(state, "u", message.arg), []) else => (state, []),
    view: (state) => window("w", { size: (420, 160) }, column({ key: "page", pad: 16, gap: 12, width: "fill", height: "fill", style: { bg: "bg" } }, [
        input("f", state.t, "t", { name: "Note", spellcheck: true, width: 300,
                                context: if has_own_menu => [{ label: "Copy Note", msg: "copy" }] else => () }),
        input("g", state.u, "u", { name: "Plain", width: 300 })]))
}

fn menu_labels(items) = map(items ?? [], (item) => if item == "separator" => "-" else => item.label + (if item.enabled == false => " (off)" else => ""))

test "a misspelled word's menu: the guesses, then Ignore and Learn, then the field's own; a guess replaces the word, undone by ⌘Z" {
    if !SPELLING_SUPPORTED => return ()
    gui.spell("stand_in", { teh: ["the", "ten"] })
    let session = drive(spelling_program(true))
    let menu_open = right_click(session, "f")
    assert_eq(menu_labels(context_shown(menu_open)), ["the", "ten", "-", "Ignore Spelling", "Learn Spelling", "-", "Copy Note"])
    let fixed = choose(menu_open, (), "the")
    assert_eq(text_of(fixed, "f"), "the cat sat on the")
    let undone = press(fixed, "mod+z")
    assert_eq(text_of(undone, "f"), "the cat sat on teh")
    // the keyboard's menu: the same words
    let keyboard_menu = press(undone, "shift+f10")
    assert_eq(first(menu_labels(context_shown(keyboard_menu))), "the")
    // Learn and Ignore are recorded, the person's dictionary untouched
    let learned = choose(right_click(undone, "f"), (), "Learn Spelling")
    assert_eq(spelled(learned), [{ op: "learn", word: "teh" }])
    gui.spell("stand_in", ())
}

test "a field with no menu of its own has the spelling's alone; no guess says so; a field not spell-checked has none" {
    if !SPELLING_SUPPORTED => return ()
    gui.spell("stand_in", { teh: [] })
    let session = drive(spelling_program(false))
    let menu_open = right_click(session, "f")
    assert_eq(menu_labels(context_shown(menu_open)), ["No Guesses Found (off)", "-", "Ignore Spelling", "Learn Spelling"])
    let ignored = choose(menu_open, (), "Ignore Spelling")
    assert_eq(spelled(ignored), [{ op: "ignore", word: "teh" }])
    let plain_menu = right_click(ignored, "g")
    assert_eq(context_shown(plain_menu), ())
    gui.spell("stand_in", ())
}
