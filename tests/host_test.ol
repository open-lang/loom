//! What a host showing another program needs (an editor's live
//! preview): `run` handing the program it is given to a host instead of
//! running it (`run_capture`), a view laid out and drawn with no session
//! in a theme and at a size of its choosing (`paint_view`, `view_boxes`,
//! `boxes_text`), a session whose effects are performed (`drive`'s
//! `perform`), a message posted as `send` would (`post`), and a change to
//! a file heard by every watch of it (`file_changed`).
use lib.view { window, column, row, text, button }
use lib.run { run, run_capture }
use lib.paint { paint_view, view_boxes, boxes_text }
use lib.themes { signature_theme }
use lib.theme { theme }
use lib.effects { watch_file, read_file }
use lib.message { msg }
use lib.test { drive, model, post, file_changed, settle, advance }
use lib.perform { perform }

let COUNTER_VIEW = column({ key: "root", pad: 16, gap: 8 }, [
    text("count", "Count 3", { size: 16 }),
    row({ key: "acts", gap: 8 }, [button("inc", "Add one", "inc", { primary: true }), button("dec", "Take one", "dec")])])

test "run hands its program to a host that captures it, and runs nothing" {
    let _on = run_capture(true)
    let run_result = run({ name: "Taken", init: (arguments) => (0, []), update: (state, message) => (state, []), view: (state) => window("main", #{}, text("t", "x")) })
    let captured = run_capture(false)
    assert_eq(run_result, ())
    assert_eq(len(captured), 1)
    assert_eq(captured[0].name, "Taken")
    // captured once: the next capture starts empty
    let _again = run_capture(true)
    assert_eq(run_capture(false), [])
}

test "a view's boxes as laid out at a size, and as text an agent reads" {
    let boxes = view_boxes(COUNTER_VIEW, { width: 400, height: 200 })
    let count = first(filter(boxes, (b) => b.key == "count"))
    assert_eq(count.role, "text")
    assert_eq(count.text, "Count 3")
    assert_eq(count.box[0], 16.0)
    let inc = first(filter(boxes, (b) => b.key == "inc"))
    assert_eq(inc.role, "button")
    assert(inc.depth > count.depth)
    let boxes_as_text = boxes_text(boxes)
    assert(str.contains(boxes_as_text, "button \"inc\" @"))
    assert(str.contains(boxes_as_text, "\"Add one\""))
    // the root fills the width asked
    assert_eq(first(filter(boxes, (b) => b.key == "root")).box[2], 400.0)
}

test "a view painted in a signature theme's sets, at its size and scale, with no session" {
    let light = paint_view(COUNTER_VIEW, { over: signature_theme("kiln"), width: 300, height: 120, scale: 1.0 })
    let dark = paint_view(COUNTER_VIEW, { over: signature_theme("kiln"), width: 300, height: 120, scale: 1.0, dark: true })
    assert_eq(light.width, 300.0)
    assert(bytes.len(light.png) > 1000)
    assert(light.png != dark.png)
    let info = gui.image_info(light.png)
    assert_eq(unwrap(info).width, 300)
    // a whole token set given as it is
    let signal_theme = theme(signature_theme("signal"), { dark: true })
    assert(bytes.len(paint_view(COUNTER_VIEW, { theme: signal_theme, width: 200, height: 80, scale: 2.0 }).png) > 1000)
}

// A program that reads a file when told, and counts the changes to one.
fn file_program(path) = { name: "Files",
    init: (arguments) => ({ text: (), seen: 0 }, []),
    update: (state, message) => match message.tag {
        "load" => (state, [read_file("loaded", path)]),
        "loaded" => (map_set(state, "text", message.result), []),
        "changed" => (map_set(state, "seen", state.seen + 1), []),
        "also" => (map_set(state, "seen", state.seen + 10), []),
        _ => (state, [])
    },
    subscriptions: (state) => [watch_file(path, "changed"), watch_file(path, "also")],
    view: (state) => window("main", { size: (200, 100) }, text("t", show(state.text))) }

test "a session that performs its effects, a message posted as send would, a change heard by every watch" {
    let path = fs.join(os.temp_dir(), "loom-host-" + to_string(os.pid()) + ".txt")
    let _written = fs.write_file(path, "hello")
    let session = drive(file_program(path), { perform: perform })
    let posted = post(session, msg("load", ()))
    // the read is a real one, on its own thread: the session settles until it answers
    let mut settling = posted
    let mut waits = 0
    while model(settling).text == () && waits < 200 { settling = advance(settling, 10); waits = waits + 1 }
    assert_eq(model(settling).text, "hello")
    let _removed = fs.remove_file(path)
    // a test's own answers again: both watches of the file hear its change
    let changed = file_changed(drive(file_program(path), { unanswered: "pending" }), path)
    assert_eq(model(changed).seen, 11)
}
