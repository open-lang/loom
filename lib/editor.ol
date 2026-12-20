//! editor — a styled text editor: a `textarea` with `rich: true` whose
//! state lives in the program's model. The engine edits (typing, the
//! caret, the selection, the pointer, the input method) and lays out each
//! paragraph on its own; this module keeps what the engine does not:
//! the text's lines and their styled spans (from a `mode`, lib/markdown.ol
//! for one), undo in groups, edits the program makes (a format, a list
//! continued, a suggestion taken), and suggestions under the caret.
//!
//!     "desc": (model, message) => {
//!         let (state, effects) = editor_update(model.ed, message)
//!         (map_set(model, "ed", state), effects)
//!     }
//!     editor("desc", model.ed, "desc", #{ "fill": 1 })      // the field
//!     editor_popover("desc", model.ed, "desc")                // its suggestions
//!
//! Every message of the field has one tag, and says `what`: `changed`
//! (an edit: the value, the selection, what changed by line, the caret),
//! `select` (the selection moved), `key` (a key it hands the program:
//! Enter, Tab in a list, ⌘Z, the suggestions' arrows), or `pick` (a
//! suggestion clicked).
//!
//! Undo: typing gathers into a group until a pause (a second), a new
//! word, or a move elsewhere; a deletion likewise; anything else — a
//! paste, a format, a list continued — is a step of its own. Undo puts
//! the selection back where it was before the step.
//!
//! Suggestions: a `mode` names the characters that start one (`@` for a
//! person, `#` for an issue). Typed after a space or at a line's start,
//! one opens a popover at the caret; `editor_query(state)` says what to
//! look up, `editor_suggest(state, items)` gives the items (`#{ label,
//! detail, insert }`); ↑ ↓ choose, Enter or Tab takes, Escape closes. The
//! chosen item is said aloud and is the field's active descendant.

use lib.view { textarea, popover, column, row, text }
use lib.effects { announce, focus }

let UNDO_JOIN_PAUSE_MS = 1000
let UNDO_HISTORY_LIMIT = 300

// The kinds of an undo step: a letter typed, a character deleted,
// anything else, and typing at every selection.
let STEP_TYPED = "type"
let STEP_DELETED = "delete"
let STEP_OTHER = "other"
let STEP_AT_EVERY_SELECTION = "multi"

// A lazy mode's text taken whole: the lines styled from the first in view.
let LAZY_LINES_STYLED_AT_FIRST = 80
// The suggestions close when what is typed after their trigger is longer.
let SUGGESTION_QUERY_LIMIT = 40
// A pasted text is a link only when longer than this ("https://" alone).
let SHORTEST_URL_LENGTH = 8

// A selection is `(anchor, focus)`, a range `(start, end)`, characters.
let SELECTION_ANCHOR = 0
let SELECTION_FOCUS = 1
let RANGE_START = 0
let RANGE_END = 1

// A place is `(anchor line, column, focus line, column)`.
let PLACE_ANCHOR_LINE = 0
let PLACE_ANCHOR_COLUMN = 1
let PLACE_FOCUS_LINE = 2
let PLACE_FOCUS_COLUMN = 3

// A scroll the program asks for is `(line, count)`, the count one more
// at each request.
let SCROLL_REQUEST_COUNT = 1

// ── state ────────────────────────────────────────────────────────────

/// A new editor over `value`, styled by `mode` (`#{ styles, line, start,
/// enter, tab, triggers }`: the looks; `line(text, state) → (spans,
/// state)` a line's spans and the state after it; the state at the
/// start; what Enter and Tab do, or `()`; the characters that open
/// suggestions).
share fn editor_state(value, mode) = {
    let clean_value = if typeof(value) == "String" => str.replace(value, "\r", "") else => ""
    let value_lines = str.split(clean_value, "\n")
    let state = { text: clean_value, lines: value_lines, spans: [], outs: [], mode: mode,
                sel: (0, 0), want: (0, 0), seq: 0, caret: (), undo: [], redo: [], pop: (), items: [],
                top: 0, scroll: (), place: () }
    // a lazy mode (a code editor's: its colours come later, from a
    // language server, a page at a time) styles no line until edited
    if mode.lazy == true => state |> map_set("spans", col.filled(len(value_lines), [])) |> map_set("outs", col.filled(len(value_lines), mode.start))
    else => restyle_editor_lines(state, 0, len(value_lines), true)
}

/// The text.
share fn editor_text(state) = state.text

/// The selection `(anchor, focus)`, characters.
share fn editor_selection(state) = state.sel

/// The first line in view (as the field last said).
share fn editor_top(state) = state.top ?? 0

/// Scroll so line `line` is the first in view.
share fn editor_scroll_to(state, line) = {
    let scroll = state.scroll
    state |> map_set("scroll", (max(0, line), if scroll == () => 1 else => scroll[SCROLL_REQUEST_COUNT] + 1)) |> map_set("top", max(0, line))
}

/// The selection by line, `(anchor line, column, focus line, column)`,
/// as the field last said it; `()` until it has (or after the program
/// moved it, until the field says where it is).
share fn editor_place(state) = state.place ?? ()

/// Select `(anchor, focus)` (characters): the field takes it.
share fn editor_select(state, selection) = {
    // inside the text: a place kept from before (a session, a file that
    // since got shorter, a CRLF file's count) is held to its end
    let text_length = str.length(state.text)
    editor_with_selection(state, (clamp(selection[SELECTION_ANCHOR], 0, text_length), clamp(selection[SELECTION_FOCUS], 0, text_length)))
}

/// Whether there is anything to undo, and to redo.
share fn editor_can_undo(state) = len(state.undo) > 0
share fn editor_can_redo(state) = len(state.redo) > 0

/// The text replaced by `value` from outside (a newer version kept, a
/// draft restored): one step, undoable.
share fn editor_set_text(state, value, now = 0) = {
    let old_text = state.text
    // the editor keeps no carriage return (as `editor_state`): a CRLF
    // file read again is its lines, not lines ending in "\r"
    let new_text = if typeof(value) == "String" => str.replace(value, "\r", "") else => ""
    if new_text == old_text => state else => apply_program_edit(state, 0, str.length(old_text), new_text, (str.length(new_text), str.length(new_text)), STEP_OTHER, now)
}

// The styled spans and the states of lines `first_line .. end_line` (end exclusive) of
// `state.lines` computed again; past `end_line` while a line's state after it
// changed (a code fence opened or closed). `fresh`: every line.
fn restyle_editor_lines(state, first_line, end_line, fresh) = {
    let mode = state.mode
    let style_line = mode.line
    let lines = state.lines
    let line_count = len(lines)
    let mut spans = if fresh => [] else => state.spans
    let mut outs = if fresh => [] else => state.outs
    let mut i = first_line
    let mut going = first_line < line_count
    let mut line_state = if first_line == 0 => mode.start else => outs[first_line - 1]
    let mut changed_spans = []
    let mut changed_outs = []
    while going {
        let (line_spans, state_after) = style_line(lines[i], line_state)
        let was = if fresh || i >= len(outs) => () else => outs[i]
        changed_spans = changed_spans + [line_spans]
        changed_outs = changed_outs + [state_after]
        line_state = state_after
        i = i + 1
        going = i < line_count && (i < end_line || state_after != was)
    }
    let start = first_line
    let stop = i
    let new_spans = if fresh => changed_spans else => list_with_items_put_at(spans, start, changed_spans)
    let new_outs = if fresh => changed_outs else => list_with_items_put_at(outs, start, changed_outs)
    state |> map_set("spans", new_spans) |> map_set("outs", new_outs)
}

// The lines of a text taken whole, styled as a new editor's (a lazy
// mode's: those around the view, the rest as their colours come — a
// whole file is never lexed here).
fn editor_with_whole_text(state, whole_text) = {
    let lines = str.split(whole_text, "\n")
    let with_lines = map_set(state, "lines", lines)
    if state.mode.lazy != true => return restyle_editor_lines(with_lines, 0, len(lines), true)
    let blank = with_lines |> map_set("spans", col.filled(len(lines), [])) |> map_set("outs", col.filled(len(lines), state.mode.start))
    let top = clamp(state.top ?? 0, 0, max(0, len(lines) - 1))
    restyle_editor_lines(blank, top, min(len(lines), top + LAZY_LINES_STYLED_AT_FIRST), false)
}

// `items` with its items from `at` on replaced by `new_items` (as many): one copy
// (a 50,000-line text's lists are not rebuilt piece by piece for a
// keystroke's line).
fn list_with_items_put_at(items, at, new_items) = col.splice(items, at, len(new_items), new_items)

// Lines `first .. first + removed` replaced by `new_lines`, and styled.
fn replace_editor_lines(state, first, removed, new_lines) = {
    let lines = col.splice(state.lines, first, removed, new_lines)
    let outs = state.outs
    let mode = state.mode
    let style_line = mode.line
    let line_count = len(lines)
    // the new lines styled, and past them while a line's state after it
    // changed — then one splice of the spans and of the states (each a
    // copy of a 50,000-line text's lists: the blanks spliced in and the
    // restyled ones put over them were two more a keystroke)
    let shift = len(new_lines) - removed
    let new_end = first + len(new_lines)
    let mut line_state = if first == 0 => mode.start else => outs[first - 1]
    let mut i = first
    let mut going = first < line_count
    let mut new_spans = []
    let mut new_outs = []
    while going {
        let (line_spans, state_after) = style_line(lines[i], line_state)
        let old_index = i - shift
        let was = if i < new_end || old_index >= len(outs) => () else => outs[old_index]
        new_spans = new_spans + [line_spans]
        new_outs = new_outs + [state_after]
        line_state = state_after
        i = i + 1
        going = i < line_count && (i < new_end || state_after != was)
    }
    let old_stop = max(i - shift, first + removed)
    // the states after the lines styled are most often what they were (a
    // letter typed inside a line): the list is then kept as it is, where a
    // splice copied all of a 50,000-line text's for one unchanged item
    // (0.2 ms a keystroke, and as much again to let the old one go)
    let same_outs = shift == 0 && old_stop - first == len(new_outs) && col.slice(outs, first, old_stop) == new_outs
    state |> map_set("lines", lines)
       |> map_set("spans", col.splice(state.spans, first, old_stop - first, new_spans))
       |> map_set("outs", if same_outs => outs else => col.splice(outs, first, old_stop - first, new_outs))
}

// What a replacement of `old_len` characters at `at` by `new` does to
// the lines of `text`: `(first, removed, new_lines)`. Where the first
// line starts is `at` less `et_head_col` (kept by the last call).
fn edit_to_line_delta(state, at, old_len, new) = {
    let text = state.text
    let lines = state.lines
    let before = str.substring(text, 0, at)
    let first = str.count(before, "\n")
    let last_newline = str.last_index_of(before, "\n")
    let start_column = if last_newline == () => at else => at - last_newline - 1
    let old = str.substring(text, at, at + old_len)
    let newline_count = str.count(old, "\n")
    let last = first + newline_count
    let old_last_newline = str.last_index_of(old, "\n")
    let end_col = if newline_count == 0 => start_column + old_len else => old_len - old_last_newline - 1
    let head = str.substring(lines[first], 0, start_column)
    let tail = str.substring(lines[last], end_col, str.length(lines[last]))
    (first, newline_count + 1, str.split(head + new + tail, "\n"), start_column)
}

// ── edits ────────────────────────────────────────────────────────────

// A program's edit: `old_len` characters at `at` become `new`, the
// selection `selection` after it; a step of undo (`kind`: type, delete, other).
fn apply_program_edit(given_state, at, old_len, new, selection, kind, now) = {
    // a program's edit leaves one selection: further ones' places are
    // the text's before it
    let state = editor_with_one_selection(given_state)
    let text = state.text
    let old = str.substring(text, at, at + old_len)
    let (first, removed, new_lines, start_column) = edit_to_line_delta(state, at, old_len, new)
    let new_text = str.substring(text, 0, at) + new + str.substring(text, at + old_len, str.length(text))
    let step = { at: at, old: old, new: new, before: state.sel, after: selection, kind: kind, t: now }
    replace_editor_lines(state, first, removed, new_lines)
        |> editor_with_edit_said(first, removed, new_lines)
        |> map_set("text", new_text)
        |> map_set("undo", push_undo_step(state.undo, step))
        |> map_set("redo", [])
        |> editor_with_selection(selection)
        |> map_set("place", selection_place_in_new_lines(at - start_column, first, new_lines, selection))
}

// The selection the program sets: the field takes it (a new `seq`).
fn editor_with_selection(state, selection) = state |> map_set("sel", selection) |> map_set("want", selection) |> map_set("seq", state.seq + 1) |> map_set("place", ())

fn push_undo_step(stack, step) = {
    let steps = stack + [step]
    if len(steps) > UNDO_HISTORY_LIMIT => skip(steps, len(steps) - UNDO_HISTORY_LIMIT) else => steps
}

/// Replace `old_len` characters at `at` with `new`, and select `selection`
/// after it: one step of undo (lib/markdown.ol's formats use it).
share fn editor_edit(state, at, old_len, new, selection, now = 0) = apply_program_edit(state, at, old_len, new, selection, STEP_OTHER, now)

fn is_editor_whitespace_character(character) = character == " " || character == "\n" || character == "\t"

// Whether step `step` (typed or deleted by the engine) joins the last step
// `previous`: the same kind, within the pause, where `previous` left off, and (typing)
// not the first letter of a new word.
fn is_undo_step_joined(previous, step) = {
    if previous == () || previous.kind != step.kind || step.t - previous.t > UNDO_JOIN_PAUSE_MS => false
    else if step.kind == STEP_TYPED => {
        let previous_text = previous.new
        let last_character = str.substring(previous_text, str.length(previous_text) - 1, str.length(previous_text))
        step.old == "" && step.at == previous.at + str.length(previous_text) && !(is_editor_whitespace_character(last_character) && !is_editor_whitespace_character(step.new))
    }
    else if step.kind == STEP_DELETED => step.new == "" && (step.at + str.length(step.old) == previous.at || step.at == previous.at)
    else => false
}

fn joined_undo_steps(previous, step) = {
    if step.kind == STEP_TYPED => previous |> map_set("new", previous.new + step.new) |> map_set("after", step.after) |> map_set("t", step.t)
    else if step.at == previous.at => previous |> map_set("old", previous.old + step.old) |> map_set("after", step.after) |> map_set("t", step.t)
    else => previous |> map_set("at", step.at) |> map_set("old", step.old + previous.old) |> map_set("after", step.after) |> map_set("t", step.t)
}

fn undo_step_kind(old_len, inserted) = {
    if str.length(inserted) == 1 && inserted != "\n" => STEP_TYPED
    else if inserted == "" && old_len == 1 => STEP_DELETED
    else => STEP_OTHER
}

fn is_pasted_url_text(pasted) = (str.starts_with(pasted, "http://") || str.starts_with(pasted, "https://")) && !str.contains(pasted, " ") && !str.contains(pasted, "\n") && str.length(pasted) > SHORTEST_URL_LENGTH

/// Undo the last step: its text back, the selection as it was before.
share fn editor_undo(state) = {
    let steps = state.undo
    if len(steps) == 0 => state else => {
        let step = steps[len(steps) - 1]
        let undone = apply_edit_without_undo(state, step.at, str.length(step.new), step.old, step.before) |> editor_with_further_selections(step.mb)
        undone |> map_set("undo", take(steps, len(steps) - 1)) |> map_set("redo", state.redo + [step]) |> map_set("pop", ())
    }
}

/// Redo the last step undone.
share fn editor_redo(state) = {
    let steps = state.redo
    if len(steps) == 0 => state else => {
        let step = steps[len(steps) - 1]
        let redone = apply_edit_without_undo(state, step.at, str.length(step.old), step.new, step.after) |> editor_with_further_selections(step.ma)
        redone |> map_set("redo", take(steps, len(steps) - 1)) |> map_set("undo", state.undo + [step]) |> map_set("pop", ())
    }
}

// A replacement made without a step of undo (undo, redo themselves).
fn apply_edit_without_undo(given_state, at, old_len, new, selection) = {
    // undo and redo leave one selection: the further ones were placed in
    // the text before the step (typing at them again wrote over the text)
    let state = editor_with_one_selection(given_state)
    let text = state.text
    let (first, removed, new_lines, start_column) = edit_to_line_delta(state, at, old_len, new)
    let new_text = str.substring(text, 0, at) + new + str.substring(text, at + old_len, str.length(text))
    replace_editor_lines(state, first, removed, new_lines) |> editor_with_edit_said(first, removed, new_lines) |> map_set("text", new_text) |> editor_with_selection(selection)
        |> map_set("place", selection_place_in_new_lines(at - start_column, first, new_lines, selection))
}

// The selection `selection` by line, when both its ends are in the lines `new_lines`
// an edit put at line `first` (starting at character `start`): the
// place, found without walking the text; else `()`.
fn selection_place_in_new_lines(start, first, new_lines, selection) = {
    let (anchor_at, focus_at) = selection
    let end_ = start + str.length(join(new_lines, "\n"))
    if anchor_at < start || focus_at < start || anchor_at > end_ || focus_at > end_ => () else => {
        let anchor_place = line_and_column_in_new_lines(start, first, new_lines, anchor_at)
        let focus_place = line_and_column_in_new_lines(start, first, new_lines, focus_at)
        (anchor_place[0], anchor_place[1], focus_place[0], focus_place[1])
    }
}

fn line_and_column_in_new_lines(start, first, new_lines, at) = {
    let mut rest = at - start
    let mut i = 0
    while i < len(new_lines) - 1 && rest > str.length(new_lines[i]) {
        rest = rest - str.length(new_lines[i]) - 1
        i = i + 1
    }
    (first + i, rest)
}

// A program's edit, said by line: what a language server is told (lines
// `first .. first + removed` became `lines`); `edits` counts them, so a
// reader knows whether one edit or more happened since it last looked.
fn editor_with_edit_said(state, first, removed, new_lines) = state |> map_set("last_lines", (first, removed, new_lines)) |> map_set("edits", (state.edits ?? 0) + 1)

/// The program's edits made so far (a count), and the last one by line:
/// `(first, removed, lines)` — lines `first .. first + removed` became
/// `lines`. A field's own edits are said by its `changed` message's
/// `delta` instead.
share fn editor_edits(state) = state.edits ?? 0
share fn editor_last_lines(state) = state.last_lines ?? ()

// ── the field's messages ─────────────────────────────────────────────

/// A message of the field (its tag's): answers `(state, effects)`.
share fn editor_update(state, message) = {
    let what = message.what
    if what == "changed" => handle_field_changed(state, message)
    else if what == "select" => (handle_caret_moved(state, message), [])
    else if what == "viewport" => (map_set(state, "top", top_line_from_message(state, message)), [])
    else if what == "lens" || what == "hover" => (state, [])
    else if what == "key" => handle_editor_key(state, message.arg, message.at ?? 0)
    else if what == "pick" => {
        let (next_state, effects) = take_suggestion_item(state, message.arg, message.at ?? 0)
        (next_state, effects + [focus(message.field)])
    }
    else => (state, [])
}

// The selection by line a message says; when it says none (the field
// taking the program's own text), the one known if the selection is the
// same.
fn selection_place_from_message(state, message, selection) = {
    let place = message.place
    place ?? (if selection == state.sel => state.place ?? () else => ())
}

// The first line in view a message says, or the one known.
fn top_line_from_message(state, message) = {
    let top = message.top
    top ?? (state.top ?? 0)
}

// The caret moved: the suggestions close when it leaves their word; a
// move of the person's own (a click, an arrow) leaves one selection.
fn handle_caret_moved(given_state, message) = {
    let selection = message.selection
    let state = if selection != () && selection != given_state.sel && len(given_state.multi ?? []) > 0 => editor_single(given_state) else => given_state
    let moved = state |> map_set("sel", selection ?? state.sel) |> map_set("caret", message.caret ?? state.caret)
                 |> map_set("top", top_line_from_message(state, message)) |> map_set("place", selection_place_from_message(state, message, selection))
    follow_suggestion_query(moved)
}

fn handle_field_changed(state, given_message) = {
    let value = given_message.arg
    let selection = given_message.selection ?? state.sel
    // the field taking the program's own text: nothing new
    if value == state.text => return (handle_caret_moved(state, given_message), [])
    // an edit the field made to a text the program has changed since (a
    // format answered while typing went on): its delta is of another
    // text, so the field's value is taken whole (the lines and the text
    // agree; the program's change, not yet in the field, gives way)
    let whole = given_message.delta != () && !editor_fits(state, given_message)
    let message = if whole => map_set(given_message, "delta", ()) else => given_message
    let delta = message.delta
    let now = message.at ?? 0
    // the field edited its one selection: with further selections the
    // same edit is made at each of them; with none, a pair may close
    // itself, be typed over, wrap the selection or go as one
    if delta != () => {
        let replacement = if len(state.multi ?? []) > 0 => field_edit_at_every_selection(state, delta) else => close_bracket_pairs_edit(state, delta)
        if replacement != () => return (apply_field_replacement(state, replacement, now) |> map_set("whole", false), [])
        if len(state.multi ?? []) > 0 => {
            return handle_field_changed(editor_single(state), message)
        }
    }
    // the whole text replaced (no delta): one selection
    let with_lines = if delta == () => editor_with_whole_text(editor_with_one_selection(state), value) else => replace_editor_lines(state, delta.first, delta.removed, delta.lines)
    let at = if delta == () => 0 else => delta.at
    let old_len = if delta == () => str.length(state.text) else => delta.old_len
    let inserted = if delta == () => value else => delta.inserted
    // nothing replaced (a letter typed): no walk to `at` for an empty text
    let old = if old_len == 0 => "" else => str.substring(state.text, at, at + old_len)
    let step = { at: at, old: old, new: inserted, before: state.sel, after: selection, kind: undo_step_kind(old_len, inserted), t: now }
    let steps = state.undo
    let previous = if len(steps) == 0 => () else => steps[len(steps) - 1]
    let undo = if is_undo_step_joined(previous, step) => take(steps, len(steps) - 1) + [joined_undo_steps(previous, step)] else => push_undo_step(steps, step)
    let changed = with_lines |> map_set("text", value) |> map_set("whole", whole) |> map_set("sel", selection) |> map_set("want", selection) |> map_set("caret", message.caret ?? state.caret)
                  |> map_set("top", top_line_from_message(state, message)) |> map_set("place", selection_place_from_message(state, message, selection))
                  |> map_set("undo", undo) |> map_set("redo", [])
    // a link pasted over words: the words become the link's text, in the
    // paste's own step
    if old_len > 0 && is_pasted_url_text(inserted) && !str.contains(old, "\n") && !str.contains(old, "](") => {
        let link = "[" + old + "](" + inserted + ")"
        let with_link = apply_edit_without_undo(changed, at, str.length(inserted), link, (at + str.length(link), at + str.length(link)))
        let link_steps = with_link.undo
        let link_step = link_steps[len(link_steps) - 1] |> map_set("new", link) |> map_set("after", (at + str.length(link), at + str.length(link))) |> map_set("kind", STEP_OTHER)
        return (with_link |> map_set("undo", take(link_steps, len(link_steps) - 1) + [link_step]), [])
    }
    // a suggestion's trigger typed at a word's start
    let triggers = state.mode.triggers ?? []
    let before = if at == 0 => "" else => str.substring(value, at - 1, at)
    if str.length(inserted) == 1 && contains(triggers, inserted) && (before == "" || is_editor_whitespace_character(before) || before == "(") => {
        return (changed |> map_set("pop", { trigger: inserted, from: at, query: "", at: 0 }) |> map_set("items", []), [])
    }
    (follow_suggestion_query(changed), [])
}

/// Whether the field's edit `message` (a `changed` message) was made to the
/// text `state` holds: its delta then says what changed (else it is of a
/// text the program has replaced since, and only its value holds). The
/// lines it replaced and the whole text measured, never compared or
/// counted by line (a keystroke in a long file: two lengths).
share fn editor_fits(state, message) = {
    let delta = message.delta
    if delta == () => return false
    let lines = state.lines
    if delta.first < 0 || delta.removed < 1 || delta.first + delta.removed > len(lines) => return false
    let inserted_length = str.length(delta.inserted)
    let span = (some_lines) => fold(some_lines, len(some_lines) - 1, (total, line) => total + str.length(line))
    // the whole texts by their bytes, which a String knows (counting a
    // 50,000-line text's characters twice was 75 µs of every keystroke):
    // the old text less its lines replaced plus the new ones is the new
    let bytes = (some_lines) => fold(some_lines, len(some_lines) - 1, (total, line) => total + str.byte_len(line))
    let was = col.slice(lines, delta.first, delta.first + delta.removed)
    span(was) == span(delta.lines) - inserted_length + delta.old_len
        && str.byte_len(state.text) - bytes(was) + bytes(delta.lines) == str.byte_len(message.arg)
}

/// Whether the field's last edit was taken by its value whole (its delta
/// was of a text the program had changed since: `editor_fits`).
share fn editor_took_whole(state) = state.whole == true

// The suggestions follow what is typed after their trigger, and close
// when the caret leaves it or a space ends it.
fn follow_suggestion_query(state) = {
    let pop = state.pop
    if pop == () => state else => {
        let (anchor_at, focus_at) = state.sel
        let from = pop.from
        let text = state.text
        let query = if focus_at > from => str.substring(text, from + 1, focus_at) else => ""
        let gone = anchor_at != focus_at || focus_at <= from || str.substring(text, from, from + 1) != pop.trigger || str.contains(query, " ") || str.contains(query, "\n") || str.length(query) > SUGGESTION_QUERY_LIMIT
        if gone => state |> map_set("pop", ()) |> map_set("items", [])
        else => state |> map_set("pop", map_set(pop, "query", query))
    }
}

/// What the open suggestions look for: `#{ trigger, query }`, or `()`.
share fn editor_query(state) = {
    let pop = state.pop
    if pop == () => () else => { trigger: pop.trigger, query: pop.query }
}

/// The suggestions' items (`#{ label, detail, insert }`), the first chosen.
share fn editor_suggest(state, items) = {
    let pop = state.pop
    if pop == () => state else => state |> map_set("items", items) |> map_set("pop", map_set(pop, "at", clamp(pop.at, 0, max(0, len(items) - 1))))
}

/// The suggestions open (with items to show).
share fn editor_suggesting(state) = state.pop != () && len(state.items) > 0

// Item `index` taken: the trigger and what was typed after it become the
// item's text and a space.
fn take_suggestion_item(state, index, now) = {
    let pop = state.pop
    let items = state.items
    if pop == () || index == () || index < 0 || index >= len(items) => (state, []) else => {
        let item = items[index]
        let from = pop.from
        let (anchor_at, focus_at) = state.sel
        let inserted = item.insert + " "
        let next_state = apply_program_edit(state, from, focus_at - from, inserted, (from + str.length(inserted), from + str.length(inserted)), STEP_OTHER, now)
        (next_state |> map_set("pop", ()) |> map_set("items", []), [announce(item.label + " inserted")])
    }
}

fn announce_chosen_suggestion(state) = {
    let items = state.items
    let pop = state.pop
    if pop == () || len(items) == 0 => [] else => {
        let index = pop.at
        let item = items[index]
        let detail = item.detail
        [announce(item.label + (if detail == () || detail == "" => "" else => ", " + detail) + ", " + to_string(index + 1) + " of " + to_string(len(items)))]
    }
}

// A key the field handed over.
fn handle_editor_key(state, chord, now) = {
    let pop = state.pop
    let items = state.items
    let open = pop != () && len(items) > 0
    if open && (chord == "down" || chord == "up") => {
        let item_count = len(items)
        let index = (pop.at + (if chord == "down" => 1 else => item_count - 1)) % item_count
        let next_state = map_set(state, "pop", map_set(pop, "at", index))
        (next_state, announce_chosen_suggestion(next_state))
    }
    else if open && (chord == "enter" || chord == "tab") => take_suggestion_item(state, pop.at, now)
    else if pop != () && chord == "escape" => (state |> map_set("pop", ()) |> map_set("items", []), [announce("Suggestions closed")])
    else if chord == "mod+z" => (editor_undo(state), [])
    else if chord == "mod+shift+z" => (editor_redo(state), [])
    else if chord == "enter" => {
        let handler = state.mode.enter
        let next_state = if handler == () => () else => handler(state, now)
        (next_state ?? insert_editor_newline(state, now), [])
    }
    else if chord == "tab" || chord == "shift+tab" => {
        let handler = state.mode.tab
        let next_state = if handler == () => () else => handler(state, chord == "shift+tab", now)
        (next_state ?? state, [])
    }
    else => (state, [])
}

fn insert_editor_newline(state, now) = {
    let (anchor_at, focus_at) = state.sel
    let low = min(anchor_at, focus_at)
    apply_program_edit(state, low, max(anchor_at, focus_at) - low, "\n", (low + 1, low + 1), STEP_OTHER, now)
}

// ── one edit as the field's, done otherwise ──────────────────────────

// A replacement `(at, old_len, new, selection, kind)` of the text as it was
// before the field's edit: one step of undo (a step of further
// selections' typing joins the last within the pause, as typing does),
// said by line, the selection the field takes.
fn apply_field_replacement(state, replacement, now) = {
    let (at, old_len, new, selection, kind, carets) = replacement
    let text = state.text
    let old = str.substring(text, at, at + old_len)
    let (first, removed, new_lines, start_column) = edit_to_line_delta(state, at, old_len, new)
    let new_text = str.substring(text, 0, at) + new + str.substring(text, at + old_len, str.length(text))
    let plain_step = { at: at, old: old, new: new, before: state.sel, after: selection, kind: kind, t: now }
    // typing at further selections: undo puts them back where they were, redo where it left them
    let step = if kind == STEP_AT_EVERY_SELECTION => plain_step |> map_set("mb", state.multi ?? []) |> map_set("ma", carets) else => plain_step
    let steps = state.undo
    let previous = if len(steps) == 0 => () else => steps[len(steps) - 1]
    let undo = if is_multi_undo_step_joined(previous, step) => take(steps, len(steps) - 1) + [joined_multi_undo_steps(previous, step, new_text)] else => push_undo_step(steps, step)
    let replaced = replace_editor_lines(state, first, removed, new_lines) |> editor_with_edit_said(first, removed, new_lines) |> map_set("text", new_text)
        |> map_set("undo", undo) |> map_set("redo", []) |> editor_with_selection(selection) |> map_set("place", selection_place_in_new_lines(at - start_column, first, new_lines, selection))
    if kind == STEP_AT_EVERY_SELECTION => replaced |> map_set("multi", carets) |> map_set("multi_place", further_selection_places(replaced, carets)) else => replaced
}

// Typing at further selections joins the step before it: the same kind,
// within the pause, and inside what that step put in.
fn is_multi_undo_step_joined(previous, step) = previous != () && step.kind == STEP_AT_EVERY_SELECTION && previous.kind == STEP_AT_EVERY_SELECTION && step.t - previous.t <= UNDO_JOIN_PAUSE_MS
    && step.at >= previous.at && step.at + str.length(step.old) <= previous.at + str.length(previous.new)

fn joined_multi_undo_steps(previous, step, new_text) = {
    let grow = str.length(step.new) - str.length(step.old)
    let at = previous.at
    previous |> map_set("new", str.substring(new_text, at, at + str.length(previous.new) + grow)) |> map_set("after", step.after) |> map_set("t", step.t) |> map_set("ma", step.ma)
}

// The field's edit (`delta`: at, old_len, inserted) of its selection made at
// every selection: what it did around its own selection (characters
// before it, after it) done around each. One replacement spanning them
// all; the selections carets after what was put in. `()` when the edit
// was not at the selection (a paste elsewhere).
fn field_edit_at_every_selection(state, delta) = {
    let (anchor_at, focus_at) = state.sel
    let low = min(anchor_at, focus_at)
    let high = max(anchor_at, focus_at)
    let at = delta.at
    let old_len = delta.old_len
    let inserted = delta.inserted
    let before = at - low
    let after_ = at + old_len - high
    if before > 0 || after_ < 0 => return ()
    let text = state.text
    let text_length = str.length(text)
    let all_ranges = col.sort_by([(low, high)] + map(state.multi, (pair) => (min(pair[SELECTION_ANCHOR], pair[SELECTION_FOCUS]), max(pair[SELECTION_ANCHOR], pair[SELECTION_FOCUS]))),
        (span) => span[RANGE_START])
    // each selection's range, kept inside the text and apart from the one before
    let mut ranges = []
    let mut floor = 0
    for span in all_ranges {
        let span_start = clamp(span[RANGE_START] + before, floor, text_length)
        let span_end = clamp(span[RANGE_END] + after_, span_start, text_length)
        ranges = ranges + [(span_start, span_end, span)]
        floor = span_end
    }
    let first = ranges[0][RANGE_START]
    let last = ranges[len(ranges) - 1][RANGE_END]
    let mut replaced_text = ""
    let mut cursor = first
    let mut shift = 0
    let mut carets = []
    let mut primary = ()
    for placed in ranges {
        let (span_start, span_end, original) = placed
        replaced_text = replaced_text + str.substring(text, cursor, span_start) + inserted
        let caret_at = span_start + shift + str.length(inserted)
        if original == (low, high) && primary == () => { primary = caret_at } else => { carets = carets + [(caret_at, caret_at)] }
        shift = shift + str.length(inserted) - (span_end - span_start)
        cursor = span_end
    }
    let primary_caret = primary ?? first + str.length(inserted)
    (first, last - first, replaced_text, (primary_caret, primary_caret), STEP_AT_EVERY_SELECTION, carets)
}

// Closing pairs, as a code editor has them (the mode's `pairs`: opener →
// closer): an opener typed where nothing follows but space or a closer
// is closed after the caret; a closer typed where it already stands is
// typed over; an opener typed over a selection wraps it; a backspace
// between an empty pair deletes both. Not in a comment, nor a string
// (but its own quote). `()`: the field's edit as it is.
fn close_bracket_pairs_edit(state, delta) = {
    let pairs = state.mode.pairs
    if pairs == () => return ()
    let old_len = delta.old_len
    let inserted = delta.inserted
    // read by its line, never the whole text (a keystroke in a long file
    // costs its line): one character typed or deleted, on one line
    if delta.removed != 1 || len(delta.lines) != 1 || str.length(inserted) > 1 || str.contains(inserted, "\n") => return ()
    let at = delta.at
    let old_line = state.lines[delta.first]
    let new_line = delta.lines[0]
    // the column: where the selection was, when the field said it (a run
    // of one character is ambiguous from the lines alone), else where the
    // lines first differ
    let place = state.place ?? ()
    let (anchor_at, focus_at) = state.sel
    let low = min(anchor_at, focus_at)
    let high = max(anchor_at, focus_at)
    let edit_column = if place != () && place[PLACE_ANCHOR_LINE] == delta.first && place[PLACE_FOCUS_LINE] == delta.first => at - (low - min(place[PLACE_ANCHOR_COLUMN], place[PLACE_FOCUS_COLUMN])) else => insertion_run_start(old_line, first_differing_column(old_line, new_line), inserted, old_len)
    let character_at = (index) => if index < 0 || index >= str.length(old_line) => "" else => str.substring(old_line, index, index + 1)
    let next = character_at(edit_column + old_len)
    let previous = character_at(edit_column - 1)
    let closers = map_values(pairs)
    let (in_string, in_comment) = string_and_comment_context(str.substring(old_line, 0, edit_column))
    // a backspace between an empty pair: both go
    if inserted == "" && old_len == 1 && anchor_at == focus_at && low == at + 1 => {
        let gone = character_at(edit_column)
        let closer = map_get(pairs, gone)
        if closer != () && character_at(edit_column + 1) == closer && !in_comment => return (at, 2, "", (at, at), STEP_OTHER, [])
        return ()
    }
    if str.length(inserted) != 1 => return ()
    let closer = map_get(pairs, inserted)
    // an opener typed over a selection (on one line): the selection wrapped, still chosen
    if old_len > 0 && at == low && old_len == high - low && closer != () => {
        let inner = str.substring(old_line, edit_column, edit_column + old_len)
        return (low, old_len, inserted + inner + closer, (low + 1, low + 1 + str.length(inner)), STEP_OTHER, [])
    }
    if old_len != 0 || in_comment => return ()
    let is_quote = closer == inserted
    // a closer (or a closing quote) typed where it stands: typed over
    if contains(closers, inserted) && next == inserted && (!is_quote || in_string) => return (at, 1, inserted, (at + 1, at + 1), STEP_TYPED, [])
    if closer == () => return ()
    if is_quote => {
        // a quote opens a pair outside a string, not after a word or a backslash
        if in_string || is_editor_word_character(previous) || previous == inserted || previous == "\\" || !(next == "" || is_editor_whitespace_character(next) || contains(closers, next) || next == "," || next == ";") => return ()
        return (at, 0, inserted + closer, (at + 1, at + 1), STEP_OTHER, [])
    }
    if in_string => return ()
    if next == "" || is_editor_whitespace_character(next) || contains(closers, next) || next == "," || next == ";" => (at, 0, inserted + closer, (at + 1, at + 1), STEP_OTHER, [])
    else => ()
}

// An insertion found at `edit_column` by comparing lines, moved to the start of the
// run of its own character before it (typing `)` before `)` reads as
// after it).
fn insertion_run_start(line, edit_column, inserted, old_len) = {
    if old_len != 0 || str.length(inserted) != 1 => return edit_column
    let characters = str.chars(line)
    let mut i = min(edit_column, len(characters))
    while i > 0 && characters[i - 1] == inserted { i = i - 1 }
    i
}

// Where two lines first differ (the column an edit on one line was at).
fn first_differing_column(old_line, new_line) = {
    let old_characters = str.chars(old_line)
    let new_characters = str.chars(new_line)
    let mut i = 0
    while i < len(old_characters) && i < len(new_characters) && old_characters[i] == new_characters[i] { i = i + 1 }
    i
}

fn is_editor_word_character(character) = character != "" && ((character >= "a" && character <= "z") || (character >= "A" && character <= "Z") || (character >= "0" && character <= "9") || character == "_")

// Whether the end of `line` (a line up to a place in it) is in a string,
// and in a line comment (quotes counted, a backslash escaping).
fn string_and_comment_context(line) = {
    let mut open_quote = ""
    let mut escaped = false
    let mut comment = false
    let characters = str.chars(line)
    let mut i = 0
    while i < len(characters) && !comment {
        let character = characters[i]
        if escaped => { escaped = false }
        else if open_quote != "" => { if character == "\\" => { escaped = true } else if character == open_quote => { open_quote = "" } }
        else if character == "\"" || character == "'" || character == "`" => { open_quote = character }
        else if character == "/" && i + 1 < len(characters) && characters[i + 1] == "/" => { comment = true }
        i = i + 1
    }
    (open_quote != "", comment)
}

// ── further selections (⌘D) ──────────────────────────────────────────

/// The further selections (`(anchor, focus)`, characters) beside the
/// field's own.
share fn editor_multi(state) = state.multi ?? []

/// The further selections by line, for drawing: `(line, start, end)`
/// pieces a line each, and each one's focus `(line, column)`.
share fn editor_multi_place(state) = state.multi_place ?? ([], [])

/// One selection again (Escape).
share fn editor_single(state) = state |> map_set("multi", []) |> map_set("multi_place", ([], [])) |> map_set("multi_word", false)

// The further selections a step kept (`()` or none: one selection).
fn editor_with_further_selections(state, carets) = if carets == () || len(carets) == 0 => state else => state |> map_set("multi", carets) |> map_set("multi_place", further_selection_places(state, carets))

fn editor_with_one_selection(state) = if len(state.multi ?? []) == 0 => state else => editor_single(state)

/// ⌘D: with nothing selected, the word at the caret selected; else the
/// next occurrence of the selection (after the last one, round to the
/// start; a word selected by ⌘D found as a whole word) added, and made
/// the field's own (the one it moves and shows). `skip`: the field's own
/// is let go instead of kept (⌘K ⌘D).
share fn editor_select_next(state, skip = false) = {
    let (anchor_at, focus_at) = state.sel
    let text = state.text
    if anchor_at == focus_at => {
        let (word_start, word_end) = editor_word_range_at(text, focus_at)
        if word_start == word_end => return state
        return editor_with_selection(state, (word_start, word_end)) |> map_set("multi_word", true) |> map_set("multi", state.multi ?? [])
    }
    let low = min(anchor_at, focus_at)
    let high = max(anchor_at, focus_at)
    let needle = str.substring(text, low, high)
    let taken = [(low, high)] + map(state.multi ?? [], (pair) => (min(pair[SELECTION_ANCHOR], pair[SELECTION_FOCUS]), max(pair[SELECTION_ANCHOR], pair[SELECTION_FOCUS])))
    let from = fold(taken, 0, (furthest, taken_range) => max(furthest, taken_range[RANGE_END]))
    let whole = state.multi_word == true
    let hit = find_next_unselected_occurrence(text, needle, from, whole, taken)
    if hit == () => return state
    let kept = if skip => filter(state.multi ?? [], (pair) => true) else => (state.multi ?? []) + [(low, high)]
    let selected = editor_with_selection(state, (hit, hit + str.length(needle))) |> map_set("multi", kept)
    selected |> map_set("multi_place", further_selection_places(selected, kept))
}

// The word around character `at`: `(start, end)`.
fn editor_word_range_at(text, at) = {
    let text_length = str.length(text)
    let mut start = at
    while start > 0 && is_editor_word_character(str.substring(text, start - 1, start)) { start = start - 1 }
    let mut end_ = at
    while end_ < text_length && is_editor_word_character(str.substring(text, end_, end_ + 1)) { end_ = end_ + 1 }
    (start, end_)
}

// The next `needle` at or after `from` (round to the start), not one
// already taken; whole words when `whole`.
fn find_next_unselected_occurrence(text, needle, from, whole, taken) = {
    let text_length = str.length(text)
    let ok = (index) => !contains(map(taken, (taken_range) => taken_range[RANGE_START]), index) && (!whole || ((index == 0 || !is_editor_word_character(str.substring(text, index - 1, index))) && (index + str.length(needle) >= text_length || !is_editor_word_character(str.substring(text, index + str.length(needle), index + str.length(needle) + 1)))))
    let mut found = ()
    let mut start = from
    let mut rounds = 0
    while found == () && rounds < 2 {
        let rest = str.substring(text, start, text_length)
        let mut offset = 0
        let mut going = true
        while going {
            let found_at = str.index_of(str.substring(rest, offset, str.length(rest)), needle)
            if found_at == () => { going = false } else => {
                let index = start + offset + found_at
                if rounds == 1 && index >= from => { going = false }
                else if ok(index) => { found = index; going = false }
                else => { offset = offset + found_at + 1 }
            }
        }
        start = 0
        rounds = rounds + 1
    }
    found
}

// Further selections by line: `(pieces, focuses)` — a selection over
// lines a piece a line.
fn further_selection_places(state, multi) = {
    let text = state.text
    let lines = state.lines
    let line_and_column = (at) => {
        let before = str.substring(text, 0, at)
        let line_index = str.count(before, "\n")
        let last_newline = str.last_index_of(before, "\n")
        (line_index, if last_newline == () => at else => at - last_newline - 1)
    }
    let mut pieces = []
    let mut focuses = []
    for pair in multi {
        let (anchor_at, focus_at) = pair
        let (first_line, first_column) = line_and_column(min(anchor_at, focus_at))
        let (last_line, last_column) = line_and_column(max(anchor_at, focus_at))
        focuses = focuses + [line_and_column(focus_at)]
        if anchor_at != focus_at => {
            for piece_line in range(first_line, last_line + 1) {
                let piece_start = if piece_line == first_line => first_column else => 0
                let piece_end = if piece_line == last_line => last_column else => str.length(lines[piece_line])
                if piece_end > piece_start => { pieces = pieces + [(piece_line, piece_start, piece_end)] }
            }
        }
    }
    (pieces, focuses)
}

// ── reading the text ─────────────────────────────────────────────────

/// The line the caret is on: `(index, its start (characters), text)`.
share fn editor_caret_line(state) = {
    let (anchor_at, focus_at) = state.sel
    let text = state.text
    let before = str.substring(text, 0, focus_at)
    let line_index = str.count(before, "\n")
    let last_newline = str.last_index_of(before, "\n")
    (line_index, if last_newline == () => 0 else => last_newline + 1, state.lines[line_index])
}

/// The lines the selection touches: `(first, last, start of first)`.
share fn editor_selected_lines(state) = {
    let (anchor_at, focus_at) = state.sel
    let text = state.text
    let low = min(anchor_at, focus_at)
    let high = max(anchor_at, focus_at)
    let before = str.substring(text, 0, low)
    let first_line = str.count(before, "\n")
    let last_line = first_line + str.count(str.substring(text, low, high), "\n")
    // a selection that ends at a line's start does not take that line
    let last_taken_line = if last_line > first_line && high > low && str.substring(text, high - 1, high) == "\n" => last_line - 1 else => last_line
    let last_newline = str.last_index_of(before, "\n")
    (first_line, last_taken_line, if last_newline == () => 0 else => last_newline + 1)
}

// ── the view ─────────────────────────────────────────────────────────

/// The field: a `textarea` over the state, its lines styled. `props`
/// as a textarea's (`fill`, `name`, `placeholder`, `height`, …).
share fn editor(key, state, tag, props = #{}) = {
    let mode = state.mode
    let pop = state.pop
    let open = pop != () && len(state.items) > 0
    let (anchor_at, focus_at) = state.want
    let in_list = mode.in_list
    let listy = in_list != () && in_list(state)
    let tabby = listy || mode.tabs == true
    let keys = ["enter", "mod+z", "mod+shift+z"] + (if tabby => ["tab", "shift+tab"] else => []) + (if open => ["up", "down", "escape", "tab"] else if pop != () => ["escape"] else => []) +
               (props.pass_keys ?? [])
    let field_props = props |> map_set("rich", true) |> map_set("spans", state.spans) |> map_set("styles", mode.styles)
                  |> map_set("select", (anchor_at, focus_at, state.seq)) |> map_set("undo", false) |> map_set("on_key", tag) |> map_set("on_select", tag)
                  |> map_set("pass_keys", keys)
                  |> map_set("scroll_to", state.scroll ?? ())
    let with_active = if open => map_set(field_props, "active", key + ":sg:" + to_string(pop.at)) else => field_props
    textarea(key, state.text, tag, with_active)
}

/// The suggestions under the caret, or `()`: a list over the field, the
/// chosen item marked; a click takes one (`pick`).
share fn editor_popover(key, state, tag, props = #{}) = {
    let pop = state.pop
    let items = state.items
    let caret = state.caret
    if pop == () || len(items) == 0 || caret == () => () else => {
        let at = pop.at
        let rows = map(enumerate(items), (index_and_item) => {
            let (index, item) = index_and_item
            let chosen = index == at
            let detail = item.detail
            row({ key: key + ":sg:" + to_string(index), gap: 8, pad: (0, 10, 0, 10), height: 28, align: "center",
                   msg: { tag: tag, what: "pick", arg: index, field: key }, name: item.label,
                   style: if chosen => { bg: "selection", radius: 4 } else => { radius: 4 },
                   hover: { bg: "hover" } }, [
                text(key + ":sg:" + to_string(index) + ":l", item.label, { truncate: true, color: if chosen => "on_selection" else => "fg", width: "fill" }),
                if detail == () || detail == "" => () else => text(key + ":sg:" + to_string(index) + ":d", detail, { truncate: true, size: 12, color: if chosen => "on_selection" else => "muted" })])
        })
        popover(key + ":sg", key, column({ pad: 4, gap: 0 }, rows),
                props |> map_set("rect", caret) |> map_set("modal", false) |> map_set("name", props.name ?? "Suggestions") |> map_set("width", props.width ?? 280))
    }
}

test "lines and spans follow an edit, and a fence restyles what follows" {
    let mode = { styles: [{ weight: 700 }], start: false, line: (l, s) => {
        let fence = str.starts_with(l, "```")
        (if s || fence => [(0, str.length(l), 0)] else => [], if fence => !s else => s)
    } }
    let st = editor_state("a\n```\nb\n```\nc", mode)
    assert_eq(st.spans[2], [(0, 1, 0)])
    assert_eq(st.spans[4], [])
    // the closing fence removed: the last line is in the block now
    let st2 = apply_program_edit(st, 8, 4, "", (8, 8), "other", 0)
    assert_eq(st2.text, "a\n```\nb\nc")
    assert_eq(st2.lines, ["a", "```", "b", "c"])
    assert_eq(st2.spans[3], [(0, 1, 0)])
}

test "typing gathers into a step until a pause or a new word; undo puts the selection back" {
    let mode = { styles: [], start: (), line: (l, s) => ([], s) }
    let st0 = editor_state("", mode)
    let typed = (st, ch, t) => {
        let v = st.text + ch
        let n = str.length(v)
        let (st2, fx) = editor_update(st, { what: "changed", arg: v, selection: (n, n), at: t,
            delta: { first: 0, removed: 1, lines: [v], at: n - 1, old_len: 0, inserted: ch } })
        st2
    }
    let st1 = typed(typed(typed(st0, "a", 0), "b", 100), " ", 200)
    let st2 = typed(typed(st1, "c", 300), "d", 2000)
    assert_eq(st2.text, "ab cd")
    // "ab " then "c" (a new word), then "d" after a pause
    assert_eq(len(st2.undo), 3)
    let u1 = editor_undo(st2)
    assert_eq(u1.text, "ab c")
    let u2 = editor_undo(u1)
    assert_eq(u2.text, "ab ")
    assert_eq(u2.sel, (3, 3))
    let r1 = editor_redo(u2)
    assert_eq(r1.text, "ab c")
}

// The field's own edit of `st`: `old_len` characters at `at` became `ins`,
// as the engine says it (its delta, its text, its selection after).
fn apply_field_edit_for_test(st, at, old_len, ins, t = 0) = {
    let text = st.text
    let v = str.substring(text, 0, at) + ins + str.substring(text, at + old_len, str.length(text))
    let (first, removed, nl, cl) = edit_to_line_delta(st, at, old_len, ins)
    let c = at + str.length(ins)
    let (st2, fx) = editor_update(st, { what: "changed", arg: v, selection: (c, c), at: t,
        delta: { first: first, removed: removed, lines: nl, at: at, old_len: old_len, inserted: ins } })
    st2
}

test "a code editor's pairs: closed as typed, typed over, wrapping a selection, deleted together; not in a string or a comment" {
    let mode = { styles: [], start: (), line: (l, s) => ([], s), pairs: #{ "(": ")", "[": "]", "{": "}", "\"": "\"", "'": "'" } }
    let st0 = editor_select(editor_state("f", mode), (1, 1))
    let s1 = apply_field_edit_for_test(st0, 1, 0, "(")
    assert_eq(s1.text, "f()")
    assert_eq(s1.sel, (2, 2))
    // one step of undo, said by line
    assert_eq(len(s1.undo), 1)
    assert_eq(editor_last_lines(s1), (0, 1, ["f()"]))
    // the closer typed where it stands: typed over
    let s2 = apply_field_edit_for_test(apply_field_edit_for_test(s1, 2, 0, "x"), 3, 0, ")")
    assert_eq(s2.text, "f(x)")
    assert_eq(s2.sel, (4, 4))
    // a backspace between an empty pair takes both
    let s3 = apply_field_edit_for_test(s1, 1, 1, "")
    assert_eq(s3.text, "f")
    // an opener over a selection wraps it, the selection kept inside
    let w0 = editor_select(editor_state("say hi", mode), (4, 6))
    let w1 = apply_field_edit_for_test(w0, 4, 2, "\"")
    assert_eq(w1.text, "say \"hi\"")
    assert_eq(w1.sel, (5, 7))
    // before a word: not closed; in a string or a comment: not closed
    let b0 = editor_select(editor_state("go", mode), (0, 0))
    assert_eq(apply_field_edit_for_test(b0, 0, 0, "(").text, "(go")
    let q0 = editor_select(editor_state("let s = \"a ", mode), (11, 11))
    assert_eq(apply_field_edit_for_test(q0, 11, 0, "(").text, "let s = \"a (")
    let c0 = editor_select(editor_state("x // see ", mode), (9, 9))
    assert_eq(apply_field_edit_for_test(c0, 9, 0, "[").text, "x // see [")
    // an apostrophe after a word stays one
    let a0 = editor_select(editor_state("don", mode), (3, 3))
    assert_eq(apply_field_edit_for_test(a0, 3, 0, "'").text, "don'")
}

test "⌘D: the word, then each next occurrence; typing edits every one as one step; a move or Escape leaves one" {
    let mode = { styles: [], start: (), line: (l, s) => ([], s) }
    let st0 = editor_select(editor_state("let a = 1\nlet ab = a + a\n", mode), (4, 4))
    let s1 = editor_select_next(st0)
    assert_eq(s1.sel, (4, 5))
    assert_eq(editor_multi(s1), [])
    // whole words: `ab` is not `a`
    let s2 = editor_select_next(s1)
    assert_eq(s2.sel, (19, 20))
    assert_eq(editor_multi(s2), [(4, 5)])
    let s3 = editor_select_next(s2)
    assert_eq(s3.sel, (23, 24))
    assert_eq(len(editor_multi(s3)), 2)
    let (pieces, focuses) = editor_multi_place(s3)
    assert_eq(pieces, [(0, 4, 5), (1, 9, 10)])
    assert_eq(focuses, [(0, 5), (1, 10)])
    // typing over the field's selection: the same at each
    let t1 = apply_field_edit_for_test(s3, 23, 1, "x", 0)
    assert_eq(t1.text, "let x = 1\nlet ab = x + x\n")
    assert_eq(t1.sel, (24, 24))
    assert_eq(editor_multi(t1), [(5, 5), (20, 20)])
    let t2 = apply_field_edit_for_test(t1, 24, 0, "y", 100)
    assert_eq(t2.text, "let xy = 1\nlet ab = xy + xy\n")
    // a backspace at each
    let t3 = apply_field_edit_for_test(t2, 26, 1, "", 200)
    assert_eq(t3.text, "let x = 1\nlet ab = x + x\n")
    // one step of undo for the typing: back to the words
    let u = editor_undo(editor_undo(t3))
    assert_eq(u.text, "let a = 1\nlet ab = a + a\n")
    // a move of the field's own: one selection again
    let (m1, fx) = editor_update(t3, { what: "select", selection: (0, 0) })
    assert_eq(editor_multi(m1), [])
    assert_eq(editor_multi(editor_single(t3)), [])
    // ⌘K ⌘D: the field's own let go, the next taken
    let k1 = editor_select_next(s2, true)
    assert_eq(k1.sel, (23, 24))
    assert_eq(editor_multi(k1), [(4, 5)])
}
