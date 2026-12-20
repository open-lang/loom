//! The styled editor (lib/editor.ol, lib/markdown.ol) in a window: the
//! source styled as it is typed, the formats, lists that continue, undo
//! in steps that put the selection back, suggestions at the caret, the
//! input method, a link pasted over words, a long text, and what a
//! screen reader is given.
use examples.notes.app { PROGRAM }
use lib.test { drive, click, press, type_text, model, focused, a11y, announced, pixels, snapshot, selection_of, caret_at, input_method_area, compose, paste, bounds, find, advance, move_caret_to_text_end }
use lib.editor { editor_text, editor_selection, editor_state, editor_edit, editor_set_text, editor_select, editor_fits, editor_update }
use lib.markdown { MARKDOWN }

fn note_editor(session) = model(session).note
fn note_text(session) = editor_text(note_editor(session))
fn distance(left, right) = if left > right => left - right else => right - left
fn type_each_character(session, typed) = fold(str.chars(typed), session, (typed_session, character) => type_text(typed_session, character))
fn open_note(initial_text = "") = drive(PROGRAM, { size: (720, 520), args: if initial_text == "" => [] else => [initial_text] }) |> click("note")

test "a heading and emphasis are styled as they are typed" {
    let session = open_note() |> type_text("# Plan") |> press("enter") |> type_text("some **bold** text")
    assert_eq(note_text(session), "# Plan\nsome **bold** text")
    let spans = note_editor(session).spans
    assert_eq(spans[0], [(0, 2, 0), (2, 6, 1)])
    assert(contains(spans[1], (7, 11, 4)))
    // the field and the model agree
    assert_eq(selection_of(session, "note"), (25, 25))
}

test "⌘B wraps the selection and keeps it on the words; undo puts it back" {
    let session = open_note() |> type_text("hello world") |> press("shift+left") |> press("shift+left") |> press("shift+left") |> press("shift+left") |> press("shift+left")
    assert_eq(selection_of(session, "note"), (11, 6))
    let bolded = press(session, "mod+b")
    assert_eq(note_text(bolded), "hello **world**")
    assert_eq(selection_of(bolded, "note"), (8, 13))
    // again: the marks come off
    let unbolded = press(bolded, "mod+b")
    assert_eq(note_text(unbolded), "hello world")
    let undone = press(unbolded, "mod+z")
    assert_eq(note_text(undone), "hello **world**")
    let undone_twice = press(undone, "mod+z")
    assert_eq(note_text(undone_twice), "hello world")
    assert_eq(selection_of(undone_twice, "note"), (11, 6))
    let redone = press(undone_twice, "mod+shift+z")
    assert_eq(note_text(redone), "hello **world**")
}

test "typing is undone a word at a time, and after a pause" {
    let session = type_each_character(open_note(), "abc de")
    let typed_after_pause = advance(session, 1500) |> type_text("f")
    assert_eq(note_text(typed_after_pause), "abc def")
    let undone_once = press(typed_after_pause, "mod+z")
    assert_eq(note_text(undone_once), "abc de")
    let undone_twice = press(undone_once, "mod+z")
    assert_eq(note_text(undone_twice), "abc ")
    let undone_thrice = press(undone_twice, "mod+z")
    assert_eq(note_text(undone_thrice), "")
    assert_eq(selection_of(undone_thrice, "note"), (0, 0))
    let redone = press(undone_thrice, "mod+shift+z") |> press("mod+shift+z")
    assert_eq(note_text(redone), "abc de")
}

test "a list continues on Enter, ends on an empty item, and Tab indents it" {
    let session = open_note() |> type_text("- one") |> press("enter") |> type_text("two")
    assert_eq(note_text(session), "- one\n- two")
    let indented = press(session, "tab")
    assert_eq(note_text(indented), "- one\n  - two")
    let list_ended = press(indented, "shift+tab") |> press("enter") |> press("enter")
    assert_eq(note_text(list_ended), "- one\n- two\n")
    let numbered = open_note() |> type_text("1. first") |> press("enter")
    assert_eq(note_text(numbered), "1. first\n2. ")
    let task = open_note() |> type_text("- [x] done") |> press("enter")
    assert_eq(note_text(task), "- [x] done\n- [ ] ")
    // outside a list, Tab is not the field's: it moves the focus
    let plain = open_note() |> type_text("plain") |> press("tab")
    assert_eq(note_text(plain), "plain")
}

test "the formats: a link, code, lists, tasks" {
    let linked = open_note() |> type_text("see docs") |> press("shift+left") |> press("shift+left") |> press("shift+left") |> press("shift+left") |> press("mod+k")
    assert_eq(note_text(linked), "see [docs]()")
    assert_eq(selection_of(linked, "note"), (11, 11))
    let coded = open_note() |> press("mod+e") |> type_text("x")
    assert_eq(note_text(coded), "`x`")
    let bulleted = open_note() |> type_text("a\nb") |> press("mod+a") |> press("mod+shift+8")
    assert_eq(note_text(bulleted), "- a\n- b")
    let numbered = press(bulleted, "mod+shift+7")
    assert_eq(note_text(numbered), "1. a\n2. b")
    let task = open_note() |> type_text("buy milk") |> press("mod+shift+x")
    assert_eq(note_text(task), "- [ ] buy milk")
    let task_done = press(task, "mod+shift+x")
    assert_eq(note_text(task_done), "- [x] buy milk")
}

test "a link pasted over words makes them its text, in one step" {
    let session = open_note() |> type_text("read the docs") |> press("shift+left") |> press("shift+left") |> press("shift+left") |> press("shift+left")
    let pasted = paste(session, "https://x.y/z")
    assert_eq(note_text(pasted), "read the [docs](https://x.y/z)")
    let undone = press(pasted, "mod+z")
    assert_eq(note_text(undone), "read the docs")
}

test "@ opens suggestions at the caret; arrows choose, Enter takes, the field keeps the focus" {
    let session = open_note() |> type_text("hi ") |> type_text("@")
    let popover = find(session, "note:sg")
    assert(popover != ())
    let filtered = type_text(session, "c")
    let items = note_editor(filtered).items
    assert_eq(map(items, (i) => i.label), ["carol"])
    // the popover sits just under the caret
    let caret = note_editor(filtered).caret
    let popover_bounds = bounds(filtered, "note:sg")
    assert(popover_bounds[1] >= caret[1] + caret[3] - 0.5 && popover_bounds[1] <= caret[1] + caret[3] + 8.0)
    assert(distance(popover_bounds[0], caret[0]) < 1.0 || popover_bounds[0] >= 8.0)
    assert_eq(focused(filtered), "note")
    let taken = press(filtered, "enter")
    assert_eq(note_text(taken), "hi @carol ")
    assert_eq(find(taken, "note:sg"), ())
    assert(contains(announced(taken), "carol inserted"))
    // # issues: arrows move and are said
    let issues = open_note() |> type_text("#") |> type_text("nt")
    assert_eq(len(note_editor(issues).items), 3)
    let issue_chosen = press(issues, "down")
    assert(contains(announced(issue_chosen), "NT-2, Write the docs, 2 of 3"))
    let issue_taken = press(issue_chosen, "enter")
    assert_eq(note_text(issue_taken), "NT-2 ")
    // Escape closes them and keeps the text
    let escaped = open_note() |> type_text("@a") |> press("escape")
    assert_eq(find(escaped, "note:sg"), ())
    assert_eq(note_text(escaped), "@a")
}

test "the input method composes in place, at the caret, and commits once" {
    let session = open_note() |> type_text("x ")
    let area = input_method_area(session)
    let caret = note_editor(session).caret
    assert(area != ())
    assert(distance(area[0], caret[0]) < 2.0)
    let composed = compose(session, "にほ", "日本")
    assert_eq(note_text(composed), "x 日本")
    let undone = press(composed, "mod+z")
    assert_eq(note_text(undone), "x ")
}

test "a long text: the end is reached by key and the caret shows there" {
    let long_text = join(map(range(0, 2000), (i) => "line " + to_string(i) + " with **some** text"), "\n")
    let session = open_note(long_text) |> move_caret_to_text_end()
    assert_eq(selection_of(session, "note"), (str.length(long_text), str.length(long_text)))
    let caret = caret_at(session)
    assert(caret != ())
    let note_bounds = bounds(session, "note")
    assert(caret[1] >= note_bounds[1] && caret[1] + caret[3] <= note_bounds[1] + note_bounds[3] + 0.5)
    let typed = type_text(session, "!")
    assert(str.ends_with(note_text(typed), "text!"))
}

test "a screen reader gets the text as runs, the selection in them, and the chosen suggestion" {
    let session = open_note() |> type_text("one\ntwo") |> press("left")
    let note_node = filter(a11y(session), (x) => x.key == "note")[0]
    assert_eq(note_node.text_runs, 2)
    assert_eq(note_node.text_selection, (1, 2, 1, 2))
    assert_eq(note_node.value, "one\ntwo")
}

test "the editor's pixels" {
    let session = open_note() |> type_text("# Notes\n\nSome **bold**, _italic_, and `code`.\n\n- [x] done\n- [ ] todo\n\n```\nlet x = 1\n```\n\nSee [the doc](https://x.y) @ann NT-12")
    snapshot(session, "editor_markdown")
}

test "an edit's lines restyled in place are the text styled afresh: random edits over code fences and lines joined and split" {
    let pieces = ["a", "\n", "```\n", "# h\n", "`x`", "", "\n\n", "*b*"]
    let mut markdown_editor = editor_state("one\n```\ncode\n```\ntwo\n# three\n", MARKDOWN)
    let mut random = 7
    for k in 0..300 {
        random = (random * 1103515245 + 12345) % 2147483648
        let current_text = editor_text(markdown_editor)
        let length = str.length(current_text)
        let edit_at = (random / 65536) % (length + 1)
        let removed_length = min(length - edit_at, (random / 7) % 4)
        let inserted = pieces[(random / 13) % len(pieces)]
        markdown_editor = editor_edit(markdown_editor, edit_at, removed_length, inserted, (edit_at + str.length(inserted), edit_at + str.length(inserted)))
        let fresh = editor_state(editor_text(markdown_editor), MARKDOWN)
        assert_eq(markdown_editor.spans, fresh.spans)
        assert_eq(markdown_editor.outs, fresh.outs)
    }
}

test "a text set from outside keeps no carriage return, as a new editor's: a CRLF file read again is its lines" {
    let markdown_editor = editor_state("a\r\nb\r\n", MARKDOWN)
    assert_eq(editor_text(markdown_editor), "a\nb\n")
    let editor_reset = editor_set_text(markdown_editor, "a\r\nc\r\n")
    assert_eq(editor_text(editor_reset), "a\nc\n")
    assert_eq(editor_reset.lines, ["a", "c", ""])
    // the same text with its CRLFs is no change, no step of undo
    assert_eq(len(editor_set_text(markdown_editor, "a\r\nb\r\n").undo), 0)
}

test "a selection set by the program is held inside the text" {
    let markdown_editor = editor_select(editor_state("abc", MARKDOWN), (2, 40))
    assert_eq(editor_selection(markdown_editor), (2, 3))
    assert_eq(editor_selection(editor_select(markdown_editor, (-4, 1))), (0, 1))
}

test "an edit the field made to a text the program changed since is taken whole: the lines and the text agree" {
    let original = editor_state("abc\nxyz\n", MARKDOWN)
    // the program puts a line at the top (a format), its patch not yet in the field
    let with_top_line = editor_edit(original, 0, 0, "// top\n", (0, 0))
    // the field, still on the old text, says "d" typed after "abc"
    let field_edit = { what: "changed", arg: "abcd\nxyz\n", selection: (4, 4), delta: { first: 0, removed: 1, lines: ["abcd"], at: 3, old_len: 0, inserted: "d" } }
    assert(!editor_fits(with_top_line, field_edit))
    assert(editor_fits(original, field_edit))
    let (taken_whole, _effects) = editor_update(with_top_line, field_edit)
    assert_eq(editor_text(taken_whole), "abcd\nxyz\n")
    assert_eq(taken_whole.lines, ["abcd", "xyz", ""])
    assert_eq(len(taken_whole.spans), 3)
    // and the field's own edit to the text held: by its delta, as ever
    let (patched, _patch_effects) = editor_update(original, field_edit)
    assert_eq(patched.lines, ["abcd", "xyz", ""])
}

test "an edit fits its text by bytes too: letters of several bytes, and a text of the same characters but another length refused" {
    let markdown_editor = editor_state("héllo\nwörld\n", MARKDOWN)
    let field_edit = { what: "changed", arg: "héllo\nwörldé\n", selection: (12, 12), delta: { first: 1, removed: 1, lines: ["wörldé"], at: 11, old_len: 0, inserted: "é" } }
    assert(editor_fits(markdown_editor, field_edit))
    let (edited, _effects) = editor_update(markdown_editor, field_edit)
    assert_eq((editor_text(edited), edited.lines, len(edited.outs), len(edited.spans)), ("héllo\nwörldé\n", ["héllo", "wörldé", ""], 3, 3))
    // the same delta said of a text the program has changed elsewhere since
    assert(!editor_fits(editor_state("héllo\nwörld\nmore\n", MARKDOWN), field_edit))
}
