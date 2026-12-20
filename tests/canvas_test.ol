//! A canvas that pans and zooms: the wheel, a ⌘-wheel, a pinch, and the
//! keys move its viewport; a pointer over it says which shape it is
//! over; its focused shape is said by a stand-in over it; and what it
//! draws (clips, a transform, a gradient, text cut to a width, an
//! arrowhead) is pinned as pixels.
use lib.view { window, column, stack, canvas, text }
use lib.canvas { viewport, viewport_after_wheel, viewport_after_pinch, viewport_panned, viewport_push_operation, viewport_visible_plane, viewport_canvas_x, canvas_follow }
use lib.commands { command }
use lib.test { drive, model, find, a11y, press, click, wheel_at, pinch_at, pointer_at, snapshot, problems, focused, resize, gui_window, pixels, post }

let ZOOM_LIMITS = { axis: "x", min: 2.0, max: 80.0 }
let CANVAS_WIDTH = 400.0
let CANVAS_HEIGHT = 200.0

// Forty bars a row each, a day wide per unit of the plane: only those
// in view are drawn.
fn bars_in_view(shown_viewport) = {
    let (left, top, right, bottom) = viewport_visible_plane(shown_viewport, CANVAS_WIDTH, CANVAS_HEIGHT)
    let first_bar = max(0, to_int(left / 10.0) - 1)
    let last_bar = min(39, to_int(right / 10.0) + 1)
    if last_bar < first_bar => [] else => map(range(first_bar, last_bar + 1), (i) => { op: "rect", x: to_float(i) * 10.0, y: to_float(i % 6) * 30.0 + 6.0, w: 6.0, h: 20.0, radius: 4,
                                                          gradient: ["accent", "accent/40"], hit: "bar:" + to_string(i) })
}

fn new_canvas_program() = {
    init: (args) => ({ vp: viewport(0.0, 0.0, 10.0, 1.0), focus: 2, seen: [] }, []),
    update: (state, message) => match message.tag {
        "wheel" => (map_set(state, "vp", viewport_after_wheel(state.vp, message.arg, ZOOM_LIMITS)), []),
        "pinch" => (map_set(state, "vp", viewport_after_pinch(state.vp, message.arg, ZOOM_LIMITS)), []),
        "pan" => (map_set(state, "vp", viewport_panned(state.vp, message.arg, 0.0)), []),
        "pt" => (map_set(state, "seen", state.seen + [message.arg]), []),
        _ => (state, [])
    },
    commands: [command("left", "Pan Left", { tag: "pan", arg: 40.0 }, { keys: ["left"], context: "canvas" })],
    view: (state) => {
        let shown_viewport = state.vp
        let focused_bar = state.focus
        let focus_x = viewport_canvas_x(shown_viewport, to_float(focused_bar) * 10.0)
        window("w", { size: (440, 260) }, column({ pad: 20 }, [
            stack({ key: "st", width: CANVAS_WIDTH, height: CANVAS_HEIGHT }, [
                canvas("cv", [viewport_push_operation(shown_viewport, (0, 0, CANVAS_WIDTH, CANVAS_HEIGHT))] + bars_in_view(shown_viewport) + [{ op: "pop" }],
                    { label: "Bars", width: CANVAS_WIDTH, height: CANVAS_HEIGHT, focusable: true, active: "cv:f",
                       on_wheel: "wheel", on_pinch: "pinch", on_pointer: "pt" }),
                canvas_follow("cv:f", (focus_x, to_float(focused_bar % 6) * 30.0 + 6.0, 6.0 * shown_viewport.kx, 20.0), (CANVAS_WIDTH, CANVAS_HEIGHT), "Bar " + to_string(focused_bar), { description: "day " + to_string(focused_bar * 10) })
            ])]))
    }
}

test "the wheel pans, a command-wheel and a pinch zoom around the pointer, and only what shows is drawn" {
    let session = drive(new_canvas_program())
    let canvas_box = find(session, "cv").abs
    let drawn = (drawn_session) => len(find(drawn_session, "cv").gop.draw)
    // 400 px at 10 a unit: units 0..40, bars 0..4 (and one past)
    assert_eq(drawn(session), 2 + 6)
    let after_wheel = wheel_at(session, canvas_box[0] + 100.0, canvas_box[1] + 50.0, -200.0, 0.0)
    assert_eq(model(after_wheel).vp.x, 20.0)
    // a command-wheel up zooms in, around the pointer: the unit under it stays
    let under = model(after_wheel).vp.x + 100.0 / 10.0
    let after_zoom_in = wheel_at(after_wheel, canvas_box[0] + 100.0, canvas_box[1] + 50.0, 0.0, 60.0, { mod: true })
    let zoomed_viewport = model(after_zoom_in).vp
    assert(zoomed_viewport.kx > 10.0, "zoomed in")
    assert(math.abs(zoomed_viewport.x + 100.0 / zoomed_viewport.kx - under) < 0.0001, "the point under the pointer stays")
    assert_eq(zoomed_viewport.ky, 1.0)
    // a pinch out zooms out
    let after_pinch = pinch_at(after_zoom_in, canvas_box[0] + 200.0, canvas_box[1] + 50.0, -0.3)
    assert(model(after_pinch).vp.kx < zoomed_viewport.kx, "a pinch zooms out")
    // the keys, on the focused canvas
    let after_pan_key = after_pinch |> click("cv") |> press("left")
    assert_eq(focused(after_pan_key), "cv")
    assert(model(after_pan_key).vp.x < model(after_pinch).vp.x, "← pans")
    assert_eq(problems(after_pan_key), [])
}

test "the pointer says which shape it is over, and the focused shape is said where it is" {
    let session = drive(new_canvas_program())
    let canvas_box = find(session, "cv").abs
    // bar 2: units 20..26, at 10 px a unit: x 200..260; row 2: y 66..86
    let over_bar = pointer_at(session, "move", canvas_box[0] + 210.0, canvas_box[1] + 70.0)
    let seen = model(over_bar).seen
    assert_eq(seen[len(seen) - 1].hit, "bar:2")
    let past_bar = pointer_at(over_bar, "move", canvas_box[0] + 290.0, canvas_box[1] + 70.0)
    let seen_past_bar = model(past_bar).seen
    assert_eq(seen_past_bar[len(seen_past_bar) - 1].hit, ())
    // the stand-in sits over bar 2, takes no pointer, and is the canvas's active one
    let stand_in_box = find(session, "cv:f").abs
    assert_eq((stand_in_box[0] - canvas_box[0], stand_in_box[1] - canvas_box[1], stand_in_box[2], stand_in_box[3]), (200.0, 66.0, 60.0, 20.0))
    let canvas_node = filter(a11y(session), (n) => n.key == "cv")[0]
    assert_eq(canvas_node.active, "cv:f")
    // the stand-in and what places it are never under the pointer: the canvas is
    assert_eq(gui.read(gui_window(session), "hit", (canvas_box[0] + 210.0, canvas_box[1] + 70.0)), "cv")
    assert_eq(gui.read(gui_window(session), "hit", (canvas_box[0] + 20.0, canvas_box[1] + 150.0)), "cv")
    let stand_in_node = filter(a11y(session), (n) => n.key == "cv:f")[0]
    assert_eq((stand_in_node.name, stand_in_node.description), ("Bar 2", "day 20"))
}

test "a canvas's clips, transform, gradient, cut text, and arrowhead, as pixels" {
    let operations = [
        { op: "rect", x: 0, y: 0, w: 300, h: 120, fill: "surface" },
        { op: "push", clip: (60, 0, 240, 120), translate: (60, 0), scale: (12, 1) },
        { op: "rect", x: 1, y: 12, w: 9, h: 22, radius: 6, gradient: ["accent", "accent/30"], stroke: "accent", width: 1 },
        { op: "rect", x: 7, y: 48, w: 14, h: 22, radius: 6, fill: "danger/30", stroke: "danger", width: 1 },
        { op: "line", x1: 0, y1: 0, x2: 0, y2: 120, color: "warn", width: 2 },
        { op: "text", x: 1.5, y: 16, text: "OT-12 A summary far too long to fit", size: 12, max_w: 96, color: "on_accent" },
        { op: "pop" },
        { op: "line", x1: 180, y1: 23, x2: 180, y2: 59, color: "muted", width: 1.5 },
        { op: "line", x1: 180, y1: 59, x2: 138, y2: 59, color: "muted", width: 1.5 },
        { op: "path", points: [(138, 55), (146, 59), (138, 63)], close: true, fill: "muted" },
        { op: "text", x: 4, y: 90, text: "outside the clip", size: 12, color: "fg" }
    ]
    let program = { init: (args) => ((), []), update: (state, message) => (state, []),
               view: (state) => window("w", { size: (320, 140) }, column({ pad: 10 }, [canvas("pic", operations, { label: "A picture", width: 300, height: 120 })])) }
    snapshot(drive(program), "canvas_ops")
}

test "a canvas drawn through a viewport draws what a push and a pop round its operations draw, as the viewport moves and the theme changes" {
    // a hundred shapes in the plane's units, made once: the same list every frame
    let shapes = map(range(0, 100), (i) => { op: "rect", x: to_float(i % 10) * 30.0, y: to_float(i / 10) * 30.0, w: 20.0, h: 20.0, radius: 3, fill: if i % 2 == 0 => "accent" else => "#c2410c" })
        + [{ op: "line", x1: 0.0, y1: 150.0, x2: 300.0, y2: 150.0, color: "muted", width: 1.5 }, { op: "text", x: 10.0, y: 10.0, text: "plane", size: 12, color: "fg" }]
    let program_drawing = (draw) => { init: (args) => (viewport(0.0, 0.0, 1.0, 1.0), []), update: (shown_viewport, message) => (if message.tag == "to" => message.arg else => shown_viewport, []),
        view: (shown_viewport) => window("w", { size: (320, 240) }, column({ pad: 10 }, [draw(shown_viewport)])) }
    let through = program_drawing((shown_viewport) => canvas("plane", shapes, { label: "A plane", width: 300, height: 200, through: shown_viewport }))
    let by_hand = program_drawing((shown_viewport) => canvas("plane", [viewport_push_operation(shown_viewport)] + shapes + [{ op: "pop" }], { label: "A plane", width: 300, height: 200 }))
    for context in [{ dark: false }, { dark: true }] {
        let mut through_session = drive(through, { context: context })
        let mut by_hand_session = drive(by_hand, { context: context })
        assert(pixels(through_session) == pixels(by_hand_session), "as they open " + show(context))
        // panned, then zoomed about a point: the same list of shapes, another viewport
        for shown_viewport in [viewport(40.0, 25.0, 1.0, 1.0), viewport(40.0, 25.0, 2.5, 2.5), viewport(-30.0, 0.0, 0.4, 0.4)] {
            through_session = post(through_session, { tag: "to", arg: shown_viewport })
            by_hand_session = post(by_hand_session, { tag: "to", arg: shown_viewport })
            assert(pixels(through_session) == pixels(by_hand_session), show(shown_viewport) + " " + show(context))
        }
        assert_eq(problems(through_session), [])
    }
    // the light and the dark pictures differ: a theme's colours are taken again when it changes
    assert(pixels(drive(through, { context: { dark: false } })) != pixels(drive(through, { context: { dark: true } })))
}

test "a canvas that asks its size hears it when laid out, and again when it changes" {
    let program = { init: (args) => ([], []), update: (state, message) => (state + [message.arg], []),
               view: (state) => window("w", { size: (400, 300) }, column({ pad: 10, height: "fill" }, [
                   canvas("c", [], { label: "Sized", width: "fill", height: "fill", on_size: "size" })])) }
    let session = drive(program)
    assert_eq(model(session), [{ w: 380.0, h: 280.0 }])
    let after_resize = resize(session, 500, 300)
    assert_eq(model(after_resize), [{ w: 380.0, h: 280.0 }, { w: 480.0, h: 280.0 }])
    // a frame of the same size says nothing more
    let after_tab = press(after_resize, "tab")
    assert_eq(len(model(after_tab)), 2)
}

test "two windows showing a canvas of one key at two sizes each hear their own size once, with their window" {
    // each window shows what it has heard, so a size said lays both out again
    let window_with_canvas = (window_key, size, state) => window(window_key, { size: size }, column({ height: "fill" }, [
        text("heard", to_string(len(state))),
        canvas("c", [], { label: "Sized", width: "fill", height: "fill", on_size: "size" })]))
    let program = { init: (args) => ([], []), update: (state, message) => (state + [(message.win, message.arg)], []),
               view: (state) => [window_with_canvas("a", (400, 300), state), window_with_canvas("b", (600, 200), state)] }
    let session = drive(program)
    let heard_widths = map(model(session), (heard) => show((heard[0], heard[1].w)))
    assert_eq(sort(heard_widths), [show(("a", 400.0)), show(("b", 600.0))])
    // more frames say nothing more
    let after_frames = press(press(press(session, "tab"), "tab"), "tab")
    assert_eq(len(model(after_frames)), 2)
}

// Lines that scroll across together in a region that scrolls down.
let ACROSS = {
    name: "Across",
    init: (args) => ({ dx: 0.0 }, []),
    update: (state, message) => match message.tag { "line.wheel" => (map_set(state, "dx", state.dx + to_float(message.arg.dx)), []), _ => (state, []) },
    view: (state) => window("w", { size: (300, 200) }, column({ key: "col" }, map(range(0, 30), (i) =>
        canvas("line" + to_string(i), [{ op: "text", x: 4.0 - state.dx, y: 2.0, text: "a long line " + to_string(i), size: 12 }],
               { width: "fill", height: 20, decorative: true, on_wheel: "line.wheel", wheel_axis: "x" })))),
    handles: ["line.wheel"]
}

test "a canvas that hears the wheel across (wheel_axis x) takes only the sideways part; down is the region's" {
    let session = drive(ACROSS, { size: (300, 200) })
    let line_operation = find(session, "line3").gop
    if gui.platform().wheel_x == true => {
        assert_eq(line_operation.wheel_x, true)
        assert(line_operation.wheel != true)
        let canvas_box = find(session, "line3").abs
        let after_sideways = wheel_at(session, canvas_box[0] + 20.0, canvas_box[1] + 10.0, -30.0, 0.0)
        assert_eq(model(after_sideways).dx, -30.0)
        let after_down = wheel_at(after_sideways, canvas_box[0] + 20.0, canvas_box[1] + 10.0, 0.0, -40.0)
        assert_eq(model(after_down).dx, -30.0)
    } else => {
        // an engine without it: nothing asked of it
        assert(line_operation.wheel_x != true && line_operation.wheel != true)
    }
}
