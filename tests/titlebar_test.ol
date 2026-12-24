//! `kit_titlebar`: a unified title bar's row. The centre stays in the
//! middle of the window, the ends keep clear of the traffic lights, and a
//! press on the bar itself moves the window while its controls keep
//! theirs.
use lib.view { window, column, text, button }
use lib.kit { kit_titlebar, kit_segmented }
use lib.test { drive, find, gui_window }

let TITLEBAR_METRICS = { height: 32.0, left: 76.0 }

let BARRED_APP = {
    name: "Barred",
    init: (arguments) => (#{}, []),
    update: (model, message) => (model, []),
    view: (model) => window("main", { title: "Barred", size: (800, 300), titlebar: "unified" },
        column({ key: "c", width: "fill" }, [
            kit_titlebar("tb", TITLEBAR_METRICS, [text("tb:name", "hello-world")], kit_segmented("mode", ["Normal", "Writing", "Gaming"], 0, "mode.set"), [button("tb:go", "Go", "go")]),
            text("body", "The app")]))
}

test "the centre sits in the middle of the window, the ends clear of the lights" {
    let session = drive(BARRED_APP)
    let bar = find(session, "tb").abs
    assert_eq(bar[3], 32.0)
    let mode = find(session, "mode").abs
    let mode_middle = mode[0] + mode[2] / 2.0
    assert(abs(mode_middle - 400.0) < 1.0, "centred: " + show(mode))
    let name = find(session, "tb:name").abs
    assert(name[0] >= 76.0 + 12.0, "clear of the lights: " + show(name))
}

fn check_presses_on_the_bar() = {
    let session = drive(BARRED_APP)
    if gui.platform().window_titlebar != true => return ()
    let engine_window = gui_window(session)
    let mode = find(session, "mode:seg:1").abs
    let go = find(session, "tb:go").abs
    assert(gui.read(engine_window, "drags", (220.0, 16.0)) == true, "the bar: " + show(gui.read(engine_window, "hit", (220.0, 16.0))))
    assert_eq(gui.read(engine_window, "drags", (mode[0] + 4.0, mode[1] + 4.0)), false)
    assert_eq(gui.read(engine_window, "drags", (go[0] + 4.0, go[1] + 4.0)), false)
    // the label at the left is part of the bar
    let name = find(session, "tb:name").abs
    assert(gui.read(engine_window, "drags", (name[0] + 2.0, name[1] + 4.0)) == true, "the label: " + show(gui.read(engine_window, "hit", (name[0] + 2.0, name[1] + 4.0))))
    // below the bar, the window's content
    assert_eq(gui.read(engine_window, "drags", (300.0, 60.0)), false)
}

test "a press on the bar moves the window; on its controls it does not" {
    check_presses_on_the_bar()
}

test "a window with a tab bar: the row is the title strip, the tabs' room under it" {
    let app = map_set(BARRED_APP, "view", (model) => window("main", { title: "Barred", size: (800, 300), titlebar: "unified" },
        column({ key: "c", width: "fill" }, [
            kit_titlebar("tb", { height: 60.0, left: 76.0, strip: 32.0 }, [], kit_segmented("mode", ["Normal", "Writing"], 0, "mode.set"), []),
            text("body", "The app")])))
    let session = drive(app)
    assert_eq(find(session, "tb").abs[3], 32.0)
    let mode = find(session, "mode").abs
    assert(mode[1] + mode[3] <= 32.0, "the toggle in the strip: " + show(mode))
    assert(find(session, "body").abs[1] >= 60.0, "the content under the tabs")
}

test "full screen: no lights' room, the system's tab bar kept clear above the row, nothing moves the window" {
    let bars = [{ height: 28.0, left: 0.0, strip: 0.0, full: true }, { height: 0.0, left: 0.0, strip: 0.0, full: true }]
    for bar in bars {
        let app = map_set(BARRED_APP, "view", (model) => window("main", { title: "Barred", size: (800, 300), titlebar: "unified" },
            column({ key: "c", width: "fill" }, [
                kit_titlebar("tb", bar, [text("tb:name", "hello-world")], kit_segmented("mode", ["Normal", "Writing"], 0, "mode.set"), []),
                text("body", "The app")])))
        let session = drive(app)
        let row = find(session, "tb").abs
        assert_eq(row[1], bar.height, "under the tab bar: " + show(row))
        assert_eq(row[3], 36.0)
        assert(find(session, "tb:name").abs[0] <= 24.0, "no room kept for lights that are gone")
        assert(find(session, "body").abs[1] >= bar.height + 36.0)
    }
}

test "an engine that says the whole bar as the strip: the row is the Mac's strip, the tabs under it" {
    let app = map_set(BARRED_APP, "view", (model) => window("main", { title: "Barred", size: (800, 300), titlebar: "unified" },
        column({ key: "c", width: "fill" }, [
            kit_titlebar("tb", { height: 68.0, left: 69.0, strip: 68.0 }, [], kit_segmented("mode", ["Normal", "Writing"], 0, "mode.set"), []),
            text("body", "The app")])))
    let session = drive(app)
    assert_eq(find(session, "tb").abs[3], 32.0)
    assert(find(session, "body").abs[1] >= 68.0)
}
