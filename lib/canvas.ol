//! canvas — what a canvas that pans and zooms needs beside its drawing:
//! a viewport over a plane (pure; it lives in the program's model), how
//! the wheel and a pinch move it, the `push` operation that draws the
//! plane through it, and a stand-in that says a shape on the canvas to
//! assistive output.
//!
//! A canvas is drawn immediately: each frame the program lists what is
//! visible (`viewport_visible_plane`) and the engine draws only that. Geometry under
//! `viewport_push_operation(vp)` is in the plane's units; text keeps its size and a stroke
//! its width, so a timeline's days can zoom while its labels stay
//! readable.
//!
//!     canvas("tl", [viewport_push_operation(vp, (0, 0, w, h))] + bars + [#{ "op": "pop" }], #{
//!         "label": "Timeline", "width": "fill", "height": "fill", "focusable": true,
//!         "on_wheel": "tl.wheel", "on_pinch": "tl.pinch", "on_pointer": "tl.pointer" })
//!
//!     "tl.wheel": (m, x) => (map_set(m, "vp", viewport_after_wheel(map_get(m, "vp"), x.arg, ZOOM)), [])
//!
//! A canvas is opaque to a screen reader. Say its focused shape with
//! `canvas_follow`, an element over the shape that draws nothing and
//! takes no pointer, and give the canvas `active: <its key>`: assistive
//! output then says that element as the canvas's focus, where the shape
//! is. Give the same rows as a table too (a `table_view`), for reading
//! them all.

use lib.view { column, row }

// The fewest and the most pixels a unit of the plane may take when a
// zoom gives no `min` or `max`.
let VIEWPORT_SMALLEST_SCALE = 0.000001
let VIEWPORT_LARGEST_SCALE = 1000000.0
// The least and the most one wheel event may zoom by.
let WHEEL_SMALLEST_ZOOM = 0.5
let WHEEL_LARGEST_ZOOM = 2.0
// The least and the most one pinch event's `delta` may be.
let PINCH_SMALLEST_DELTA = -0.5
let PINCH_LARGEST_DELTA = 1.0
// The props a stand-in takes from its caller only when they are given.
let FOLLOW_OPTIONAL_PROPS = ["description", "actions"]

/// A view of a plane: the plane's `x` and `y` at the canvas's top left,
/// and the pixels a unit takes across (`scale_x`, kept as `kx`) and down
/// (`scale_y`, kept as `ky`).
share fn viewport(x = 0.0, y = 0.0, scale_x = 1.0, scale_y = 1.0) = { x: to_float(x), y: to_float(y), kx: to_float(scale_x), ky: to_float(scale_y) }

/// Where the plane's `x` shows, in the canvas's pixels.
share fn viewport_canvas_x(plane_viewport, plane_x) = (to_float(plane_x) - plane_viewport.x) * plane_viewport.kx
/// Where the plane's `y` shows, in the canvas's pixels.
share fn viewport_canvas_y(plane_viewport, plane_y) = (to_float(plane_y) - plane_viewport.y) * plane_viewport.ky
/// The plane's `x` at the canvas's pixel `pixel_x`.
share fn viewport_plane_x(plane_viewport, pixel_x) = plane_viewport.x + to_float(pixel_x) / plane_viewport.kx
/// The plane's `y` at the canvas's pixel `pixel_y`.
share fn viewport_plane_y(plane_viewport, pixel_y) = plane_viewport.y + to_float(pixel_y) / plane_viewport.ky

/// What of the plane a canvas `width × height` shows: `(x0, y0, x1, y1)`.
share fn viewport_visible_plane(plane_viewport, width, height) = (plane_viewport.x, plane_viewport.y, viewport_plane_x(plane_viewport, width), viewport_plane_y(plane_viewport, height))

/// The viewport moved by `(delta_x, delta_y)` pixels: the plane follows the
/// fingers (a positive `delta_x` shows what is to the left).
share fn viewport_panned(plane_viewport, delta_x, delta_y) = plane_viewport |> map_set("x", plane_viewport.x - to_float(delta_x) / plane_viewport.kx)
                                  |> map_set("y", plane_viewport.y - to_float(delta_y) / plane_viewport.ky)

/// The viewport zoomed by `factor` around the canvas's pixel `(pixel_x, pixel_y)`,
/// which stays over the same point of the plane. `options`: `axis` (`"x"`,
/// `"y"`, or `"both"`, the default), `min` and `max` (the pixels a unit
/// may take).
share fn viewport_zoomed(plane_viewport, factor, pixel_x, pixel_y, options = #{}) = {
    let axis = options.axis ?? "both"
    let smallest_scale = to_float(options.min ?? VIEWPORT_SMALLEST_SCALE)
    let largest_scale = to_float(options.max ?? VIEWPORT_LARGEST_SCALE)
    let zoom = to_float(factor)
    let kx = plane_viewport.kx
    let ky = plane_viewport.ky
    let zoomed_kx = if axis == "y" => kx else => clamp(kx * zoom, smallest_scale, largest_scale)
    let zoomed_ky = if axis == "x" => ky else => clamp(ky * zoom, smallest_scale, largest_scale)
    // the point under (pixel_x, pixel_y) stays there
    let plane_x = viewport_plane_x(plane_viewport, pixel_x)
    let plane_y = viewport_plane_y(plane_viewport, pixel_y)
    { x: plane_x - to_float(pixel_x) / zoomed_kx, y: plane_y - to_float(pixel_y) / zoomed_ky, kx: zoomed_kx, ky: zoomed_ky }
}

/// The rate a wheel zooms at: `exp(dy · rate)` a turn.
share let VIEWPORT_WHEEL_ZOOM_RATE = 0.006

/// The viewport after a wheel (a canvas's `on_wheel` argument): with ⌘
/// or ctrl held (or a pinch a canvas without `on_pinch` hears) it zooms
/// around the pointer; with shift a mouse's wheel pans across; else it
/// pans both ways, as a trackpad's two fingers move. `options` as
/// `viewport_zoomed`'s.
share fn viewport_after_wheel(plane_viewport, wheel_argument, options = #{}) = {
    let dx = to_float(wheel_argument.dx ?? 0.0)
    let dy = to_float(wheel_argument.dy ?? 0.0)
    if wheel_argument.mod == true || wheel_argument.ctrl == true => {
        let zoom = clamp(math.exp(dy * VIEWPORT_WHEEL_ZOOM_RATE), WHEEL_SMALLEST_ZOOM, WHEEL_LARGEST_ZOOM)
        viewport_zoomed(plane_viewport, zoom, wheel_argument.x ?? 0.0, wheel_argument.y ?? 0.0, options)
    }
    else if wheel_argument.shift == true && dx == 0.0 => viewport_panned(plane_viewport, dy, 0.0)
    else => viewport_panned(plane_viewport, dx, dy)
}

/// The viewport after a pinch (a canvas's `on_pinch` argument): zoomed by
/// `1 + delta` around the pointer. `options` as `viewport_zoomed`'s.
share fn viewport_after_pinch(plane_viewport, pinch_argument, options = #{}) = {
    let delta = clamp(to_float(pinch_argument.delta ?? 0.0), PINCH_SMALLEST_DELTA, PINCH_LARGEST_DELTA)
    viewport_zoomed(plane_viewport, 1.0 + delta, pinch_argument.x ?? 0.0, pinch_argument.y ?? 0.0, options)
}

/// The operation that draws the plane through `plane_viewport` (close it with
/// `#{ "op": "pop" }`), clipped to `clip` (`(x, y, w, h)` in the canvas's
/// pixels) when given.
share fn viewport_push_operation(plane_viewport, clip = ()) = {
    let kx = plane_viewport.kx
    let ky = plane_viewport.ky
    let push = { op: "push", translate: (0.0 - plane_viewport.x * kx, 0.0 - plane_viewport.y * ky), scale: (kx, ky) }
    if clip == () => push else => map_set(push, "clip", clip)
}

/// A shape on a canvas said to assistive output: an element `key` over
/// `box` (`(x, y, w, h)` in the canvas's pixels, kept inside `size`, the
/// canvas's `(w, h)`), named `name`, that draws nothing and takes no
/// pointer. Put it in a `stack` over the canvas (the canvas first) and
/// give the canvas `active: key`. `props`: `role` (`"button"` unless
/// given), `description`, `actions` (its assistive actions).
share fn canvas_follow(key, box, size, name, props = #{}) = {
    let (box_x, box_y, box_width, box_height) = box
    let (canvas_width, canvas_height) = size
    let x = clamp(to_float(box_x), 0.0, max(0.0, to_float(canvas_width) - 1.0))
    let y = clamp(to_float(box_y), 0.0, max(0.0, to_float(canvas_height) - 1.0))
    let width = max(1.0, min(to_float(box_width) - max(0.0, x - to_float(box_x)), to_float(canvas_width) - x))
    let height = max(1.0, min(to_float(box_height) - max(0.0, y - to_float(box_y)), to_float(canvas_height) - y))
    let fixed_props = { key: key, width: width, height: height, name: name, inert: true, a11y_role: props.role ?? "button" }
    let element_props = fold(FOLLOW_OPTIONAL_PROPS, fixed_props, (props_so_far, optional) =>
        if map_get(props, optional) == () => props_so_far else => map_set(props_so_far, optional, map_get(props, optional)))
    column({ key: key + ":at", width: "fill", height: "fill", inert: true, pad: (y, 0, 0, x) }, [row(element_props, [])])
}

test "a viewport pans with the fingers and zooms around the pointer" {
    let vp = viewport(100.0, 0.0, 10.0, 1.0)
    assert_eq(viewport_canvas_x(vp, 105.0), 50.0)
    let p = viewport_panned(vp, 30.0, -12.0)
    assert_eq(p.x, 97.0)
    assert_eq(p.y, 12.0)
    // the day under the pointer stays under it
    let z = viewport_zoomed(vp, 2.0, 50.0, 0.0, { axis: "x" })
    assert_eq(z.kx, 20.0)
    assert_eq(z.ky, 1.0)
    assert_eq(viewport_plane_x(z, 50.0), 105.0)
    // bounded
    assert_eq(viewport_zoomed(vp, 1000.0, 0.0, 0.0, { max: 40.0 }).kx, 40.0)
    let (x0, y0, x1, y1) = viewport_visible_plane(vp, 200.0, 50.0)
    assert_eq((x0, x1, y1), (100.0, 120.0, 50.0))
}

test "a wheel pans, a command-wheel and a pinch zoom" {
    let vp = viewport(0.0, 0.0, 10.0, 1.0)
    assert_eq(viewport_after_wheel(vp, { dx: -20.0, dy: 0.0 }).x, 2.0)
    assert_eq(viewport_after_wheel(vp, { dx: 0.0, dy: -20.0, shift: true }).x, 2.0)
    assert(viewport_after_wheel(vp, { dx: 0.0, dy: 40.0, mod: true, x: 0.0, y: 0.0 }).kx > 10.0, "up zooms in")
    assert(viewport_after_pinch(vp, { delta: -0.2, x: 0.0, y: 0.0 }).kx < 10.0, "a pinch in zooms out")
    assert_eq(viewport_push_operation(vp, (0, 0, 10, 10)), { op: "push", translate: (-0.0, -0.0), scale: (10.0, 1.0), clip: (0, 0, 10, 10) })
}

test "a stand-in stays inside its canvas" {
    let n = canvas_follow("f", (-20.0, 10.0, 60.0, 20.0), (300.0, 100.0), "OT-1", { description: "3 to 9 Oct" })
    let inner = n.children[0]
    assert_eq(inner.props.width, 40.0)
    assert_eq(n.props.pad, (10.0, 0, 0, 0.0))
    assert_eq(inner.props.description, "3 to 9 Oct")
}
