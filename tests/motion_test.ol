//! Motion (SPEC §7, olang's gui/motion.rs): a node's `transition` rides
//! to the engine in its style and the engine moves it on the window's
//! clock, with no turn; layers come and go as the Mac's do (a popover
//! fades in, a dialog settles, each fades as it closes, drawn leaving
//! under nothing); a headless window is still unless the test asks
//! (`session_with_motion`), and reduced motion makes every transition instant.
use lib.view { window, column, row, text, popover, dialog, button, ENGINE_HAS_TRANSITIONS }
use lib.test { drive, model, settle, advance, set_model, set_context, gui_window, session_with_motion, motion_of, bounds, find, click }
use lib.invariants { invariants }

// The popover's background, "#2563eb", as a pixel reads it.
let POPOVER_BLUE = [37, 99, 235]

fn motion_program() = {
    init: (args) => ({ open: false, dlg: false, wide: false }, []),
    update: (state, message) => match message.tag {
        "open" => (map_set(state, "open", true), []),
        "close" => (map_set(state, "open", false), []),
        _ => (state, [])
    },
    view: (state) => window("w", { size: (480, 320) }, column({ key: "root", width: "fill", height: "fill", style: { bg: "#ffffff" }, pad: 20, gap: 12 }, [
        button("anchor", "Open", "open"),
        row({ key: "bar", width: if state.wide => 300 else => 100, height: 20, style: { bg: "#000000" },
               transition: { duration: 100, curve: "linear", animate: ["box"] } }, []),
        if state.open => popover("pop", "anchor", column({ key: "pc", pad: 12, width: 160, height: 60, style: { bg: "#2563eb" } }, [text("pt", "Popover")])) else => (),
        if state.dlg => dialog("dlg", "Settings", text("dt", "A dialog"), [button("ok", "OK", "close")]) else => ()
    ]))
}

// A pixel of the window's frame, `[r, g, b]`, at logical `(x, y)`.
fn pixel_at(session, x, y) = {
    let image = gui.read(gui_window(session), "rgba")
    let offset = (to_int(y) * image.width + to_int(x)) * 4
    let data = image.data
    [data[offset], data[offset + 1], data[offset + 2]]
}

test "a node's transition rides in its style" {
    let styled_row = row({ key: "r", style: { bg: "#000" }, transition: { duration: 120 } }, [])
    if ENGINE_HAS_TRANSITIONS => {
        assert_eq(styled_row.props.transition, ())
        assert_eq(styled_row.props.style.transition, { duration: 120 })
        assert_eq(styled_row.props.style.bg, "#000")
    } else => assert_eq(styled_row.props.style.transition, ())
}

test "a headless window is still unless the test asks" {
    let session = drive(motion_program(), { size: (480, 320) })
    let opened = settle(set_model(session, map_set(model(session), "open", true)))
    let (x, y, width, height) = bounds(opened, "pc")
    assert_eq(pixel_at(opened, x + 4.0, y + 4.0), POPOVER_BLUE, "the popover drawn at once")
    if ENGINE_HAS_TRANSITIONS => assert_eq(motion_of(opened).enabled, false)
}

test "with motion a popover fades in on the test's clock and fades out under nothing" {
    if ENGINE_HAS_TRANSITIONS => {
        let session = session_with_motion(drive(motion_program(), { size: (480, 320) }))
        assert_eq(motion_of(session).enabled, true)
        let opening = settle(set_model(session, map_set(model(session), "open", true)))
        let (x, y, width, height) = bounds(opening, "pc")
        let first_pixel = pixel_at(opening, x + 4.0, y + 4.0)
        assert(first_pixel[0] > 200, "it starts from nothing: " + show(first_pixel))
        assert(motion_of(opening).moving)
        let shown = advance(opening, 300)
        assert_eq(pixel_at(shown, x + 4.0, y + 4.0), POPOVER_BLUE)
        assert_eq(motion_of(shown).moving, false)
        // closed: drawn leaving a moment, found by nothing, then gone
        let closing = settle(set_model(shown, map_set(model(shown), "open", false)))
        assert_eq(find(closing, "pc"), ())
        assert_eq(motion_of(closing).leaving, 1)
        assert(pixel_at(closing, x + 4.0, y + 4.0)[0] < 120, "still showing as it starts to leave")
        let gone = advance(closing, 300)
        assert_eq(pixel_at(gone, x + 4.0, y + 4.0), [255, 255, 255])
        assert_eq(motion_of(gone).leaving, 0)
        assert_eq(invariants(gone), [])
    }
}

test "a box with a transition eases to its new width" {
    if ENGINE_HAS_TRANSITIONS => {
        let session = session_with_motion(drive(motion_program(), { size: (480, 320) }))
        let (x, y, width, height) = bounds(session, "bar")
        // drawn once as it was (a headless window draws when it is read)
        assert_eq(pixel_at(session, x + 50.0, y + 10.0), [0, 0, 0])
        let widening = settle(set_model(session, map_set(model(session), "wide", true)))
        // the program's box is the new one at once; drawn on its way there
        assert_eq(bounds(widening, "bar")[2], 300.0)
        assert_eq(pixel_at(widening, x + 200.0, y + 10.0), [255, 255, 255], "not there yet")
        let half_way = advance(widening, 50)
        assert_eq(pixel_at(half_way, x + 190.0, y + 10.0), [0, 0, 0], "half way: 200 wide")
        assert_eq(pixel_at(half_way, x + 210.0, y + 10.0), [255, 255, 255])
        let arrived = advance(half_way, 60)
        assert_eq(pixel_at(arrived, x + 290.0, y + 10.0), [0, 0, 0])
    }
}

test "reduced motion makes every transition instant" {
    if ENGINE_HAS_TRANSITIONS => {
        let session = session_with_motion(set_context(drive(motion_program(), { size: (480, 320) }), { reduce_motion: true }))
        let opened = settle(set_model(session, map_set(model(session), "open", true)))
        let (x, y, width, height) = bounds(opened, "pc")
        assert_eq(pixel_at(opened, x + 4.0, y + 4.0), POPOVER_BLUE)
        let closed = settle(set_model(opened, map_set(model(opened), "open", false)))
        assert_eq(pixel_at(closed, x + 4.0, y + 4.0), [255, 255, 255])
        assert_eq(motion_of(closed).moving, false)
    }
}

test "a dialog settles in and its backdrop fades with it" {
    if ENGINE_HAS_TRANSITIONS => {
        let session = session_with_motion(drive(motion_program(), { size: (480, 320) }))
        let corner_before = pixel_at(session, 2.0, 300.0)
        let opening = settle(set_model(session, map_set(model(session), "dlg", true)))
        // the backdrop darkens the corner over its fade
        let corner_at_start = pixel_at(opening, 2.0, 300.0)
        let shown = advance(opening, 400)
        let corner_after = pixel_at(shown, 2.0, 300.0)
        assert(corner_at_start[0] > corner_after[0] + 40 && corner_at_start[0] >= corner_before[0] - 2, "darker once it has come: " + show(corner_before) + ", " + show(corner_at_start) + " then " + show(corner_after))
        assert_eq(motion_of(shown).moving, false)
    }
}
