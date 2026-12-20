//! markdown — lib/editor.ol's mode for markdown: each line's styled
//! spans (headings, emphasis, code spans and fenced blocks in the mono
//! face, lists and task boxes, quotes, links, mentions, issue keys), what
//! Enter and Tab do in a list, and the formats as edits (⌘B, ⌘I, ⌘E, ⌘K,
//! lists, tasks), each one step of undo.
//!
//!     let st = editor_state(text, MARKDOWN)
//!     toggle_markdown_bold(st, now)          // **the selection**, or ** ** around the caret
//!
//! The marks stay in the text and are drawn quiet (`muted`); what they
//! mark is drawn as it reads. Spans are characters within a line.

use lib.view { row, column, text, separator, spacer }
use lib.message { msg }
use lib.editor { editor_edit, editor_caret_line, editor_selected_lines, editor_selection, editor_state, editor_text, editor_undo }

// The looks, by index (a span's third field).
let MARKDOWN_LOOK_MARK = 0
let MARKDOWN_LOOK_H1 = 1
let MARKDOWN_LOOK_H2 = 2
let MARKDOWN_LOOK_H3 = 3
let MARKDOWN_LOOK_BOLD = 4
let MARKDOWN_LOOK_ITALIC = 5
let MARKDOWN_LOOK_CODE = 6
let MARKDOWN_LOOK_CODE_BLOCK = 7
let MARKDOWN_LOOK_FENCE = 8
let MARKDOWN_LOOK_LINK = 9
let MARKDOWN_LOOK_BULLET = 10
let MARKDOWN_LOOK_QUOTE = 11
let MARKDOWN_LOOK_MENTION = 12
let MARKDOWN_LOOK_DONE = 13
let MARKDOWN_LOOK_TASK_BOX = 14

let MARKDOWN_EDITOR_STYLES = [
    { color: "muted" },
    { weight: 700, size: 20 },
    { weight: 700, size: 17 },
    { weight: 650, size: 15 },
    { weight: 700 },
    { italic: true },
    { font: "mono", size: 13, bg: "hover" },
    { font: "mono", size: 13, line_bg: "hover" },
    { font: "mono", size: 13, color: "muted", line_bg: "hover" },
    { color: "link", underline: true },
    { color: "muted", weight: 600 },
    { italic: true, color: "muted" },
    { color: "link", weight: 600 },
    { color: "muted", strike: true },
    { font: "mono", size: 13, color: "link" }
]

// A numbered item's number has at most this many digits.
let MARKDOWN_NUMBER_MOST_DIGITS = 3
// A task's box, empty and ticked, its width, and the empty one with the
// space after it.
let MARKDOWN_EMPTY_BOX = "[ ]"
let MARKDOWN_DONE_BOX = "[x]"
let MARKDOWN_BOX_WIDTH = 3
let MARKDOWN_EMPTY_BOX_AND_SPACE = "[ ] "
let MARKDOWN_BOX_AND_SPACE_WIDTH = 4
// What a list item is indented by for each level it is in.
let MARKDOWN_LIST_INDENT = "  "
let MARKDOWN_LIST_INDENT_WIDTH = 2
// How a bare address starts, and each start's length.
let MARKDOWN_HTTPS = "https://"
let MARKDOWN_HTTPS_LENGTH = 8
let MARKDOWN_HTTP = "http://"
let MARKDOWN_HTTP_LENGTH = 7
// An issue's key has at most this many letters before its dash.
let MARKDOWN_ISSUE_KEY_MOST_LETTERS = 10
// The line that opens and closes a code block.
let MARKDOWN_FENCE = "```"
// The deepest heading: six `#`.
let MARKDOWN_DEEPEST_HEADING = 6
// The lines that are a rule.
let MARKDOWN_RULE_DASHES = "---"
let MARKDOWN_RULE_STARS = "***"
let MARKDOWN_RULE_UNDERSCORES = "___"
// A span is `(start, end, look)`. A link within a line, `(start, end,
// target)`, has the same places, its target where a span's look is.
let MARKDOWN_SPAN_START = 0
let MARKDOWN_SPAN_END = 1
let MARKDOWN_SPAN_LOOK = 2
let MARKDOWN_INLINE_LINK_TARGET = 2
// A preview's link is `(line, start, end, target)`.
let MARKDOWN_LINK_LINE = 0
let MARKDOWN_LINK_START = 1
let MARKDOWN_LINK_END = 2
let MARKDOWN_LINK_TARGET = 3
// `markdown_inline_marks` answers `(text, spans, links)`.
let MARKDOWN_MARKS_TEXT = 0
// A preview's table: a cell is cut to this many characters, and the
// columns stand this far apart.
let MARKDOWN_TABLE_CELL_MOST = 48
let MARKDOWN_TABLE_COLUMN_GAP = "    "
// What a preview sets a quote in by.
let MARKDOWN_QUOTE_INDENT = "    "
let MARKDOWN_QUOTE_INDENT_WIDTH = 4

fn is_markdown_digit(character: String) -> Bool = character >= "0" && character <= "9"
fn markdown_int_or_unit(number_text) = match str.parse_int(number_text) { Ok(number) => number, Err(error) => () }
fn is_markdown_name_character(character: String) -> Bool = character != "" && (is_markdown_digit(character) || (character >= "a" && character <= "z") || (character >= "A" && character <= "Z") || character == "_" || character == "-" || character == ".")

// A list item's parts: `#{ indent, marker, box, body_at, n, done }` (the
// marker with its space, a task's box with its space), or `()`.
share fn markdown_list_item(line) = {
    let trimmed = str.trim_start(line)
    let indent = str.length(line) - str.length(trimmed)
    let bullet = str.starts_with(trimmed, "- ") || str.starts_with(trimmed, "* ") || str.starts_with(trimmed, "+ ")
    let dot = str.index_of(trimmed, ". ")
    let numbered = !bullet && dot != () && dot > 0 && dot <= MARKDOWN_NUMBER_MOST_DIGITS && markdown_int_or_unit(str.substring(trimmed, 0, dot)) != ()
    if !bullet && !numbered => () else => {
        let marker_length = if bullet => 2 else => dot + 2
        let rest = str.substring(trimmed, marker_length, str.length(trimmed))
        let has_box = str.starts_with(rest, MARKDOWN_EMPTY_BOX_AND_SPACE) || str.starts_with(rest, "[x] ") || str.starts_with(rest, "[X] ") || rest == MARKDOWN_EMPTY_BOX || rest == MARKDOWN_DONE_BOX || rest == "[X]"
        let box_length = if has_box => min(MARKDOWN_BOX_AND_SPACE_WIDTH, str.length(rest)) else => 0
        { indent: indent, marker: str.substring(trimmed, 0, marker_length), box: has_box, done: has_box && str.to_lower(str.substring(rest, 1, 2)) == "x",
           body_at: indent + marker_length + box_length, n: if numbered => markdown_int_or_unit(str.substring(trimmed, 0, dot)) else => () }
    }
}

// The spans of inline marks in `line` from character `from`.
fn markdown_inline_mark_spans(line: String, from: Int) -> [(Int, Int, Int)] = {
    let characters = str.chars(line)
    let line_length = len(characters)
    let mut spans = []
    let mut index = from
    while index < line_length {
        let character = characters[index]
        let previous = if index == 0 => " " else => characters[index - 1]
        if character == "`" => {
            let close = str.index_of(str.substring(line, index + 1, line_length), "`")
            if close == () => { index = index + 1 } else => {
                let span_end = index + 1 + close
                spans = spans + [(index, index + 1, MARKDOWN_LOOK_MARK), (index + 1, span_end, MARKDOWN_LOOK_CODE), (span_end, span_end + 1, MARKDOWN_LOOK_MARK)]
                index = span_end + 1
            }
        }
        else if character == "*" && index + 1 < line_length && characters[index + 1] == "*" => {
            let close = str.index_of(str.substring(line, index + 2, line_length), "**")
            if close == () || close == 0 => { index = index + 2 } else => {
                let span_end = index + 2 + close
                spans = spans + [(index, index + 2, MARKDOWN_LOOK_MARK), (index + 2, span_end, MARKDOWN_LOOK_BOLD), (span_end, span_end + 2, MARKDOWN_LOOK_MARK)]
                index = span_end + 2
            }
        }
        else if (character == "_" || character == "*") && !is_markdown_name_character(previous) && index + 1 < line_length && characters[index + 1] != " " => {
            let close = str.index_of(str.substring(line, index + 1, line_length), character)
            if close == () || close == 0 => { index = index + 1 } else => {
                let span_end = index + 1 + close
                spans = spans + [(index, index + 1, MARKDOWN_LOOK_MARK), (index + 1, span_end, MARKDOWN_LOOK_ITALIC), (span_end, span_end + 1, MARKDOWN_LOOK_MARK)]
                index = span_end + 1
            }
        }
        else if character == "[" => {
            let rest = str.substring(line, index, line_length)
            let mid = str.index_of(rest, "](")
            let close = if mid == () => () else => str.index_of(str.substring(rest, mid, str.length(rest)), ")")
            if mid == () || close == () => { index = index + 1 } else => {
                let text_end = index + mid
                let url_end = text_end + close
                spans = spans + [(index, index + 1, MARKDOWN_LOOK_MARK), (index + 1, text_end, MARKDOWN_LOOK_LINK), (text_end, url_end + 1, MARKDOWN_LOOK_MARK)]
                index = url_end + 1
            }
        }
        else if character == "@" && !is_markdown_name_character(previous) && index + 1 < line_length && is_markdown_name_character(characters[index + 1]) => {
            let mut span_end = index + 1
            while span_end < line_length && is_markdown_name_character(characters[span_end]) { span_end = span_end + 1 }
            spans = spans + [(index, span_end, MARKDOWN_LOOK_MENTION)]
            index = span_end
        }
        else if character == "h" && !is_markdown_name_character(previous) && (str.starts_with(str.substring(line, index, index + MARKDOWN_HTTPS_LENGTH), MARKDOWN_HTTPS) || str.starts_with(str.substring(line, index, index + MARKDOWN_HTTP_LENGTH), MARKDOWN_HTTP)) => {
            let mut span_end = index
            while span_end < line_length && characters[span_end] != " " && characters[span_end] != ")" { span_end = span_end + 1 }
            spans = spans + [(index, span_end, MARKDOWN_LOOK_LINK)]
            index = span_end
        }
        else if character >= "A" && character <= "Z" && !is_markdown_name_character(previous) => {
            // an issue's key: letters, a dash, digits (OT-123)
            let mut span_end = index
            while span_end < line_length && characters[span_end] >= "A" && characters[span_end] <= "Z" { span_end = span_end + 1 }
            if span_end < line_length && characters[span_end] == "-" && span_end + 1 < line_length && is_markdown_digit(characters[span_end + 1]) && span_end - index <= MARKDOWN_ISSUE_KEY_MOST_LETTERS => {
                let mut digits_end = span_end + 1
                while digits_end < line_length && is_markdown_digit(characters[digits_end]) { digits_end = digits_end + 1 }
                if digits_end >= line_length || !is_markdown_name_character(characters[digits_end]) || characters[digits_end] == "." => { spans = spans + [(index, digits_end, MARKDOWN_LOOK_MENTION)] }
                index = digits_end
            } else => { index = max(span_end, index + 1) }
        }
        else => { index = index + 1 }
    }
    spans
}

/// A line's spans and whether a fenced code block is open after it,
/// given whether one was open before it.
share fn markdown_line_spans(line: String, in_fence: Bool | ()) -> ([(Int, Int, Int)], Bool) = {
    let line_length = str.length(line)
    let trimmed = str.trim_start(line)
    let fence = str.starts_with(trimmed, MARKDOWN_FENCE) || str.starts_with(trimmed, "~~~")
    if in_fence => (if fence => ([(0, line_length, MARKDOWN_LOOK_FENCE)], false) else => ([(0, line_length, MARKDOWN_LOOK_CODE_BLOCK)], true))
    else if fence => ([(0, line_length, MARKDOWN_LOOK_FENCE)], true)
    else if line_length == 0 => ([], false)
    else if str.starts_with(line, "#") => {
        let mut level = 0
        while level < line_length && level < MARKDOWN_DEEPEST_HEADING && str.substring(line, level, level + 1) == "#" { level = level + 1 }
        if level < line_length && str.substring(line, level, level + 1) != " " => (markdown_inline_mark_spans(line, 0), false) else => {
            let look = if level == 1 => MARKDOWN_LOOK_H1 else if level == 2 => MARKDOWN_LOOK_H2 else => MARKDOWN_LOOK_H3
            ([(0, min(line_length, level + 1), MARKDOWN_LOOK_MARK), (min(line_length, level + 1), line_length, look)], false)
        }
    }
    else if str.starts_with(trimmed, ">") => {
        let indent = line_length - str.length(trimmed)
        ([(indent, indent + 1, MARKDOWN_LOOK_MARK), (indent + 1, line_length, MARKDOWN_LOOK_QUOTE)] + markdown_inline_mark_spans(line, indent + 1), false)
    }
    else if trimmed == MARKDOWN_RULE_DASHES || trimmed == MARKDOWN_RULE_STARS || trimmed == MARKDOWN_RULE_UNDERSCORES => ([(0, line_length, MARKDOWN_LOOK_MARK)], false)
    else => {
        let item = markdown_list_item(line)
        if item == () => (markdown_inline_mark_spans(line, 0), false) else => {
            let indent = item.indent
            let marker_length = str.length(item.marker)
            let body_at = item.body_at
            let marks = [(indent, indent + marker_length, MARKDOWN_LOOK_BULLET)] + (if item.box => [(indent + marker_length, min(line_length, indent + marker_length + MARKDOWN_BOX_WIDTH), MARKDOWN_LOOK_TASK_BOX)] else => [])
            let done = if item.done => [(body_at, line_length, MARKDOWN_LOOK_DONE)] else => []
            (marks + done + markdown_inline_mark_spans(line, body_at), false)
        }
    }
}

/// Whether the caret is on a list item (Tab indents it then).
share fn is_caret_in_markdown_list(state) = {
    let (line_index, line_start, line) = editor_caret_line(state)
    markdown_list_item(line) != ()
}

/// Enter on a list item: the next item (its number one more, a task's
/// box empty); on an item with nothing in it, the list ends. `()`
/// elsewhere (a plain line break).
share fn continue_markdown_list(state, now) = {
    let (anchor, focus) = state.sel
    let (line_index, line_start, line) = editor_caret_line(state)
    let item = markdown_list_item(line)
    if anchor != focus || item == () || focus - line_start < item.body_at => () else => {
        let body = str.trim(str.substring(line, item.body_at, str.length(line)))
        if body == "" && focus - line_start == str.length(line) => editor_edit(state, line_start, str.length(line), "", (line_start, line_start), now)
        else => {
            let number = item.n
            let marker = if number == () => item.marker else => to_string(number + 1) + ". "
            let next = "\n" + str.repeat(" ", item.indent) + marker + (if item.box => MARKDOWN_EMPTY_BOX_AND_SPACE else => "")
            editor_edit(state, focus, 0, next, (focus + str.length(next), focus + str.length(next)), now)
        }
    }
}

/// Tab and ⇧Tab on list items: in or out by two spaces, every line the
/// selection touches.
share fn shift_markdown_list_indent(state, out, now) = {
    let (first_line, last_line, start) = editor_selected_lines(state)
    let lines = state.lines
    let old_lines = map(range(first_line, last_line + 1), (k) => lines[k])
    let new_lines = map(old_lines, (line) => if markdown_list_item(line) == () => line else if out => (if str.starts_with(line, MARKDOWN_LIST_INDENT) => str.substring(line, MARKDOWN_LIST_INDENT_WIDTH, str.length(line)) else if str.starts_with(line, " ") => str.substring(line, 1, str.length(line)) else => line) else => MARKDOWN_LIST_INDENT + line)
    replace_markdown_lines(state, first_line, last_line, start, old_lines, new_lines, now)
}

// Lines `first_line ..= last_line` (starting at character `start`) replaced by `new_lines`: one
// step; a caret moves with its line's change, a selection covers them.
fn replace_markdown_lines(state, first_line, last_line, start, old_lines, new_lines, now) = {
    let old_text = join(old_lines, "\n")
    let new_text = join(new_lines, "\n")
    if old_text == new_text => state else => {
        let (anchor, focus) = state.sel
        let selection = if anchor == focus && first_line == last_line => {
            let caret = max(start, focus + str.length(new_lines[0]) - str.length(old_lines[0]))
            (caret, caret)
        } else => (start, start + str.length(new_text))
        editor_edit(state, start, str.length(old_text), new_text, selection, now)
    }
}

// `mark` around the selection, or taken off when it is there; around
// the caret, a pair with the caret inside.
fn toggle_markdown_wrap(state, mark, now) = {
    let (anchor, focus) = state.sel
    let low = min(anchor, focus)
    let high = max(anchor, focus)
    let whole_text = state.text
    let mark_length = str.length(mark)
    let inner = str.substring(whole_text, low, high)
    if low == high => editor_edit(state, low, 0, mark + mark, (low + mark_length, low + mark_length), now)
    else if low >= mark_length && str.substring(whole_text, low - mark_length, low) == mark && str.substring(whole_text, high, high + mark_length) == mark =>
        editor_edit(state, low - mark_length, high - low + 2 * mark_length, inner, (low - mark_length, high - mark_length), now)
    else if str.length(inner) >= 2 * mark_length && str.starts_with(inner, mark) && str.ends_with(inner, mark) =>
        editor_edit(state, low, high - low, str.substring(inner, mark_length, str.length(inner) - mark_length), (low, high - 2 * mark_length), now)
    else => editor_edit(state, low, high - low, mark + inner + mark, (low + mark_length, high + mark_length), now)
}

/// ⌘B: bold.
share fn toggle_markdown_bold(state, now = 0) = toggle_markdown_wrap(state, "**", now)
/// ⌘I: italic.
share fn toggle_markdown_italic(state, now = 0) = toggle_markdown_wrap(state, "_", now)
/// ⌘E: code.
share fn toggle_markdown_code(state, now = 0) = toggle_markdown_wrap(state, "`", now)

/// ⌘K: a link. Words selected become its text, the caret in its
/// address; an address selected becomes its address, the caret in its
/// text; nothing selected, an empty link with the caret in its text.
share fn insert_markdown_link(state, now = 0) = {
    let (anchor, focus) = state.sel
    let low = min(anchor, focus)
    let high = max(anchor, focus)
    let inner = str.substring(state.text, low, high)
    let is_url = str.starts_with(inner, MARKDOWN_HTTP) || str.starts_with(inner, MARKDOWN_HTTPS)
    if low == high => editor_edit(state, low, 0, "[]()", (low + 1, low + 1), now)
    else if is_url => editor_edit(state, low, high - low, "[](" + inner + ")", (low + 1, low + 1), now)
    else => {
        let caret = low + str.length(inner) + 3
        editor_edit(state, low, high - low, "[" + inner + "]()", (caret, caret), now)
    }
}

// Every touched line made an item (`- `, or numbered by its place among
// them), or (all of them items of that kind already) plain again.
fn toggle_markdown_list(state, numbered, now) = {
    let (first_line, last_line, start) = editor_selected_lines(state)
    let lines = state.lines
    let old_lines = map(range(first_line, last_line + 1), (place) => lines[place])
    let items = map(old_lines, (line) => markdown_list_item(line))
    let all_listed = len(filter(items, (item) => item != () && (item.n != ()) == numbered && !item.box)) == len(old_lines)
    let new_lines = map(enumerate(old_lines), (place_and_line) => {
        let (place, line) = place_and_line
        let item = items[place]
        let indent = str.length(line) - str.length(str.trim_start(line))
        let body = if item == () => str.trim_start(line) else => str.substring(line, item.body_at, str.length(line))
        let pad = str.repeat(" ", indent)
        if all_listed => pad + body
        else if numbered => pad + to_string(place + 1) + ". " + body
        else => pad + "- " + body
    })
    replace_markdown_lines(state, first_line, last_line, start, old_lines, new_lines, now)
}

/// ⇧⌘8: a bulleted list (or not).
share fn toggle_markdown_bullets(state, now = 0) = toggle_markdown_list(state, false, now)
/// ⇧⌘7: a numbered list (or not).
share fn toggle_markdown_numbers(state, now = 0) = toggle_markdown_list(state, true, now)

/// A task: a task's box ticked or cleared; any other line made a task.
share fn toggle_markdown_task(state, now = 0) = {
    let (first_line, last_line, start) = editor_selected_lines(state)
    let lines = state.lines
    let old_lines = map(range(first_line, last_line + 1), (k) => lines[k])
    let new_lines = map(old_lines, (line) => {
        let item = markdown_list_item(line)
        let indent = str.length(line) - str.length(str.trim_start(line))
        let pad = str.repeat(" ", indent)
        if item == () => pad + "- [ ] " + str.trim_start(line)
        else if item.box => {
            let box_at = item.indent + str.length(item.marker)
            str.substring(line, 0, box_at) + (if item.done => MARKDOWN_EMPTY_BOX else => MARKDOWN_DONE_BOX) + str.substring(line, box_at + MARKDOWN_BOX_WIDTH, str.length(line))
        }
        else => {
            let box_at = item.indent + str.length(item.marker)
            str.substring(line, 0, box_at) + MARKDOWN_EMPTY_BOX_AND_SPACE + str.substring(line, box_at, str.length(line))
        }
    })
    replace_markdown_lines(state, first_line, last_line, start, old_lines, new_lines, now)
}

/// Line `line_index`'s task box ticked or cleared, as a preview's checkbox does:
/// the one character in its box replaced, a step of undo of its own, the
/// selection kept (the text around it does not move). `checked` is what
/// the box should end as (`()`: the other of what it is). The state as
/// it was when line `line_index` is not a task, or already is that.
share fn toggle_markdown_task_at_line(state, line_index, checked = (), now = 0) = {
    let lines = state.lines
    let item = if line_index == () || line_index < 0 || line_index >= len(lines) => () else => markdown_list_item(lines[line_index])
    if item == () || !item.box || (checked != () && item.done == (checked == true)) => state else => {
        let start = fold(take(lines, line_index), 0, (length_so_far, line) => length_so_far + str.length(line) + 1)
        let mark_at = start + item.indent + str.length(item.marker) + 1
        editor_edit(state, mark_at, 1, if item.done => " " else => "x", editor_selection(state), now)
    }
}

/// The mode lib/editor.ol takes: markdown's looks and lines, Enter and
/// Tab in lists, `@` and `#` suggestions.
share let MARKDOWN = { styles: MARKDOWN_EDITOR_STYLES, line: markdown_line_spans, start: false, enter: continue_markdown_list, tab: shift_markdown_list_indent,
                        in_list: is_caret_in_markdown_list, triggers: ["@", "#"] }

// ── a preview ────────────────────────────────────────────────────────

// The preview's looks, by index (a span's third field).
let MARKDOWN_PREVIEW_LOOK_PLAIN = 0
let MARKDOWN_PREVIEW_LOOK_H1 = 1
let MARKDOWN_PREVIEW_LOOK_H2 = 2
let MARKDOWN_PREVIEW_LOOK_H4 = 4
let MARKDOWN_PREVIEW_HEADING_LOOKS = [1, 2, 3, 4, 4, 4]
let MARKDOWN_PREVIEW_LOOK_BOLD = 5
let MARKDOWN_PREVIEW_LOOK_ITALIC = 6
let MARKDOWN_PREVIEW_LOOK_CODE = 7
let MARKDOWN_PREVIEW_LOOK_CODE_BLOCK = 8
let MARKDOWN_PREVIEW_LOOK_LINK = 9
let MARKDOWN_PREVIEW_LOOK_MUTED = 10
let MARKDOWN_PREVIEW_LOOK_QUOTE = 11
let MARKDOWN_PREVIEW_LOOK_RULE = 12
let MARKDOWN_PREVIEW_LOOK_TABLE = 13
let MARKDOWN_PREVIEW_LOOK_DONE = 14
let MARKDOWN_PREVIEW_LOOK_TABLE_HEAD = 15

/// A preview's looks: what `markdown_preview`'s spans index.
share let MARKDOWN_PREVIEW_STYLES = [
    #{},
    { weight: 700, size: 26 }, { weight: 700, size: 20 }, { weight: 650, size: 16.5 }, { weight: 650, size: 14.5 },
    { weight: 700 }, { italic: true },
    { font: "mono", size: 12.5, bg: "code_line" },
    { font: "mono", size: 12.5, line_bg: "code_line" },
    { color: "link", underline: true },
    { color: "muted" },
    { color: "muted", italic: true },
    { size: 2, line_bg: "hairline" },
    { font: "mono", size: 12.5 },
    { color: "muted", strike: true },
    { font: "mono", size: 12.5, weight: 650 }
]

fn markdown_index_of(whole: String, part: String) -> Int = { let found = str.index_of(whole, part); found ?? -1 }

fn is_markdown_word_character(character: String) -> Bool = character != "" && ((character >= "a" && character <= "z") || (character >= "A" && character <= "Z") || (character >= "0" && character <= "9") || character == "_")

/// `source`'s inline marks read: `(text, spans, links)` — the spans `(start,
/// end, look)` and the links `(start, end, target)` in characters of the
/// text: `**bold**`, `_em_`/`*em*`, `` `code` ``, `[text](target)`, a bare
/// `https://…`.
share fn markdown_inline_marks(source: String) -> (String, [(Int, Int, Int)], [(Int, Int, String)]) = {
    let characters = str.chars(source)
    let character_count = len(characters)
    let mut plain = ""
    let mut at = 0
    let mut spans = []
    let mut links = []
    let mut index = 0
    while index < character_count {
        let character = characters[index]
        let previous = if index == 0 => " " else => characters[index - 1]
        let rest = if character == "`" || character == "*" || character == "_" || character == "[" || character == "h" || character == "\\" => str.substring(source, index, character_count) else => ""
        if character == "\\" && index + 1 < character_count => {
            plain = plain + characters[index + 1]
            at = at + 1
            index = index + 2
        }
        else if character == "`" && markdown_index_of(str.substring(rest, 1, str.length(rest)), "`") >= 0 => {
            let close_at = markdown_index_of(str.substring(rest, 1, str.length(rest)), "`")
            let inner = str.substring(rest, 1, close_at + 1)
            spans = spans + [(at, at + str.length(inner), MARKDOWN_PREVIEW_LOOK_CODE)]
            plain = plain + inner
            at = at + str.length(inner)
            index = index + close_at + 2
        }
        else if character == "*" && index + 1 < character_count && characters[index + 1] == "*" && markdown_index_of(str.substring(rest, 2, str.length(rest)), "**") > 0 => {
            let close_at = markdown_index_of(str.substring(rest, 2, str.length(rest)), "**")
            let (inner_text, inner_spans, inner_links) = markdown_inline_marks(str.substring(rest, 2, close_at + 2))
            spans = spans + [(at, at + str.length(inner_text), MARKDOWN_PREVIEW_LOOK_BOLD)] + markdown_spans_shifted_by(inner_spans, at)
            links = links + markdown_spans_shifted_by(inner_links, at)
            plain = plain + inner_text
            at = at + str.length(inner_text)
            index = index + close_at + 4
        }
        else if (character == "_" || character == "*") && !is_markdown_word_character(previous) && index + 1 < character_count && characters[index + 1] != " " && markdown_index_of(str.substring(rest, 1, str.length(rest)), character) > 0 => {
            let close_at = markdown_index_of(str.substring(rest, 1, str.length(rest)), character)
            let (inner_text, inner_spans, inner_links) = markdown_inline_marks(str.substring(rest, 1, close_at + 1))
            spans = spans + [(at, at + str.length(inner_text), MARKDOWN_PREVIEW_LOOK_ITALIC)] + markdown_spans_shifted_by(inner_spans, at)
            links = links + markdown_spans_shifted_by(inner_links, at)
            plain = plain + inner_text
            at = at + str.length(inner_text)
            index = index + close_at + 2
        }
        else if character == "[" && markdown_index_of(rest, "](") > 0 && markdown_index_of(str.substring(rest, markdown_index_of(rest, "]("), str.length(rest)), ")") > 0 => {
            let mid = markdown_index_of(rest, "](")
            let close = mid + markdown_index_of(str.substring(rest, mid, str.length(rest)), ")")
            let (label, inner_spans, inner_links) = markdown_inline_marks(str.substring(rest, 1, mid))
            let target = str.trim(str.substring(rest, mid + 2, close))
            spans = spans + [(at, at + str.length(label), MARKDOWN_PREVIEW_LOOK_LINK)] + markdown_spans_shifted_by(inner_spans, at)
            links = links + [(at, at + str.length(label), target)]
            plain = plain + label
            at = at + str.length(label)
            index = index + close + 1
        }
        else if character == "h" && !is_markdown_word_character(previous) && (str.starts_with(rest, MARKDOWN_HTTPS) || str.starts_with(rest, MARKDOWN_HTTP)) => {
            let mut url_end = index
            while url_end < character_count && characters[url_end] != " " && characters[url_end] != ")" && characters[url_end] != ">" { url_end = url_end + 1 }
            let url = str.substring(source, index, url_end)
            spans = spans + [(at, at + str.length(url), MARKDOWN_PREVIEW_LOOK_LINK)]
            links = links + [(at, at + str.length(url), url)]
            plain = plain + url
            at = at + str.length(url)
            index = url_end
        }
        else => {
            plain = plain + character
            at = at + 1
            index = index + 1
        }
    }
    (plain, spans, links)
}

fn markdown_spans_shifted_by(spans_or_links: [Any], by: Int) -> [Any] = map(spans_or_links, (one) => (one[MARKDOWN_SPAN_START] + by, one[MARKDOWN_SPAN_END] + by, one[MARKDOWN_SPAN_LOOK]))

/// A heading's anchor, as GitHub makes it: lower case, its words joined
/// by `-`, punctuation dropped.
share fn markdown_heading_anchor(heading) = {
    let lowered = str.to_lower(markdown_inline_marks(str.trim(heading))[MARKDOWN_MARKS_TEXT])
    let kept = join(filter(str.chars(lowered), (c) => is_markdown_word_character(c) || c == " " || c == "-"), "")
    str.replace(kept, " ", "-")
}

fn markdown_table_row_cells(line) = {
    let trimmed = str.trim(line)
    let inner = if str.ends_with(trimmed, "|") => str.substring(trimmed, 1, str.length(trimmed) - 1) else => str.substring(trimmed, 1, str.length(trimmed))
    map(str.split(inner, "|"), (cell) => markdown_inline_marks(str.trim(cell))[MARKDOWN_MARKS_TEXT])
}

fn is_markdown_table_rule_row(line) = {
    let left_over = str.replace(str.replace(str.replace(str.replace(str.trim(line), "|", ""), "-", ""), ":", ""), " ", "")
    left_over == "" && str.contains(line, "-")
}

/// `source` (markdown) as a preview to show in a read-only styled field
/// (`editor_state` and `MARKDOWN_PREVIEW_STYLES`): the marks gone, what they
/// mark styled, a paragraph's lines one line, lists marked, code and
/// tables in the mono face, a rule a hairline, a picture's place a quiet
/// line with the picture beneath it. `#{ text, spans` (a line each)`,
/// links` (`(line, start, end, target)`)`, images` (`(line, alt, src)`)`,
/// anchors` (anchor → line)`, map` (each source line → its preview line)`,
/// back` (each preview line → its first source line) `}`.
share fn markdown_preview(source) = {
    let lines = str.split(if typeof(source) == "String" => str.replace(source, "\r", "") else => "", "\n")
    let line_count = len(lines)
    let mut preview_lines = []
    let mut spans = []
    let mut links = []
    let mut images = []
    let mut anchors = #{}
    let mut source_to_preview = []
    let mut back = []
    let mut source_index = 0
    let mut fence = false
    while source_index < line_count {
        let source_line = lines[source_index]
        let trimmed = str.trim(source_line)
        let here = len(preview_lines)
        if fence => {
            if str.starts_with(trimmed, MARKDOWN_FENCE) => { fence = false; source_to_preview = source_to_preview + [max(0, here - 1)] }
            else => {
                preview_lines = preview_lines + [if source_line == "" => " " else => source_line]
                spans = spans + [[(0, max(1, str.length(source_line)), MARKDOWN_PREVIEW_LOOK_CODE_BLOCK)]]
                back = back + [source_index]
                source_to_preview = source_to_preview + [here]
            }
            source_index = source_index + 1
        }
        else if str.starts_with(trimmed, MARKDOWN_FENCE) => {
            fence = true
            source_to_preview = source_to_preview + [here]
            source_index = source_index + 1
        }
        else if trimmed == "" => {
            // blank lines: one between blocks
            if here > 0 && preview_lines[here - 1] != "" => {
                preview_lines = preview_lines + [""]
                spans = spans + [[]]
                back = back + [source_index]
                source_to_preview = source_to_preview + [here]
            } else => { source_to_preview = source_to_preview + [max(0, here - 1)] }
            source_index = source_index + 1
        }
        else if str.starts_with(trimmed, "#") && markdown_index_of(trimmed, " ") > 0 && markdown_index_of(trimmed, " ") <= MARKDOWN_DEEPEST_HEADING && len(filter(str.chars(str.substring(trimmed, 0, markdown_index_of(trimmed, " "))), (character) => character != "#")) == 0 => {
            let level = markdown_index_of(trimmed, " ")
            let body = str.trim(str.substring(trimmed, level + 1, str.length(trimmed)))
            let (shown_text, inline_spans, inline_links) = markdown_inline_marks(body)
            preview_lines = preview_lines + [shown_text]
            spans = spans + [[(0, max(1, str.length(shown_text)), MARKDOWN_PREVIEW_HEADING_LOOKS[min(level, MARKDOWN_DEEPEST_HEADING) - 1])] + inline_spans]
            links = links + map(inline_links, (link) => (here, link[MARKDOWN_SPAN_START], link[MARKDOWN_SPAN_END], link[MARKDOWN_INLINE_LINK_TARGET]))
            anchors = map_set(anchors, markdown_heading_anchor(body), here)
            back = back + [source_index]
            source_to_preview = source_to_preview + [here]
            source_index = source_index + 1
        }
        else if (trimmed == MARKDOWN_RULE_DASHES || trimmed == MARKDOWN_RULE_STARS || trimmed == MARKDOWN_RULE_UNDERSCORES) => {
            preview_lines = preview_lines + [" "]
            spans = spans + [[(0, 1, MARKDOWN_PREVIEW_LOOK_RULE)]]
            back = back + [source_index]
            source_to_preview = source_to_preview + [here]
            source_index = source_index + 1
        }
        else if str.starts_with(trimmed, "|") => {
            // a table: its rows, its cells padded to their column's width
            let mut rows = []
            let mut scan_index = source_index
            while scan_index < line_count && str.starts_with(str.trim(lines[scan_index]), "|") { rows = rows + [lines[scan_index]]; scan_index = scan_index + 1 }
            let cells = map(rows, (table_row) => if is_markdown_table_rule_row(table_row) => () else => markdown_table_row_cells(table_row))
            let column_count = fold(cells, 0, (widest, row_cells) => if row_cells == () => widest else => max(widest, len(row_cells)))
            let widths = map(range(0, column_count), (column_index) => fold(cells, 0, (widest, row_cells) => if row_cells == () || column_index >= len(row_cells) => widest else => max(widest, min(MARKDOWN_TABLE_CELL_MOST, str.length(row_cells[column_index])))))
            for row_index in range(0, len(rows)) {
                let row_cells = cells[row_index]
                let table_line = if row_cells == () => " "
                    else => join(map(range(0, column_count), (column_index) => {
                        let cell_text = if column_index < len(row_cells) => row_cells[column_index] else => ""
                        let fitted_text = if str.length(cell_text) > MARKDOWN_TABLE_CELL_MOST => str.substring(cell_text, 0, MARKDOWN_TABLE_CELL_MOST - 1) + "…" else => cell_text
                        str.pad_end(fitted_text, widths[column_index], " ")
                    }), MARKDOWN_TABLE_COLUMN_GAP)
                preview_lines = preview_lines + [table_line]
                let is_head = row_index == 0 && len(rows) > 1 && is_markdown_table_rule_row(rows[1])
                spans = spans + [[(0, max(1, str.length(table_line)), if row_cells == () => MARKDOWN_PREVIEW_LOOK_RULE else if is_head => MARKDOWN_PREVIEW_LOOK_TABLE_HEAD else => MARKDOWN_PREVIEW_LOOK_TABLE)]]
                back = back + [source_index + row_index]
                source_to_preview = source_to_preview + [here + row_index]
            }
            source_index = scan_index
        }
        else if str.starts_with(trimmed, "![") && markdown_index_of(trimmed, "](") > 0 && str.ends_with(trimmed, ")") => {
            let mid = markdown_index_of(trimmed, "](")
            let alt = str.substring(trimmed, 2, mid)
            let target = str.trim(str.substring(trimmed, mid + 2, str.length(trimmed) - 1))
            let label = if alt == "" => target else => alt
            preview_lines = preview_lines + [label]
            spans = spans + [[(0, max(1, str.length(label)), MARKDOWN_PREVIEW_LOOK_MUTED)]]
            images = images + [(here, alt, target)]
            back = back + [source_index]
            source_to_preview = source_to_preview + [here]
            source_index = source_index + 1
        }
        else if str.starts_with(trimmed, ">") => {
            let body = str.trim(str.substring(trimmed, 1, str.length(trimmed)))
            let (shown_text, inline_spans, inline_links) = markdown_inline_marks(body)
            let line = MARKDOWN_QUOTE_INDENT + shown_text
            preview_lines = preview_lines + [line]
            spans = spans + [[(MARKDOWN_QUOTE_INDENT_WIDTH, max(MARKDOWN_QUOTE_INDENT_WIDTH + 1, str.length(line)), MARKDOWN_PREVIEW_LOOK_QUOTE)] + markdown_spans_shifted_by(inline_spans, MARKDOWN_QUOTE_INDENT_WIDTH)]
            links = links + map(inline_links, (link) => (here, link[MARKDOWN_SPAN_START] + MARKDOWN_QUOTE_INDENT_WIDTH, link[MARKDOWN_SPAN_END] + MARKDOWN_QUOTE_INDENT_WIDTH, link[MARKDOWN_INLINE_LINK_TARGET]))
            back = back + [source_index]
            source_to_preview = source_to_preview + [here]
            source_index = source_index + 1
        }
        else => {
            // a list item, or a paragraph: its lines that carry it on joined
            let item = markdown_list_item(source_line)
            let mut body = if item == () => trimmed else => str.substring(source_line, item.body_at, str.length(source_line))
            let mut scan_index = source_index + 1
            let mut going = true
            while going && scan_index < line_count {
                let next_trimmed = str.trim(lines[scan_index])
                if next_trimmed == "" || str.starts_with(next_trimmed, "#") || str.starts_with(next_trimmed, MARKDOWN_FENCE) || str.starts_with(next_trimmed, ">") || str.starts_with(next_trimmed, "|") || markdown_list_item(lines[scan_index]) != () || next_trimmed == MARKDOWN_RULE_DASHES || next_trimmed == MARKDOWN_RULE_STARS || next_trimmed == MARKDOWN_RULE_UNDERSCORES || str.starts_with(next_trimmed, "![") => { going = false }
                else => { body = body + " " + next_trimmed; scan_index = scan_index + 1 }
            }
            let (shown_text, inline_spans, inline_links) = markdown_inline_marks(body)
            let lead = if item == () => "" else => {
                let depth = item.indent / MARKDOWN_LIST_INDENT_WIDTH
                let marker = str.trim(item.marker)
                let mark = if item.box == true => (if item.done == true => "☑" else => "☐")
                    else if marker == "-" || marker == "*" || marker == "+" => (if depth == 0 => "•" else => "◦") else => marker
                str.repeat(MARKDOWN_LIST_INDENT, depth) + MARKDOWN_LIST_INDENT + mark + " "
            }
            let line = lead + shown_text
            let lead_length = str.length(lead)
            let extra = if item.done == true => [(lead_length, max(lead_length + 1, str.length(line)), MARKDOWN_PREVIEW_LOOK_DONE)]
                else if str.length(lead) > 0 => [(0, lead_length, MARKDOWN_PREVIEW_LOOK_MUTED)] else => []
            preview_lines = preview_lines + [line]
            spans = spans + [extra + markdown_spans_shifted_by(inline_spans, lead_length)]
            links = links + map(inline_links, (link) => (here, link[MARKDOWN_SPAN_START] + lead_length, link[MARKDOWN_SPAN_END] + lead_length, link[MARKDOWN_INLINE_LINK_TARGET]))
            back = back + [source_index]
            for covered_line in range(source_index, scan_index) { source_to_preview = source_to_preview + [here] }
            source_index = scan_index
        }
    }
    if len(preview_lines) == 0 => { preview_lines = [""]; spans = [[]]; back = [0] }
    { text: join(preview_lines, "\n"), lines: preview_lines, spans: spans, links: links, images: images, anchors: anchors, map: source_to_preview, back: back }
}

/// A preview (`markdown_preview`) as prose nodes, the words wrapped to the
/// room they are given: paragraphs, lists (a marker column, the words
/// hung after it), headings at the heavier weight, quotes quiet, rules as
/// hairlines, code blocks and tables monospaced in a quiet well; inline
/// code monospaced on a quiet well, bold, italic, links in `link`.
/// `options`: `size` (the words', 13), `code` (a code block's line as text
/// spans: `(line) => [(a, b, style)]`, a language's colours), `on_link` (a
/// message tag a link's press sends with its target), `gap` (between
/// blocks, 6). A card's doc, a hover's, a notebook's note.
share fn markdown_prose_view(key, preview, options = #{}) = {
    let size = options.size ?? 13
    let lines = preview.lines ?? []
    let spans = preview.spans ?? []
    let links = preview.links ?? []
    let line_count = len(lines)
    let look_of = (line_index) => {
        let line_spans = if line_index < len(spans) => spans[line_index] else => []
        let line_text = lines[line_index]
        if len(line_spans) > 0 && first(line_spans)[MARKDOWN_SPAN_START] == 0 && first(line_spans)[MARKDOWN_SPAN_END] >= max(1, str.length(line_text)) => first(line_spans)[MARKDOWN_SPAN_LOOK] else => MARKDOWN_PREVIEW_LOOK_PLAIN
    }
    let mut nodes = []
    let mut line_index = 0
    while line_index < line_count {
        let line = lines[line_index]
        let look = look_of(line_index)
        let node_key = key + ":" + to_string(line_index)
        let line_spans = if line_index < len(spans) => spans[line_index] else => []
        if str.trim(line) == "" && look == MARKDOWN_PREVIEW_LOOK_PLAIN => { line_index = line_index + 1 }
        else if look == MARKDOWN_PREVIEW_LOOK_RULE => { nodes = nodes + [column({ key: node_key, width: "fill", pad: (4, 0, 4, 0) }, [separator({ key: node_key + ":l" })])]; line_index = line_index + 1 }
        else if look == MARKDOWN_PREVIEW_LOOK_CODE_BLOCK || look == MARKDOWN_PREVIEW_LOOK_TABLE || look == MARKDOWN_PREVIEW_LOOK_TABLE_HEAD => {
            // a code block, or a table: its run of lines in one quiet well
            let mut run_end = line_index
            let mut rows = []
            while run_end < line_count && (look_of(run_end) == look || (look != MARKDOWN_PREVIEW_LOOK_CODE_BLOCK && (look_of(run_end) == MARKDOWN_PREVIEW_LOOK_TABLE || look_of(run_end) == MARKDOWN_PREVIEW_LOOK_TABLE_HEAD || look_of(run_end) == MARKDOWN_PREVIEW_LOOK_RULE))) {
                let run_line = lines[run_end]
                let run_look = look_of(run_end)
                rows = rows + [if run_look == MARKDOWN_PREVIEW_LOOK_RULE => separator({ key: node_key + ":r" + to_string(run_end - line_index) })
                    else => text(node_key + ":r" + to_string(run_end - line_index), if run_line == "" => " " else => run_line, { size: size - 1, font: "mono", color: "fg", weight: if run_look == MARKDOWN_PREVIEW_LOOK_TABLE_HEAD => 600 else => 400,
                                                                                                                                 spans: if look == MARKDOWN_PREVIEW_LOOK_CODE_BLOCK && options.code != () => options.code(run_line) else => [], ligatures: false })]
                run_end = run_end + 1
            }
            nodes = nodes + [column({ key: node_key, width: "fill", gap: 0, pad: (6, 8, 6, 8), style: { bg: "surface", radius: 6, border: "hairline", border_width: 1, clip: true } }, rows)]
            line_index = run_end
        }
        else => {
            let line_links = filter(links, (preview_link) => preview_link[MARKDOWN_LINK_LINE] == line_index)
            let inline = preview_looks_to_text_spans(filter(line_spans, (span) => !(span[MARKDOWN_SPAN_START] == 0 && span[MARKDOWN_SPAN_END] >= max(1, str.length(line)) && look != MARKDOWN_PREVIEW_LOOK_PLAIN)), line_links)
            let heading = look >= MARKDOWN_PREVIEW_LOOK_H1 && look <= MARKDOWN_PREVIEW_LOOK_H4
            let quote = look == MARKDOWN_PREVIEW_LOOK_QUOTE
            let item = len(line_spans) > 0 && first(line_spans)[MARKDOWN_SPAN_START] == 0 && (first(line_spans)[MARKDOWN_SPAN_LOOK] == MARKDOWN_PREVIEW_LOOK_MUTED || first(line_spans)[MARKDOWN_SPAN_LOOK] == MARKDOWN_PREVIEW_LOOK_DONE) && str.starts_with(line, MARKDOWN_LIST_INDENT) && first(line_spans)[MARKDOWN_SPAN_END] < str.length(line)
            if item => {
                let lead_length = first(line_spans)[MARKDOWN_SPAN_END]
                let lead = str.substring(line, 0, lead_length)
                let depth = max(0, (str.length(lead) - str.length(str.trim_start(lead))) / MARKDOWN_LIST_INDENT_WIDTH - 1)
                let rest = str.substring(line, lead_length, str.length(line))
                let rest_spans = map(filter(preview_looks_to_text_spans(skip(line_spans, 1), line_links), (span) => span[MARKDOWN_SPAN_END] > lead_length), (span) => (max(0, span[MARKDOWN_SPAN_START] - lead_length), span[MARKDOWN_SPAN_END] - lead_length, span[MARKDOWN_SPAN_LOOK]))
                nodes = nodes + [row({ key: node_key, width: "fill", align: "start", pad: (0, 0, 0, 2 + depth * 16) }, [
                    text(node_key + ":mk", str.trim(lead), { size: size, color: "muted", width: 16 }),
                    text(node_key + ":t", rest, { size: size, color: "fg", wrap: true, width: "fill", spans: rest_spans })])]
            } else => {
                let shown = if quote => str.trim(line) else => line
                let shift = str.length(line) - str.length(shown)
                let shown_spans = if shift == 0 => inline else => map(inline, (span) => (max(0, span[MARKDOWN_SPAN_START] - shift), max(0, span[MARKDOWN_SPAN_END] - shift), span[MARKDOWN_SPAN_LOOK]))
                nodes = nodes + [row({ key: node_key, width: "fill", pad: (if heading && len(nodes) > 0 => 4 else => 0, 0, 0, if quote => 10 else => 0) }, [
                    text(node_key + ":t", shown, { size: if heading => size + (if look <= MARKDOWN_PREVIEW_LOOK_H2 => 1 else => 0) else => size, weight: if heading => 600 else => 400,
                                                   color: if quote => "muted" else => "fg", italic: quote, wrap: true, width: "fill", spans: shown_spans })])]
            }
            line_index = line_index + 1
        }
    }
    column({ key: key, width: "fill", gap: options.gap ?? 6 }, nodes)
}

/// A line of markdown's inline marks as a text and its text spans
/// (`(text, spans)`): code monospaced on a quiet well, bold, italic,
/// links — a problem's message, a card's note.
share fn markdown_inline_text_spans(source) = {
    let (plain_text, spans, links) = markdown_inline_marks(show(source ?? ""))
    (plain_text, preview_looks_to_text_spans(spans, map(links, (link) => (0, link[MARKDOWN_SPAN_START], link[MARKDOWN_SPAN_END], link[MARKDOWN_INLINE_LINK_TARGET]))))
}

// A preview line's inline looks as text spans: bold, italic, code on a
// quiet well, links in `link` (underlined), a list's marker and quiet
// words muted, a done item struck.
fn preview_looks_to_text_spans(spans, links) = filter(map(spans, (span) => {
    let (start, span_end, look) = span
    let style = if look == MARKDOWN_PREVIEW_LOOK_BOLD => { weight: 600 } else if look == MARKDOWN_PREVIEW_LOOK_ITALIC => { italic: true }
        else if look == MARKDOWN_PREVIEW_LOOK_CODE => { font: "mono", bg: "segment" } else if look == MARKDOWN_PREVIEW_LOOK_LINK => { color: "link" }
        else if look == MARKDOWN_PREVIEW_LOOK_MUTED => { color: "muted" } else if look == MARKDOWN_PREVIEW_LOOK_DONE => { color: "muted", strike: true } else => ()
    if style == () => () else => (start, span_end, style)
}), (one) => one != ()) + map(links, (preview_link) => (preview_link[MARKDOWN_LINK_START], preview_link[MARKDOWN_LINK_END], { color: "link", underline: true }))

/// A preview as an editor's state, for a read-only styled field
/// (`editor(…, #{ "readonly": true })`): its text and its spans.
share fn markdown_preview_editor_state(preview) = {
    let mode = { styles: MARKDOWN_PREVIEW_STYLES, start: (), lazy: true, line: (line, state) => ([], state) }
    editor_state(preview.text, mode) |> map_set("spans", preview.spans)
}

/// The link at character `character_index` of preview line `line`, or `()`.
share fn markdown_preview_link_at(preview, line, character_index) = {
    let hits = filter(preview.links, (preview_link) => preview_link[MARKDOWN_LINK_LINE] == line && character_index >= preview_link[MARKDOWN_LINK_START] && character_index < preview_link[MARKDOWN_LINK_END])
    if len(hits) == 0 => () else => first(hits)[MARKDOWN_LINK_TARGET]
}

test "a line's spans: a heading, a list item and its box, emphasis, code, a link" {
    assert_eq(markdown_line_spans("## Plan", false), ([(0, 3, MARKDOWN_LOOK_MARK), (3, 7, MARKDOWN_LOOK_H2)], false))
    assert_eq(markdown_line_spans("```", false), ([(0, 3, MARKDOWN_LOOK_FENCE)], true))
    assert_eq(markdown_line_spans("let x", true), ([(0, 5, MARKDOWN_LOOK_CODE_BLOCK)], true))
    let (sp, f) = markdown_line_spans("- [x] done **now**", false)
    assert_eq(take(sp, 3), [(0, 2, MARKDOWN_LOOK_BULLET), (2, 5, MARKDOWN_LOOK_TASK_BOX), (6, 18, MARKDOWN_LOOK_DONE)])
    assert(contains(sp, (13, 16, MARKDOWN_LOOK_BOLD)))
    let (sp2, f2) = markdown_line_spans("see `x` and [the doc](http://a.b) by @ann for OT-12", false)
    assert(contains(sp2, (5, 6, MARKDOWN_LOOK_CODE)))
    assert(contains(sp2, (13, 20, MARKDOWN_LOOK_LINK)))
    assert(contains(sp2, (37, 41, MARKDOWN_LOOK_MENTION)))
    assert(contains(sp2, (46, 51, MARKDOWN_LOOK_MENTION)))
}

test "a task's box toggled by its line: one step of undo, the selection kept" {
    let st0 = editor_state("# Plan\n- [ ] write\n  - [x] read\nplain", MARKDOWN)
    let st = #{ ...st0, "sel": (3, 5), "want": (3, 5) }
    let t1 = toggle_markdown_task_at_line(st, 1)
    assert_eq(editor_text(t1), "# Plan\n- [x] write\n  - [x] read\nplain")
    assert_eq(editor_selection(t1), (3, 5))
    let t2 = toggle_markdown_task_at_line(t1, 2, false)
    assert_eq(editor_text(t2), "# Plan\n- [x] write\n  - [ ] read\nplain")
    // already as asked, or not a task: nothing
    assert_eq(toggle_markdown_task_at_line(t2, 2, false), t2)
    assert_eq(toggle_markdown_task_at_line(t2, 3), t2)
    assert_eq(toggle_markdown_task_at_line(t2, 9), t2)
    // each its own step
    assert_eq(editor_text(editor_undo(t2)), editor_text(t1))
    assert_eq(editor_text(editor_undo(editor_undo(t2))), editor_text(st))
}

test "a preview: the marks gone, headings with anchors, a paragraph one line, lists, code, a table, a picture, links; each source line mapped" {
    let src = "# Olang Editor\n\nA **fast** IDE,\nsee [the spec](SPEC.md#budgets) and `olang`.\n\n- one\n- [x] done\n\n```\nlet x = 1\n```\n\n| a | bb |\n|---|---|\n| 1 | 2 |\n\n![Logo](logo.png)\n\n## Budgets & more\n---"
    let pv = markdown_preview(src)
    let ls = pv.lines
    assert_eq(ls[0], "Olang Editor")
    assert_eq(ls[2], "A fast IDE, see the spec and olang.")
    assert_eq(ls[4], "  • one")
    assert_eq(ls[5], "  ☑ done")
    assert_eq(ls[7], "let x = 1")
    assert_eq(ls[9], "a    bb")
    assert_eq(ls[10], " ")
    assert_eq(ls[13], "Logo")
    assert_eq(pv.images, [(13, "Logo", "logo.png")])
    assert_eq(map_get(pv.anchors, "budgets--more"), 15)
    assert_eq(markdown_preview_link_at(pv, 2, 17), "SPEC.md#budgets")
    assert_eq(markdown_preview_link_at(pv, 2, 3), ())
    // the source's lines to the preview's: a paragraph's two lines to its one
    let mp = pv.map
    assert_eq(len(mp), len(str.split(src, "\n")))
    assert_eq(mp[2], 2)
    assert_eq(mp[3], 2)
    assert_eq(pv.back[2], 2)
    assert_eq(markdown_heading_anchor("Budgets & more"), "budgets--more")
}
