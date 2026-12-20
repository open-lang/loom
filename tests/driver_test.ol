//! The headless driver itself: every way a test sends input, reads back,
//! answers effects, and pins pixels.
use lib.engine { new_runtime, boot_runtime, render_runtime_frame, WAITING_STREAM_WRITES_MAX }
use lib.view { window, column, row, text, button, input, split, list_view, scroll, tabs }
use lib.commands { command, command_label, menu_spec }
use lib.effects { read_file, open_url, watch_file, write_stream }
use lib.test { drive, press, type_text, paste, compose, click, click_at, hover, drag, scale, invoke, close, answer, effects_in_flight,
               model, text_of, bounds, node, focused, find_role, menus, windows, quit_code, performed, snapshot, gui_window, scroll_by, pointer_at }

fn tagged_value(record, tag) = map_get(record, tag)

let DRIVER_PROGRAM = {
    name: "Driver",
    init: (arguments) => ({ name: "", ratio: 0.5, file: (), said: () }, []),
    update: (state, message) => match message.tag {
        "name" => (map_set(state, "name", message.arg), []),
        "ratio" => (map_set(state, "ratio", message.arg), []),
        "load" => (state, [read_file("loaded", "notes.txt")]),
        "loaded" => (map_set(state, "file", if message.error != () => "failed: " + message.error else => message.result), []),
        "docs" => (state, [open_url("https://example.com/docs")]),
        "hello" => (map_set(state, "said", "hello"), []),
        _ => (state, [])
    },
    view: (state) => window("w", { title: "Driver", size: (480, 320), on_close: "bye" },
        split("sp", state.ratio, "ratio",
            column({ pad: 12, gap: 8 }, [
                input("name", state.name, "name", { name: "Name" }),
                button("load", "Load", "load"),
                button("docs", "Docs", "docs"),
                text("file", show(state.file))
            ]),
            column({ pad: 12 }, [text("right", "Right pane")]))),
    commands: [command("hello", "Say hello", "hello", { menu: "Help" })],
    handles: ["name", "ratio", "load", "loaded", "docs", "hello", "bye"]
}

test "paste and compose reach the focused field" {
    let session = drive(DRIVER_PROGRAM, { size: (480, 320) }) |> click("name") |> paste("pasted ") |> compose("にほ", "日本")
    assert_eq(model(session).name, "pasted 日本")
    assert_eq(text_of(session, "name"), "pasted 日本")
}

// Two windows, each a field: the first one listed is "b".
let TWO_WINDOW_PROGRAM = {
    name: "Two",
    init: (arguments) => ({ a: "", b: "" }, []),
    update: (state, message) => match message.tag { "a" => (map_set(state, "a", message.arg), []), "b" => (map_set(state, "b", message.arg), []), _ => (state, []) },
    view: (state) => [window("b", { title: "B", size: (300, 120) }, column({ pad: 12 }, [input("fb", state.b, "b", { name: "B" })])),
                    window("a", { title: "A", size: (300, 120) }, column({ pad: 12 }, [input("fa", state.a, "a", { name: "A" })]))],
    handles: ["a", "b"]
}

test "a click at a point is in the first window, and keys, a paste and a composition then go there, each whole" {
    let typed_in_a = drive(TWO_WINDOW_PROGRAM, { size: (300, 120) }) |> click("fa") |> type_text("x")
    assert_eq(model(typed_in_a).a, "x")
    // a point is the first window's: its field clicked, it hears what comes next
    let (field_x, field_y, field_width, field_height) = bounds(typed_in_a, "fb")
    let typed_in_b = click_at(typed_in_a, field_x + field_width / 2.0, field_y + field_height / 2.0) |> paste("p ") |> compose("にほ", "日本")
    assert_eq(model(typed_in_b).b, "p 日本")
    assert_eq(model(typed_in_b).a, "x")
}

test "a drag moves the divider; hover and scale are input too" {
    let session = drive(DRIVER_PROGRAM, { size: (480, 320) })
    let divider = find_role(session, "separator", "Resize")
    assert(divider != ())
    let (divider_x, divider_y, divider_width, divider_height) = divider.abs
    let dragged = session |> drag((divider_x + divider_width / 2.0, divider_y + divider_height / 2.0), (360.0, divider_y + divider_height / 2.0))
    assert(model(dragged).ratio > 0.7)
    let scaled = dragged |> hover("docs") |> scale(2.0)
    let (button_x, button_y, button_width, button_height) = bounds(scaled, "docs")
    assert(button_width > 0.0 && button_height > 0.0)
    assert_eq(node(scaled, "docs").role, "button")
    assert(node(scaled, "docs").visible != ())
}

test "a command runs by id, as its menu item would" {
    let session = drive(DRIVER_PROGRAM, { size: (480, 320) })
    assert_eq(map(menus(session), (menu) => menu.title), ["Driver", "View", "Help"])
    let invoked = session |> invoke("hello")
    assert_eq(model(invoked).said, "hello")
}

// A toggle in the menu bar: its check follows the model (the menus made
// again only when a toggle changed), and a frame that changes no toggle
// sends the same menus.
let TOGGLE_PROGRAM = {
    name: "Toggle",
    init: (arguments) => ({ on: false, n: 0 }, []),
    update: (state, message) => match message.tag {
        "flip" => (map_set(state, "on", !state.on), []),
        "bump" => (map_set(state, "n", state.n + 1), []),
        _ => (state, [])
    },
    view: (state) => window("w", { title: "Toggle", size: (300, 200) }, column({ pad: 12 }, [button("bump", "Bump " + to_string(state.n), "bump")])),
    commands: [command("flip", "Wrap Lines", "flip", { menu: "View", checked: (state) => state.on })],
    handles: ["flip", "bump"]
}

fn is_flip_checked(session) = {
    let view = filter(menus(session), (menu) => menu.title == "View")
    filter(view[0].items, (item) => item.id == "flip")[0].checked
}

test "a menu's toggle follows the model, the menus made again only when it changes" {
    let session = drive(TOGGLE_PROGRAM, { size: (300, 200) })
    assert_eq(is_flip_checked(session), false)
    let flipped = session |> invoke("flip")
    assert_eq(is_flip_checked(flipped), true)
    let bumped = flipped |> click("bump") |> click("bump")
    assert_eq(model(bumped).n, 2)
    assert_eq(is_flip_checked(bumped), true)
    assert_eq(menus(bumped), menus(flipped))
    assert_eq(is_flip_checked(bumped |> invoke("flip")), false)
}

// A command said as the model stands: one item, one key, its label the
// mode it leads to.
let RELABEL_PROGRAM = {
    init: (arguments) => ({ text: false }, []),
    update: (state, message) => if message.tag == "flip" => (map_set(state, "text", !state.text), []) else => (state, []),
    view: (state) => window("w", { size: (300, 200) }, column({ pad: 12 }, [])),
    commands: [command("view", "Show as Text", "flip", { menu: "View", keys: ["alt+mod+m"], relabel: (state) => if state.text => "Show as Notebook" else => () })],
    handles: ["flip"]
}

test "a command's relabel says it as the model stands, in the menu and the palette" {
    let session = drive(RELABEL_PROGRAM, { size: (300, 200) })
    let label = (session) => filter(filter(menus(session), (menu) => menu.title == "View")[0].items, (item) => item.id == "view")[0].label
    assert_eq(label(session), "Show as Text")
    let flipped = press(session, "alt+mod+m")
    assert_eq(model(flipped).text, true)
    assert_eq(label(flipped), "Show as Notebook")
    assert_eq(command_label(RELABEL_PROGRAM.commands[0], model(flipped)), "Show as Notebook")
    assert_eq(label(press(flipped, "alt+mod+m")), "Show as Text")
}

test "an effect is answered by tag, now or later" {
    let session = drive(DRIVER_PROGRAM, { size: (480, 320), effects: { loaded: Ok("the notes") } }) |> click("load")
    assert_eq(model(session).file, "the notes")
    let pending = drive(DRIVER_PROGRAM, { size: (480, 320), unanswered: "pending" }) |> click("load")
    assert_eq(effects_in_flight(pending), ["loaded"])
    let answered_later = pending |> answer("loaded", Err("no such file"))
    assert_eq(model(answered_later).file, "failed: no such file")
    assert_eq(effects_in_flight(answered_later), [])
}

test "an effect nobody answered fails the test by name" {
    let attempt_result = attempt(() => drive(DRIVER_PROGRAM, { size: (480, 320) }) |> click("load"))
    assert(is_err(attempt_result))
    let message = match attempt_result { Err(error) => error, _ => "" }
    assert(str.contains(message, "no answer for the effect \"loaded\""))
}

test "what would leave the test is recorded, not done" {
    let session = drive(DRIVER_PROGRAM, { size: (480, 320) }) |> click("docs")
    let urls = filter(performed(session), (fx) => fx.fx == "open_url")
    assert_eq(map(urls, (fx) => fx.url), ["https://example.com/docs"])
}

test "closing a window sends its on_close" {
    let session = drive(DRIVER_PROGRAM, { size: (480, 320) }) |> close()
    assert_eq(windows(session), ["w"])
    let plain = map_set(DRIVER_PROGRAM, "view", (state) => window("w", { size: (200, 100) }, text("t", "bye")))
    let plain_session = drive(plain, { size: (200, 100) }) |> close()
    assert_eq(quit_code(plain_session), 0)
}

test "pixels are pinned, and a change is caught" {
    let small = map_set(DRIVER_PROGRAM, "view", (state) => window("w", { size: (220, 80) }, column({ pad: 12 }, [button("b", if state.said == () => "Hello" else => "Hello again", "hello")])))
    let session = drive(small, { size: (220, 80) })
    snapshot(session, "driver_button")
    // the same pixels pass
    snapshot(drive(small, { size: (220, 80) }), "driver_button")
    // different ones fail, and say where to look
    let attempt_result = attempt(() => snapshot(drive(small, { size: (220, 80) }) |> click("b"), "driver_button"))
    assert(is_err(attempt_result))
    assert(str.contains(show(attempt_result), "pixels differ"))
    let actual = fs.join(testing.snapshot_dir(), "driver_button.actual.png")
    assert(fs.exists(actual))
    // passing again clears what the failure left
    snapshot(drive(small, { size: (220, 80) }), "driver_button")
    assert(!fs.exists(actual))
}

test "a menu item's key is a chord with a modifier on a window-wide command" {
    let table = [command("next", "Next", "next", { keys: ["j", "down"], context: "row", menu: "Go" }),
                 command("find", "Find", "find", { keys: ["mod+f"], menu: "Go" }),
                 command("close", "Close", "close", { keys: ["escape"], menu: "Go" }),
                 command("go", "Go", "go", { keys: ["mod+enter"], context: "textarea", menu: "Go" })]
    let go = filter(menu_spec(table, "App", #{}), (menu) => menu.title == "Go")[0]
    let keys = map(go.items, (item) => item.keys)
    assert_eq(keys, [(), "mod+f", (), ()])
}

test "a window closed and opened again starts at the top: its scrollers are forgotten" {
    let lines = column({ key: "lines", gap: 4 }, map(range(0, 80), (i) => text("l" + to_string(i), "Line " + to_string(i))))
    let program = { name: "Scrolls",
        init: (arguments) => ({ second: true }, []),
        update: (state, message) => match message.tag { "toggle" => (map_set(state, "second", !state.second), []), other => (state, []) },
        view: (state) => [window("main", { title: "Main", size: (320, 240) }, button("toggle", "Toggle", "toggle"))] +
            (if state.second => [window("second", { title: "Second", size: (320, 240), on_close: "toggle" }, scroll("sc", lines, { height: "fill" }))] else => []) }
    let session = drive(program, { size: (320, 240) })
    let scrolled = scroll_by(session, "sc", 300)
    assert(scrolled.rt.scrolls.sc != ())
    let closed = close(scrolled, "second")
    assert_eq(windows(closed), ["main"])
    assert_eq(closed.rt.scrolls.sc, ())
    let reopened = click(closed, "toggle")
    assert_eq(windows(reopened), ["main", "second"])
    assert_eq(reopened.rt.scrolls.sc, ())
}

// declared above the test that calls it (a test calls only what is
// declared above it: compiled for the VM, a closure resolves its names
// where it is made)
fn tabs_with_scrolled_lines(state, lines) = tabs("t", ["One", "Two"], state.tab, "tab",
    if state.tab == 0 => scroll("sc0", lines, { height: "fill" }) else => text("two", "Two"), { name: "Tabs" })

test "a tab shown again is where it was left" {
    let lines = column({ key: "lines", gap: 4 }, map(range(0, 80), (i) => text("l" + to_string(i), "Line " + to_string(i))))
    let program = { name: "Tabs",
        init: (arguments) => ({ tab: 0 }, []),
        update: (state, message) => match message.tag { "tab" => (map_set(state, "tab", message.arg), []), other => (state, []) },
        view: (state) => [window("main", { title: "Main", size: (320, 240) },
            tabs_with_scrolled_lines(state, lines))] }
    let session = drive(program, { size: (320, 240) })
    let scrolled = scroll_by(session, "sc0", 300)
    let scrolled_to = scrolled.rt.scrolls.sc0
    assert(scrolled_to != () && scrolled_to > 0.0)
    let tab_shown_again = click(click(scrolled, "t:tab:1"), "t:tab:0")
    // the engine put it back: a turn up moves from there, not from the top
    let scrolled_up = scroll_by(tab_shown_again, "sc0", -50)
    assert_eq(scrolled_up.rt.scrolls.sc0, scrolled_to - 50.0)
}

test "a node moved out of a wrapper that goes keeps what it holds" {
    let program = { name: "Wrap",
        init: (arguments) => ({ wrapped: true }, []),
        update: (state, message) => match message.tag { "unwrap" => (map_set(state, "wrapped", false), []), other => (state, []) },
        view: (state) => {
            let table = column({ key: "table", width: 120 }, [text("label", "Calls")])
            [window("main", { title: "Main", size: (320, 240) }, column({ key: "body" }, [
                button("unwrap", "Unwrap", "unwrap"),
                if state.wrapped => row({ key: "wrap" }, [table, text("side", "Side")]) else => table]))]
        } }
    let session = drive(program, { size: (320, 240) })
    let unwrapped = click(session, "unwrap")
    let window_handle = gui_window(unwrapped)
    assert_eq(gui.read(window_handle, "node", "wrap"), ())
    assert(gui.read(window_handle, "node", "label") != ())
    assert_eq(text_of(unwrapped, "label"), "Calls")
}

test "two nodes with one key stop a test at once, saying where (they made the engine's tree a knot a click went round for ever)" {
    let duplicate_key_program = { init: (arguments) => (#{}, []), update: (state, message) => (state, []),
                 view: (state) => window("w", { size: (200, 100) }, column({ key: "c" }, [column({ key: "c" }, [button("b", "One", "go")])])) }
    match attempt(() => drive(duplicate_key_program)) {
        Ok(value) => assert(false),
        Err(error) => assert(str.contains(show(error), "two nodes have the key \"c\""))
    }
}

test "two nodes with one key in a running program: said once, kept once however many frames they stay" {
    let duplicate_key_program = { init: (arguments) => (#{}, []), update: (state, message) => (state, []),
                 view: (state) => window("w", { size: (200, 100) }, column({ key: "c" }, [column({ key: "c" }, [button("b", "One", "go")])])) }
    let mut runtime = boot_runtime(new_runtime(duplicate_key_program))
    for i in 0..5 { runtime = render_runtime_frame(map_set(runtime, "dirty", true)) }
    assert_eq(len(runtime.dup_keys), 1)
    assert_eq(len(filter(runtime.problems ?? [], (p) => str.contains(p, "two nodes have the key"))), 1)
}

test "a file watched is checked as often as the program asks (twice a second unless said)" {
    let program = #{ ...DRIVER_PROGRAM, "subscriptions": (state) => [watch_file("/tmp/a.ping", "load"), watch_file("/tmp/b.ping", "load", { ms: 50 }), watch_file("/tmp/c.ping", "load", { ms: 1 })], "handles": DRIVER_PROGRAM.handles }
    let session = drive(program, { unanswered: "pending" })
    let watch_effects = map(filter(map_values(session.rt.inflight), (r) => r.fx.watch != ()), (r) => r.fx)
    let interval_by_path = fold(watch_effects, #{}, (intervals, fx) => map_set(intervals, fx.watch, fx.ms))
    assert_eq(map_get(interval_by_path, "/tmp/a.ping"), 500)
    assert_eq(map_get(interval_by_path, "/tmp/b.ping"), 50)
    assert_eq(map_get(interval_by_path, "/tmp/c.ping"), 20)
}

test "an ⌥-click reaches the nearest node that hears one; a plain click does not" {
    let program = {
        name: "Alt",
        init: (arguments) => ({ alt: 0, pressed: 0 }, []),
        update: (state, message) => match message.tag {
            "alt" => (map_set(state, "alt", state.alt + 1), []),
            "press" => (map_set(state, "pressed", state.pressed + 1), []),
            _ => (state, [])
        },
        view: (state) => window("w", { title: "Alt", size: (320, 200) },
            column({ key: "card", pad: 12, gap: 8, on_alt_click: "alt" }, [
                text("label", "A card"),
                button("go", "Go", "press")])),
        handles: ["alt", "press"]
    }
    let session = drive(program, { size: (320, 200) })
    let plain_clicked = click(session, "label")
    assert_eq((model(plain_clicked).alt, model(plain_clicked).pressed), (0, 0))
    let alt_clicked = click(plain_clicked, "label", { alt: true })
    assert_eq(model(alt_clicked).alt, 1)
    // a control inside takes its press as well
    let alt_clicked_button = click(alt_clicked, "go", { alt: true })
    assert_eq((model(alt_clicked_button).alt, model(alt_clicked_button).pressed), (2, 1))
    // the modifiers let go after the click
    let clicked_button = click(alt_clicked_button, "go")
    assert_eq((model(clicked_button).alt, model(clicked_button).pressed), (2, 2))
    // a chord with ⌥ pressed before leaves no ⌥ on a drag after it
    let dragged_after_chord = drag(press(clicked_button, "alt+mod+9"), "label", "go")
    assert_eq(model(dragged_after_chord).alt, 2)
}

test "writes to a stream that never starts are kept at most WAITING_STREAM_WRITES_MAX" {
    let program = { init: (arguments) => (#{}, map(range(0, 300), (i) => write_stream("nowhere", to_string(i)))), update: (state, message) => (state, []),
                  view: (state) => window("w", { size: (200, 100) }, column({ key: "c" }, [button("b", "One", "go")])) }
    let session = drive(program, { unanswered: "pending" })
    assert_eq(len(session.rt.stream_wait), WAITING_STREAM_WRITES_MAX)
    assert_eq(session.rt.stream_wait[WAITING_STREAM_WRITES_MAX - 1].text, "299")
}

test "the mouse's back and forward buttons are the program's: it hears loom.history, and what is under the pointer is not pressed" {
    let program = { init: (arguments) => ({ went: [], pressed: 0 }, []),
        update: (state, message) => match message.tag {
            "loom.history" => (map_set(state, "went", state.went + [(message.arg, message.win)]), []),
            "go" => (map_set(state, "pressed", state.pressed + 1), []),
            _ => (state, [])
        },
        view: (state) => window("w", { size: (200, 100) }, column({ key: "c" }, [button("b", "One", "go")])), handles: ["go"], runtime_messages: true }
    let session = drive(program)
    let (x, y, width, height) = bounds(session, "b")
    let back = pointer_at(pointer_at(session, "down", x + width / 2.0, y + height / 2.0, "back"), "up", x + width / 2.0, y + height / 2.0, "back")
    assert_eq(model(back).went, [("back", "w")])
    let forward = pointer_at(pointer_at(back, "down", x + width / 2.0, y + height / 2.0, "forward"), "up", x + width / 2.0, y + height / 2.0, "forward")
    assert_eq(model(forward).went, [("back", "w"), ("forward", "w")])
    // the button under the pointer was never pressed; a left press still presses it
    assert_eq(model(forward).pressed, 0)
    assert_eq(model(click(forward, "b")).pressed, 1)
    // a program that asked for no runtime messages hears nothing
    let quiet = drive(#{ ...program, "runtime_messages": false })
    assert_eq(model(pointer_at(quiet, "down", x + width / 2.0, y + height / 2.0, "back")).went, [])
}

test "a session opened at a size says it to the program as a real window does (loom.resize), so it lays out for the window it has" {
    let program = { init: (arguments) => ({ sized: () }, []),
        update: (state, message) => if message.tag == "loom.resize" => (map_set(state, "sized", message.arg), []) else => (state, []),
        view: (state) => window("w", { size: (1180, 760) }, text("t", "hi")), handles: [], runtime_messages: true }
    let session = drive(program, { size: (720, 420) })
    assert_eq(model(session).sized, (720.0, 420.0))
    assert_eq(node(session, "t").bounds[2] <= 720.0, true)
}
