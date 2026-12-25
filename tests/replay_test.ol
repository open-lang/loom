//! Record and replay: the real loop (lib/run.ol) runs a session against
//! headless windows from a script and records it; the replay reaches the
//! same model after every turn and the same frames at the end.
use examples.counter.app as counter_app { PROGRAM as COUNTER }
use examples.workspace.app as workspace_app { PROGRAM as WORKSPACE }
use lib.run { run }
use lib.view { window, scroll, column, row, text }
use lib.test { drive, bounds }
use lib.replay { read_recording, replay_file, verify_recording, replay_test_source }

// The longest a scripted run may take before the loop gives up.
let RUN_MAX_MS = 10000

fn fresh_recording_path(name) = {
    let folder = fs.join(testing.snapshot_dir(), "..", ".recordings")
    let _d = fs.create_dir_all(folder)
    let path = fs.join(folder, name)
    if fs.exists(path) => { let _r = fs.remove_file(path) }
    path
}

// A press and release at the middle of `node_key` as laid out at `size`.
fn tap_at_key(program, size, node_key) = {
    let (x, y, width, height) = bounds(drive(program, { size: size, unanswered: "pending" }), node_key)
    [{ kind: "pointer", action: "down", x: x + width / 2.0, y: y + height / 2.0 }, { kind: "pointer", action: "up", x: x + width / 2.0, y: y + height / 2.0 }]
}

fn key_press(key_name, typed_text = ()) = { kind: "key", key: key_name, text: typed_text }

fn perform_nothing(request, inbox, handles) = handles

test "a recorded session replays to the same model and frames" {
    let recording_path = fresh_recording_path("counter.lmr")
    let script = tap_at_key(COUNTER, (360, 220), "inc") + tap_at_key(COUNTER, (360, 220), "inc") + [key_press("=", "="), key_press("-", "-"), { kind: "close", wait: 80 }]
    let exit_code = run(COUNTER, { headless: (360, 220), script: script, record: recording_path, exit: false, max_ms: RUN_MAX_MS, perform: perform_nothing })
    assert_eq(exit_code, 0)
    let recording = read_recording(recording_path)
    assert_eq(recording.header.module, "examples.counter.app")
    assert(len(recording.turns) >= 4)
    assert_eq(recording.end.model, "2")
    assert_eq(verify_recording(COUNTER, recording_path), Ok("2"))
}

test "timers, tabs, and a drag replay as they ran" {
    let recording_path = fresh_recording_path("workspace.lmr")
    let size = (760, 480)
    let built = #{ ...WORKSPACE, "init": (args) => ({ ratio: 0.3, file: 0, tab: 1, log: ["build started"], building: false }, []), "name": "Workspace" }
    let script = tap_at_key(WORKSPACE, size, "tabs:tab:1") + tap_at_key(built, size, "build") + [{ kind: "pointer", action: "move", x: 400.0, y: 300.0, wait: 700 }] +
        tap_at_key(built, size, "stop") +
        [{ kind: "pointer", action: "down", x: 236.0, y: 240.0 }, { kind: "pointer", action: "move", x: 300.0, y: 240.0 }, { kind: "pointer", action: "up", x: 300.0, y: 240.0 }, { kind: "close", wait: 80 }]
    let exit_code = run(WORKSPACE, { headless: size, script: script, record: recording_path, exit: false, max_ms: RUN_MAX_MS, perform: perform_nothing })
    assert_eq(exit_code, 0)
    let end_model = read_recording(recording_path).end.model
    // the build ran long enough to log, and the divider moved
    assert(str.contains(end_model, "compiled"))
    assert(!str.contains(end_model, "\"ratio\": 0.3,"))
    assert(is_ok(verify_recording(WORKSPACE, recording_path)))
}

test "a program that changed is caught at the turn it differs" {
    let recording_path = fresh_recording_path("counter_changed.lmr")
    let script = tap_at_key(COUNTER, (360, 220), "inc") + [key_press("=", "="), { kind: "close", wait: 80 }]
    let _c = run(COUNTER, { headless: (360, 220), script: script, record: recording_path, exit: false, max_ms: RUN_MAX_MS, perform: perform_nothing })
    let doubled = map_set(COUNTER, "update", (state, message) => (if message.tag == "inc" => state + 2 else => state, []))
    let verdict = verify_recording(doubled, recording_path)
    assert(is_err(verdict))
    assert(str.contains(show(verdict), "differs from the recording's after turn"))
}

test "a recording becomes a test" {
    let recording_path = fresh_recording_path("counter_test.lmr")
    let _c = run(COUNTER, { headless: (360, 220), script: [key_press("=", "="), { kind: "close", wait: 80 }], record: recording_path, exit: false, max_ms: RUN_MAX_MS, perform: perform_nothing })
    let test_source = replay_test_source(recording_path, "examples.counter.app")
    assert(str.contains(test_source, "use examples.counter.app { PROGRAM }"))
    assert(str.contains(test_source, "verify_recording(PROGRAM, "))
}

test "a script aims at a node where it shows (`at`), waits for one to show (`shown`), and ends when what it would press is not on the screen" {
    let recording_path = fresh_recording_path("counter_at.lmr")
    let press_at = (node_key) => [{ kind: "pointer", action: "down", at: node_key }, { kind: "pointer", action: "up", at: node_key }]
    let script = [{ kind: "until", shown: "inc", timeout: 5000 }] + press_at("inc") + press_at("inc") + [{ kind: "pointer", action: "click", at: "inc" }, { kind: "end" }]
    let exit_code = run(COUNTER, { headless: (360, 220), script: script, record: recording_path, exit: false, max_ms: RUN_MAX_MS, perform: perform_nothing })
    assert_eq(exit_code, 0)
    assert_eq(read_recording(recording_path).end.model, "3")
    let missing_recording_path = fresh_recording_path("counter_at_none.lmr")
    let missing_exit_code = run(COUNTER, { headless: (360, 220), script: press_at("no-such-button") + [{ kind: "end" }], record: missing_recording_path, exit: false, max_ms: RUN_MAX_MS, perform: perform_nothing })
    assert_eq(missing_exit_code, 3)
}

test "a script scrolls a region until a node sits near its top (`scroll_to`), by where it is laid out" {
    let rows_program = { init: (args) => (0, []), update: (state, message) => (if show(message.tag) == "hit" => state + 1 else => state, []),
        view: (state) => window("w", { size: (360, 220) }, scroll("sc", column({ key: "rows", width: "fill" },
            map(range(0, 60), (i) => row({ key: "r" + to_string(i), height: 30, width: "fill", msg: if i == 47 => "hit" else => () }, [text("r" + to_string(i) + ":t", "Row " + to_string(i), #{})]))),
            { width: "fill", height: "fill" })) }
    let recording_path = fresh_recording_path("rows_scroll.lmr")
    let script = [{ kind: "until", shown: "r0", timeout: 5000 },
                  { kind: "scroll_to", at: "r47", region: "sc", top: 40.0 },
                  { kind: "pointer", action: "click", at: "r47" }, { kind: "end" }]
    let exit_code = run(rows_program, { headless: (360, 220), script: script, record: recording_path, exit: false, max_ms: RUN_MAX_MS, perform: perform_nothing })
    assert_eq(exit_code, 0)
    assert_eq(read_recording(recording_path).end.model, "1")
}
