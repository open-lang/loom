//! The application's own: what the Finder asks it to open (`loom.open`),
//! a tab bar's + (`loom.new_tab`), the window a message came from (`win`),
//! and windows that share a tab bar (`tabbing`, `tab_of`, `window_tab`).
use lib.view { window, column, text, button }
use lib.effects { window_tab }
use lib.test { drive, click, model, settle, performed, open_paths, open_urls, new_tab_pressed, windows, quit_requested, quit_code }
use lib.commands { command }
use lib.run { window_options_for_engine, context_menu_mode }

let DOCUMENTS_PROGRAM = {
    name: "Docs",
    runtime_messages: true,
    init: (args) => ({ opened: [], urls: [], tabs: 0, wins: [], docs: ["a"] }, []),
    update: (state, message) => match message.tag {
        "loom.open" => (map_set(state, "opened", state.opened + message.arg), []),
        "loom.urls" => (map_set(state, "urls", state.urls + message.arg), []),
        "loom.new_tab" => (#{ ...state, "tabs": state.tabs + 1, "docs": state.docs + ["d" + to_string(len(state.docs))] }, []),
        "hit" => (map_set(state, "wins", state.wins + [message.win]), []),
        "merge" => (state, [window_tab("a", "merge")]),
        _ => (state, [])
    },
    view: (state) => map(state.docs, (document) => window(document, { title: document, size: (240, 120), tabbing: "docs", tab_of: if document == "a" => () else => "a" },
        column({ key: document + ":c", pad: 12 }, [text(document + ":t", document), button(document + ":b", "Hit", "hit"), button(document + ":m", "Merge", "merge")])))
}

test "what the Finder asks the application to open arrives as loom.open, a tab bar's + as loom.new_tab" {
    let started = drive(DOCUMENTS_PROGRAM)
    let after_open = open_paths(started, ["/tmp/one.ol", "/tmp/folder"])
    assert_eq(model(after_open).opened, ["/tmp/one.ol", "/tmp/folder"])
    let after_new_tab = new_tab_pressed(after_open)
    assert_eq(model(after_new_tab).tabs, 1)
    // the new document's window opens as the first's tab
    assert_eq(windows(after_new_tab), ["a", "d1"])
}

test "URLs in a scheme the application declares arrive as loom.urls, unchecked" {
    let after_urls = open_urls(drive(DOCUMENTS_PROGRAM), ["docs://open?path=/tmp/one.ol", "docs://x"])
    assert_eq(model(after_urls).urls, ["docs://open?path=/tmp/one.ol", "docs://x"])
    assert_eq(model(after_urls).opened, [])
}

test "a message a window's input made says which window" {
    let with_two_windows = new_tab_pressed(drive(DOCUMENTS_PROGRAM))
    let after_first_click = click(with_two_windows, "a:b")
    assert_eq(model(after_first_click).wins, ["a"])
    let after_second_click = click(map_set(after_first_click, "front", "d1"), "d1:b")
    assert_eq(model(after_second_click).wins, ["a", "d1"])
}

test "window_tab asks the window's tab bar: merge, next, previous, detach, bar" {
    let after_merge = click(drive(DOCUMENTS_PROGRAM), "a:m")
    let window_operations = filter(performed(after_merge), (fx) => fx.fx == "window_op")
    assert_eq(len(window_operations), 1)
    assert_eq(window_operations[0].op, "tab")
    assert_eq(window_operations[0].tab, "merge")
}

test "an engine that cannot tab windows gets no tab options: a newer Loom opens its windows on an older olang" {
    let options = { title: "a", size: (200, 100), tabbing: "docs", tab_of: "main" }
    assert_eq(window_options_for_engine(options, { os: "macos" }), { title: "a", size: (200, 100) })
    assert_eq(window_options_for_engine(options, { window_tabs: true }), options)
    // and every option Loom passes is one an engine either knows or is asked about
    let headless_window = gui.headless(window_options_for_engine({ title: "a", size: (20, 20), tabbing: "docs" }, #{}))
    gui.close(headless_window)
}

test "a context menu is the platform's only where the engine says it has one" {
    assert_eq(context_menu_mode({ os: "macos" }, ()), "drawn")
    assert_eq(context_menu_mode({ context_menu: true }, ()), "native")
    assert_eq(context_menu_mode({ context_menu: true }, (400, 300)), "state")
}

test "a quit from outside sends what ⌘Q sends: the program's own quit, else Loom's" {
    // the program binds ⌘Q to its own quit, which saves before it ends
    let saver_program = {
        name: "Saver",
        init: (args) => ({ saved: false }, []),
        commands: [command("quit", "Quit Saver", "app.quit", { keys: ["mod+q"], menu: "app" })],
        update: (state, message) => match message.tag {
            "app.quit" => (map_set(state, "saved", true), [{ fx: "quit", code: 0 }]),
            _ => (state, [])
        },
        view: (state) => window("main", { title: "Saver", size: (200, 100) }, column({ key: "c" }, [text("t", "saver")]))
    }
    let after_logout_quit = quit_requested(drive(saver_program), "logout")
    assert_eq(model(after_logout_quit).saved, true)
    assert_eq(quit_code(after_logout_quit), 0)
    // no ⌘Q of its own: Loom's quit
    let after_plain_quit = quit_requested(drive(DOCUMENTS_PROGRAM))
    assert_eq(quit_code(after_plain_quit), 0)
}
