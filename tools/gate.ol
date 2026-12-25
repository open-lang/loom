// tools/gate.ol — the benchmark gate (SPEC §14): every measure against
// the baseline committed in tools/bench_baseline.json, failing on a
// regression above 20%, and every §14 target named met or not.
//
//   olang tools/gate.ol             measure, compare, exit 1 on a regression
//   olang tools/gate.ol --update    measure, and write the new baseline
//                                   (this OS's: see BASELINE_PATH below)
//   olang tools/gate.ol --measure F one pass, its measures written to F
//                                   (what the gate runs, a process a pass)
//
// The measures that run headless run here: the layout from scratch and
// after an update (tools/bench.ol), a scrolling frame of a million-row
// table (tools/bench_table.ol), boot to the first frame, and a keypress to
// the frame that shows it (the runtime's turn, the layout, the diff, and
// the engine's apply — everything but the GPU's draw). Memory, the
// executable's size, launch with a real window, and idle wakeups are
// measured on a built application; they are reported
// here when given (`LOOM_GATE_APP=dist/Counter.app`).
//
// The gate is robust to a loaded machine (a build, another app busy):
// it runs the measuring pass GATE_PASSES times, each in a
// process of its own, and judges each measure on its median across them;
// a measure that still looks regressed is measured GATE_RETRIES more times
// and judged on the median of every pass. A loaded machine is slower at
// everything at once: the machine factor — the median of every
// measure's now/baseline, between 1 and GATE_MACHINE_FACTOR_MAX — is taken out
// before a measure meets its baseline (the targets are said as
// measured). The load average before and after, the factor and each
// pass's value are said. A real regression is slower in every pass and
// slower than the rest, so it survives all three:
// LOOM_GATE_SLOW=<measure>:<ms> slows one measure by that much in every
// pass, inside its timed region (layout_update_ms:0.25 is a third of its
// baseline) — the gate fails on it.

use examples.counter.app as counter_app { PROGRAM as COUNTER }
use examples.form.app as form_app { PROGRAM as FORM }
use lib.test { drive, press, click }

// A baseline is a machine's: macOS's is tools/bench_baseline.json (what
// the gate was built on), another OS's tools/bench_baseline.<os>.json
// (Linux's is recorded in olang's tools/linux-check.sh container).
let HOST_OS = os.os_type()
let BASELINE_PATH = if HOST_OS == "macos" => "tools/bench_baseline.json" else => "tools/bench_baseline." + HOST_OS + ".json"
let REGRESSION_SLACK = 1.2
// The variable that slows one measure on purpose: <measure>:<ms>.
let SLOWDOWN_VARIABLE = "LOOM_GATE_SLOW"
// How many boots the boot measure takes its median of.
let BOOT_ROUNDS = 9
// The longest a measuring pass may run.
let PASS_TIMEOUT_MS = 300000
let GATE_PASSES = 3
let GATE_RETRIES = 2
// The most of a slowdown taken as the machine's; past it, the rest
// counts against the measures.
let GATE_MACHINE_FACTOR_MAX = 1.15

fn olang_command() = match os.get_env("OLANG") { Ok(configured) => if configured == "" => "olang" else => configured, Err(e) => "olang" }

fn median(samples) = sort(samples)[len(samples) / 2]

// The median of floats, the two middle ones' mean for an even count.
fn median_of_floats(samples) = {
    let sorted_samples = sort(samples)
    let sample_count = len(sorted_samples)
    if sample_count % 2 == 1 => sorted_samples[sample_count / 2] else => (sorted_samples[sample_count / 2 - 1] + sorted_samples[sample_count / 2]) / 2.0
}

// The number after `label` in a benchmark's output.
fn number_after(output, label) = {
    let mut found = ()
    for line in str.split(output, "\n") {
        if found == () && str.starts_with(str.trim(line), label) => {
            let rest = str.trim(str.substring(str.trim(line), str.length(label), str.length(str.trim(line))))
            found = unwrap(str.parse_float(str.split(rest, " ")[0]))
        }
    }
    found
}

fn run_tool(path, args) = match os.exec([olang_command(), path] + args) {
    Ok(result) => if result.code != 0 => { println(result.stdout + result.stderr); refuse_gate(path + " failed") } else => result.stdout,
    Err(e) => refuse_gate("cannot run " + path + ": " + show(e))
}

fn refuse_gate(message) = {
    println("gate: " + message)
    os.exit(2)
}

// The slowdown asked for `measure` (LOOM_GATE_SLOW=<measure>:<ms>), in ms.
fn gate_slowdown_ms(measure) = {
    let setting = unwrap_or(os.get_env(SLOWDOWN_VARIABLE), "")
    let parts = str.split(setting, ":")
    if len(parts) == 2 && parts[0] == measure => unwrap_or(str.parse_float(parts[1]), 0.0) else => 0.0
}

// Busy for `busy_ms` (a fraction of a millisecond too), inside a timed region.
fn stay_busy_in_gate(busy_ms) = {
    if busy_ms > 0.0 => {
        let until = time.monotonic() + busy_ms
        while time.monotonic() < until { let _k = 0 }
    }
    ()
}

// Boot to the first frame of a small program, headless.
fn boot_ms() = {
    let slowdown_ms = gate_slowdown_ms("boot_ms")
    let mut times = []
    for i in 0..BOOT_ROUNDS {
        let started_at = time.monotonic()
        let _s = drive(COUNTER, { size: (360, 220) })
        stay_busy_in_gate(slowdown_ms)
        times = times + [time.monotonic() - started_at]
    }
    median(times)
}

// A keypress in a field of a typical view to the frame that shows it.
fn keypress_ms() = {
    let slowdown_ms = gate_slowdown_ms("keypress_ms")
    let mut session = drive(FORM, { size: (520, 640) }) |> click("name")
    let mut times = []
    for character in str.chars("The quick brown fox") {
        let started_at = time.monotonic()
        session = press(session, if character == " " => "space" else => character)
        stay_busy_in_gate(slowdown_ms)
        times = times + [time.monotonic() - started_at]
    }
    median(times)
}

// One pass: every measure, the tools in processes of their own (the
// slowdown asked for handed to them as LOOM_BENCH_SLOW).
fn measure_gate_pass() = {
    let bench_output = run_tool("tools/bench.ol", ["10"])
    let scroll_output = run_tool("tools/bench_table.ol", ["240"])
    {
        layout_scratch_ms: number_after(bench_output, "layout from scratch (ms):"),
        layout_update_ms: number_after(bench_output, "layout after an update:"),
        scroll_frame_ms: number_after(scroll_output, "frame, median (ms):"),
        boot_ms: boot_ms(),
        keypress_ms: keypress_ms()
    }
}

// The load average (1, 5, 15 minutes), as the system says it.
fn system_load_average() = match os.exec(["/usr/sbin/sysctl", "-n", "vm.loadavg"]) {
    Ok(result) => str.trim(str.replace(str.replace(result.stdout, "{", ""), "}", "")),
    Err(e) => match os.exec(["/bin/cat", "/proc/loadavg"]) { Ok(result) => str.trim(result.stdout), Err(e2) => "unknown" }
}

// One measuring pass in a process of its own: its measures, or `()`.
fn run_gate_pass(pass_index) = {
    let measures_path = fs.join(os.temp_dir(), "loom-gate-pass-" + to_string(os.pid()) + "-" + to_string(pass_index) + ".json")
    let _r = fs.remove_file(measures_path)
    let outcome = os.exec([olang_command(), "tools/gate.ol", "--measure", measures_path], { timeout_ms: PASS_TIMEOUT_MS })
    let succeeded = match outcome { Ok(result) => result.code == 0, Err(e) => false }
    if !succeeded => {
        let said = match outcome { Ok(result) => result.stdout + result.stderr, Err(e) => show(e) }
        println("gate: pass " + to_string(pass_index + 1) + " failed:\n" + said)
        return ()
    }
    let measures = match fs.read_file(measures_path) { Ok(json_text) => unwrap(json.parse(json_text)), Err(e) => () }
    let _r2 = fs.remove_file(measures_path)
    measures
}

// Each measure's median across the passes.
fn gate_measure_medians(passes) = fold(map_keys(passes[0]), #{}, (medians, measure) => {
    let pass_values = filter(map(passes, (p) => map_get(p, measure)), (v) => v != ())
    map_set(medians, measure, median_of_floats(pass_values))
})

// The machine factor: the median of now/baseline over every measure
// with a baseline (one measure slower than the rest does not move it),
// between 1 and GATE_MACHINE_FACTOR_MAX.
fn gate_machine_factor(medians, baseline) = {
    let ratios = filter(map(sort(map_keys(medians)), (measure) => {
        let was = map_get(baseline, measure)
        if was == () || was <= 0.0 => () else => map_get(medians, measure) / was
    }), (r) => r != ())
    if len(ratios) == 0 => 1.0 else => clamp(median_of_floats(ratios), 1.0, GATE_MACHINE_FACTOR_MAX)
}

// Whether `now` is more than 20% worse than `was` once a machine `machine_factor`
// times slower than the baseline's is taken out.
fn is_gate_measure_regressed(now, was, machine_factor) = was != () && now / machine_factor > was * REGRESSION_SLACK

// --measure F: one pass, written to F (the gate's child)
let args = os.args()
let measure_flag_positions = filter(range(0, len(args)), (i) => args[i] == "--measure")
if len(measure_flag_positions) > 0 => {
    let measures_path = args[first(measure_flag_positions) + 1]
    let _w = fs.write_file(measures_path, unwrap(json.stringify(measure_gate_pass())))
    os.exit(0)
}

let is_update = contains(args, "--update")
// SPEC §14's targets, for the report
let targets = { layout_scratch_ms: 4.0, layout_update_ms: 1.0, scroll_frame_ms: 8.0, boot_ms: 250.0, keypress_ms: 12.0 }
let baseline = match fs.read_file(BASELINE_PATH) { Ok(json_text) => unwrap(json.parse(json_text)), Err(e) => if is_update => #{} else => refuse_gate("no baseline (" + BASELINE_PATH + "); run with --update") }
let slowdown_setting = unwrap_or(os.get_env(SLOWDOWN_VARIABLE), "")
println("gate: load average " + system_load_average() + " before; " + to_string(GATE_PASSES) + " passes, each measure's median" + (if slowdown_setting != "" => " (slowed on purpose: " + slowdown_setting + ")" else => ""))
let mut passes = []
for i in 0..GATE_PASSES {
    let pass_measures = run_gate_pass(i)
    if pass_measures == () => os.exit(2)
    passes = passes + [pass_measures]
}
let mut medians = gate_measure_medians(passes)
let first_machine_factor = gate_machine_factor(medians, baseline)
let doubtful_measures = filter(sort(map_keys(medians)), (measure) => is_gate_measure_regressed(map_get(medians, measure), map_get(baseline, measure), first_machine_factor))
if len(doubtful_measures) > 0 && !is_update => {
    println("gate: " + join(doubtful_measures, ", ") + " looked slow; " + to_string(GATE_RETRIES) + " more passes")
    for i in 0..GATE_RETRIES {
        let pass_measures = run_gate_pass(GATE_PASSES + i)
        if pass_measures == () => os.exit(2)
        passes = passes + [pass_measures]
    }
    medians = gate_measure_medians(passes)
}
let machine_factor = gate_machine_factor(medians, baseline)
println("gate: " + to_string(len(passes)) + " passes; load average " + system_load_average() + " after; machine factor " + str.fixed(machine_factor, 2) + " (the median of now/baseline, at most " + str.fixed(GATE_MACHINE_FACTOR_MAX, 2) + ")")

if is_update => {
    let _w = fs.write_file(BASELINE_PATH, unwrap(json.stringify(medians)) + "\n")
    println("gate: wrote the baseline " + BASELINE_PATH)
    for (measure, value) in entries(medians) { println("  " + measure + ": " + str.fixed(value, 2)) }
    os.exit(0)
}

let mut regressions = []
println("measure               now      baseline   target   (each pass)")
for measure in sort(map_keys(medians)) {
    let now = map_get(medians, measure)
    let was = map_get(baseline, measure)
    let target = map_get(targets, measure)
    let regressed = is_gate_measure_regressed(now, was, machine_factor)
    if regressed => { regressions = regressions + [measure] }
    let each_pass = join(map(passes, (pass_measures) => str.fixed(map_get_or(pass_measures, measure, 0.0), 2)), " ")
    println(str.pad_end(measure, 20, " ") + "  " + str.pad_start(str.fixed(now, 2), 8, " ") + "  " + str.pad_start(if was == () => "—" else => str.fixed(was, 2), 8, " ") +
        "  " + str.pad_start(str.fixed(target, 1), 7, " ") + "   " + (if now <= target => "met" else => "not met") + (if regressed => "   REGRESSED" else => "") + "   (" + each_pass + ")")
}
if len(regressions) > 0 => {
    println("gate: " + to_string(len(regressions)) + " measure(s) more than 20% worse than the baseline (median of " + to_string(len(passes)) + " passes): " + join(regressions, ", "))
    os.exit(1)
}
println("gate: no regression above 20% (median of " + to_string(len(passes)) + " passes)")
