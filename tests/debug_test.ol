//! Loom's own instruments (lib/debug.ol): the watchdog's slow turns, a
//! contained error's replay, and — in a process of their own, as
//! LOOM_DEBUG is read once a process — the memo checker, the rebuild
//! tracing and the HUD.
use lib.run { run }
use lib.view { window, column, text, button, memo }
use lib.commands { command }
use lib.replay { read_recording, replay_file }
use lib.debug { parse_debug_flags, first_value_difference, changed_model_keys, DEBUG_INSTRUMENTS_ON }
use lib.watch { slow_turn_line }
use lib.hud { hud_canvas_ops }

// The fixture three tests run in a process of its own.
let MEMO_FIXTURE = "tests/fixtures/debug_memo.ol"

fn new_recordings_folder(name) = {
    let dir = fs.join(testing.snapshot_dir(), "..", ".recordings", "debug-" + name)
    let _r = fs.remove_dir_all(dir)
    let _d = fs.create_dir_all(dir)
    dir
}

fn perform_nothing(request, inbox, handles) = handles

fn mod_key_event(key) = { kind: "key", key: key, mods: { mod: true }, wait: 0 }

test "LOOM_DEBUG's text says which instruments: memo, why, hud, all; nothing by default" {
    assert_eq(parse_debug_flags(""), { memo: false, why: false, hud: false })
    assert_eq(parse_debug_flags("memo, why"), { memo: true, why: true, hud: false })
    assert_eq(parse_debug_flags("all"), { memo: true, why: true, hud: true })
    // this suite runs without it: every instrument off, at no cost
    assert(!DEBUG_INSTRUMENTS_ON)
}

test "the watchdog says a slow turn with the message whose update took longest and the phases, a problem past two seconds" {
    let watch = { upd: 300.0, slow: "open", slow_ms: 290.0 }
    let line = slow_turn_line(312.0, watch, [300.0, 4.0, 3.0, 2.0, 3.0])
    assert(str.starts_with(line, "loom: a slow turn: 312 ms, the update for \"open\" 290 ms"), line)
    assert(str.contains(line, "view 4.0 ms, layout 3.0 ms, patch 2.0 ms, present 3.0 ms"), line)
    assert(str.starts_with(slow_turn_line(2400.0, watch, [2390.0, 4.0, 3.0, 2.0, 1.0]), "loom: problem: a turn took 2400 ms"))
}

test "a real loop's turn past 250 ms is said on its log, by the message that took it" {
    let dir = new_recordings_folder("slow")
    let log = fs.join(dir, "run.log")
    let program = { name: "Slow", init: (args) => (0, []),
        update: (state, message) => if message.tag == "slow" => { time.sleep(300); (state + 1, []) } else => (state, []),
        view: (state) => window("w", { size: (200, 120) }, text("t", "n " + to_string(state))),
        commands: [command("slow", "Slow", "slow", { keys: ["mod+s"] })], handles: ["slow"] }
    let code = run(program, { headless: (200, 120), script: [mod_key_event("s"), { kind: "end" }], exit: false, max_ms: 10000, perform: perform_nothing, log: log })
    assert_eq(code, 0)
    let said = unwrap(fs.read_file(log))
    assert(str.contains(said, "loom: a slow turn: ") && str.contains(said, "the update for \"slow\""), said)
}

// Up once a press; `boom` raises once the count is past 66 — a state the
// replay must start from, as the ring holds the last 32 to 64 turns only.
fn new_boom_program() = { name: "Boom Test", module: "tests.debug_test", init: (args) => ({ n: 0 }, []),
    update: (state, message) => if message.tag == "up" => (map_set(state, "n", state.n + 1), [])
        else if message.tag == "boom" => (if state.n > 66 => raise("the arm broke at " + to_string(state.n)) else => (state, []))
        else => (state, []),
    view: (state) => window("w", { size: (240, 140) }, column(#{}, [text("t", "n " + to_string(state.n)), button("b", "Boom", "boom")])),
    commands: [command("up", "Up", "up", { keys: ["mod+u"] }), command("boom", "Boom", "boom", { keys: ["mod+b"] })], handles: ["up", "boom"] }

test "a contained error leaves the turns before it beside the log, and replaying them meets the error again" {
    let dir = new_recordings_folder("ring")
    let log = fs.join(dir, "run.log")
    let script = map(range(0, 70), (i) => mod_key_event("u")) + [mod_key_event("b"), mod_key_event("u"), { kind: "end" }]
    let code = run(new_boom_program(), { headless: (240, 140), script: script, exit: false, max_ms: 30000, perform: perform_nothing, log: log, contain: true })
    assert_eq(code, 0)
    let said = unwrap(fs.read_file(log))
    let lines = filter(str.split(said, "\n"), (l) => str.contains(l, ".lmr"))
    assert_eq(len(lines), 1, said)
    let path = str.trim(last(str.split(lines[0], ": ")))
    assert(str.starts_with(fs.basename(path), "boom-test-replay-"), path)
    let recording = read_recording(path)
    // the ring starts mid-session: its base holds the count then
    let base_count = recording.header.base.fields.model.n
    assert(base_count > 0 && base_count <= 40, show(base_count))
    assert(len(recording.turns) >= 32 && len(recording.turns) <= 64, show(len(recording.turns)))
    assert(str.contains(recording.end.error, "the arm broke at 70"), show(recording.end))
    // the replay, not contained, meets the same raise from the base
    let replayed = attempt(() => replay_file(new_boom_program(), path, (240, 140)))
    assert(match replayed { Ok(_) => false, Err(reason) => str.contains(reason, "the arm broke at 70") }, show(replayed))
}

test "a node compared as the memo checker does: handlers are equal, the first difference is named with the node it is in" {
    let handler = (x) => x
    let first_node = column({ key: "c" }, [text("t1", "one"), button("b", "Go", handler)])
    let second_node = column({ key: "c" }, [text("t1", "two"), button("b", "Go", (y) => y)])
    let difference = first_value_difference(first_node, second_node)
    assert(str.contains(difference[0], "group \"c\"") && str.contains(difference[0], "text \"t1\"") && str.ends_with(difference[0], ".props.text"), difference[0])
    assert_eq((difference[1], difference[2]), ("one", "two"))
    assert_eq(first_value_difference(button("b", "Go", handler), button("b", "Go", (y) => y)), ())
    assert_eq(changed_model_keys({ a: 1, g: { x: 1, y: 2 }, s: "k" }, { a: 1, g: { x: 1, y: 3 }, s: "l" }), ["g.y", "s"])
}

// A fixture run in a process of its own with LOOM_DEBUG set: what it said
// on stderr, and its output.
fn run_fixture_with_debug(file, flags) = {
    let root = unwrap(fs.abs_path(fs.join(testing.snapshot_dir(), "..", "..")))
    let outcome = unwrap(os.exec([unwrap(os.exe_path()), file], { env: #{ "LOOM_DEBUG": flags }, cwd: root }))
    assert_eq(outcome.code, 0, outcome.stderr + outcome.stdout)
    outcome
}

test "LOOM_DEBUG=memo: a memo whose build reads what its inputs do not hold is said, naming the node that differs and the model's keys changed since" {
    let run_output = run_fixture_with_debug(MEMO_FIXTURE, "memo")
    let said = filter(str.split(run_output.stderr, "\n"), (l) => str.starts_with(l, "loom: memo "))
    assert_eq(len(said), 1, run_output.stderr)
    assert(str.starts_with(said[0], "loom: memo \"bad\" reads what its inputs do not hold"), said[0])
    assert(str.contains(said[0], "text \"l\".props.text: \"first\" → \"second\"") && str.ends_with(said[0], "changed since it was built: label"), said[0])
    // the memo whose inputs hold what it reads is never said; nothing else is (no `why` asked)
    assert(!str.contains(run_output.stderr, "\"good\"") && !str.contains(run_output.stderr, "loom why"), run_output.stderr)
}

test "LOOM_DEBUG=why: each frame says the messages and the model's keys they changed, and the memos built again with the inputs that changed" {
    let run_output = run_fixture_with_debug(MEMO_FIXTURE, "why")
    let stderr = run_output.stderr
    assert(str.contains(stderr, "loom why: frame 2\n  \"up\" changed n\n  memos: 0 kept, 2 built\n    \"good\" input 1 of 1 (1: 0 → 1)"), stderr)
    assert(str.contains(stderr, "  \"relabel\" changed label\n  memos: 2 kept, 0 built"), stderr)
    // `why` alone does not check the memos
    assert(!str.contains(stderr, "reads what its inputs do not hold"), stderr)
}

test "LOOM_DEBUG=hud: the overlay over each window, its phases, memo and nodes; ⌃⌥⌘H in the real loop hides it" {
    let run_output = run_fixture_with_debug("tests/fixtures/debug_hud.ol", "hud")
    assert(str.contains(run_output.stdout, "hud true at (328.0, 12.0, 300.0, 186.0)"), run_output.stdout)
    assert(str.contains(run_output.stdout, "| update | ") && str.contains(run_output.stdout, "| present | ") && str.contains(run_output.stdout, " nodes · "), run_output.stdout)
    assert(str.contains(run_output.stdout, "after the chord false model 1"), run_output.stdout)
}

test "the HUD says what the renderer drew and holds when the engine says (gui.read(_, \"render\")), and nothing of it when not" {
    let last_frame = { hits: 1, misses: 1, builds: [], nodes: 3 }
    let texts = (operations) => join(map(filter(operations, (o) => o.op == "text"), (o) => o.text), " | ")
    let said = texts(hud_canvas_ops([[1.0, 1.0, 1.0, 1.0, 1.0]], last_frame, 1048576, { drawn: 0.12, unchanged: 3, textures: 52428800 }))
    assert(str.contains(said, "⌃⌥⌘H hides · drew 12% · 3 unchanged · GPU 50 MB"), said)
    let older = texts(hud_canvas_ops([[1.0, 1.0, 1.0, 1.0, 1.0]], last_frame, 1048576))
    assert(str.contains(older, "⌃⌥⌘H hides") && !str.contains(older, "drew"), older)
}

test "LOOM_DEBUG=why says each window laid out: its nodes, those new, moved and gone" {
    let run_output = run_fixture_with_debug(MEMO_FIXTURE, "why")
    assert(str.contains(run_output.stderr, "  window \"w\" laid out in ") && str.contains(run_output.stderr, ": 6 nodes, 6 new, 0 moved or resized, 0 gone"), run_output.stderr)
}
