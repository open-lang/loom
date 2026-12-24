//! watch — the real loop's own instruments, always on (lib/debug.ol's
//! module text says what they are): the watchdog for slow turns, and the
//! ring of the last turns a contained error's replay is written from.
//! lib/run.ol calls `runtime_with_timed_program` at boot (the program's update timed;
//! with LOOM_DEBUG its view too), and `begin_watched_turn` and `finish_watched_turn` around
//! each turn; lib/test.ol calls `runtime_with_timed_program` under LOOM_DEBUG.

use lib.inspector { run_inspector_turn }
use lib.debug { DEBUG_INSTRUMENTS, DEBUG_INSTRUMENTS_ON, DEBUG_HUD_ON, set_debug_log_path, toggle_debug_hud, record_turn_phases, reset_debug_turn_numbers, debug_turn_numbers, debug_milliseconds_reading, key_or_tag_to_text, record_update_heard, begin_debug_frame, add_debug_turn_time, record_memo_entry_count }
use lib.record { record_ring }
use lib.view { memo_size, start_memo_frame }

/// The runtime with its program's update timed (the watchdog's message),
/// and, with `LOOM_DEBUG`, its view (a frame's start, the view's time) and
/// the keys each message changed. The program itself is unchanged.
share fn runtime_with_timed_program(runtime) = {
    let program = runtime.program
    let program_update = program.update
    let program_view = program.view
    let timed_update = (model, message) => {
        let started_at = time.monotonic()
        let updated = program_update(model, message)
        record_update_heard(message, time.monotonic() - started_at, model, updated)
        updated
    }
    let timed_view = if !DEBUG_INSTRUMENTS_ON || program_view == () => program_view else => (model) => {
        begin_debug_frame()
        // `memo`: no entry kept from the frame before, so every memo builds and is checked
        if DEBUG_INSTRUMENTS.memo => start_memo_frame()
        let started_at = time.monotonic()
        let view_tree = program_view(model)
        add_debug_turn_time("view", time.monotonic() - started_at)
        record_memo_entry_count(memo_size())
        view_tree
    }
    map_set(runtime, "program", program |> map_set("update", timed_update) |> map_set("view", timed_view))
}

/// A turn this long is said; this long, a problem.
share let SLOW_TURN_WARN_MS = 250.0
share let SLOW_TURN_PROBLEM_MS = 2000.0
/// The turns a contained error's replay holds at most (at least half).
share let REPLAY_RING_TURNS = 64
// The chord that shows or hides the HUD: ⌃⌥⌘H, and ctrl+alt+h off the Mac,
// where `mod` is the control key.
let DEBUG_HUD_CHORD = if os.os_type() == "macos" => "mod+ctrl+alt+h" else => "mod+alt+h"
// How a drain's problem starts when the program raised it: an error
// contained, or a turn stopped for its messages without end.
let PROGRAM_PROBLEM_PREFIX = "the program's "
let MESSAGE_FLOOD_PROBLEM_PREFIX = "more than 10000 messages"
// The replays one run writes at most.
let MAX_REPLAYS_PER_RUN = 8
// The replay files kept beside the log; the oldest past these are removed.
let REPLAY_FILES_KEPT = 5
let REPLAY_FILE_SUFFIX = ".lmr"


/// The loop's instruments' state: the run's log, the ring (two
/// generations, each a base and the batches after it: `prev` the older,
/// `base` and `turns` the one filling), the program's name.
share fn new_watch_state(log, name = "loom", module = ()) = {
    if DEBUG_INSTRUMENTS_ON => { set_debug_log_path(log) }
    { log: log, name: name, module: module, base: (), turns: [], prev: (), t0: 0.0, records: 0 }
}

/// What a contained error's replay starts from: the model and the
/// runtime's state that the batches after it build on.
share fn replay_base_of_runtime(runtime) = {
    let sizes = fold(entries(runtime.windows ?? #{}), #{}, (sizes_so_far, id_and_window) =>
        if id_and_window[1].size == () => sizes_so_far else => map_set(sizes_so_far, id_and_window[0], id_and_window[1].size))
    let focus = fold(entries(runtime.windows ?? #{}), #{}, (focus_so_far, id_and_window) =>
        if id_and_window[1].focus == () => focus_so_far else => map_set(focus_so_far, id_and_window[0], id_and_window[1].focus))
    { now: runtime.now, args: runtime.args, sizes: sizes, focus: focus,
       fields: { model: runtime.model, inflight: runtime.inflight, next_id: runtime.next_id, timers: runtime.timers, subs: runtime.subs,
                    scrolls: runtime.scrolls, scrolls_x: runtime.scrolls_x, open: runtime.open, unfollow: runtime.unfollow, revs: runtime.revs,
                    ats: runtime.ats, ranges: runtime.ranges, canvas_sizes: runtime.canvas_sizes, input_window: runtime.input_window, ctx: runtime.ctx } }
}

fn is_debug_hud_chord(item) = item.src == "input" && item.event.kind == "key" && item.event.mod_chord == DEBUG_HUD_CHORD

/// Before a turn: `(state, batch, runtime)` — the turn's clock started, the
/// ring's generation begun when the last is full, and (the HUD on) ⌃⌥⌘H
/// taken out of the batch, the HUD shown or hidden and the frame made
/// again.
share fn begin_watched_turn(state_before, runtime_before, batch_before) = {
    let state_with_ring = if state_before.base != () && len(state_before.turns) < REPLAY_RING_TURNS / 2 => state_before
        else => state_before
            |> map_set("prev", if state_before.base == () => () else => { base: state_before.base, turns: state_before.turns })
            |> map_set("base", replay_base_of_runtime(runtime_before)) |> map_set("turns", [])
    let state = map_set(state_with_ring, "t0", time.monotonic())
    // LOOM_DEBUG=inspect: its chords taken, the pointer noted; what it
    // shows changed, every window laid out again
    let (batch, runtime) = run_inspector_turn(runtime_before, batch_before)
    if !DEBUG_HUD_ON || len(filter(batch, is_debug_hud_chord)) == 0 => return (state, batch, runtime)
    let _on = toggle_debug_hud()
    // every window laid out again, none kept (a window kept would keep the HUD as it was)
    let windows = fold(entries(runtime.windows ?? #{}), #{}, (windows_so_far, id_and_window) =>
        map_set(windows_so_far, id_and_window[0], map_remove(id_and_window[1], "ctx_in")))
    (state, filter(batch, (item) => !is_debug_hud_chord(item)), runtime |> map_set("windows", windows) |> map_set("dirty", true))
}

/// After a turn and its flush: the watchdog (the turn's time from
/// `begin_watched_turn` to now, `drain_done_at` when its drain was done), the batch kept in
/// the ring (`()`: a turn that took nothing in), and a contained error's
/// replay written: the first time each raise is said (`drain`, the turn's
/// drain, says it). Answers the state.
share fn finish_watched_turn(state_before, runtime, drain, batch, turn_clock, drain_done_at) = {
    let finished_at = time.monotonic()
    let turn_ms = drain_done_at - state_before.t0
    let total_ms = finished_at - state_before.t0
    let turn_numbers = debug_turn_numbers()
    // a turn that did nothing (the clock read, no timer due) is neither a
    // frame for the HUD nor a turn to replay
    if batch == () && total_ms < SLOW_TURN_WARN_MS && drain.problems == [] => { reset_debug_turn_numbers(); return state_before }
    let phase_times = record_turn_phases(turn_ms, finished_at - drain_done_at)
    if total_ms >= SLOW_TURN_WARN_MS => { say_slow_turn(state_before.log, total_ms, turn_numbers, phase_times) }
    let state = if batch == () => state_before else => map_set(state_before, "turns", state_before.turns + [(turn_clock, batch)])
    let raised = filter(drain.problems ?? [], (problem) =>
        str.starts_with(problem, PROGRAM_PROBLEM_PREFIX) || str.starts_with(problem, MESSAGE_FLOOD_PROBLEM_PREFIX))
    if len(raised) == 0 || state.log == () || state.records >= MAX_REPLAYS_PER_RUN => state else => {
        let path = write_error_replay(state, runtime, first(raised))
        say_to_run_log(state.log, if path == () => "loom: the replay of that error could not be written" else => "loom: the turns before that error, to replay (lib/replay.ol replay_file, loom replay): " + path)
        map_set(state, "records", state.records + 1)
    }
}

fn say_to_run_log(log, line) = {
    println(line)
    if log != () => { let _w = attempt(() => fs.append_file(log, show(dates.stamp()) + " " + line + "\n")) }
    ()
}

/// The watchdog's line for a turn of `total_ms` ms: the message whose update
/// took longest, and the phases.
share fn slow_turn_line(total_ms, turn_numbers, phase_times) = {
    let worst = if turn_numbers.slow == () => "" else => ", the update for \"" + key_or_tag_to_text(turn_numbers.slow) + "\" " + debug_milliseconds_reading(turn_numbers.slow_ms)
    let phases = "update " + debug_milliseconds_reading(phase_times[0]) + ", view " + debug_milliseconds_reading(phase_times[1]) + ", layout " + debug_milliseconds_reading(phase_times[2]) + ", patch " + debug_milliseconds_reading(phase_times[3]) + ", present " + debug_milliseconds_reading(phase_times[4])
    let what = if total_ms >= SLOW_TURN_PROBLEM_MS => "loom: problem: a turn took " else => "loom: a slow turn: "
    what + debug_milliseconds_reading(total_ms) + worst + " (" + phases + ")"
}

fn say_slow_turn(log, total_ms, turn_numbers, phase_times) = say_to_run_log(log, slow_turn_line(total_ms, turn_numbers, phase_times))

// The ring written beside the log (`<log's folder>/<name>-replay-<ms>.lmr`),
// the oldest past the last five removed: its path, or `()`.
fn write_error_replay(state, runtime, error) = {
    if state.base == () => return ()
    let oldest_generation = state.prev ?? { base: state.base, turns: [] }
    let turns = if state.prev == () => state.turns else => state.prev.turns + state.turns
    let folder = fs.dirname(state.log)
    let stem = str.replace(str.to_lower(state.name ?? "loom"), " ", "-") + "-replay-"
    let path = fs.join(folder, stem + to_string(time.now_ms()) + REPLAY_FILE_SUFFIX)
    let header = { program: state.name, module: state.module, args: oldest_generation.base.args ?? [], clock: oldest_generation.base.now, ring: true }
    let written = record_ring(path, header, oldest_generation.base, turns, error)
    if written == () => return ()
    // the last five kept
    let old_replays = match fs.list_dir(folder) {
        Ok(file_names) => sort(filter(file_names, (file_name) => str.starts_with(file_name, stem) && str.ends_with(file_name, REPLAY_FILE_SUFFIX))),
        Err(e) => []
    }
    if len(old_replays) > REPLAY_FILES_KEPT => {
        for file_name in take(old_replays, len(old_replays) - REPLAY_FILES_KEPT) { let _r = fs.remove_file(fs.join(folder, file_name)) }
    }
    path
}
