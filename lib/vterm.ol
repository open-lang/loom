//! vterm — a terminal in a window: a `vt` screen (olang's emulator: the
//! escape sequences read, the cells, the scrollback, the drawing) shown
//! on a canvas that takes the keyboard as it is, with what a terminal
//! needs around it as pure functions of the program's model:
//!
//! - its colours: an ANSI palette per light, dark and high contrast,
//!   every character drawn at 4.5:1 at least on what is under it (7:1 in
//!   high contrast), a program's colours moved toward legible as needed;
//! - its cell, measured from the code font (`terminal_cell_metrics`);
//! - keys as the bytes a program on a terminal reads (`terminal_key_bytes`:
//!   arrows and the application cursor mode, Home, End, the page and
//!   function keys (F1–F20) with their modifiers, ⌃-keys, ⌥ as Meta or not),
//!   a paste (`terminal_paste_bytes`: bracketed when the program asked), the
//!   pointer reported to a program that asked (`terminal_mouse_report`: 1000, 1002,
//!   1003; the SGR encoding or the old one);
//! - a selection by the cell, a word (two clicks) or a line (three)
//!   (`xt_sel_*`), copied as text;
//! - links in a line (`terminal_links_in_text`): URLs and `path:line:col`;
//! - the canvas (`terminal_view`): focusable, `pass_keys: "plain"` (every chord
//!   without ⌘ is the terminal's; ⌘'s stay the program's commands. Off the
//!   Mac, ctrl with a key is the terminal's and ctrl+shift's are commands),
//!   `input` (Tab is its own, the input method's text arrives as `on_text`).
//!
//! The child is a `pty_stream` (lib/effects.ol) given the screen: its
//! output is read into the screen on the reader's thread and said once
//! until the program calls `vt.info`, so a burst costs a frame, not a
//! message a chunk. A program keeps, per terminal: the screen, its
//! `info` (the last `vt.info`), the line at the top when scrolled back
//! (`()`: following the end), the selection, the cursor's blink.

use lib.view { canvas }

// ── colours ──────────────────────────────────────────────────────────

let TERMINAL_PALETTE_LIGHT = ["#18181b", "#b91c1c", "#15803d", "#a16207", "#1d4ed8", "#a21caf", "#0e7490", "#d4d4d8",
                "#71717a", "#dc2626", "#047857", "#b45309", "#2563eb", "#9333ea", "#0369a1", "#fafafa"]
let TERMINAL_PALETTE_DARK = ["#27272a", "#f87171", "#4ade80", "#facc15", "#60a5fa", "#e879f9", "#22d3ee", "#d4d4d8",
               "#a1a1aa", "#fca5a5", "#86efac", "#fde68a", "#93c5fd", "#f0abfc", "#67e8f9", "#fafafa"]
let TERMINAL_PALETTE_HIGH_CONTRAST_LIGHT = ["#000000", "#991b1b", "#166534", "#713f12", "#1e40af", "#86198f", "#155e75", "#d4d4d8",
                   "#52525b", "#991b1b", "#14532d", "#78350f", "#1e3a8a", "#701a75", "#164e63", "#ffffff"]
let TERMINAL_PALETTE_HIGH_CONTRAST_DARK = ["#27272a", "#fca5a5", "#86efac", "#fde68a", "#93c5fd", "#f0abfc", "#67e8f9", "#e4e4e7",
                  "#d4d4d8", "#fecaca", "#bbf7d0", "#fef08a", "#bfdbfe", "#f5d0fe", "#a5f3fc", "#ffffff"]

/// A terminal's colours on the theme `theme` (Loom's tokens, `theme.dark`,
/// `theme.contrast`): the 16 ANSI colours (the usual ones: a program's white
/// is white), drawn legible whatever they are on — each character moved
/// toward black or white until it holds 4.5:1 on what is under it (7:1
/// in high contrast: `min_contrast`) — the text and the background (the
/// window's), the cursor, a selection, find's matches, a link.
share fn terminal_colors(theme) = {
    let dark = theme.dark == true
    let high_contrast = theme.contrast == true
    // a theme's own sixteen (lib/themes.ol's `ansi`), except in high contrast
    let own = theme.ansi
    let palette = if high_contrast => (if dark => TERMINAL_PALETTE_HIGH_CONTRAST_DARK else => TERMINAL_PALETTE_HIGH_CONTRAST_LIGHT) else if typeof(own) == "List" && len(own) == 16 => own
        else => (if dark => TERMINAL_PALETTE_DARK else => TERMINAL_PALETTE_LIGHT)
    let fg = theme.fg ?? (if dark => "#ededef" else => "#18181b")
    let bg = theme.bg ?? (if dark => "#111113" else => "#ffffff")
    { palette: palette, fg: fg, bg: bg, cursor: fg, cursor_text: bg,
       selection: if high_contrast => (if dark => "#1e40af" else => "#93c5fd") else => (if dark => "#1e3a5f" else => "#bfdbfe"),
       find: if dark => "#4a3f12" else => "#fde68a", find_current: if dark => "#8a6d10" else => "#fbbf24",
       link: theme.link ?? fg, min_contrast: if high_contrast => 7.0 else => 4.5,
       // the scroll bar's thumb: black over light, white over dark
       bar: if dark => "#ffffff55" else => "#00000052" }
}

// ── the cell ─────────────────────────────────────────────────────────

/// The cell of the code font at `size`: `#{ cell_w, cell_h, text_dy,
/// size, font }` (`text_dy` places a line's text in its cell). Measured
/// once a font and size: keep it in the model.
share fn terminal_cell_metrics(size, font = "mono") = {
    let probe = "MMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMM"
    let measured = gui.measure(probe, { size: size, font: font })
    let cell_width = to_float(measured.width) / 40.0
    let line_height = to_float(measured.height)
    let cell_height = math.ceil(to_float(size) * 1.4)
    { cell_w: cell_width, cell_h: cell_height, text_dy: (cell_height - line_height) / 2.0, size: size, font: font }
}

/// How many rows and columns fit `width × height` with `pad` around.
share fn terminal_grid_size(metrics, width, height, pad) = {
    let cols = max(2, math.floor((to_float(width) - 2.0 * pad) / metrics.cell_w))
    let rows = max(1, math.floor((to_float(height) - 2.0 * pad) / metrics.cell_h))
    (rows, cols)
}

/// The cell under the canvas's point `(x, y)`: `(line, col)`, the line
/// counted as the screen counts (`top` the first drawn); `round` takes
/// the nearer edge (a selection's end), else the cell the point is in.
share fn terminal_cell_at(metrics, pad, top, x, y, round = false) = {
    let column_position = (to_float(x) - pad) / metrics.cell_w
    let column = if round => math.floor(column_position + 0.5) else => math.floor(column_position)
    let row_offset = math.floor((to_float(y) - pad) / metrics.cell_h)
    (top + row_offset, max(0, column))
}

// ── keys ─────────────────────────────────────────────────────────────

fn terminal_modifier_number(modifiers) = 1 + (if modifiers.shift == true => 1 else => 0) + (if modifiers.alt == true => 2 else => 0) + (if modifiers.ctrl == true => 4 else => 0)

let TERMINAL_ESCAPE = "\u{1b}"

// A cursor key: `ESC [ x`, `ESC O x` in the application mode, `ESC [ 1 ; m x` with modifiers.
fn terminal_cursor_key_bytes(letter, modifiers, application_mode) = {
    let modifier_number = terminal_modifier_number(modifiers)
    if modifier_number > 1 => TERMINAL_ESCAPE + "[1;" + to_string(modifier_number) + letter else if application_mode => TERMINAL_ESCAPE + "O" + letter else => TERMINAL_ESCAPE + "[" + letter
}

// A key spelled `ESC [ n ~` (`ESC [ n ; m ~` with modifiers).
fn terminal_tilde_key_bytes(code, modifiers) = {
    let modifier_number = terminal_modifier_number(modifiers)
    if modifier_number > 1 => TERMINAL_ESCAPE + "[" + to_string(code) + ";" + to_string(modifier_number) + "~" else => TERMINAL_ESCAPE + "[" + to_string(code) + "~"
}

let TERMINAL_TILDE_KEY_CODES = { insert: 2, delete: 3, pageup: 5, pagedown: 6, f5: 15, f6: 17, f7: 18, f8: 19, f9: 20, f10: 21, f11: 23, f12: 24,
                  f13: 25, f14: 26, f15: 28, f16: 29, f17: 31, f18: 32, f19: 33, f20: 34 }
let TERMINAL_ARROW_KEY_LETTERS = { up: "A", down: "B", right: "C", left: "D" }
let TERMINAL_FUNCTION_KEY_LETTERS = { f1: "P", f2: "Q", f3: "R", f4: "S" }

// The C0 controls, by code: `XT_C0[n]`.
let TERMINAL_CONTROL_CHARACTERS = "\u{0}\u{1}\u{2}\u{3}\u{4}\u{5}\u{6}\u{7}\u{8}\u{9}\u{a}\u{b}\u{c}\u{d}\u{e}\u{f}\u{10}\u{11}\u{12}\u{13}\u{14}\u{15}\u{16}\u{17}\u{18}\u{19}\u{1a}\u{1b}\u{1c}\u{1d}\u{1e}\u{1f}"
fn terminal_control_character(code) = str.substring(TERMINAL_CONTROL_CHARACTERS, code, code + 1)

// A character by its code (the old mouse encoding's bytes).
fn character_from_code(code) = {
    let hex_digits = "0123456789abcdef"
    let hex = str.substring(hex_digits, (code / 4096) % 16, (code / 4096) % 16 + 1) + str.substring(hex_digits, (code / 256) % 16, (code / 256) % 16 + 1) + str.substring(hex_digits, (code / 16) % 16, (code / 16) % 16 + 1) + str.substring(hex_digits, code % 16, code % 16 + 1)
    unwrap(json.parse("\"\\u" + hex + "\""))
}

// ⌃ with a character: its control code (⌃A 1 … ⌃Z 26, ⌃[ ESC, ⌃\ 28,
// ⌃] 29, ⌃^ 30, ⌃_ and ⌃/ 31, ⌃@, ⌃2 and ⌃Space 0, ⌃? 127), or ().
fn terminal_ctrl_key_character(key) = {
    if str.length(key) != 1 => return if key == "space" => "\u{0}" else => ()
    let lowered = str.to_lower(key)
    let code = str.char_code(lowered)
    if code >= 97 && code <= 122 => return terminal_control_character(code - 96)
    if lowered == "[" || lowered == "3" => return TERMINAL_ESCAPE
    if lowered == "\\" || lowered == "4" => return terminal_control_character(28)
    if lowered == "]" || lowered == "5" => return terminal_control_character(29)
    if lowered == "^" || lowered == "6" => return terminal_control_character(30)
    if lowered == "_" || lowered == "-" || lowered == "/" || lowered == "7" => return terminal_control_character(31)
    if lowered == "@" || lowered == "2" || lowered == " " => return "\u{0}"
    if lowered == "?" || lowered == "8" => return "\u{7f}"
    ()
}

/// The bytes a key sends a program on a terminal, or `()` for none.
/// `key`: the key's name as the engine says it (`"a"`, `"enter"`, `"up"`,
/// `"f5"`); `text`: what it types (the layout's, with ⇧ and ⌥); `modifiers`:
/// `#{ ctrl, alt, shift, super }`; `modes`: the screen's `info`
/// (`app_cursor`); `options`: `meta` (⌥ is Meta: `ESC` before the key, the
/// key's own character rather than ⌥'s).
share fn terminal_key_bytes(key, text, modifiers, modes, options = #{}) = {
    let ctrl = modifiers.ctrl == true
    let alt = modifiers.alt == true
    let shift = modifiers.shift == true
    let command = modifiers.super == true
    let as_meta = options.meta == true
    let application_mode = modes.app_cursor == true
    // ⌘ with the arrows and ⌫: the line's ends and its deletion (as the
    // Mac's text fields move)
    if command => return if key == "left" => "\u{1}" else if key == "right" => "\u{5}" else if key == "backspace" => "\u{15}" else => ()
    // ⌥ ← → move by a word (as Terminal.app sends them)
    if alt && !ctrl && !shift && (key == "left" || key == "right") => return TERMINAL_ESCAPE + (if key == "left" => "b" else => "f")
    let arrow = map_get(TERMINAL_ARROW_KEY_LETTERS, key)
    if arrow != () => return terminal_cursor_key_bytes(arrow, modifiers, application_mode)
    if key == "home" || key == "end" => return terminal_cursor_key_bytes(if key == "home" => "H" else => "F", modifiers, application_mode)
    let tilde_code = map_get(TERMINAL_TILDE_KEY_CODES, key)
    if tilde_code != () => return terminal_tilde_key_bytes(tilde_code, modifiers)
    let function_letter = map_get(TERMINAL_FUNCTION_KEY_LETTERS, key)
    if function_letter != () => return if terminal_modifier_number(modifiers) > 1 => TERMINAL_ESCAPE + "[1;" + to_string(terminal_modifier_number(modifiers)) + function_letter else => TERMINAL_ESCAPE + "O" + function_letter
    let prefix = if alt && as_meta => TERMINAL_ESCAPE else => ""
    if key == "enter" => return prefix + "\r"
    if key == "tab" => return if shift => TERMINAL_ESCAPE + "[Z" else => prefix + "\t"
    if key == "backspace" => return prefix + (if ctrl => "\u{8}" else => "\u{7f}")
    if key == "escape" => return TERMINAL_ESCAPE
    if ctrl => {
        let control = terminal_ctrl_key_character(key)
        return if control == () => () else => prefix + control
    }
    if alt && as_meta => {
        // the key's own character, not ⌥'s
        let base = if key == "space" => " " else if str.length(key) == 1 => (if shift => str.to_upper(key) else => key) else => ()
        return if base == () => () else => TERMINAL_ESCAPE + base
    }
    if text != () && text != "" => return text
    if key == "space" => return " "
    ()
}

/// A paste as a terminal sends it: line ends as Return (`\r`), between
/// `ESC [200~` and `ESC [201~` when the program asked for bracketed paste
/// (and anything in it that would end the bracket taken out).
share fn terminal_paste_bytes(clipboard_text, bracketed) = {
    let pasted = str.replace(str.replace(show(clipboard_text), "\r\n", "\r"), "\n", "\r")
    if !bracketed => pasted else => TERMINAL_ESCAPE + "[200~" + str.replace(pasted, TERMINAL_ESCAPE + "[201~", "") + TERMINAL_ESCAPE + "[201~"
}

/// A report of the pointer to a program that asked for one (`mouse` in
/// the screen's `info`: `"click"`, `"drag"`, `"motion"`): `action`
/// `"down"`, `"up"`, `"move"` or `"wheel_up"`/`"wheel_down"`, `button`
/// `"left"`/`"middle"`/`"right"`, at the screen's `(row, col)` (from 0),
/// `held` whether a button is down (a drag). `()` when the mode does not
/// report it.
share fn terminal_mouse_report(info, action, button, row, col, modifiers, held) = {
    let mode = info.mouse ?? ""
    if mode == "" => return ()
    if action == "move" && !(mode == "motion" || (mode == "drag" && held)) => return ()
    let sgr = info.mouse_sgr == true
    let button_code = if action == "wheel_up" => 64 else if action == "wheel_down" => 65
        else if button == "middle" => 1 else if button == "right" => 2 else => 0
    let action_code = if action == "move" => (if held => button_code + 32 else => 35) else if action == "up" && !sgr => 3 else => button_code
    let modifier_bits = (if modifiers.shift == true => 4 else => 0) + (if modifiers.alt == true => 8 else => 0) + (if modifiers.ctrl == true => 16 else => 0)
    let code = action_code + modifier_bits
    if sgr => TERMINAL_ESCAPE + "[<" + to_string(code) + ";" + to_string(col + 1) + ";" + to_string(row + 1) + (if action == "up" => "m" else => "M")
    else if col > 222 || row > 222 => ()
    else => TERMINAL_ESCAPE + "[M" + character_from_code(32 + code) + character_from_code(33 + col) + character_from_code(33 + row)
}

// ── the selection ────────────────────────────────────────────────────

/// A selection begun at `(line, col)` by `clicks` (1 a cell, 2 a word,
/// 3 a line).
share fn new_terminal_selection(at, clicks) = { a: at, b: at, by: if clicks >= 3 => "line" else if clicks == 2 => "word" else => "cell" }

/// The selection carried to `(line, col)`.
share fn terminal_selection_with_end(selection, at) = if selection == () => () else => map_set(selection, "b", at)

// The first row of the line that row `line_number` is part of (rows before it
// that wrapped into it), and its last.
fn first_row_of_wrapped_line(screen, line_number) = {
    let mut row = line_number
    let mut going = true
    while going && line_number - row < 400 {
        let previous = vt.line(screen, row - 1)
        if previous.wrapped == true => { row = row - 1 } else => { going = false }
    }
    row
}

fn last_row_of_wrapped_line(screen, line_number) = {
    let mut row = line_number
    let mut going = true
    while going && row - line_number < 400 {
        let current = vt.line(screen, row)
        if current.wrapped == true && vt.line(screen, row + 1) != () => { row = row + 1 } else => { going = false }
    }
    row
}

/// The selection's range on screen `screen` as `(l0, c0, l1, c1)` (the end
/// excluded), grown to whole words or lines by how it was made; `()` when
/// nothing is selected.
share fn terminal_selection_range(screen, selection, column_count) = {
    if selection == () => return ()
    let anchor = selection.a
    let head = selection.b
    let (start, stop) = if anchor[0] < head[0] || (anchor[0] == head[0] && anchor[1] <= head[1]) => (anchor, head) else => (head, anchor)
    let by = selection.by
    // a line that wrapped is one line: its rows selected together
    if by == "line" => return (first_row_of_wrapped_line(screen, start[0]), 0, last_row_of_wrapped_line(screen, stop[0]), column_count)
    if by == "word" => {
        let start_word = vt.word_at(screen, start[0], start[1])
        let stop_word = vt.word_at(screen, stop[0], stop[1])
        let start_column = if start_word == () => start[1] else => start_word[0]
        let stop_column = if stop_word == () => stop[1] + 1 else => stop_word[1]
        return (start[0], start_column, stop[0], stop_column)
    }
    if start == stop => () else => (start[0], start[1], stop[0], stop[1])
}

/// The selected text, or "".
share fn terminal_selection_text(screen, selection, column_count) = {
    let selected = terminal_selection_range(screen, selection, column_count)
    if selected == () => "" else => vt.text(screen, selected[0], selected[1], selected[2], selected[3])
}

// ── links ────────────────────────────────────────────────────────────

let TERMINAL_LINK_STOP_CHARACTERS = " \t\"'`<>()[]{},;|"
let TERMINAL_LINK_TRAILING_PUNCTUATION = ".,;:!?)]}'\""

fn without_trailing_punctuation(token) = {
    let mut trimmed = token
    while str.length(trimmed) > 0 && str.contains(TERMINAL_LINK_TRAILING_PUNCTUATION, str.substring(trimmed, str.length(trimmed) - 1, str.length(trimmed))) { trimmed = str.substring(trimmed, 0, str.length(trimmed) - 1) }
    trimmed
}

fn is_short_digit_string(candidate) = str.length(candidate) > 0 && str.length(candidate) < 8 && len(filter(str.chars(candidate), (c) => c < "0" || c > "9")) == 0

// `path:line[:col]` (and a path with a line in parentheses): the path,
// the line and the column, or ().
fn path_link_from_token(token) = {
    let parts = split(token, ":")
    if len(parts) < 2 => return ()
    let part_count = len(parts)
    let (file_path, line_text, column_text) = if part_count >= 3 && is_short_digit_string(parts[part_count - 1]) && is_short_digit_string(parts[part_count - 2]) => (join(take(parts, part_count - 2), ":"), parts[part_count - 2], parts[part_count - 1])
        else if is_short_digit_string(parts[part_count - 1]) => (join(take(parts, part_count - 1), ":"), parts[part_count - 1], ())
        else => ((), (), ())
    if file_path == () || str.length(file_path) == 0 => return ()
    // a file's name: an extension, or a folder before it
    let base = if str.contains(file_path, "/") => split(file_path, "/")[len(split(file_path, "/")) - 1] else => file_path
    if !str.contains(base, ".") || str.starts_with(file_path, "http") => return ()
    { path: file_path, line: unwrap(str.parse_int(line_text)), col: if column_text == () => () else => unwrap(str.parse_int(column_text)) }
}

/// The links in a line's text: `#{ from, to, kind, target, line, col }`
/// (`from`, `to` as character indices, the end excluded): `"url"` for
/// `http(s)://`, `file://` and `mailto:` (trailing punctuation left
/// out), `"path"` for `path:line[:col]` (olang's errors, a compiler's,
/// grep -n's) and `"file"` for a path with a folder and an extension.
share fn terminal_links_in_text(raw_text) = {
    let line_text = show(raw_text)
    let length = str.length(line_text)
    let mut links = []
    let mut position = 0
    while position < length {
        // a token: up to a stop character
        while position < length && str.contains(TERMINAL_LINK_STOP_CHARACTERS, str.substring(line_text, position, position + 1)) { position = position + 1 }
        let start = position
        while position < length && !str.contains(TERMINAL_LINK_STOP_CHARACTERS, str.substring(line_text, position, position + 1)) { position = position + 1 }
        if position > start => {
            let raw_token = str.substring(line_text, start, position)
            let token = without_trailing_punctuation(raw_token)
            let token_end = start + str.length(token)
            if str.starts_with(token, "http://") || str.starts_with(token, "https://") || str.starts_with(token, "file://") || str.starts_with(token, "mailto:") => {
                if str.length(token) > 8 => { links = links + [{ from: start, to: token_end, kind: "url", target: token, line: (), col: () }] }
            } else => {
                // a path at a line: the token, or the token with what the
                // trim took back (`x.ol:3:` → `x.ol:3`)
                let path_link = path_link_from_token(token)
                if path_link != () => { links = links + [{ from: start, to: token_end, kind: "path", target: path_link.path, line: path_link.line, col: path_link.col }] }
                else if str.contains(token, "/") && str.length(token) > 2 && path_link_from_token(token + ":1") != () && !str.contains(token, "//") => {
                    links = links + [{ from: start, to: token_end, kind: "file", target: token, line: (), col: () }]
                }
            }
        }
    }
    links
}

/// The link on screen `screen` at `(line, col)`: a hyperlink the program
/// made (OSC 8), else one found in the line's text — a line that wrapped
/// read whole, so a long path or URL across rows is one link —
/// `#{ kind, target, line, col, from, to }` with `from`/`to` as columns
/// of row `line` (the part of the link on it), or `()`.
share fn terminal_link_at(screen, at) = {
    let (line_number, column) = at
    let hyperlink = vt.link_at(screen, line_number, column)
    if hyperlink != () => return { kind: "url", target: hyperlink.uri, line: (), col: (), from: hyperlink.from, to: hyperlink.to }
    if vt.line(screen, line_number) == () => return ()
    // the rows of the line, their text joined, each character's place
    // (`row × width + column` from the first row)
    let width = vt.info(screen).cols
    let first_row = first_row_of_wrapped_line(screen, line_number)
    let last_row = last_row_of_wrapped_line(screen, line_number)
    let mut line_text = ""
    let mut places = []
    for row in range(first_row, last_row + 1) {
        let line = vt.line(screen, row)
        if line != () => {
            line_text = line_text + line.text
            places = places + map(line.cols, (c) => (row - first_row) * width + c)
        }
    }
    if len(places) == 0 => return ()
    let here = (line_number - first_row) * width + column
    let end_of = (link) => if link.to >= len(places) => places[len(places) - 1] + 1 else => places[link.to]
    let hits = filter(terminal_links_in_text(line_text), (link) => here >= places[link.from] && here < end_of(link))
    if len(hits) == 0 => return ()
    let link = hits[0]
    let row_start = (line_number - first_row) * width
    link |> map_set("from", max(places[link.from], row_start) - row_start) |> map_set("to", min(end_of(link), row_start + width) - row_start)
}

// ── the canvas ───────────────────────────────────────────────────────

/// The scroll bar over the right edge while the view is scrolled back
/// (the engine's overlay bar's look: a 6-pixel thumb, 2 in, round): its
/// place in the scrollback and the screen, its length the screen's
/// share. Nothing while it follows the end or the scrollback is empty.
share fn terminal_scroll_bar_ops(info, top, metrics, pad, look) = {
    if info == () || top == () || info.alt == true => return []
    let rows = info.rows
    let back = info.screen - info.first
    if back <= 0 => return []
    let total = to_float(back + rows)
    let height = to_float(rows) * metrics.cell_h + 2.0 * pad
    let track = height - 4.0
    let thumb_length = max(24.0, track * to_float(rows) / total)
    let place = clamp(to_float(top - info.first) / to_float(back), 0.0, 1.0)
    let right = to_float(info.cols) * metrics.cell_w + 2.0 * pad
    [{ op: "rect", x: right - 8.0, y: 2.0 + (track - thumb_length) * place, w: 6.0, h: thumb_length, radius: 3.0, fill: look.bar ?? "#00000052" }]
}

/// The screen `screen` drawn on a canvas `key`. `state`: what the program keeps
/// — `top` (the first line shown, `()` following the end), `sel` (a
/// selection's range, `terminal_selection_range`), `matches` and `match` (find's),
/// `hover` (a link under the pointer with ⌘: `(line, c0, c1)`),
/// `cursor` (false in a blink's off half), `focused`, `preedit` (the
/// input method's text). `metrics`: the cell (`terminal_cell_metrics`); `look`:
/// `terminal_colors`. `props`: the canvas's (its messages: `on_key`, `on_text`,
/// `on_pointer`, `on_wheel`, `on_size`; `label`).
share fn terminal_view(key, screen, state, metrics, look, props) = {
    let pad = props.pad ?? 6.0
    let info = state.info
    let rows = if info == () => 24 else => info.rows
    let ops = vt.render(screen, { cell_w: metrics.cell_w, cell_h: metrics.cell_h, size: metrics.size, font: metrics.font,
        text_dy: metrics.text_dy, pad_x: pad, pad_y: pad, rows: rows, top: state.top,
        palette: look.palette, fg: look.fg, bg: look.bg, cursor_color: look.cursor,
        cursor_text: look.cursor_text, selection_color: look.selection, find_color: look.find,
        find_current_color: look.find_current, link_color: look.link,
        selection: state.sel, matches: state.matches, "match": map_get(state, "match"),
        hover: state.hover, cursor: state.cursor != false, hollow: state.focused != true,
        preedit: state.preedit, min_contrast: look.min_contrast ?? 4.5 })
    // the input method's candidates at the cursor
    let cursor_row = if info == () => 0 else => info.cursor_row
    let cursor_column = if info == () => 0 else => info.cursor[1]
    let ime_area = (pad + to_float(cursor_column) * metrics.cell_w, pad + to_float(cursor_row) * metrics.cell_h, metrics.cell_w, metrics.cell_h)
    canvas(key, [{ op: "rect", x: 0, y: 0, w: 10000, h: 10000, fill: look.bg }] + ops + terminal_scroll_bar_ops(info, state.top, metrics, pad, look),
        props |> map_set("focusable", true) |> map_set("input", true) |> map_set("pass_keys", "plain") |> map_set("ime_area", ime_area)
              |> map_set("width", props.width ?? "fill") |> map_set("height", props.height ?? "fill") |> map_set("cursor", props.cursor ?? "text"))
}
