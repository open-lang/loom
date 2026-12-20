//! Headless and real windows on one path: the real
//! loop (lib/run.ol's, here over headless windows from a script) and the
//! test driver (lib/test.ol) given the same input reach the same model,
//! message for message, and the same frame. A divergence — the window's
//! first size said to one and not the other, a hover not followed after a
//! frame moved things, a focus, a caret kept in sight — is a test that
//! passes on behaviour a person never sees.
use lib.run { run }
use lib.view { window, column, row, text, button, input, scroll }
use lib.commands { command }
use lib.replay { read_recording }
use lib.record { frame_text }
use lib.engine { window_frame }
use lib.test { drive, pointer_at, press, type_text, model }

fn fresh_recording_path(name) = {
    let folder = fs.join(testing.snapshot_dir(), "..", ".recordings")
    let _d = fs.create_dir_all(folder)
    let path = fs.join(folder, name)
    if fs.exists(path) => { let _r = fs.remove_file(path) }
    path
}

fn perform_nothing(request, inbox, handles) = handles

fn said_by(message) = if message.tag == "loom.resize" => show(message.arg) else if message.over != () => show(message.over) else => show(message.arg)

// Every message the program hears, in order, with what it said: the
// window's sizes, the focus, the pointer coming and going over a group,
// a press that moves the group from under a still pointer, a field typed in.
let PARITY_PROGRAM = { name: "Parity",
    init: (args) => ({ log: [], big: false, text: "" }, []),
    update: (state, message) => {
        let logged = map_set(state, "log", state.log + [message.tag + " " + said_by(message)])
        if message.tag == "grow" => (map_set(logged, "big", !state.big), [])
        else if message.tag == "typed" => (map_set(logged, "text", message.arg), [])
        else => (logged, [])
    },
    view: (state) => window("w", { size: (520, 360), title: "Parity" }, column({ pad: 12, gap: 8 }, [
        button("grow", "Grow", "grow"),
        if state.big => text("tall", "Tall", { height: 120 }) else => (),
        column({ key: "zone", on_hover: "hov", height: 40 }, [text("z", "Hover here")]),
        scroll("sc", column({ gap: 0 }, [input("field", state.text, "typed", { name: "Field" }), text("pad", "below", { height: 400 })]), { height: 80 })
    ])),
    commands: [], handles: ["grow", "hov", "typed"], runtime_messages: true }

let WINDOW_SIZE = (400, 300)
// the pointer over the zone, then the button pressed (the zone moves down,
// from under the pointer), then text typed in the field
let ZONE_POINT = (60.0, 70.0)

fn pointer_over_zone(session) = {
    let hovering = pointer_at(session, "move", ZONE_POINT[0], ZONE_POINT[1])
    hovering
}

test "the real loop and the driver hear the same messages from the same input: the window's size, the focus, a hover followed after a frame" {
    // the driver
    let session = drive(PARITY_PROGRAM, { size: WINDOW_SIZE })
    let grow_x = 40.0
    let grow_y = 24.0
    let hovering = pointer_at(session, "move", ZONE_POINT[0], ZONE_POINT[1])
    let pressed = pointer_at(pointer_at(hovering, "down", grow_x, grow_y), "up", grow_x, grow_y)
    let driven = model(pressed)
    // the real loop, over headless windows, the same input from a script
    let recording_path = fresh_recording_path("parity.lmr")
    let pointer_move = (x, y) => { kind: "pointer", action: "move", x: x, y: y, wait: 0 }
    let script = [pointer_move(ZONE_POINT[0], ZONE_POINT[1]), { kind: "pointer", action: "click", x: grow_x, y: grow_y, wait: 0 }, { kind: "end" }]
    let exit_code = run(PARITY_PROGRAM, { headless: WINDOW_SIZE, script: script, record: recording_path, exit: false, max_ms: 10000, perform: perform_nothing })
    assert_eq(exit_code, 0)
    let recording = read_recording(recording_path)
    assert_eq(recording.end.model, show(driven), "the loop heard:\n" + recording.end.model + "\nthe driver:\n" + show(driven))
    assert_eq(recording.end.frames.w, frame_text(window_frame(pressed.rt, "w")))
}
