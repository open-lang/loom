//! replay — play a recorded session back exactly (SPEC §10); the
//! recording is lib/record.ol's.
//!
//! With `LOOM_RECORD=session.lmr` the loop (lib/run.ol) writes every
//! turn's batch — the windows' input and events, effect answers, clock
//! readings — to a file, one JSON object a line:
//!
//!   {"loom":1, "program":…, "module":…, "args":"[…]", "clock":t0}
//!   {"t": ms, "batch": "[item, …]", "model": digest}     one per turn
//!   {"end": code, "model": text, "frames": {window: text}, "error": text | null}
//!
//! A batch is kept as olang source (`meta.lit`), so a value an effect
//! answered with — a list, a map, a Result — comes back as it was, and a
//! number keeps its kind. The runtime is deterministic given its
//! batches, so `replay` — the same batches to the same runtime, against
//! headless windows — reaches the same model and the same frames, turn by
//! turn: `verify_recording` checks each turn's model against the digest
//! recorded with it and names the first that differs. `replay_test_source`
//! turns a recording into a test file.
//!
//! A contained error in a real window (an arm or a view that raised, the
//! session kept) leaves a recording of the turns before it beside the
//! run's log (lib/debug.ol): its header holds a `base`, the state the
//! first of them started from (`#{ now, args, sizes, focus, fields }`,
//! a function in it kept as `()`), its turns no digests, and its end the
//! error. `replay` boots the program, takes the base, and plays the turns;
//! without `contain` the error raises again where it happened.
//!
//! The engine's own events during a replay (a focus the patches move, a
//! resize the windows report) are not fed back: the recording holds the
//! ones that happened, in their turns.

use lib.engine { new_runtime, boot_runtime, run_runtime_turn, drain_runtime_outputs, render_runtime_frame, runtime_window_keys, window_frame }
use lib.run { flush_drained_turn, translate_engine_events }
use lib.record { model_digest, frame_text }
use lib.message { refuse }

// The headless windows' size until the recorded resizes reach them.
let DEFAULT_REPLAY_WINDOW_SIZE = (800, 600)
// The longest a replay in real windows waits between two turns.
let LONGEST_REPLAY_PAUSE_MS = 2000
// How long the windows left open at the end wait for an event before they look again.
let CLOSE_WAIT_MS = 500

fn value_from_literal_source(source) = match meta.eval(source) { Ok(value) => value, Err(error) => { refuse("loom: a recorded batch does not read back: " + show(error)); () } }

/// A recording read back: `#{ header, turns: [#{ t, batch, model }], end }`.
share fn read_recording(path) = {
    let recording_text = match fs.read_file(path) { Ok(contents) => contents, Err(error) => { refuse("loom: cannot read the recording " + path + ": " + show(error)); "" } }
    let rows = filter(str.split(recording_text, "\n"), (line) => str.trim(line) != "")
    if len(rows) == 0 => { refuse("loom: " + path + " is empty, not a recording"); return () }
    let header = unwrap(json.parse(rows[0]))
    if header.loom == () => { refuse("loom: " + path + " is not a Loom recording"); return () }
    let mut turns = []
    let mut end_entry = ()
    for row in skip(rows, 1) {
        let entry = unwrap(json.parse(row))
        if map_has_key(entry, "batch") => { turns = turns + [{ t: entry.t, batch: value_from_literal_source(entry.batch), model: entry.model }] }
        else if map_has_key(entry, "end") => { end_entry = entry }
    }
    let header_with_args = map_set(header, "args", value_from_literal_source(header.args ?? "[]"))
    { header: if header.base == () => header_with_args else => map_set(header_with_args, "base", value_from_literal_source(header.base)), turns: turns, end: end_entry }
}

fn discard_waiting_engine_events(events) = {
    let mut going = true
    while going { match chan.try_recv(events) { Ok(()) => { going = false }, Ok(event) => (), Err(error) => { going = false } } }
    ()
}

fn perform_nothing(request, inbox, handles) = handles

fn take_waiting_engine_events(events) = {
    let mut items = []
    let mut going = true
    while going { match chan.try_recv(events) { Ok(()) => { going = false }, Ok(event) => { items = items + [{ src: "gui", event: event }] }, Err(error) => { going = false } } }
    items
}

// A recording of the turns before an error (lib/debug.ol's ring) starts
// where they did: the windows at their sizes (as each said it), then the
// runtime's state then — the model, effects in flight, timers, scrolls,
// the focus — and a frame of it.
fn start_replay_from_base(runtime_at_start, io_at_start, base, events, inbox, size) = {
    let mut runtime = runtime_at_start
    let mut io = io_at_start
    discard_waiting_engine_events(events)
    for (window_key, window_size) in entries(base.sizes ?? #{}) {
        let handle = map_get(io.handles, window_key)
        if handle != () => { gui.input(handle, { kind: "resize", width: window_size[0], height: window_size[1] }) }
    }
    let items = take_waiting_engine_events(events)
    if len(items) > 0 => {
        runtime = run_runtime_turn(runtime, translate_engine_events(io, items))
        let drained = drain_runtime_outputs(runtime)
        runtime = drained.rt
        io = flush_drained_turn(io, drained, inbox, size, perform_nothing)
    }
    for (field, value) in entries(base.fields ?? #{}) { runtime = map_set(runtime, field, value) }
    let input_window = base.fields.input_window ?? first(runtime.order ?? [])
    let focus_key = map_get(base.focus ?? #{}, input_window ?? "")
    runtime = runtime |> map_set("now", base.now ?? runtime.now) |> map_set("focus_req", focus_key) |> map_set("view_cache", ()) |> map_set("dirty", true)
    let drained_frame = drain_runtime_outputs(render_runtime_frame(runtime))
    runtime = drained_frame.rt
    io = flush_drained_turn(io, drained_frame, inbox, size, perform_nothing)
    discard_waiting_engine_events(events)
    (runtime, io)
}

/// Replay a recording of `program` against headless windows (of `size`,
/// until the recorded resizes reach them): `#{ rt, io, diverged }`, the
/// runtime after the last turn, its windows, and the first turn whose
/// model differs from the one recorded (`()` when none does). A
/// recording of the turns before an error (its header has a `base`:
/// lib/debug.ol writes one beside a run's log) starts from that base
/// rather than the boot alone; its turns' models are not recorded.
share fn replay(program, recording, size = DEFAULT_REPLAY_WINDOW_SIZE) = {
    let header = recording.header
    let events = gui.events()
    discard_waiting_engine_events(events)
    let inbox = chan.new()
    let booted = boot_runtime(new_runtime(program, { args: header.args ?? [], now: header.clock ?? 0 }))
    if booted.refused != () => return { rt: booted, io: (), diverged: () }
    let drained_boot = drain_runtime_outputs(booted)
    let mut runtime = drained_boot.rt
    let mut io = flush_drained_turn({ handles: #{}, keys: #{}, fx: #{}, errors: [] }, drained_boot, inbox, size, perform_nothing)
    if header.base != () => {
        let (runtime_from_base, io_from_base) = start_replay_from_base(runtime, io, header.base, events, inbox, size)
        runtime = runtime_from_base
        io = io_from_base
    }
    let mut diverged = ()
    for (i, turn) in enumerate(recording.turns) {
        runtime = run_runtime_turn(runtime, turn.batch)
        let drained = drain_runtime_outputs(runtime)
        runtime = drained.rt
        io = flush_drained_turn(io, drained, inbox, size, perform_nothing)
        discard_waiting_engine_events(events)
        if diverged == () && turn.model != () && model_digest(runtime.model) != turn.model => { diverged = i + 1 }
    }
    { rt: runtime, io: io, diverged: diverged }
}

/// Replay a recording of `program` in real windows, at the pace it was
/// recorded: each turn's frame is shown when its clock reading comes.
/// The windows stay until one is closed. Answers the runtime at the end.
share fn replay_in_windows(program, recording) = {
    let header = recording.header
    let events = gui.events()
    discard_waiting_engine_events(events)
    let inbox = chan.new()
    let booted = boot_runtime(new_runtime(program, { args: header.args ?? [], now: header.clock ?? 0 }))
    if booted.refused != () => return booted
    let drained_boot = drain_runtime_outputs(booted)
    let mut runtime = drained_boot.rt
    let mut io = flush_drained_turn({ handles: #{}, keys: #{}, fx: #{}, errors: [] }, drained_boot, inbox, (), perform_nothing)
    // the turns before an error: from the state they started in
    if header.base != () => {
        let (runtime_from_base, io_from_base) = start_replay_from_base(runtime, io, header.base, events, inbox, ())
        runtime = runtime_from_base
        io = io_from_base
    }
    let mut last_clock = header.clock ?? 0
    for turn in recording.turns {
        let turn_clock = turn.t ?? last_clock
        if turn_clock > last_clock => { time.sleep(min(LONGEST_REPLAY_PAUSE_MS, turn_clock - last_clock)) }
        last_clock = turn_clock
        runtime = run_runtime_turn(runtime, turn.batch)
        let drained = drain_runtime_outputs(runtime)
        runtime = drained.rt
        io = flush_drained_turn(io, drained, inbox, (), perform_nothing)
        discard_waiting_engine_events(events)
    }
    // the session is over; the windows stay to be looked at
    let mut waiting = len(io.handles) > 0
    while waiting {
        match chan.recv_timeout(events, { timeout_ms: CLOSE_WAIT_MS }) {
            Ok(event) => { if event.kind == "close_requested" => { waiting = false } },
            Err(error) => ()
        }
    }
    for (window_key, window_handle) in entries(io.handles) { gui.close(window_handle) }
    runtime
}

/// `replay` from a file.
share fn replay_file(program, path, size = DEFAULT_REPLAY_WINDOW_SIZE) = replay(program, read_recording(path), size)

/// Does replaying `path` reach what it recorded, turn by turn? `Ok(the
/// last model)` or `Err(why)`: the first turn that differs, or a model
/// or frame that ends differently, or the raise the replay met.
share fn verify_recording(program, path) = {
    let recording = read_recording(path)
    let end_entry = recording.end
    match attempt(() => replay(program, recording)) {
        Err(error) => Err("the replay raised: " + error),
        Ok(replayed) => {
            let runtime = replayed.rt
            let model = show(runtime.model)
            if replayed.diverged != () => Err("the replay's model differs from the recording's after turn " + to_string(replayed.diverged) + " of " + to_string(len(recording.turns)))
            else if end_entry == () => Ok(model)
            else if end_entry.model != () && end_entry.model != model => Err("the replay ends with a different model:\n── recorded ──\n" + end_entry.model + "\n── replayed ──\n" + model)
            else => {
                let mut differing_window = ()
                for (window_key, recorded_frame) in entries(end_entry.frames ?? #{}) {
                    if differing_window == () && frame_text(window_frame(runtime, window_key)) != recorded_frame => { differing_window = window_key }
                }
                if differing_window != () => Err("the replay ends with a different frame in the window \"" + differing_window + "\"") else => Ok(model)
            }
        }
    }
}

/// An olang test file for a recording: `module` is the `use` path of the
/// module sharing the program as `name` (e.g. `"examples.counter.app"`,
/// `"PROGRAM"`). When the session ended in an error, the test fails
/// until the replay no longer raises; otherwise it checks the replay
/// reaches what was recorded, turn by turn.
share fn replay_test_source(path, module, name = "PROGRAM", loom = "lib") = {
    let recording = read_recording(path)
    let end_entry = recording.end
    let recorded_error = end_entry.error
    let file_name = fs.basename(path)
    let test_head = "// A test made by `loom replay --test " + path + "`.\nuse " + module + " { " + name + " }\nuse " + loom + ".replay { verify_recording, replay_file }\n\n"
    if recorded_error != () => test_head + "test \"the session " + file_name + " replays without the error it recorded\" {\n    // recorded: " + str.replace(show(recorded_error), "\n", " ") + "\n    let r = attempt(() => replay_file(" + name + ", " + meta.lit(path) + "))\n    assert(is_ok(r), \"the recorded failure still happens: \" + show(r))\n}\n"
    else => test_head + "test \"the session " + file_name + " replays as it was recorded\" {\n    let r = verify_recording(" + name + ", " + meta.lit(path) + ")\n    assert(is_ok(r), show(r))\n}\n"
}
