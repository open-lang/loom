//! record — writing a session down as it runs (LOOM_RECORD=session.lmr),
//! for lib/replay.ol to play back. The format is described there.

use lib.engine { runtime_window_keys, window_frame }
use lib.debug { is_map_or_record }

// The recording format's version, the header's `loom`.
let RECORDING_FORMAT_VERSION = 1
// A turn of lib/debug.ol's ring is `(clock, batch)`.
let RING_TURN_CLOCK = 0
let RING_TURN_BATCH = 1

fn value_to_literal_source(value) = match attempt(() => meta.lit(value)) { Ok(source) => source, Err(error) => meta.lit(show(value)) }

fn value_to_recording_line(value) = match json.stringify(value) { Ok(line) => line + "\n", Err(error) => "" }

/// A digest of a model: what a turn's check compares.
share fn model_digest(model) = crypto.sha256(show(model))

/// The text a window's frame is checked by: each placed node's engine
/// operation, in order.
share fn frame_text(frame) = if frame == () => "" else => join(map(frame.nodes, (placed) => show(placed.gop)), "\n")

/// Start a recording at `path`: the header line. Answers the path, or
/// `()` when the file cannot be written (a recording never stops a run).
share fn record_open(path, header) = {
    match fs.write_file(path, value_to_recording_line(#{ ...header, "loom": RECORDING_FORMAT_VERSION, "args": value_to_literal_source(header.args ?? []) })) {
        Ok(written) => path,
        Err(error) => ()
    }
}

/// Append one turn: its batch, the clock it read, the model after it.
share fn record_turn(recording_path, clock_ms, items, model) = {
    if recording_path == () => return ()
    let _ = fs.append_file(recording_path, value_to_recording_line({ t: clock_ms, batch: value_to_literal_source(items), model: model_digest(model) }))
    ()
}

/// Close a recording: the exit code, the last model and frames, the
/// error if the program stopped with one.
share fn record_end(recording_path, code, runtime, error_text) = {
    if recording_path == () => return ()
    let frames = if runtime == () => #{} else => fold(runtime_window_keys(runtime), #{}, (frames_so_far, window_key) => map_set(frames_so_far, window_key, frame_text(window_frame(runtime, window_key))))
    let _ = fs.append_file(recording_path, value_to_recording_line({ end: code, model: if runtime == () => () else => show(runtime.model), frames: frames, error: error_text }))
    ()
}

// A value as olang source, kept what can be: a function (a handler in a
// model, a list's source) has no literal form, and is `()` in its place
// (a tuple holding one too).
fn value_without_functions(value) = {
    let type_name = typeof(value)
    if type_name == "Function" => ()
    else if is_map_or_record(value) => fold(map_keys(value), value, (cleaned, key) => map_set(cleaned, key, value_without_functions(map_get(value, key))))
    else if type_name == "List" => map(value, value_without_functions)
    else if type_name == "Tuple" => match attempt(() => meta.lit(value)) { Ok(source) => value, Err(error) => () }
    else => value
}

fn value_to_literal_source_without_functions(value) = match attempt(() => meta.lit(value)) { Ok(source) => source, Err(error) => match attempt(() => meta.lit(value_without_functions(value))) { Ok(source) => source, Err(second_error) => meta.lit(show(value)) } }

/// A recording of the last turns before an error (lib/debug.ol's ring):
/// the header with `base` — what the runtime held before the first of
/// `turns` (`#{ now, args, sizes, focus, fields }`) — each turn's batch,
/// and an end that names the error. lib/replay.ol's `replay` starts
/// from the base. Answers the path, or `()` when it cannot be written.
share fn record_ring(path, header, base, turns, error) = {
    let header_line = value_to_recording_line(header |> map_set("loom", RECORDING_FORMAT_VERSION) |> map_set("args", value_to_literal_source(header.args ?? [])) |> map_set("base", value_to_literal_source_without_functions(base)))
    let turn_lines = join(map(turns, (turn) => value_to_recording_line({ t: turn[RING_TURN_CLOCK], batch: value_to_literal_source_without_functions(turn[RING_TURN_BATCH]), model: () })), "")
    let end_line = value_to_recording_line({ end: "contained", model: (), frames: #{}, error: error })
    match fs.write_file(path, header_line + turn_lines + end_line) { Ok(written) => path, Err(write_error) => () }
}
