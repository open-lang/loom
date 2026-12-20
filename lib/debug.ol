//! debug — Loom's own instruments: what a running program is told about
//! itself, never through its API.
//!
//! Always on in the real loop (lib/run.ol, through lib/watch.ol):
//!
//! - **The watchdog.** A turn — the program's updates, its view, the
//!   layout, the patch and the engine's apply — that takes
//!   `SLOW_TURN_WARN_MS` (250 ms) or more is said on the run's output and log,
//!   with the message whose update took longest and the phases;
//!   `SLOW_TURN_PROBLEM_MS` (2 s) or more is said as a problem. The saying is a
//!   line after the turn; nothing waits for it.
//! - **A replay of every contained error.** The loop keeps the last turns'
//!   batches (`REPLAY_RING_TURNS`, two generations of half each) and the state the
//!   older generation started from (the model, effects in flight, timers,
//!   scrolls, the windows' sizes and focus). When an arm or a view raises
//!   and is contained, the first time each distinct raise is said, they
//!   are written beside the run's log as a recording (lib/record.ol's
//!   format, with a `base`) and the log names it: `replay_file` (lib/
//!   replay.ol) plays it against headless windows and meets the raise.
//!
//! On by `LOOM_DEBUG`, read once as the process starts (comma-separated:
//! `memo`, `why`, `hud`, or `all`); off, each costs a read of a constant
//! where it hooks in:
//!
//! - **`memo`**: every `memo` that finds its inputs the same builds again
//!   anyway and compares: a build that answers a different node with the
//!   same inputs reads what its inputs do not hold. Said once a memo key
//!   (stderr, and the run's log), with where the nodes differ and the
//!   model's keys that changed since it was built.
//! - **`why`**: after each frame (stderr), the messages and the model's
//!   keys each changed, the memos built again and which of their inputs
//!   changed, and each window's layout (laid out or kept, its nodes, its
//!   layout memo's new and changed entries).
//! - **`hud`**: a performance overlay in each window's corner, drawn by
//!   Loom as a layer (lib/hud.ol): the frames' times by phase (update,
//!   view, layout, patch, present), the memo's hit rate, the slowest memo
//!   builds, the nodes and the memory. ⌃⌥⌘H hides and shows it.


// The environment variable the instruments are turned on by, and the
// word in it that turns them all on.
let DEBUG_ENV_NAME = "LOOM_DEBUG"
let DEBUG_FLAG_ALL = "all"

// The path `first_value_difference` answers when the two values differ
// as wholes.
let ITSELF_PATH = "(itself)"
// What `first_value_difference` answers: `(path, the first's, the second's)`.
let DIFFERENCE_PATH = 0
let DIFFERENCE_VALUE_A = 1
let DIFFERENCE_VALUE_B = 2

// A map that changed is said by its own keys when at most this many did.
let MAX_NESTED_KEYS_NAMED = 4
// The frames whose changed keys are kept: `(frame, keys)` each.
let MAX_HISTORY_FRAMES = 256
let HISTORY_FRAME = 0
let HISTORY_KEYS = 1
// A value said in a line is cut to this many characters, the last of
// them an ellipsis.
let MAX_VALUE_TEXT_LENGTH = 72
let VALUE_TEXT_KEPT_LENGTH = 69

// A memo's last build: `(inputs, node, frame)`.
let MEMO_BUILD_INPUTS = 0
let MEMO_BUILD_NODE = 1
let MEMO_BUILD_FRAME = 2
// The last builds are started over past this many keys.
let MAX_MEMO_BUILDS_KEPT = 5000
// What a memo problem is said under, at most this many of them a run.
let MEMO_PROBLEM_PREFIX = "memo:"
let MAX_PROBLEMS_SAID = 200
// The model's keys named in a memo problem, and after a message in a
// frame's report.
let MAX_KEYS_IN_MEMO_PROBLEM = 12
let MAX_KEYS_IN_FRAME_REPORT = 16
// From this many ms a reading has no decimal.
let WHOLE_MILLISECONDS_FROM = 100.0

// (a checker that loads the module without the `env` capability reads
// nothing: every instrument off)
fn read_debug_env() = match attempt(() => os.get_env(DEBUG_ENV_NAME)) { Ok(found) => unwrap_or(found, ""), Err(error) => "" }

/// Whether `LOOM_DEBUG` names `flag` (any word: another module's own
/// instrument, as `tables`), read once; never raises (a checker that loads
/// the module without the `env` capability reads nothing).
share fn has_debug_flag(flag) = contains(DEBUG_FLAG_WORDS, flag) || contains(DEBUG_FLAG_WORDS, DEBUG_FLAG_ALL)

/// What `LOOM_DEBUG`'s text asks for: `#{ memo, why, hud }`.
share fn parse_debug_flags(flags_text) = {
    let words = map(str.split(flags_text ?? "", ","), (word) => str.trim(word))
    let all = contains(words, DEBUG_FLAG_ALL)
    { memo: all || contains(words, "memo"), why: all || contains(words, "why"), hud: all || contains(words, "hud") }
}

// The words of LOOM_DEBUG.
let DEBUG_FLAG_WORDS = map(str.split(read_debug_env(), ","), (word) => str.trim(word))
/// The instruments this process runs with (`LOOM_DEBUG`).
share let DEBUG_INSTRUMENTS = parse_debug_flags(read_debug_env())
/// Any of them: where Loom hooks them in, this is the one read when off.
share let DEBUG_INSTRUMENTS_ON = DEBUG_INSTRUMENTS.memo || DEBUG_INSTRUMENTS.why || DEBUG_INSTRUMENTS.hud
share let DEBUG_HUD_ON = DEBUG_INSTRUMENTS.hud

// ── the program's own functions, timed ───────────────────────────────

// The update's numbers for the turn under way (always: the watchdog's):
// the time in updates, the message whose update took longest.
let DEBUG_TURN_NUMBERS = cell.new({ upd: 0.0, slow: (), slow_ms: 0.0, view: 0.0, layout: 0.0 })

/// The turn's numbers set back (the next turn starts).
share fn reset_debug_turn_numbers() = cell.set(DEBUG_TURN_NUMBERS, { upd: 0.0, slow: (), slow_ms: 0.0, view: 0.0, layout: 0.0 })

/// The turn's numbers so far: `#{ upd, slow, slow_ms, view, layout }`
/// (ms; `slow` the tag whose update took longest).
share fn debug_turn_numbers() = cell.get(DEBUG_TURN_NUMBERS)

fn message_tag_or_none(message) = match attempt(() => message.tag) { Ok(tag) => tag, Err(error) => () }

fn model_of_update_result(update_result) = if typeof(update_result) == "Tuple" && len(update_result) == 2 => update_result[0] else => update_result

/// An update heard `message` in `milliseconds`, from `model_before` to what
/// `update_result` holds.
share fn record_update_heard(message, milliseconds, model_before, update_result) = {
    let numbers = cell.take(DEBUG_TURN_NUMBERS)
    let with_update_time = map_set(numbers, "upd", numbers.upd + milliseconds)
    cell.set(DEBUG_TURN_NUMBERS, if milliseconds > numbers.slow_ms => with_update_time |> map_set("slow", message_tag_or_none(message)) |> map_set("slow_ms", milliseconds) else => with_update_time)
    if DEBUG_INSTRUMENTS.why || DEBUG_INSTRUMENTS.memo => { record_model_keys_changed(message_tag_or_none(message), model_before, model_of_update_result(update_result)) }
    ()
}

/// Time spent in `phase` (`"view"`, `"layout"`) this turn, `milliseconds` more.
share fn add_debug_turn_time(phase, milliseconds) = {
    let numbers = cell.take(DEBUG_TURN_NUMBERS)
    cell.set(DEBUG_TURN_NUMBERS, map_set(numbers, phase, to_float(map_get(numbers, phase) ?? 0.0) + milliseconds))
}

// ── what changed: the model's keys, the memos, the layouts ───────────

// The frame's state (LOOM_DEBUG only): the frame number (a view begun),
// the messages heard since the last report and the keys each changed,
// the memos built and kept, each window laid out; the keys changed by
// frame (for a memo found reading outside its inputs); what was said.
let DEBUG_FRAME_STATE = cell.new({ frame: 0, msgs: [], rebuilt: [], laid: [], hits: 0, misses: 0, builds: [], hist: [], said: #{}, lines: 0 })

/// A value read by its keys: a map, a record `{ k: v }` or a parsed JSON
/// object (not a declared struct). Where Loom asks "is this a map", it
/// asks this, so a program may hand it records or maps alike.
share fn is_map_or_record(value) = {
    let type_name = typeof(value)
    type_name == "Map" || type_name == "JsonObject" || type_name == "Object"
}

/// A key or a tag as text.
share fn key_or_tag_to_text(key_or_tag) = if typeof(key_or_tag) == "String" => key_or_tag else => show(key_or_tag)

// Equal, with functions equal to any function (a handler has no
// equality in olang): `()` when `first_value` and `second_value` are the
// same, else where they first differ, `(path, the first's, the second's)`.
share fn first_value_difference(first_value, second_value, path = "") = {
    let is_equal = match attempt(() => first_value == second_value) { Ok(answer) => answer == true, Err(error) => false }
    if is_equal => return ()
    let type_of_first = typeof(first_value)
    let type_of_second = typeof(second_value)
    if type_of_first == "Function" && type_of_second == "Function" => return ()
    if type_of_first != type_of_second => return (if path == "" => ITSELF_PATH else => path, first_value, second_value)
    if is_map_or_record(first_value) => {
        let named = if first_value.role != () && map_has_key(first_value, "children") => path + " " + key_or_tag_to_text(first_value.role) + (if first_value.key == () => "" else => " \"" + key_or_tag_to_text(first_value.key) + "\"") else => path
        for key in map_keys(first_value) {
            let difference = first_value_difference(map_get(first_value, key), map_get(second_value, key), named + "." + key_or_tag_to_text(key))
            if difference != () => return difference
        }
        for key in map_keys(second_value) {
            if !map_has_key(first_value, key) => return (named + "." + key_or_tag_to_text(key), (), map_get(second_value, key))
        }
        ()
    } else if type_of_first == "List" || type_of_first == "Tuple" => {
        if len(first_value) != len(second_value) => return ((if path == "" => ITSELF_PATH else => path) + " (its length)", len(first_value), len(second_value))
        for i in range(0, len(first_value)) {
            let difference = first_value_difference(first_value[i], second_value[i], path + "[" + to_string(i) + "]")
            if difference != () => return difference
        }
        ()
    } else => (if path == "" => ITSELF_PATH else => path, first_value, second_value)
}

/// The keys of `model_after` that differ from `model_before`'s (one level
/// into a map that changed, when few of its keys did): `["focus", "global.git_side"]`.
share fn changed_model_keys(model_before, model_after, prefix = "", depth = 1) = {
    if !is_map_or_record(model_before) || !is_map_or_record(model_after) => return (if first_value_difference(model_before, model_after) == () => [] else => [if prefix == "" => "(the model)" else => prefix])
    let mut changed = []
    let all_keys = map_keys(model_after) + filter(map_keys(model_before), (key) => !map_has_key(model_after, key))
    for key in all_keys {
        let value_before = map_get(model_before, key)
        let value_after = map_get(model_after, key)
        if first_value_difference(value_before, value_after) != () => {
            let name = if prefix == "" => key_or_tag_to_text(key) else => prefix + "." + key_or_tag_to_text(key)
            let nested = if depth > 0 && is_map_or_record(value_before) && is_map_or_record(value_after) => changed_model_keys(value_before, value_after, name, depth - 1) else => []
            changed = changed + (if len(nested) == 0 || len(nested) > MAX_NESTED_KEYS_NAMED => [name] else => nested)
        }
    }
    changed
}

fn record_model_keys_changed(tag, model_before, model_after) = {
    let keys = changed_model_keys(model_before, model_after)
    let state = cell.take(DEBUG_FRAME_STATE)
    let frame = state.frame
    let history_with_frame = if len(keys) == 0 => state.hist else => state.hist + [(frame, keys)]
    let history = if len(history_with_frame) > MAX_HISTORY_FRAMES => skip(history_with_frame, len(history_with_frame) - MAX_HISTORY_FRAMES) else => history_with_frame
    cell.set(DEBUG_FRAME_STATE, state |> map_set("msgs", state.msgs + [(tag, keys)]) |> map_set("hist", history))
}

// The model's keys changed by messages since frame `frame` began.
fn model_keys_changed_since_frame(frame) = {
    let state = cell.get(DEBUG_FRAME_STATE)
    let mut seen = #{}
    let mut changed = []
    for frame_and_keys in state.hist {
        if frame_and_keys[HISTORY_FRAME] >= frame => {
            for key in frame_and_keys[HISTORY_KEYS] { if !map_has_key(seen, key) => { seen = map_set(seen, key, true); changed = changed + [key] } }
        }
    }
    changed
}

fn short_debug_value_text(value) = {
    let shown = if typeof(value) == "String" => "\"" + value + "\"" else => unwrap_or(attempt(() => show(value)), "?")
    let flat = str.replace(shown, "\n", " ")
    if str.length(flat) > MAX_VALUE_TEXT_LENGTH => str.substring(flat, 0, VALUE_TEXT_KEPT_LENGTH) + "…" else => flat
}

/// A frame begins (a view is asked): a frame made before it in this turn
/// (a list that asked for its rows: the frame made again) reported first.
share fn begin_debug_frame() = {
    if cell.get(DEBUG_FRAME_STATE).viewed == true => report_debug_frame()
    let state = cell.take(DEBUG_FRAME_STATE)
    cell.set(DEBUG_FRAME_STATE, state |> map_set("frame", state.frame + 1) |> map_set("viewed", true))
}

// Each memo's last build (`key → (inputs, node, frame)`): what a build is
// compared with (LOOM_DEBUG only; started over past 5,000 keys).
let DEBUG_MEMO_LAST_BUILDS = cell.new(#{})

/// A memo's build (lib/view.ol's `memo` on a miss, LOOM_DEBUG only): timed
/// (the HUD's slowest), its inputs against its last build's (`why`: which
/// changed), and — `memo`, where every memo builds each frame (lib/watch.ol
/// begins each view with no entry kept) — when they are the same, its node
/// against the one built then: a different node with the same inputs is a
/// build that reads what its inputs do not hold, said once a key.
share fn build_memo_with_debug(key, inputs, build) = {
    let before = map_get(cell.get(DEBUG_MEMO_LAST_BUILDS), key)
    let started = time.monotonic()
    let built = build()
    let ms = time.monotonic() - started
    let node = built ?? { role: "group", key: (), props: #{}, children: [] }
    let same = before != () && first_value_difference(before[MEMO_BUILD_INPUTS], inputs) == ()
    // only a build of the frame before is one `memo` would have answered
    // again (an entry no frame used is gone the frame after)
    let frame_now = cell.get(DEBUG_FRAME_STATE).frame
    if DEBUG_INSTRUMENTS.memo && same && before[MEMO_BUILD_FRAME] == frame_now - 1 => { check_memo_rebuild_matches(key, before[MEMO_BUILD_NODE], node, before[MEMO_BUILD_FRAME]) }
    let why = if !DEBUG_INSTRUMENTS.why || before == () || same => () else => describe_changed_memo_inputs(before[MEMO_BUILD_INPUTS], inputs)
    let state = cell.take(DEBUG_FRAME_STATE)
    let frame = state.frame
    cell.set(DEBUG_FRAME_STATE, state |> map_set("misses", state.misses + (if same => 0 else => 1)) |> map_set("kept", (state.kept ?? 0) + (if same => 1 else => 0))
        |> map_set("builds", state.builds + [(key, ms)])
        |> map_set("rebuilt", if DEBUG_INSTRUMENTS.why && !same => state.rebuilt + [(key, why, before == ())] else => state.rebuilt))
    let last_builds = cell.take(DEBUG_MEMO_LAST_BUILDS)
    cell.set(DEBUG_MEMO_LAST_BUILDS, map_set(if map_len(last_builds) > MAX_MEMO_BUILDS_KEPT => #{} else => last_builds, key, (inputs, node, frame)))
    built
}

/// The frame's view made (lib/watch.ol's view, LOOM_DEBUG only):
/// `entry_count` memo entries in its table; those not built were kept
/// (hits).
share fn record_memo_entry_count(entry_count) = {
    let state = cell.take(DEBUG_FRAME_STATE)
    // under `memo` every one was built: the kept are those built with the same inputs
    cell.set(DEBUG_FRAME_STATE, map_set(state, "hits", if DEBUG_INSTRUMENTS.memo => state.kept ?? 0 else => max(0, entry_count - state.misses)))
}

// Which of a memo's inputs changed: `"inputs 2, 5 of 9 (…)"`.
fn describe_changed_memo_inputs(inputs_before, inputs_now) = {
    let is_sequence = (v) => typeof(v) == "Tuple" || typeof(v) == "List"
    if !is_sequence(inputs_before) || !is_sequence(inputs_now) || len(inputs_before) != len(inputs_now) => return "its inputs " + short_debug_value_text(inputs_before) + " → " + short_debug_value_text(inputs_now)
    let mut changed_indexes = []
    for i in range(0, len(inputs_before)) { if first_value_difference(inputs_before[i], inputs_now[i]) != () => { changed_indexes = changed_indexes + [i] } }
    if len(changed_indexes) == 0 => "inputs equal but not comparable (a function among them: it never hits)"
    else => {
        let first_changed = first(changed_indexes)
        // where the first changed input changed: its path, its two values
        let difference = first_value_difference(inputs_before[first_changed], inputs_now[first_changed], "")
        let path_in_input = if difference == () || difference[DIFFERENCE_PATH] == ITSELF_PATH => "" else => difference[DIFFERENCE_PATH]
        let (value_before, value_now) = if difference == () => (inputs_before[first_changed], inputs_now[first_changed]) else => (difference[DIFFERENCE_VALUE_A], difference[DIFFERENCE_VALUE_B])
        "input" + (if len(changed_indexes) > 1 => "s " else => " ") + join(map(changed_indexes, (i) => to_string(i + 1)), ", ") + " of " + to_string(len(inputs_before))
            + " (" + to_string(first_changed + 1) + path_in_input + ": " + short_debug_value_text(value_before) + " → " + short_debug_value_text(value_now) + ")"
    }
}

// The memo's own log of what it said (a run's log, set by the loop).
let DEBUG_LOG_PATH = cell.new(())

/// Where the instruments' problems go besides stderr (a run's log).
share fn set_debug_log_path(path) = cell.set(DEBUG_LOG_PATH, path)

fn say_debug_line(line) = {
    eprintln(line)
    let log_path = cell.get(DEBUG_LOG_PATH)
    if log_path != () => { let _written = attempt(() => fs.append_file(log_path, show(dates.stamp()) + " " + line + "\n")) }
    ()
}

// A memo whose inputs held, built again: `fresh` must be the node it
// answered when it was built in frame `built_in` (`cached`).
fn check_memo_rebuild_matches(key, cached, fresh, built_in) = {
    let difference = first_value_difference(cached, fresh)
    if difference != () => {
        let state = cell.get(DEBUG_FRAME_STATE)
        let said_key = MEMO_PROBLEM_PREFIX + key_or_tag_to_text(key)
        if !map_has_key(state.said, said_key) && map_len(state.said) < MAX_PROBLEMS_SAID => {
            let since = model_keys_changed_since_frame(built_in)
            let line = "loom: memo \"" + key_or_tag_to_text(key) + "\" reads what its inputs do not hold: built again with the same inputs it answers a different node, at"
                + difference[DIFFERENCE_PATH] + ": " + short_debug_value_text(difference[DIFFERENCE_VALUE_A]) + " → " + short_debug_value_text(difference[DIFFERENCE_VALUE_B])
                + (if len(since) == 0 => "" else => "; the model's keys changed since it was built: " + join(take(since, MAX_KEYS_IN_MEMO_PROBLEM), ", "))
            let state_to_mark = cell.take(DEBUG_FRAME_STATE)
            cell.set(DEBUG_FRAME_STATE, map_set(state_to_mark, "said", map_set(state_to_mark.said, said_key, true)))
            say_debug_line(line)
        }
    }
    ()
}

/// The memo problems said so far, each a line (for tests).
share fn debug_memo_problems_said() = filter(map_keys(cell.get(DEBUG_FRAME_STATE).said), (k) => str.starts_with(k, MEMO_PROBLEM_PREFIX))

/// A window laid out (lib/engine.ol, LOOM_DEBUG only): its layout's time
/// from `started`, its nodes, and — `why` — against last frame's placements
/// (`old_placements`, engine key → placement): the nodes new, moved or
/// resized, gone.
share fn record_window_laid_out(window_key, started, old_placements, frame) = {
    let ms = time.monotonic() - started
    add_debug_turn_time("layout", ms)
    let nodes = frame.nodes ?? []
    let node_count = len(nodes)
    let (fresh, moved, gone) = if !DEBUG_INSTRUMENTS.why => (0, 0, 0) else => {
        let old_by_key = old_placements ?? #{}
        let mut new_count = 0
        let mut moved_count = 0
        let mut kept_count = 0
        for placement in nodes {
            let old_placement = map_get(old_by_key, placement.gkey)
            if old_placement == () => { new_count = new_count + 1 } else => {
                kept_count = kept_count + 1
                if old_placement.abs != placement.abs => { moved_count = moved_count + 1 }
            }
        }
        (new_count, moved_count, max(0, map_len(old_by_key) - kept_count))
    }
    let state = cell.take(DEBUG_FRAME_STATE)
    cell.set(DEBUG_FRAME_STATE, map_set(state, "laid", state.laid + [{ window: window_key, ms: ms, nodes: node_count, new: fresh, moved: moved, gone: gone }]))
    ()
}

/// The frame's numbers so far: `#{ frame, hits, misses, builds, laid }`.
share fn debug_frame_numbers() = {
    let state = cell.get(DEBUG_FRAME_STATE)
    { frame: state.frame, hits: state.hits, misses: state.misses, builds: state.builds, laid: state.laid }
}

// The frame's report (`why`), then its numbers set back for the next.
// The HUD keeps the last frame's memo numbers.
let DEBUG_LAST_FRAME = cell.new({ hits: 0, misses: 0, builds: [], nodes: 0 })

/// The last frame reported: `#{ hits, misses, builds, nodes }` (the HUD's).
share fn debug_last_frame() = cell.get(DEBUG_LAST_FRAME)

/// Report the frame under way (`why`: stderr) and start counting the next.
share fn report_debug_frame() = {
    let state = cell.take(DEBUG_FRAME_STATE)
    let busy = len(state.msgs) + len(state.rebuilt) + len(state.laid) > 0
    if busy => { cell.set(DEBUG_LAST_FRAME, { hits: state.hits, misses: state.misses, builds: state.builds, nodes: fold(state.laid, 0, (total, laid_window) => total + laid_window.nodes) }) }
    if DEBUG_INSTRUMENTS.why && busy => {
        let mut lines = ["loom why: frame " + to_string(state.frame) + (if state.viewed == true => "" else => " (no view: the model is the one the last view was made of)")]
        for (tag, keys) in state.msgs {
            lines = lines + ["  \"" + key_or_tag_to_text(tag) + "\" changed " + (if len(keys) == 0 => "nothing" else => join(take(keys, MAX_KEYS_IN_FRAME_REPORT), ", ") + (if len(keys) > MAX_KEYS_IN_FRAME_REPORT => ", …" else => ""))]
        }
        if len(state.msgs) == 0 => { lines = lines + ["  no message (the pointer, a scroll, a resize, the frame made again)"] }
        let hits = state.hits
        let built = len(state.rebuilt)
        if hits + built > 0 => { lines = lines + ["  memos: " + to_string(hits) + " kept, " + to_string(built) + " built"] }
        for (key, why, is_first_build) in state.rebuilt {
            lines = lines + ["    \"" + key_or_tag_to_text(key) + "\" " + (if is_first_build => "built for the first time" else => why ?? "built")]
        }
        for laid_window in state.laid {
            lines = lines + ["  window \"" + key_or_tag_to_text(laid_window.window) + "\" laid out in " + debug_milliseconds_reading(laid_window.ms) + ": " + to_string(laid_window.nodes) + " nodes, " + to_string(laid_window.new) + " new, " + to_string(laid_window.moved) + " moved or resized, " + to_string(laid_window.gone) + " gone"]
        }
        eprintln(join(lines, "\n"))
    }
    cell.set(DEBUG_FRAME_STATE, state |> map_set("msgs", []) |> map_set("rebuilt", []) |> map_set("laid", []) |> map_set("hits", 0) |> map_set("misses", 0) |> map_set("kept", 0) |> map_set("builds", []) |> map_set("viewed", false))
}

/// `ms` as a reading: `"3.2 ms"`, `"312 ms"`.
share fn debug_milliseconds_reading(ms) = {
    let milliseconds = to_float(ms)
    if milliseconds >= WHOLE_MILLISECONDS_FROM => to_string(math.round(milliseconds)) + " ms" else => to_string(math.round(milliseconds * 10.0) / 10.0) + " ms"
}

// ── the HUD's frames ─────────────────────────────────────────────────

// The last frames' phases, oldest first: `[update, view, layout, patch,
// present]` in ms each, at most DEBUG_HUD_FRAME_LIMIT.
let DEBUG_HUD_FRAME_LIMIT = 120
let DEBUG_HUD_STATE = cell.new({ frames: [], shown: DEBUG_INSTRUMENTS.hud })

/// The HUD's frames (`[update, view, layout, patch, present]` each) and
/// whether it shows.
share fn debug_hud_state() = cell.get(DEBUG_HUD_STATE)

/// Show or hide the HUD (⌃⌥⌘H).
share fn toggle_debug_hud() = {
    let hud = cell.take(DEBUG_HUD_STATE)
    cell.set(DEBUG_HUD_STATE, map_set(hud, "shown", hud.shown != true))
    hud.shown != true
}

fn push_debug_hud_frame(row) = {
    let hud = cell.take(DEBUG_HUD_STATE)
    let frames = hud.frames
    cell.set(DEBUG_HUD_STATE, map_set(hud, "frames", if len(frames) >= DEBUG_HUD_FRAME_LIMIT => skip(frames, len(frames) - DEBUG_HUD_FRAME_LIMIT + 1) + [row] else => frames + [row]))
}

/// A turn's phases from the driver or the loop: `turn_ms` (the turn and
/// its drain) and `present_ms` (the engine's apply), with what the update,
/// view and layout took of it. The phases row it made.
share fn record_turn_phases(turn_ms, present_ms) = {
    let numbers = cell.get(DEBUG_TURN_NUMBERS)
    let update_ms = numbers.upd
    let view_ms = numbers.view
    let layout_ms = numbers.layout
    let patch_ms = max(0.0, turn_ms - update_ms - view_ms - layout_ms)
    let row = [update_ms, view_ms, layout_ms, patch_ms, present_ms]
    if DEBUG_INSTRUMENTS_ON => {
        report_debug_frame()
        push_debug_hud_frame(row)
    }
    reset_debug_turn_numbers()
    row
}

/// A driven turn done (lib/test.ol, LOOM_DEBUG only): reported, and a
/// frame for the HUD of what the update, view and layout took (the
/// driver's patch and apply are not timed).
share fn report_driven_turn() = {
    let numbers = cell.get(DEBUG_TURN_NUMBERS)
    let _row = record_turn_phases(numbers.upd + numbers.view + numbers.layout, 0.0)
    ()
}
