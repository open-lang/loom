// tools/bench_table.ol — the scroll target (SPEC §14): a 1,000,000-row
// table scrolled by the wheel holds the display's refresh rate (a frame
// in under 16 ms at 60 Hz, 8 ms at 120), its memory flat.
//
//   olang tools/bench_table.ol [frames]
//
// Each frame is one turn of the runtime as the wheel makes it: the
// engine's `scrolled` event, the program's view, the layout of the rows
// in view, and the patch — everything but the GPU's draw.
use examples.table.app { PROGRAM }
use lib.engine { new_runtime, boot_runtime, run_runtime_turn, drain_runtime_outputs }

// A brisk wheel: this many px a frame, three screens a second at 60 Hz.
let WHEEL_STEP = 96.0
// A row of the table, in px.
let ROW_HEIGHT = 32.0

let frames = if len(os.args()) > 1 => to_int(os.args()[1]) else => 240

fn median(samples) = sort(samples)[len(samples) / 2]
fn worst(samples) = sort(samples)[len(samples) - 1]

// A measure slowed on purpose (LOOM_GATE_SLOW=scroll_frame_ms:<ms>,
// tools/gate.ol): busy that long inside each frame, to prove the gate
// fails on it.
fn table_bench_slowdown_ms() = {
    let setting = unwrap_or(os.get_env("LOOM_GATE_SLOW"), "")
    let parts = str.split(setting, ":")
    if len(parts) == 2 && parts[0] == "scroll_frame_ms" => unwrap_or(str.parse_float(parts[1]), 0.0) else => 0.0
}
let slowdown_ms = table_bench_slowdown_ms()

let mut loom_runtime = boot_runtime(new_runtime(PROGRAM, #{}))
loom_runtime = drain_runtime_outputs(loom_runtime).rt
let resize_event = { kind: "resize", width: 720.0, height: 520.0, scale: 2.0, window: 1 }
loom_runtime = drain_runtime_outputs(run_runtime_turn(loom_runtime, [{ src: "input", window: "main", event: resize_event }])).rt
let heap_before = runtime.memory().heap
let mut frame_times = []
let mut scroll_y = 0.0
for f in range(0, frames) {
    scroll_y = scroll_y + WHEEL_STEP
    let scroll_event = { kind: "scrolled", key: "orders:body", x: 0.0, y: scroll_y, window: 1 }
    let started_at = time.monotonic()
    loom_runtime = run_runtime_turn(loom_runtime, [{ src: "input", window: "main", event: scroll_event }])
    let drained = drain_runtime_outputs(loom_runtime)
    loom_runtime = drained.rt
    if slowdown_ms > 0.0 => {
        let until = time.monotonic() + slowdown_ms
        while time.monotonic() < until { let _k = 0 }
    }
    frame_times = frame_times + [time.monotonic() - started_at]
}
let heap_after = runtime.memory().heap
println("frames:                 " + to_string(frames) + " (scrolled " + to_string(to_int(scroll_y / ROW_HEIGHT)) + " rows)")
println("frame, median (ms):     " + to_string(median(frame_times)) + "   target 16 (60 Hz), 8 (120 Hz)")
println("frame, worst (ms):      " + to_string(worst(frame_times)))
println("heap growth (KB):       " + to_string((heap_after - heap_before) / 1024))
