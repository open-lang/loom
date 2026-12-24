//! The code mode (lib/code.ol) in a window: a line styled by the lexer as
//! it is typed and by tokens a range at a time, the gutter and its marks,
//! the matching bracket, auto-indent, a comment toggled, go to line, a
//! 50,000-line file; the command palette (lib/palette.ol); panels that
//! slide in and close by Escape (lib/panels.ol); a stream kept with its
//! input open (write_stream, played by the driver).
use examples.code.app { PROGRAM, SAMPLE }
use lib.test { set_model, drive, click, press, type_text, model, focused, find, snapshot, selection_of, advance, set_context, stream_line, stream_writes, stream_running, stream_end, text_of, bounds, click_at, hover, gui_window, invoke, move_caret_to_text_start }
use lib.inspect { sparkline_ops }
use lib.editor { editor_text, editor_selection, editor_place, editor_top, editor_state }
use lib.code { code_gutter_width, code_lex_lines, CODE_NUMBER, CODE_STYLES, CODE_ERROR, CODE_WARNING, code_brackets, code_tokens, code_goto, code_mode, code_lang_of, CODE_FUNCTION, CODE_KEYWORD, CODE_BRACKET, CODE_STRING, CODE_PROPERTY, CODE_COMMENT, CODE_OPERATOR, CODE_CONSTANT, CODE_TYPE }
use lib.panels { panel_is_open, panel_mode }
use lib.message { msg }

// The window every test here opens the editor in.
let EDITOR_WINDOW_SIZE = (760, 480)
// A line of the editor: its text size by its line spacing.
let LINE_HEIGHT = 13.0 * 1.45

fn editor_of(session) = model(session).ed
fn editor_text_of(session) = editor_text(editor_of(session))
fn open_editor(source = SAMPLE, extra_args = []) = drive(PROGRAM, { size: EDITOR_WINDOW_SIZE, args: [source] + extra_args }) |> click("ed")

test "strings and comments keep each character as typed (no ligatures); a problem's underline is a wave" {
    assert_eq(CODE_STYLES[CODE_STRING].ligatures, false)
    assert_eq(CODE_STYLES[CODE_COMMENT].ligatures, false)
    assert_eq(CODE_STYLES[CODE_ERROR].wavy, true)
    assert_eq(CODE_STYLES[CODE_WARNING].wavy, true)
}

test "a line is styled by the lexer as typed, and by tokens a range at a time" {
    let session = open_editor("") |> type_text("fn twice(x) = x * 2")
    let first_line_spans = editor_of(session).spans[0]
    assert(contains(first_line_spans, (0, 2, CODE_KEYWORD)))
    assert(contains(first_line_spans, (3, 8, CODE_FUNCTION)))
    // a server's tokens for line 0 replace the lexer's
    let clicked = session |> click("ed")
    let current_model = model(clicked)
    let with_tokens = code_tokens(editor_of(clicked), 0, 0, [(0, 0, 2, "keyword", []), (0, 3, 8, "function", ["declaration"]), (0, 9, 10, "parameter", ["declaration"])])
    assert_eq(with_tokens.spans[0], [(0, 2, CODE_KEYWORD), (3, 8, CODE_FUNCTION)])
}

test "the caret beside a bracket marks its match; Enter after one indents, and puts the closer on its own line" {
    let session = open_editor("fn f() = {}") |> press("mod+left") |> press("mod+right") |> press("left")
    let place = editor_place(editor_of(session))
    assert_eq(place, (0, 10, 0, 10))
    assert_eq(code_brackets(editor_of(session)), [(0, 10, 11, CODE_BRACKET), (0, 9, 10, CODE_BRACKET)])
    let after_enter = press(session, "enter")
    assert_eq(editor_text_of(after_enter), "fn f() = {\n    \n}")
    assert_eq(selection_of(after_enter, "ed"), (15, 15))
    let after_second_enter = type_text(after_enter, "1") |> press("enter")
    assert_eq(editor_text_of(after_second_enter), "fn f() = {\n    1\n    \n}")
}

test "a comment taken off with a selection inside its mark leaves the selection at the line's start" {
    // (found by fuzzing: the selection ended at -2, and a status bar's
    // place raised)
    let session = open_editor("// let a = 1\nlet b = 2") |> move_caret_to_text_start() |> press("shift+right")
    assert_eq(selection_of(session, "ed"), (0, 1))
    let uncommented = press(session, "mod+/")
    assert_eq(editor_text_of(uncommented), "let a = 1\nlet b = 2")
    assert_eq(selection_of(uncommented, "ed"), (0, 0))
    // the other way round too
    let other_way = open_editor("// let a = 1") |> move_caret_to_text_start() |> press("right") |> press("shift+left") |> press("mod+/")
    assert_eq(editor_text_of(other_way), "let a = 1")
    assert_eq(selection_of(other_way, "ed"), (0, 0))
}

test "a comment is toggled over the selected lines, one step of undo" {
    let session = open_editor("let a = 1\n  let b = 2\nlet c = 3") |> move_caret_to_text_start() |> press("shift+down") |> press("shift+down")
    let commented = press(session, "mod+/")
    assert_eq(editor_text_of(commented), "// let a = 1\n//   let b = 2\nlet c = 3")
    let uncommented = press(commented, "mod+/")
    assert_eq(editor_text_of(uncommented), "let a = 1\n  let b = 2\nlet c = 3")
    let after_two_undos = press(press(uncommented, "mod+z"), "mod+z")
    assert_eq(editor_text_of(after_two_undos), "let a = 1\n  let b = 2\nlet c = 3")
    // Tab indents the lines, ⇧Tab takes it back
    let indented = press(session, "tab")
    assert_eq(editor_text_of(indented), "    let a = 1\n      let b = 2\nlet c = 3")
    assert_eq(editor_text_of(press(indented, "shift+tab")), "let a = 1\n  let b = 2\nlet c = 3")
}

test "the gutter numbers the lines and marks one; the bracket and the caret's line show" {
    let session = open_editor() |> move_caret_to_text_start() |> press("down") |> press(if os.os_type() == "macos" => "mod+right" else => "end")
    snapshot(session, "code_editor")
    let dark = set_context(session, { dark: true })
    snapshot(dark, "code_editor_dark")
}

test "a 50,000-line file opens, goes to a line, and edits there" {
    let lines = map(range(0, 50000), (i) => "let v" + to_string(i) + " = " + to_string(i) + " // line")
    let session = drive(PROGRAM, { size: EDITOR_WINDOW_SIZE, args: [join(lines, "\n")] }) |> click("ed")
    let at_line_40000 = set_model(session, map_set(model(session), "ed", code_goto(editor_of(session), 40000)))
    assert(editor_top(editor_of(at_line_40000)) >= 39980)
    let after_typing = type_text(at_line_40000, "Z")
    assert(str.starts_with(editor_of(after_typing).lines[40000], "Z"))
    assert_eq(editor_place(editor_of(after_typing)), (40000, 1, 40000, 1))
    assert(editor_top(editor_of(after_typing)) >= 39980)
}

test "a jump far down shows the caret whole: ⌘↓ from a page in, the lines between not laid out yet" {
    let source = join(map(range(0, 3000), (i) => "line " + to_string(i)), "\n") + "\n"
    let mut session = drive(PROGRAM, { size: EDITOR_WINDOW_SIZE, args: [source] }) |> click("ed") |> press("mod+up")
    for i in 0..40 { session = press(session, "down") }
    let at_end = press(session, "mod+down")
    let caret = gui.read(gui_window(at_end), "caret")
    assert(caret != ())
    // all of it: the estimate of a line not laid out is a measured line's
    assert(caret[3] > 18.0)
    let back_at_end = press(press(at_end, "mod+up"), "mod+down")
    let caret_again = gui.read(gui_window(back_at_end), "caret")
    assert(caret_again != () && caret_again[3] > 18.0)
}

test "a command whose when does not hold is not run from its menu item (a menu bar a turn behind, a test's invoke)" {
    let session = open_editor() |> press("mod+j") |> advance(300) |> press("mod+k")
    assert(panel_is_open(model(session).panels, "out"))
    assert(model(session).pal != ())
    // Close Panel holds only while the palette is closed
    let after_invoke = invoke(session, "close_panel")
    assert(panel_is_open(model(after_invoke).panels, "out"))
    assert(model(after_invoke).pal != ())
}

test "the palette ranks the commands, moves, and runs the chosen one" {
    let session = open_editor() |> press("mod+k")
    assert(model(session).pal != ())
    assert_eq(focused(session), "pal:q")
    let after_query = type_text(session, "nav")
    assert(find(after_query, "pal:r0") != ())
    assert_eq(text_of(after_query, "pal:r0:l"), "Navigator")
    let after_enter = press(after_query, "enter")
    assert_eq(model(after_enter).pal, ())
    assert(panel_is_open(model(after_enter).panels, "nav"))
    // ↓ moves the choice; Escape closes it
    let reopened_and_moved = press(after_enter, "mod+k") |> press("down")
    assert_eq(model(reopened_and_moved).pal.at, 1)
    assert_eq(model(press(reopened_and_moved, "escape")).pal, ())
}

test "panels slide in over the editor or dock beside it, and Escape closes the frontmost" {
    let session = open_editor() |> press("mod+1") |> advance(200) |> press("mod+j") |> advance(200)
    let panels = model(session).panels
    assert(panel_is_open(panels, "nav") && panel_is_open(panels, "out"))
    let navigator_box = bounds(session, "shell:nav")
    assert(navigator_box != () && navigator_box[2] > 200.0)
    snapshot(session, "code_panels")
    let after_escape = press(session, "escape") |> advance(200)
    assert(!panel_is_open(model(after_escape).panels, "out"))
    assert(panel_is_open(model(after_escape).panels, "nav"))
    // docked, the editor starts beside it
    let with_navigator = drive(PROGRAM, { size: EDITOR_WINDOW_SIZE, args: [SAMPLE] }) |> press("mod+1") |> advance(200)
    let before = bounds(with_navigator, "ed")
    let after_dock = press(with_navigator, "mod+k") |> type_text("dock") |> press("enter") |> advance(50)
    assert_eq(panel_mode(model(after_dock).panels, "nav"), "docked")
    assert(bounds(after_dock, "ed")[0] > before[0] + 100.0)
}

test "a stream keeps its child's input open: what is written reaches it, its lines come back" {
    let session = drive(PROGRAM, { size: EDITOR_WINDOW_SIZE, args: [SAMPLE, "echo"] })
    assert(stream_running(session, "echo"))
    let after_echo_command = press(session, "mod+k") |> type_text("echo") |> press("enter")
    assert_eq(stream_writes(after_echo_command, "echo"), ["hello\n"])
    let after_line = stream_line(after_echo_command, "echo", "hello")
    assert_eq(model(after_line).echoed, ["hello"])
    let after_end = stream_end(after_line, "echo", 1)
    assert(!stream_running(after_end, "echo"))
}

// A lens: a result under line 2, a sparkline in it, a press on it said.
fn with_result_lens(session, height = 36) = set_model(session, map_set(model(session), "lenses", [{ line: 2, height: height, id: "r1",
    ops: [{ op: "rect", x: 0, y: 4, w: 260, h: height - 8, radius: 6, fill: "surface", hit: "card" },
            { op: "text", x: 12, y: 10, text: "→ 42   Int · 0.2 ms", size: 12, color: "fg" }] + sparkline_ops([1, 4, 2, 6, 3], 180, 10, 60, 16) }]))

test "a lens makes room under its line; the caret passes over it, and a press in it is said" {
    let opened = open_editor()
    let before = bounds(opened, "ed")
    let session = with_result_lens(opened) |> move_caret_to_text_start() |> press("down") |> press("down") |> press("down")
    // the caret went from line 2 to line 3, over the band
    assert_eq(editor_place(editor_of(session))[2], 3)
    // a press in the band: the lens's message, the caret where it was
    let (left, top, width, height) = bounds(session, "ed")
    let after_band_press = click_at(session, left + 90.0, top + 6.0 + LINE_HEIGHT * 3.0 + 14.0)
    assert_eq(model(after_band_press).lens_hit, (2, "card"))
    assert_eq(editor_place(editor_of(after_band_press))[2], 3)
    // a press on line 3 itself (under the band) puts the caret there
    let after_line_press = click_at(after_band_press, left + 80.0, top + 6.0 + LINE_HEIGHT * 3.0 + 36.0 + LINE_HEIGHT * 0.5)
    assert_eq(editor_place(editor_of(after_line_press))[0], 3)
    snapshot(session, "code_lens")
}

test "the changes' lane: a bar down a changed line, a tick where lines came out; a press in it is said as a lens of id change" {
    let opened = open_editor()
    let session = set_model(opened, map_set(model(opened), "changes", [(1, "added", "ok"), (2, "modified", "link"), (4, "removed", "danger")]))
    let (left, top, width, height) = bounds(session, "ed")
    let gutter_width = code_gutter_width(len(editor_of(session).lines))
    // the lane, between the numbers and the text, on line 2 (index 1)
    let after_lane_press = click_at(session, left + gutter_width - 7.0, top + 6.0 + LINE_HEIGHT * 1.5)
    assert_eq(model(after_lane_press).lens_hit, (1, "change"))
    // the caret stays where it was; a press on the text still moves it
    let after_text_press = click_at(after_lane_press, left + gutter_width + 30.0, top + 6.0 + LINE_HEIGHT * 2.5)
    assert_eq(editor_place(editor_of(after_text_press))[0], 2)
    snapshot(session, "code_changes")
}

test "the pointer resting on a character is said, and its leaving" {
    let session = open_editor()
    let (left, top, width, height) = bounds(session, "ed")
    let resting = hover(session, (left + 80.0, top + 6.0 + LINE_HEIGHT * 1.5))
    let hovered = model(resting).hovered
    assert_eq(hovered[0], 1)
    assert(hovered[1] > 2)
    let away = hover(resting, (left + 600.0, top + 6.0 + LINE_HEIGHT * 1.5))
    assert_eq(model(away).hovered, ())
}

test "markdown is styled as markdown, not as a program; plain text not at all; a language by its extension" {
    let markdown_mode = code_mode("markdown")
    let lex_line = markdown_mode.line
    let (heading_spans, state_after_heading) = lex_line("## Install it", ())
    assert_eq(heading_spans, [(0, 13, CODE_KEYWORD)])
    // prose holds no keywords, numbers or calls
    let (prose_spans, _p) = lex_line("Run 3 times if fn(x) fails, see `olang test` and [the guide](docs/guide.md).", ())
    assert_eq(map(prose_spans, (span) => span[2]), [CODE_STRING, CODE_FUNCTION, CODE_PROPERTY])
    // a fenced block: its lines in its language's colours (a string's when
    // it names none), its fences quiet, the state carried
    let (fence_open, in_fence) = lex_line("```olang", ())
    let (fenced_line, still_in_fence) = lex_line("let x = 1", in_fence)
    let (fence_close, after_fence) = lex_line("```", still_in_fence)
    assert_eq([fence_open[0][2], map(fenced_line, (x) => x[2]), fence_close[0][2], after_fence], [CODE_COMMENT, [CODE_KEYWORD, CODE_OPERATOR, CODE_NUMBER], CODE_COMMENT, ()])
    let (rust_line, rust_state) = lex_line("let s = \"a", lex_line("```rust", ())[1])
    assert_eq([last(rust_line)[2], rust_state.inner, (lex_line("b\"", rust_state)[0])[0][2]], [CODE_STRING, "\"", CODE_STRING])
    assert_eq(lex_line("plain words", lex_line("```", ())[1])[0], [(0, 11, CODE_STRING)])
    let (list_spans, _l) = lex_line("- **strong** and *soft*", ())
    assert_eq(map(list_spans, (span) => span[2]), [CODE_OPERATOR, CODE_CONSTANT, CODE_TYPE])
    let (plain_spans, _q) = (code_mode("plain").line)("let x = \"1\" + fn(2)", ())
    assert_eq(plain_spans, [])
    assert_eq(map(["a.ol", "b.MD", "c.lock", "d.txt", "Makefile"], code_lang_of), ["olang", "markdown", "toml", "plain", "plain"])
}

test "Rust, Python, JavaScript and shell: comments and strings carried across lines, definitions, lifetimes, decorators" {
    let lex = (lang, lines) => fold(lines, ([], ()), (so_far, line) => {
        let (spans, state) = (code_mode(lang).line)(line, so_far[1])
        (so_far[0] + [map(spans, (x) => x[2])], state)
    })
    // a lifetime is no string; a character is; a block comment goes on to its close
    assert_eq(lex("rust", ["fn f<'a>(c: char) { 'x' }", "/* one", "two */ let"])[0],
              [[CODE_KEYWORD, CODE_FUNCTION, CODE_OPERATOR, CODE_TYPE, CODE_OPERATOR, CODE_STRING], [CODE_COMMENT], [CODE_COMMENT, CODE_KEYWORD]])
    // three quotes across lines, `def`'s name, a decorator
    let (python_styles, python_state) = lex("python", ["@cache", "def area(w):", "    \"\"\"The area.", "    of w\"\"\" # done"])
    assert_eq(python_styles, [[CODE_FUNCTION], [CODE_KEYWORD, CODE_FUNCTION], [CODE_STRING], [CODE_STRING, CODE_COMMENT]])
    assert_eq(python_state, ())
    // a template across lines, `function`'s name
    assert_eq(lex("javascript", ["function load(u) { const t = `a", "b` /* c */ }"])[0],
              [[CODE_KEYWORD, CODE_FUNCTION, CODE_KEYWORD, CODE_OPERATOR, CODE_STRING], [CODE_STRING, CODE_COMMENT]])
    assert_eq(lex("shell", ["function greet() { echo \"$1\"; }"])[0], [[CODE_KEYWORD, CODE_FUNCTION, CODE_KEYWORD, CODE_STRING]])
    assert_eq(map(["a.py", "b.mjs", "c.cjs", "d.js", "e.bash", "f.tsx", "g.yml", "h.htm", "i.css", "j.sql", "k.jsonc"], code_lang_of),
              ["python", "javascript", "javascript", "javascript", "shell", "typescript", "yaml", "html", "css", "sql", "json"])
    // YAML: a key, its value as text (a comment after a space), a word of its own
    assert_eq(lex("yaml", ["- run: tools/verify.sh  # all", "  ok: true"])[0], [[CODE_OPERATOR, CODE_PROPERTY, CODE_COMMENT], [CODE_PROPERTY, CODE_KEYWORD]])
    // HTML: a tag and its attributes across lines, a comment across lines
    let (html_styles, html_state) = lex("html", ["<img src=\"a.png\"", "  alt=\"a\"> &amp;", "<!-- a", "b -->"])
    assert_eq([html_styles, html_state], [[[CODE_OPERATOR, CODE_KEYWORD, CODE_PROPERTY, CODE_STRING], [CODE_PROPERTY, CODE_STRING, CODE_OPERATOR, CODE_CONSTANT], [CODE_COMMENT], [CODE_COMMENT]], ()])
    // CSS: a selector's parts outside braces, a property and its value inside
    assert_eq(lex("css", [".card:hover {", "  margin: 0 4px !important; /* gap */", "}"])[0],
              [[CODE_TYPE, CODE_FUNCTION], [CODE_PROPERTY, CODE_NUMBER, CODE_NUMBER, CODE_KEYWORD, CODE_COMMENT], []])
    // SQL's keywords in any case
    assert_eq(lex("sql", ["SELECT id FROM t where x = 'a' -- all"])[0], [[CODE_KEYWORD, CODE_KEYWORD, CODE_KEYWORD, CODE_OPERATOR, CODE_STRING, CODE_COMMENT]])
    // Zig: `@builtin` a call, `fn`'s name, `//` a comment; its files and fences
    assert_eq(lex("zig", ["pub fn main() void { const x = @import(\"std\"); } // go"])[0],
              [[CODE_KEYWORD, CODE_KEYWORD, CODE_FUNCTION, CODE_KEYWORD, CODE_KEYWORD, CODE_OPERATOR, CODE_FUNCTION, CODE_STRING, CODE_COMMENT]])
    assert_eq(map(["build.zig", "build.zig.zon"], code_lang_of), ["zig", "zig"])
    // styled lazily as it shows: an empty line leaves the docstring open for the next
    let lexed = code_lex_lines(editor_state("\"\"\"Doc.\n\nmore\n\"\"\"\nx = 1", code_mode("python")), 0, 4)
    assert_eq(map(lexed.spans, (spans) => map(spans, (x) => x[2])), [[CODE_STRING], [], [CODE_STRING], [CODE_STRING], [CODE_OPERATOR, CODE_NUMBER]])
}
