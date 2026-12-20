//! hud — Loom's performance overlay (`LOOM_DEBUG=hud`; ⌃⌥⌘H hides and
//! shows it): a layer the engine adds over each window, drawn by Loom
//! with no part in the program's view. Its numbers are lib/debug.ol's:
//! the last frames' times by phase (the update, the view, the layout, the
//! patch — the rest of the turn: the frame's pass and the diff — and the
//! engine's apply), the memo's entries kept and built, the slowest memo
//! builds, the nodes laid out and the process's heap; with an engine that
//! says them (`gui.read(_, "render")`), the share of the window the last
//! frames drew and the renderer's texture memory.
//!
//! The graph is the last 120 frames, a bar each, its phases stacked, under
//! a line at 16.7 ms (a 60 Hz frame) and one at 8.3 (120 Hz).

use lib.debug { debug_hud_state, debug_last_frame, debug_milliseconds_reading, key_or_tag_to_text }

let HUD_WIDTH = 300.0
let HUD_HEIGHT = 186.0
let HUD_PADDING = 12.0
// the overlay's distance from the window's top and right edges
let HUD_MARGIN = 12.0
// the frames the graph holds, a bar each
let HUD_GRAPH_FRAMES = 120
let HUD_GRAPH_FRAMES_AS_FLOAT = 120.0
// the graph spans at least this many ms: a 60 Hz frame at two thirds of it
let HUD_LEAST_GRAPH_SPAN_MS = 25.0
// a line across the graph at each refresh rate's frame time (ms)
let HUD_REFRESH_LINES = [(16.7, "60 Hz"), (8.3, "120 Hz")]
let BYTES_PER_MEGABYTE = 1048576.0
// a phase's colour: update, view, layout, patch, present
let HUD_PHASE_COLOURS = ["muted", "accent", "syn_type", "warn", "syn_keyword"]
let HUD_PHASE_NAMES = ["update", "view", "layout", "patch", "present"]

fn hud_percentile(values, fraction) = {
    if len(values) == 0 => return 0.0
    let sorted_values = sort(values)
    sorted_values[min(len(sorted_values) - 1, to_int(to_float(len(sorted_values)) * fraction))]
}

fn bytes_to_megabytes_text(bytes) = to_string(math.round(to_float(bytes) / BYTES_PER_MEGABYTE)) + " MB"

fn hud_text_op(x, y, content, size, color, max_w = ()) = { op: "text", x: x, y: y, text: content, size: size, color: color, max_w: max_w }

/// The overlay's canvas operations for its numbers: `frames` (each
/// `[update, view, layout, patch, present]` ms), `last` (the last frame's
/// `#{ hits, misses, builds, nodes }`), `heap` (bytes) and `render`
/// (`#{ drawn, unchanged, textures }` since the last overlay, or `()`).
share fn hud_canvas_ops(frames, last, heap, render = ()) = {
    let graph_left = HUD_PADDING
    let graph_width = HUD_WIDTH - 2.0 * HUD_PADDING
    let graph_top = 34.0
    let graph_height = 52.0
    // the scale: a 60 Hz frame at two thirds of the graph, more when a frame was longer
    let totals = map(frames, (frame) => fold(frame, 0.0, (total, phase_ms) => total + phase_ms))
    let graph_span_ms = max(HUD_LEAST_GRAPH_SPAN_MS, fold(totals, 0.0, (longest, total) => max(longest, total)))
    let pixels_per_ms = graph_height / graph_span_ms
    let frame_count = len(frames)
    let bar_width = graph_width / HUD_GRAPH_FRAMES_AS_FLOAT
    let mut ops = [{ op: "rect", x: 0, y: 0, w: HUD_WIDTH, h: HUD_HEIGHT, radius: 8, fill: "raised", stroke: "hairline", width: 1 }]
    let last_total = if frame_count == 0 => 0.0 else => totals[frame_count - 1]
    ops = ops + [hud_text_op(graph_left, 10.0, "frame " + debug_milliseconds_reading(last_total), 12, "fg"),
                 hud_text_op(HUD_WIDTH - HUD_PADDING, 10.0, "p50 " + debug_milliseconds_reading(hud_percentile(totals, 0.5)) + " · p99 " + debug_milliseconds_reading(hud_percentile(totals, 0.99)), 11, "muted")
                     |> map_set("align", "end")]
    for (ms, label) in HUD_REFRESH_LINES {
        let y = graph_top + graph_height - ms * pixels_per_ms
        if y > graph_top => { ops = ops + [{ op: "line", x1: graph_left, y1: y, x2: graph_left + graph_width, y2: y, color: "hairline", width: 1 }] }
    }
    for (frame_index, frame) in enumerate(frames) {
        let x = graph_left + to_float(HUD_GRAPH_FRAMES - frame_count + frame_index) * bar_width
        let mut y = graph_top + graph_height
        for (phase, phase_ms) in enumerate(frame) {
            let bar_height = to_float(phase_ms) * pixels_per_ms
            if bar_height >= 0.5 => {
                ops = ops + [{ op: "rect", x: x, y: y - bar_height, w: max(1.0, bar_width - 0.5), h: bar_height, fill: HUD_PHASE_COLOURS[phase] }]
            }
            y = y - bar_height
        }
    }
    // the legend: each phase and its share of the last frame
    let last_frame = if frame_count == 0 => [0.0, 0.0, 0.0, 0.0, 0.0] else => frames[frame_count - 1]
    let legend_width = graph_width / 5.0
    for (phase, name) in enumerate(HUD_PHASE_NAMES) {
        let legend_x = graph_left + to_float(phase) * legend_width
        ops = ops + [{ op: "rect", x: legend_x, y: graph_top + graph_height + 11.0, w: 7, h: 7, radius: 2, fill: HUD_PHASE_COLOURS[phase] },
                     hud_text_op(legend_x + 11.0, graph_top + graph_height + 8.0, name, 10, "muted"),
                     hud_text_op(legend_x + 11.0, graph_top + graph_height + 21.0, debug_milliseconds_reading(last_frame[phase]), 11, "fg")]
    }
    let hits = last.hits ?? 0
    let built = last.misses ?? 0
    let lookups = hits + built
    let rate = if lookups == 0 => "—" else => to_string(math.round(100.0 * to_float(hits) / to_float(lookups))) + "%"
    ops = ops + [hud_text_op(graph_left, graph_top + graph_height + 42.0, "memo " + rate + " kept (" + to_string(hits) + "/" + to_string(lookups) + ") · " + to_string(last.nodes ?? 0) + " nodes · " + bytes_to_megabytes_text(heap), 11, "fg", graph_width)]
    // the slowest memo builds of the last frame
    let slow = take(col.sort_by(last.builds ?? [], (build) => 0.0 - to_float(build[1])), 3)
    let said = if len(slow) == 0 => "no memo built" else => "slowest: " + join(map(slow, (build) => key_or_tag_to_text(build[0]) + " " + debug_milliseconds_reading(build[1])), " · ")
    ops = ops + [hud_text_op(graph_left, graph_top + graph_height + 60.0, said, 11, "muted", graph_width), hud_text_op(graph_left, graph_top + graph_height + 78.0, "⌃⌥⌘H hides" + hud_render_counters_text(render), 10, "subtle", graph_width)]
    ops
}

// The engine's render counters when the overlay was last drawn.
let HUD_LAST_RENDER_COUNTERS = cell.new(())

/// The renderer since the overlay was last drawn: the share of the window's
/// pixels it drew, the frames it left as they were, its texture bytes.
/// `()` on an engine that does not say (an older olang).
fn hud_render_counters_since() = {
    let now = match attempt(() => gui.read((), "render")) { Ok(v) => v, Err(e) => () }
    if now == () => return ()
    let was = cell.get(HUD_LAST_RENDER_COUNTERS) ?? now
    cell.set(HUD_LAST_RENDER_COUNTERS, now)
    let shown = now.pixels_shown - was.pixels_shown
    { drawn: if shown <= 0 => () else => to_float(now.pixels_drawn - was.pixels_drawn) / to_float(shown),
       unchanged: now.frames_unchanged - was.frames_unchanged, textures: now.texture_bytes }
}

fn hud_render_counters_text(render) = if render == () => "" else =>
    " · drew " + (if render.drawn == () => "—" else => to_string(math.round(100.0 * render.drawn)) + "%") + " · " + to_string(render.unchanged) + " unchanged · GPU " + bytes_to_megabytes_text(render.textures)

/// The overlay over a window `window_width` wide, while it shows: a layer for the
/// engine's frame (lib/engine.ol adds it under LOOM_DEBUG=hud), `[]`
/// while hidden.
share fn hud_layer(window_key, window_width) = {
    let hud = debug_hud_state()
    if hud.shown != true => return []
    let heap = unwrap_or(attempt(() => runtime.memory().heap), 0)
    let ops = hud_canvas_ops(hud.frames, debug_last_frame(), heap, hud_render_counters_since())
    let x = max(0.0, to_float(window_width) - HUD_WIDTH - HUD_MARGIN)
    [{ role: "overlay", key: "loom:hud", props: { x: x, y: HUD_MARGIN, width: HUD_WIDTH, height: HUD_HEIGHT },
        children: [{ role: "canvas", key: "loom:hud:c", props: { ops: ops, label: "Loom's frame times", width: HUD_WIDTH, height: HUD_HEIGHT }, children: [] }] }]
}
