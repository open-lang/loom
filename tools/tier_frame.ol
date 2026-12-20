// tools/tier_frame.ol — the frame path runs on the bytecode tier: a real
// turn (the runtime's frame, the program's view, the layout) driven
// headless with the terminal face loaded beside the engine (as every
// program that runs both faces has it), sampled by the profiler; any of
// those functions seen on the tree-walker fails.
//
//   olang tools/tier_frame.ol [turns]
//
// `olang check --tier` compiles each function by its name; the frame path
// is reached through values (the program's `view`, a name Heddle defines
// too), which compile by identity, and that route once gave up on a
// function whose helpers it could not all compile at once — every frame
// then ran interpreted, its model converted at the boundary, with every
// static check still green.
use examples.table.app { PROGRAM }
use lib.test { drive, click, press }

let TURNS = if len(os.args()) > 1 => to_int(os.args()[1]) else => 400
// The frame path: what a turn runs every frame.
let FRAME_PATH_FUNCTIONS = ["run_runtime_turn", "render_runtime_frame", "render_settled_frame", "view", "layout", "layout_page_flat", "patch_of"]
// A function's samples on the tree-walker, at most this share of its own.
let TREE_WALKER_SLACK = 0.02

let started = drive(PROGRAM, { size: (720, 520) }) |> click("orders:body:2")
// warm: what compiles on first sight compiles here, outside the sample
let mut session = started
for i in range(0, 20) { session = press(session, if i % 2 == 0 => "down" else => "up") }
unwrap(runtime.profile_start(100))
for i in range(0, TURNS) { session = press(session, if (i / 50) % 2 == 0 => "down" else => "up") }
let profile_report = unwrap(runtime.profile_stop())
let rows = filter(profile_report.rows, (r) => contains(FRAME_PATH_FUNCTIONS, r.function))
let mut interpreted_functions = []
for name in FRAME_PATH_FUNCTIONS {
    let function_rows = filter(rows, (r) => r.function == name)
    let total_samples = fold(function_rows, 0, (a, r) => a + r.samples)
    let walked_samples = fold(filter(function_rows, (r) => r.tier == "interp"), 0, (a, r) => a + r.samples)
    println(name + ": " + to_string(total_samples) + " samples, " + to_string(walked_samples) + " on the tree-walker")
    if total_samples > 0 && to_float(walked_samples) > TREE_WALKER_SLACK * to_float(total_samples) => { interpreted_functions = interpreted_functions + [name] }
}
if len(rows) == 0 => {
    println("no samples landed in the frame path — the profile measured nothing")
    os.exit(1)
}
if len(interpreted_functions) > 0 => {
    println("on the tree-walker: " + join(interpreted_functions, ", ") + " (OLANG_DEBUG_HOF=1 says what a function value declined)")
    os.exit(1)
}
println("the frame path is on the bytecode tier")
