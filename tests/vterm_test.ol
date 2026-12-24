//! A terminal in a window (lib/vterm.ol over olang's `vt` and `pty`):
//! the escape sequences read into a screen (a table), keys as bytes,
//! a paste, the pointer reported, a selection copied, links found, and a
//! program with a terminal driven headless — its output a stream, the
//! keys that reach it (⌘'s stay commands), the input method's text, its
//! pixels and the invariants in light, dark and high contrast.
use lib.view { window, column, text }
use lib.vterm { terminal_colors, terminal_cell_metrics, terminal_grid_size, terminal_cell_at, terminal_key_bytes, terminal_paste_bytes, terminal_mouse_report, new_terminal_selection, terminal_selection_with_end, terminal_selection_range, terminal_selection_text, terminal_links_in_text, terminal_link_at, terminal_view, terminal_scroll_bar_ops }
use lib.effects { pty_stream, write_stream, resize_stream, pty_ok }
use lib.commands { command }
use lib.test { invoke, drive, press, type_text, model, settle, snapshot, set_context, stream_line, stream_end, stream_running, stream_writes, performed, focused, click, compose, advance, pointer_at, bounds }
use lib.invariants { invariants }

let ESCAPE = "\u{1b}"

// The terminal the test program runs: its grid, its font size, the room around its cells.
let TERMINAL_ROWS = 6
let TERMINAL_COLUMNS = 40
let TERMINAL_FONT_SIZE = 13
let TERMINAL_PAD = 6.0

// The screen's line `line_index` (from its top) as text.
fn screen_line_text(terminal, line_index) = {
    let line = vt.line(terminal, vt.info(terminal).screen + line_index)
    if line == () => "" else => line.text
}

fn screen_lines(terminal) = map(range(0, vt.info(terminal).rows), (i) => screen_line_text(terminal, i))

test "escape sequences read into the screen" {
    let cases = [
        ("plain", "hello", ["hello", "", ""]),
        ("a line and a carriage return", "abc\r\ndef", ["abc", "def", ""]),
        ("cursor home and overwrite", "hello\u{1b}[Hj", ["jello", "", ""]),
        ("erase to the line's end", "hello\u{1b}[3D\u{1b}[K", ["he", "", ""]),
        ("erase the screen", "a\r\nb\u{1b}[2J", ["", "", ""]),
        ("insert and delete characters", "abcdef\u{1b}[1;2H\u{1b}[2P\u{1b}[1@", ["a def", "", ""]),
        ("insert a line", "1\r\n2\r\n3\u{1b}[2;1H\u{1b}[L", ["1", "", "2"]),
        ("a tab", "a\tb", ["a       b", "", ""]),
        ("line drawing", "\u{1b}(0lqqk\u{1b}(B", ["┌──┐", "", ""]),
        ("a wide character", "漢字", ["漢字", "", ""]),
        ("wrapping", "0123456789ABCDEFGHIJxyz", ["0123456789ABCDEFGHIJ", "xyz", ""]),
        ("a scroll region", "a\r\nb\r\nc\u{1b}[1;2r\u{1b}[2;1H\n", ["b", "", "c"])
    ]
    for (what, input, want) in cases {
        let terminal = vt.new(3, 20)
        let _r = vt.feed(terminal, input)
        assert_eq(screen_lines(terminal), want, what)
        vt.free(terminal)
    }
}

test "SGR, the alternate screen, the modes a program asks for" {
    let terminal = vt.new(4, 20)
    let _a = vt.feed(terminal, "prompt$ \u{1b}[?1049h\u{1b}[?1h\u{1b}[?2004h\u{1b}[?1002h\u{1b}[?1006h\u{1b}[Hvim")
    let info = vt.info(terminal)
    assert(info.alt && info.app_cursor && info.bracketed_paste && info.mouse_sgr, "the modes set")
    assert_eq(info.mouse, "drag")
    assert_eq(screen_line_text(terminal, 0), "vim")
    let _b = vt.feed(terminal, "\u{1b}[?1049l\u{1b}[?1l")
    assert_eq(screen_line_text(terminal, 0), "prompt$")
    assert(!vt.info(terminal).alt && !vt.info(terminal).app_cursor, "back on the main screen")
    // colours: 16, 256 and true colour, drawn in the palette's
    let _c = vt.feed(terminal, "\r\n\u{1b}[31mR\u{1b}[38;5;46mG\u{1b}[38;2;1;2;3mB\u{1b}[0m")
    let ops = vt.render(terminal, { cell_w: 8, cell_h: 16, size: 13, palette: terminal_colors({ dark: false }).palette })
    let colour_of = (glyph) => {
        let hits = filter(ops, (o) => o.op == "text" && o.text == glyph)
        if len(hits) == 0 => () else => first(hits).color
    }
    assert_eq(colour_of("R"), (185, 28, 28))
    assert_eq(colour_of("G"), (0, 255, 0))
    assert_eq(colour_of("B"), (1, 2, 3))
    vt.free(terminal)
}

test "keys as a terminal sends them" {
    let none = #{}
    let ctrl = { ctrl: true }
    let alt = { alt: true }
    let shift = { shift: true }
    let app = { app_cursor: true }
    assert_eq(terminal_key_bytes("a", "a", none, none), "a")
    assert_eq(terminal_key_bytes("a", "A", shift, none), "A")
    assert_eq(terminal_key_bytes("c", (), ctrl, none), "\u{3}")
    assert_eq(terminal_key_bytes("[", (), ctrl, none), ESCAPE)
    assert_eq(terminal_key_bytes("space", (), ctrl, none), "\u{0}")
    assert_eq(terminal_key_bytes("enter", (), none, none), "\r")
    assert_eq(terminal_key_bytes("backspace", (), none, none), "\u{7f}")
    assert_eq(terminal_key_bytes("tab", (), shift, none), ESCAPE + "[Z")
    assert_eq(terminal_key_bytes("up", (), none, none), ESCAPE + "[A")
    assert_eq(terminal_key_bytes("up", (), none, app), ESCAPE + "OA")
    assert_eq(terminal_key_bytes("right", (), shift, none), ESCAPE + "[1;2C")
    assert_eq(terminal_key_bytes("left", (), alt, none), ESCAPE + "b")
    assert_eq(terminal_key_bytes("home", (), none, none), ESCAPE + "[H")
    assert_eq(terminal_key_bytes("end", (), none, app), ESCAPE + "OF")
    assert_eq(terminal_key_bytes("pageup", (), none, none), ESCAPE + "[5~")
    assert_eq(terminal_key_bytes("delete", (), ctrl, none), ESCAPE + "[3;5~")
    assert_eq(terminal_key_bytes("f1", (), none, none), ESCAPE + "OP")
    assert_eq(terminal_key_bytes("f5", (), none, none), ESCAPE + "[15~")
    assert_eq(terminal_key_bytes("f12", (), shift, none), ESCAPE + "[24;2~")
    assert_eq(terminal_key_bytes("f13", (), none, none), ESCAPE + "[25~")
    assert_eq(terminal_key_bytes("f19", (), ctrl, none), ESCAPE + "[33;5~")
    assert_eq(terminal_key_bytes("escape", (), none, none), ESCAPE)
    // ⌥ as the Mac types (ƒ), or as Meta
    assert_eq(terminal_key_bytes("f", "ƒ", alt, none), "ƒ")
    assert_eq(terminal_key_bytes("f", "ƒ", alt, none, { meta: true }), ESCAPE + "f")
    assert_eq(terminal_key_bytes("backspace", (), alt, none, { meta: true }), ESCAPE + "\u{7f}")
    // ⌘ ← → ⌫: the line's ends, the line deleted
    assert_eq(terminal_key_bytes("left", (), { super: true }, none), "\u{1}")
    assert_eq(terminal_key_bytes("backspace", (), { super: true }, none), "\u{15}")
    assert_eq(terminal_key_bytes("k", (), { super: true }, none), ())
}

test "a paste, the pointer reported" {
    assert_eq(terminal_paste_bytes("a\nb", false), "a\rb")
    assert_eq(terminal_paste_bytes("a\r\nb", true), ESCAPE + "[200~a\rb" + ESCAPE + "[201~")
    assert_eq(terminal_paste_bytes("x" + ESCAPE + "[201~y", true), ESCAPE + "[200~xy" + ESCAPE + "[201~", "a paste cannot end the bracket")
    let sgr = { mouse: "click", mouse_sgr: true }
    assert_eq(terminal_mouse_report(sgr, "down", "left", 2, 4, #{}, false), ESCAPE + "[<0;5;3M")
    assert_eq(terminal_mouse_report(sgr, "up", "left", 2, 4, #{}, false), ESCAPE + "[<0;5;3m")
    assert_eq(terminal_mouse_report(sgr, "wheel_up", "left", 0, 0, #{}, false), ESCAPE + "[<64;1;1M")
    assert_eq(terminal_mouse_report(sgr, "move", "left", 0, 0, #{}, true), (), "click mode reports no drag")
    assert_eq(terminal_mouse_report({ mouse: "drag", mouse_sgr: true }, "move", "left", 1, 1, { ctrl: true }, true), ESCAPE + "[<48;2;2M")
    assert_eq(terminal_mouse_report({ mouse: "click" }, "down", "right", 0, 0, #{}, false), ESCAPE + "[M\"!!")
    assert_eq(terminal_mouse_report({ mouse: "" }, "down", "left", 0, 0, #{}, false), ())
}

test "a selection by the cell, the word and the line; copied as text" {
    let terminal = vt.new(3, 30)
    let _f = vt.feed(terminal, "ls -la ~/src/main.ol\r\nsecond line")
    let screen_top = vt.info(terminal).screen
    let by_cell = terminal_selection_with_end(new_terminal_selection((screen_top, 3), 1), (screen_top, 6))
    assert_eq(terminal_selection_text(terminal, by_cell, 30), "-la")
    let by_word = new_terminal_selection((screen_top, 10), 2)
    assert_eq(terminal_selection_text(terminal, by_word, 30), "~/src/main.ol")
    let by_line = terminal_selection_with_end(new_terminal_selection((screen_top, 2), 3), (screen_top + 1, 0))
    assert_eq(terminal_selection_text(terminal, by_line, 30), "ls -la ~/src/main.ol\nsecond line")
    let back = terminal_selection_with_end(new_terminal_selection((screen_top + 1, 6), 1), (screen_top, 7))
    assert_eq(terminal_selection_text(terminal, back, 30), "~/src/main.ol\nsecond")
    assert_eq(terminal_selection_range(terminal, new_terminal_selection((screen_top, 1), 1), 30), (), "a click selects nothing")
    vt.free(terminal)
}

test "links in a line: URLs, path:line:col, olang's errors" {
    let links = terminal_links_in_text("see https://olang.dev/docs. and lib/x.ol:12:3, or (src/main.ol:7) ok")
    assert_eq(len(links), 3)
    assert_eq(links[0].kind, "url")
    assert_eq(links[0].target, "https://olang.dev/docs")
    assert_eq((links[1].kind, links[1].target, links[1].line, links[1].col), ("path", "lib/x.ol", 12, 3))
    assert_eq((links[2].target, links[2].line, links[2].col), ("src/main.ol", 7, ()))
    let error_links = terminal_links_in_text("  --> /tmp/proj/main.ol:4:9")
    assert_eq((error_links[0].target, error_links[0].line, error_links[0].col), ("/tmp/proj/main.ol", 4, 9))
    assert_eq(len(terminal_links_in_text("12:30 the time, v1.2: a version")), 0)
    // a link on the screen, by its cell (wide characters before it)
    let terminal = vt.new(2, 40)
    let _f = vt.feed(terminal, "漢 lib/a.ol:3 \u{1b}]8;;https://x.y/\u{1b}\\here\u{1b}]8;;\u{1b}\\")
    let screen_top = vt.info(terminal).screen
    let path_link = terminal_link_at(terminal, (screen_top, 5))
    assert_eq((path_link.kind, path_link.target, path_link.line, path_link.from, path_link.to), ("path", "lib/a.ol", 3, 3, 13))
    let url_link = terminal_link_at(terminal, (screen_top, 15))
    assert_eq((url_link.kind, url_link.target, url_link.from, url_link.to), ("url", "https://x.y/", 14, 18))
    assert_eq(terminal_link_at(terminal, (screen_top, 30)), ())
    vt.free(terminal)
}

test "a line that wrapped: three clicks select all its rows, a link across them is one" {
    let terminal = vt.new(4, 12)
    let _f = vt.feed(terminal, "$ cat lib/deep/main.ol:42:7 x\r\nnext")
    let screen_top = vt.info(terminal).screen
    // "$ cat lib/de" | "ep/main.ol:4" | "2:7 x" | "next"
    let line = new_terminal_selection((screen_top + 1, 3), 3)
    assert_eq(terminal_selection_range(terminal, line, 12), (screen_top, 0, screen_top + 2, 12))
    assert_eq(terminal_selection_text(terminal, line, 12), "$ cat lib/deep/main.ol:42:7 x")
    assert_eq(terminal_selection_text(terminal, new_terminal_selection((screen_top + 3, 1), 3), 12), "next")
    let link = terminal_link_at(terminal, (screen_top + 1, 2))
    assert_eq((link.kind, link.target, link.line, link.col), ("path", "lib/deep/main.ol", 42, 7))
    assert_eq((link.from, link.to), (0, 12), "the part on the row asked about")
    let link_on_first_row = terminal_link_at(terminal, (screen_top, 7))
    assert_eq((link_on_first_row.target, link_on_first_row.from, link_on_first_row.to), ("lib/deep/main.ol", 6, 12))
    let link_on_last_row = terminal_link_at(terminal, (screen_top + 2, 1))
    assert_eq((link_on_last_row.line, link_on_last_row.from, link_on_last_row.to), (42, 0, 3))
    assert_eq(terminal_link_at(terminal, (screen_top + 2, 4)), ())
    vt.free(terminal)
}

// ── a program with a terminal ────────────────────────────────────────

fn new_terminal_model(arguments) = {
    let screen = vt.new(TERMINAL_ROWS, TERMINAL_COLUMNS)
    ({ scr: screen, info: vt.info(screen), keys: [], texts: [], cmds: 0, size: () }, [])
}

fn update_terminal_model(state, message) = match message.tag {
    "term" => {
        let event = message.arg
        if event.data != () => { let _r = vt.feed(state.scr, event.data) }
        (map_set(state, "info", vt.info(state.scr)), [])
    },
    "term.done" => (map_set(state, "ended", message.code), []),
    "term.key" => {
        let key_bytes = terminal_key_bytes(message.key_name, message.text, message.mods ?? #{}, state.info)
        (map_set(state, "keys", state.keys + [message.arg]), if key_bytes == () => [] else => [write_stream("term", key_bytes)])
    },
    "term.text" => (map_set(state, "texts", state.texts + [(message.what, message.arg)]), if message.what == "text" => [write_stream("term", message.arg)] else => []),
    "term.size" => {
        let (rows, cols) = terminal_grid_size(terminal_cell_metrics(TERMINAL_FONT_SIZE), message.arg.w, message.arg.h, TERMINAL_PAD)
        let _r = vt.resize(state.scr, rows, cols)
        (state |> map_set("size", (rows, cols)) |> map_set("info", vt.info(state.scr)), [resize_stream("term", rows, cols)])
    },
    "clear" => (map_set(state, "cmds", state.cmds + 1), []),
    "goto" => (map_set(state, "goto", true), []),
    "leave" => (map_set(state, "left", true), []),
    "clear_term" => (map_set(state, "cleared", true), []),
    "panel" => (map_set(state, "panel", true), []),
    _ => (state, [])
}

fn terminal_window(state) = window("w", { size: (420, 200) }, column({ key: "page", width: "fill", height: "fill", style: { bg: "bg" } }, [
    terminal_view("term:c", state.scr, { info: state.info, focused: true }, terminal_cell_metrics(TERMINAL_FONT_SIZE), terminal_colors({ dark: false }),
        { label: "Terminal", on_key: "term.key", on_text: "term.text", on_size: "term.size", keep_keys: ["ctrl+`"] })]))

fn terminal_program() = { init: new_terminal_model, update: update_terminal_model, view: terminal_window,
                  subscriptions: (state) => if state.ended != () => [] else => [pty_stream("term", ["/bin/zsh", "-l"], { rows: TERMINAL_ROWS, cols: TERMINAL_COLUMNS })],
                  commands: [command("clear", "Clear", "clear", { keys: ["mod+k"], menu: "View" }),
                               command("goto", "Go to Line", "goto", { keys: ["ctrl+g"], menu: "Go" }),
                               command("leave", "Leave the Terminal", "leave", { keys: ["ctrl+`"], menu: "View" }),
                               command("clear_term", "Clear the Terminal", "clear_term", { keys: ["mod+j"], context: "canvas", hidden: true }),
                               command("panel", "Panel", "panel", { keys: ["mod+j"], menu: "View" })] }

let ON_A_MAC = os.os_type() == "macos"

test "a terminal program: output streamed, keys and text to the child, ⌘ keys stay commands" {
    let started = drive(terminal_program())
    assert(stream_running(started, "term"), "the shell runs while listed")
    let prompted = stream_line(started, "term", { data: "\u{1b}[1;32muser\u{1b}[0m:~$ " })
    assert_eq(screen_line_text(model(prompted).scr, 0), "user:~$")
    let clicked = click(prompted, "term:c")
    assert_eq(focused(clicked), "term:c")
    let keyed = press(press(press(clicked, "ctrl+c"), "up"), "tab")
    let typed = type_text(keyed, "ls")
    // off the Mac ctrl+k is the child's, and the item is chosen from the menu
    let after_command = if ON_A_MAC => press(typed, "mod+k") else => invoke(typed, "clear")
    assert_eq(model(after_command).cmds, 1, "⌘K is the program's command")
    assert_eq(stream_writes(after_command, "term"), ["\u{3}", ESCAPE + "[A", "\t", "ls"])
    // the menu bar's key equivalents: ⌃G is the terminal's, ⌃` the
    // program's (kept), ⌘J the focused role's own command
    let after_menu_keys = invoke(invoke(invoke(after_command, "goto"), "leave"), "panel")
    assert(model(after_menu_keys).left == true, "⌃` kept")
    assert(model(after_menu_keys).cleared == true && model(after_menu_keys).panel != true, "⌘J: the canvas's command")
    if ON_A_MAC => {
        assert(model(after_menu_keys).goto != true, "⌃G to the terminal")
        assert_eq(stream_writes(after_menu_keys, "term")[4], "\u{7}", "⌃G reached the child")
    } else => { assert(model(after_menu_keys).goto == true, "an item chosen from the drawn menu runs") }
    let composed = compose(after_menu_keys, "に", "日本")
    assert(contains(model(composed).texts, ("text", "日本")), "the input method's text arrives committed")
    let ended = stream_end(composed, "term", 0)
    assert_eq(model(ended).ended, 0)
    assert(!stream_running(ended, "term"), "the stream gone")
}

test "off the Mac, ctrl with a key is the terminal's; what it keeps, ctrl+shift and the text size are not" {
    if !ON_A_MAC => {
        let clicked = click(drive(terminal_program()), "term:c")
        let keyed = fold(["ctrl+c", "ctrl+d", "ctrl+k", "ctrl+left"], clicked, (session, chord) => press(session, chord))
        assert_eq(stream_writes(keyed, "term"), ["\u{3}", "\u{4}", "\u{b}", ESCAPE + "[1;5D"])
        assert_eq(model(keyed).cmds, 0)
        let kept = press(press(press(keyed, "ctrl+`"), "ctrl+shift+c"), "ctrl+=")
        assert_eq(model(kept).left, true)
        assert_eq(len(stream_writes(kept, "term")), 4)
    }
}

fn appearance_sets() = [("light", { dark: false, contrast: false }), ("dark", { dark: true, contrast: false }), ("contrast", { dark: false, contrast: true })]

fn terminal_program_with_look(dark, contrast) = map_set(terminal_program(), "view", (state) => window("w", { size: (420, 200) }, column({ key: "page", width: "fill", height: "fill", style: { bg: "bg" } }, [
    terminal_view("term:c", state.scr, { info: state.info, focused: true, sel: (state.info.screen + 1, 0, state.info.screen + 1, 9) },
            terminal_cell_metrics(TERMINAL_FONT_SIZE), terminal_colors({ dark: dark, contrast: contrast, fg: if dark => "#ededef" else if contrast => "#000000" else => "#18181b",
                                       bg: if dark => "#111113" else => "#ffffff" }),
        { label: "Terminal", on_key: "term.key", on_text: "term.text", on_size: "term.size" })])))

test "a terminal's pixels hold the invariants in light, dark and high contrast" {
    let colours = "\u{1b}[31mred \u{1b}[32mgreen \u{1b}[33myellow \u{1b}[34mblue \u{1b}[35mmagenta \u{1b}[36mcyan\u{1b}[0m\r\n" +
        "\u{1b}[1mbold\u{1b}[0m \u{1b}[3mitalic\u{1b}[0m \u{1b}[4munder\u{1b}[0m \u{1b}[9mstruck\u{1b}[0m \u{1b}[7minverse\u{1b}[0m\r\n" +
        "\u{1b}[91mbright \u{1b}[44m on blue \u{1b}[0m 漢字 ok\r\n$ "
    for (name, context) in appearance_sets() {
        let session = set_context(drive(terminal_program_with_look(context.dark, context.contrast)), context)
        let coloured = stream_line(click(session, "term:c"), "term", { data: colours })
        assert_eq(len(invariants(coloured)), 0, name + ": " + show(invariants(coloured)))
        // 漢字 is drawn in a font of the system's, so the picture is the Mac's
        if ON_A_MAC => { let _ = snapshot(coloured, "vterm_" + name) }
    }
}

test "the canvas's size reaches the screen and the child" {
    let session = drive(terminal_program())
    let grid_size = model(session).size
    assert(grid_size != (), "on_size measured the canvas")
    assert_eq(vt.info(model(session).scr).rows, grid_size[0])
    let resizes = filter(performed(session), (fx) => fx.fx == "resize_stream")
    assert(len(resizes) >= 1 && resizes[len(resizes) - 1].cols == grid_size[1], "the child told its size")
}

test "the cell under a point" {
    let metrics = { cell_w: 8.0, cell_h: 16.0 }
    assert_eq(terminal_cell_at(metrics, 6.0, 100, 6.0 + 8.0 * 3.0 + 1.0, 6.0 + 16.0 * 2.0 + 1.0), (102, 3))
    assert_eq(terminal_cell_at(metrics, 6.0, 100, 6.0 + 8.0 * 3.0 + 5.0, 6.0, true), (100, 4))
    assert(pty_ok() == true || pty_ok() == false, "the capability is a Bool")
}

test "scrolled back, the terminal shows its scroll bar's thumb where the view is; following the end, none" {
    let metrics = { cell_w: 8.0, cell_h: 16.0 }
    let look = terminal_colors({ dark: false, fg: "#18181b", bg: "#ffffff" })
    let info = { rows: 24, cols: 80, first: 100, screen: 1100, alt: false }
    assert_eq(terminal_scroll_bar_ops(info, (), metrics, 6.0, look), [])
    let top = terminal_scroll_bar_ops(info, 100, metrics, 6.0, look)[0]
    let mid = terminal_scroll_bar_ops(info, 600, metrics, 6.0, look)[0]
    assert_eq(top.y, 2.0)
    assert(mid.y > top.y && mid.h == top.h && top.h >= 24.0)
    assert_eq(top.x, 80.0 * 8.0 + 12.0 - 8.0)
    // a full-screen program (the alternate screen) has no scrollback to show
    assert_eq(terminal_scroll_bar_ops(map_set(info, "alt", true), 600, metrics, 6.0, look), [])
    assert_eq(terminal_colors({ dark: true }).bar, "#ffffff55")
}
