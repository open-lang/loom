// tools/bench.ol — the layout budget (SPEC §14): a 2,000-node view laid
// out from scratch in under 4 ms; a typical update's layout in under 1 ms.
//
//   olang tools/bench.ol [rounds]
use lib.view { window, column, row, text, button, list_view }
use lib.layout { layout, layout_ctx }
use lib.diff { frame_patch_of }
use lib.theme { theme }

// The view measured: its rows, and the room it is laid out in.
let BENCH_ROWS = 500
let LAYOUT_WIDTH = 1000
let LAYOUT_HEIGHT = 30000

let rounds = if len(os.args()) > 1 => to_int(os.args()[1]) else => 20

fn rows_view(row_count, changed_row) = column({ pad: 16, gap: 4 }, map(range(0, row_count), (row_index) =>
    row({ key: "r" + to_string(row_index), gap: 8, align: "center" }, [
        text("a" + to_string(row_index), "Row " + to_string(row_index), { width: 120 }),
        text("b" + to_string(row_index), if row_index == changed_row => "changed" else => "value " + to_string(row_index * 7), { width: "fill" }),
        button("c" + to_string(row_index), "Open", "open:" + to_string(row_index))
    ])))

fn median(samples) = sort(samples)[len(samples) / 2]

// A measure slowed on purpose (LOOM_GATE_SLOW=<measure>:<ms>, tools/gate.ol):
// busy that long inside its timed region, to prove the gate fails on it.
fn layout_bench_slowdown_ms(measure) = {
    let setting = unwrap_or(os.get_env("LOOM_GATE_SLOW"), "")
    let parts = str.split(setting, ":")
    if len(parts) == 2 && parts[0] == measure => unwrap_or(str.parse_float(parts[1]), 0.0) else => 0.0
}

fn stay_busy_in_layout_bench(busy_ms) = {
    if busy_ms > 0.0 => {
        let until = time.monotonic() + busy_ms
        while time.monotonic() < until { let _k = 0 }
    }
    ()
}

let slow_scratch = layout_bench_slowdown_ms("layout_scratch_ms")
let slow_update = layout_bench_slowdown_ms("layout_update_ms")

let app_theme = theme()
let plain_view = rows_view(BENCH_ROWS, -1)
let changed_view = rows_view(BENCH_ROWS, 250)
// warm the engine's text cache and the tier
let warm_frame = layout(plain_view, LAYOUT_WIDTH, LAYOUT_HEIGHT, layout_ctx(app_theme))
let node_count = len(warm_frame.nodes)
let mut scratch_times = []
let mut update_times = []
let mut diff_times = []
for r in range(0, rounds) {
    let started_at = time.monotonic()
    let scratch_frame = layout(plain_view, LAYOUT_WIDTH, LAYOUT_HEIGHT, layout_ctx(app_theme))
    stay_busy_in_layout_bench(slow_scratch)
    let laid_out_at = time.monotonic()
    // the same view with one row changed, given the first frame's memo
    let updated_frame = layout(changed_view, LAYOUT_WIDTH, LAYOUT_HEIGHT, layout_ctx(app_theme, #{}, scratch_frame.memo))
    stay_busy_in_layout_bench(slow_update)
    let updated_at = time.monotonic()
    let (first_patch, first_ops) = frame_patch_of(#{}, scratch_frame)
    let (update_patch, update_ops) = frame_patch_of(first_ops, updated_frame)
    let diffed_at = time.monotonic()
    scratch_times = scratch_times + [laid_out_at - started_at]
    update_times = update_times + [updated_at - laid_out_at]
    diff_times = diff_times + [diffed_at - updated_at]
    assert_eq(len(update_patch), 1)
}
println("nodes laid out:            " + to_string(node_count))
println("layout from scratch (ms):  " + to_string(median(scratch_times)) + "   budget 4")
println("layout after an update:    " + to_string(median(update_times)) + "   budget 1 (incremental)")
println("diff, both frames (ms):    " + to_string(median(diff_times)))

// The shape changed: a row came at the top of the 500 (the rows after it
// keep their keys, and move down a row), laid out from the frame before.
let grown_view = column({ pad: 16, gap: 4 }, [row({ key: "top", gap: 8 }, [text("top:a", "A row came", { width: 120 })])] + column_children(plain_view))
fn column_children(column_node) = column_node.children
let mut row_came_times = []
for r in range(0, rounds) {
    let scratch_frame = layout(plain_view, LAYOUT_WIDTH, LAYOUT_HEIGHT, layout_ctx(app_theme))
    let started_at = time.monotonic()
    let _f3 = layout(grown_view, LAYOUT_WIDTH, LAYOUT_HEIGHT, layout_ctx(app_theme, #{}, scratch_frame.memo))
    row_came_times = row_came_times + [time.monotonic() - started_at]
}
println("layout after a row came:   " + to_string(median(row_came_times)))

// A list of 5,000 rows scrolled three rows a frame: the rows still in view
// moved among their siblings alone, and are not sent again.
let items = map(range(0, 5000), (i) => "item " + to_string(i))
let list_page = column(#{}, [list_view("l", items, 0, "sel", { height: 700 })])
let scrolled_frames = map(range(0, 40), (f) => layout(list_page, 600, 720, layout_ctx(app_theme, #{}, #{}, { l: to_float(f * 96) })))
let mut list_diff_times = []
let mut operations_sent = 0
let mut list_ops = #{}
for frame in scrolled_frames {
    let started_at = time.monotonic()
    let (patch, next_ops) = frame_patch_of(list_ops, frame)
    list_diff_times = list_diff_times + [time.monotonic() - started_at]
    operations_sent = operations_sent + len(patch)
    list_ops = next_ops
}
println("diff, a list scrolled:     " + to_string(median(list_diff_times)) + "   (" + to_string(operations_sent) + " operations in 40 frames)")
