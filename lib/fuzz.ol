//! fuzz — random sessions from the program's own vocabulary, shrunk
//! (SPEC §10).
//!
//! `fuzz(program, #{ rounds, steps, seed, size, effects, budget_ms })`
//! drives the program through `rounds` random sessions of `steps`
//! actions each, drawn from what it declares and what a desktop can throw
//! at it:
//!
//! - every chord in its command table, the runtime's keys, and typing;
//! - its commands by id, as their menu items send them;
//! - clicks on every pointer target on the screen, and anywhere; wheel
//!   turns, hovers, and drags;
//! - pastes and input-method text that is hostile: wide characters, emoji
//!   sequences, combining marks, bidi overrides, control characters,
//!   10,000 characters at once;
//! - resizes from the window's declared minimum to 2560×1600, and scale
//!   factors 1, 1.25, 1.5, and 2;
//! - clock advances, which fire timers and intervals;
//! - answers to whatever effect is in flight, of every shape its kind can
//!   take: text of every sort, errors, timeouts;
//! - a request to close the window.
//!
//! After each step it checks lib/invariants.ol (the fast ones: text cut,
//! a picture that says nothing, the focus off screen, a field without
//! its caret, two modal windows) and that the step took no longer than
//! `budget_ms`. A raise, a broken invariant, or a slow step fails the
//! run: the session is shrunk to the fewest steps that still fail the
//! same way, and reported with those steps written as a test to paste.
//! The sessions come from the seed alone, so a failure reproduces.
//!
//! `options.start` (a function answering a session) starts each session
//! where the program needs it — a project opened, its first tasks run —
//! instead of `drive(program, …)`; `options.drive` adds the driver's own
//! options (`args`, `context`, `now`); `options.after(session)` answers for
//! the world outside after each step (a real child the program talks to:
//! its writes handed over, its lines said back) and answers the session.
//! `options.answers(kind, tag, x)` shapes
//! an in-flight effect's answer (its fourth argument the effect) the program can really get (a task's is
//! its function's value or an error, never a text): `()` leaves it to the
//! fuzzer's shapes.

use lib.test { drive, press, type_text, paste, compose, click_at, hover, drag, scroll_at, resize, scale, invoke, close, advance, answer, gui_window }
use lib.engine { runtime_window_keys, window_frame }
use lib.invariants { invariants, POINTER_ROLES }
use lib.message { refuse }

// ── a deterministic generator ────────────────────────────────────────

// The generator is a linear congruential one (the C library's constants);
// a choice reads its state above the low 16 bits, which repeat soonest.
let GENERATOR_MULTIPLIER = 1103515245
let GENERATOR_INCREMENT = 12345
let GENERATOR_MODULUS = 2147483648
let GENERATOR_LOW_BITS = 65536

// A point in a window is drawn in thousandths of its width and height.
let POINT_PARTS = 1000
let POINT_PARTS_AS_FLOAT = 1000.0

// What a wheel turns by, the scale factors a window is given, and how far
// the clock is advanced.
let WHEEL_DELTAS = [-600, -120, -40, 40, 120, 600, 100000]
let SCALE_FACTORS = [1.0, 1.25, 1.5, 2.0]
let CLOCK_ADVANCES_MS = [16, 250, 1000, 5000]

// The runtime's own keys and plain typing, pressed beside a program's chords.
let RUNTIME_CHORDS = ["tab", "shift+tab", "enter", "escape", "space", "backspace", "delete", "left", "right", "up", "down",
                      "home", "end", "pageup", "pagedown", "mod+a", "mod+c", "mod+x", "mod+v", "mod+z", "mod+shift+z", "a", "Z", "1", "é"]

// A session's window when the options name no size, the least a window
// that declares no minimum is resized to, and the most any is.
let DEFAULT_WINDOW_SIZE = (800, 600)
let DEFAULT_MIN_WINDOW_SIZE = (200, 150)
let MOST_WINDOW_WIDTH = 2560.0
let MOST_WINDOW_HEIGHT = 1600.0

// Under a window's key in the selections kept when the view last moved:
// what had the focus there (no field's key starts with a space).
let FOCUS_KEY = " focus"

// An interval this short is an animation's frames, and the clock is
// advanced this far to let one finish before its frame is judged.
let ANIMATION_FRAME_MS = 33
let ANIMATION_WAIT_MS = 600

// Each round's seed is the run's seed times this, plus the round.
let ROUND_SEED_STEP = 7919

// A text longer than this is written in a report as its length.
let LITERAL_MOST_CHARACTERS = 200

fn next_fuzz_state(state) = (state * GENERATOR_MULTIPLIER + GENERATOR_INCREMENT) % GENERATOR_MODULUS
fn fuzz_choice(state, choices) = if choices <= 0 => 0 else => (state / GENERATOR_LOW_BITS) % choices

share let FUZZ_HOSTILE_TEXTS = [
    "中文字符宽度测试", "👨‍👩‍👧‍👦 🇺🇸 👍🏽 1️⃣", "e\u{301}\u{302}\u{303} Z\u{335}\u{321}a", "\u{202e}desrever\u{202c} مرحبا بالعالم",
    "tab\there\r\nnewline", "\u{0}\u{7}\u{8}\u{7f}\u{9b}\u{1b}[2J", "", " ", "a", "ｆｕｌｌｗｉｄｔｈ", "🙂", "שלום עולם 123", "नमस्ते दुनिया" ]

fn long_fuzz_paste() = str.repeat("long paste 中文 ", 700)

// The texts an effect may answer with.
let FUZZ_ANSWER_TEXTS = ["", "one line", "two\nlines\n", "中文\n👨‍👩‍👧\n", "\u{1b}[31mred\u{1b}[0m\n", "trailing   \n\n\n"]

// The answer an effect of kind `kind` gets: errors and timeouts as often
// as success, and success of every shape the platform can give (a list of
// paths only from a dialog that chooses many: `sub` is a dialog's kind).
fn fuzz_effect_answer(state, kind, sub = ()) = {
    let shape = fuzz_choice(next_fuzz_state(state), 10)
    if shape < 2 => Err("boom")
    else if shape == 2 => Err("timed out after 1000ms")
    else if kind == "http" => Ok({ status: if shape == 3 => 500 else => 200, body: FUZZ_ANSWER_TEXTS[shape % len(FUZZ_ANSWER_TEXTS)], headers: #{} })
    else if kind == "write_file" => Ok(true)
    else if kind == "dialog" => Ok(if shape == 3 => () else if shape == 4 && sub == "open_many" => ["/tmp/a.txt", "/tmp/中文.txt"] else if shape == 4 => "/tmp/中文 dir" else => "/tmp/file " + to_string(shape) + ".txt")
    else if kind == "task" && shape == 9 => Ok(())
    else if shape == 9 => Ok(long_fuzz_paste())
    else => Ok(FUZZ_ANSWER_TEXTS[shape % len(FUZZ_ANSWER_TEXTS)])
}

/// The keys the fuzzer presses for `program`: its command table's
/// chords, the runtime's keys, and typing.
share fn fuzz_vocabulary(program) = {
    let mut chords = []
    for command in program.commands ?? [] { chords = chords + (command.keys ?? []) }
    chords + RUNTIME_CHORDS
}

/// One random session of `step_count` actions from generator state `seed`,
/// pressing chords from `vocabulary` and invoking commands `command_ids`.
share fn fuzz_actions(seed, step_count, vocabulary, command_ids) = {
    let mut state = next_fuzz_state(seed + 1)
    let mut actions = []
    for i in 0..step_count {
        state = next_fuzz_state(state)
        let percent = fuzz_choice(state, 100)
        state = next_fuzz_state(state)
        let second_state = next_fuzz_state(state)
        let action = if percent < 36 => { do: "press", chord: vocabulary[fuzz_choice(state, len(vocabulary))] }
            else if percent < 41 => { do: "type", text: FUZZ_HOSTILE_TEXTS[fuzz_choice(state, len(FUZZ_HOSTILE_TEXTS))] }
            else if percent < 46 => { do: "paste", text: if fuzz_choice(state, 8) == 0 => long_fuzz_paste() else => FUZZ_HOSTILE_TEXTS[fuzz_choice(state, len(FUZZ_HOSTILE_TEXTS))] }
            else if percent < 48 => { do: "compose", pre: "にほん", text: FUZZ_HOSTILE_TEXTS[fuzz_choice(state, len(FUZZ_HOSTILE_TEXTS))] }
            else if percent < 60 => { do: "target", pick: fuzz_choice(state, POINT_PARTS) }
            else if percent < 63 => { do: "click", fx: fuzz_choice(state, POINT_PARTS), fy: fuzz_choice(second_state, POINT_PARTS) }
            else if percent < 66 => { do: "wheel", fx: fuzz_choice(state, POINT_PARTS), fy: fuzz_choice(second_state, POINT_PARTS), dy: WHEEL_DELTAS[fuzz_choice(second_state, len(WHEEL_DELTAS))] }
            else if percent < 68 => { do: "hover", fx: fuzz_choice(state, POINT_PARTS), fy: fuzz_choice(second_state, POINT_PARTS) }
            else if percent < 70 => { do: "drag", fx: fuzz_choice(state, POINT_PARTS), fy: fuzz_choice(second_state, POINT_PARTS), tx: fuzz_choice(next_fuzz_state(second_state), POINT_PARTS), ty: fuzz_choice(next_fuzz_state(next_fuzz_state(second_state)), POINT_PARTS) }
            else if percent < 75 => { do: "resize", fw: fuzz_choice(state, POINT_PARTS + 1), fh: fuzz_choice(second_state, POINT_PARTS + 1) }
            else if percent < 77 => { do: "scale", factor: SCALE_FACTORS[fuzz_choice(state, len(SCALE_FACTORS))] }
            else if percent < 83 => { do: "advance", ms: CLOCK_ADVANCES_MS[fuzz_choice(state, len(CLOCK_ADVANCES_MS))] }
            else if percent < 93 => { do: "answer", pick: fuzz_choice(state, 7), shape: state }
            else if percent < 99 => if len(command_ids) == 0 => { do: "press", chord: "tab" } else => { do: "invoke", id: command_ids[fuzz_choice(state, len(command_ids))] }
            else => { do: "close" }
        actions = actions + [action]
    }
    actions
}

// ── applying a session ───────────────────────────────────────────────

fn first_window_props(session) = {
    let runtime = session.rt
    let keys = runtime_window_keys(runtime)
    if len(keys) == 0 => #{} else => map_get(runtime.windows, keys[0]).props ?? #{}
}

// The first window's size now.
fn first_window_size(session) = {
    let window = gui_window(session)
    if window == () => (800.0, 600.0) else => {
        let (width, height, _scale) = gui.read(window, "size")
        (width, height)
    }
}

// A point at thousandths `(fx, fy)` of the first window.
fn first_window_point(session, fx, fy) = {
    let (width, height) = first_window_size(session)
    (width * to_float(fx) / POINT_PARTS_AS_FLOAT, height * to_float(fy) / POINT_PARTS_AS_FLOAT)
}

// The pointer targets on the first window's screen: `(gkey, x, y)`, their
// middles as shown.
fn fuzz_pointer_targets(session) = {
    let runtime = session.rt
    let keys = runtime_window_keys(runtime)
    if len(keys) == 0 => return []
    let frame = window_frame(runtime, keys[0])
    let window = gui_window(session)
    if frame == () || window == () => return []
    let mut targets = []
    for placement in frame.nodes {
        let role = placement.op.role
        if contains(POINTER_ROLES, role) || (role == "separator" && placement.op.focusable == true) => {
            let node = gui.read(window, "node", placement.gkey)
            let visible = node.visible
            if visible != () => { targets = targets + [(placement.gkey, visible[0] + visible[2] / 2.0, visible[1] + visible[3] / 2.0)] }
        }
    }
    targets
}

// Apply one action: `(session, the action as it was done)`, the second
// with its target made concrete, for the report.
fn apply_fuzz_action(session, action) = {
    let verb = action.do
    if verb == "press" => (press(session, action.chord), action)
    else if verb == "type" => (type_text(session, action.text), action)
    else if verb == "paste" => (paste(session, action.text), action)
    else if verb == "compose" => (compose(session, action.pre, action.text), action)
    else if verb == "target" => {
        let targets = fuzz_pointer_targets(session)
        if len(targets) == 0 => (session, action) else => {
            let (key, x, y) = targets[action.pick % len(targets)]
            // a raise in the click says what was clicked (the report has
            // only the action as it was drawn: "no target")
            let clicked = match attempt(() => click_at(session, x, y)) { Ok(v) => v, Err(error) => raise(show(error) + " (a click at (" + str.fixed(x, 1) + ", " + str.fixed(y, 1) + "), on " + show(key) + ")") }
            (clicked, #{ ...action, "key": key, "x": x, "y": y })
        }
    }
    else if verb == "click" => {
        let (x, y) = first_window_point(session, action.fx, action.fy)
        (click_at(session, x, y), #{ ...action, "x": x, "y": y })
    }
    else if verb == "wheel" => {
        let (x, y) = first_window_point(session, action.fx, action.fy)
        (scroll_at(session, x, y, action.dy), #{ ...action, "x": x, "y": y })
    }
    else if verb == "hover" => {
        let (x, y) = first_window_point(session, action.fx, action.fy)
        (hover(session, (x, y)), #{ ...action, "x": x, "y": y })
    }
    else if verb == "drag" => {
        let (x0, y0) = first_window_point(session, action.fx, action.fy)
        let (x1, y1) = first_window_point(session, action.tx, action.ty)
        (drag(session, (x0, y0), (x1, y1)), map_merge(action, { x: x0, y: y0, x1: x1, y1: y1 }))
    }
    else if verb == "resize" => {
        let min_size = first_window_props(session).min ?? DEFAULT_MIN_WINDOW_SIZE
        let (least_width, least_height) = (to_float(min_size[0]), to_float(min_size[1]))
        let width = to_int(least_width + (MOST_WINDOW_WIDTH - least_width) * to_float(action.fw) / POINT_PARTS_AS_FLOAT)
        let height = to_int(least_height + (MOST_WINDOW_HEIGHT - least_height) * to_float(action.fh) / POINT_PARTS_AS_FLOAT)
        (resize(session, width, height), map_merge(action, { w: width, h: height }))
    }
    else if verb == "scale" => (scale(session, action.factor), action)
    else if verb == "advance" => (advance(session, action.ms), action)
    else if verb == "invoke" => (invoke(session, action.id), action)
    else if verb == "close" => (close(session), action)
    else if verb == "answer" => {
        let in_flight = map_values(session.rt.inflight)
        if len(in_flight) == 0 => (session, action) else => {
            let ids = sort(map(in_flight, (effect) => effect.id))
            let id = ids[action.pick % len(ids)]
            let effect_record = filter(in_flight, (effect) => effect.id == id)[0]
            let tag = effect_record.tag
            let kind = effect_record.fx.fx
            let shaper = action.shaper
            let own = if shaper == () => () else => shaper(kind, tag, action.shape, effect_record.fx)
            let result = own ?? fuzz_effect_answer(action.shape, kind, effect_record.fx.kind)
            (answer(session, tag, result), map_merge(action, { tag: tag, result: result }))
        }
    }
    else => (session, action)
}

// Run a session: `#{ done, failure }`, `failure` `()` when it held, else
// `#{ at, kind, message }`; `done` the actions as they were done.
fn run_fuzz_session(program, opts, actions) = {
    let budget = opts.budget_ms ?? 1000
    let drive_options = map_merge({ size: opts.size ?? DEFAULT_WINDOW_SIZE, effects: opts.effects ?? #{}, unanswered: "pending" }, opts.drive ?? #{})
    let start = opts.start
    let started = attempt(() => if start == () => drive(program, drive_options) else => start())
    let first_session = match started { Ok(session) => session, Err(error) => return { done: [], failure: { at: 0, kind: "raise", message: error } } }
    let mut session = first_session
    let mut done = []
    let shaper = opts.answers
    // every field's selection when a wheel or a drag last moved the view:
    // a caret it scrolled away is not judged until its selection moves
    let mut away = #{}
    for (index, drawn_action) in enumerate(actions) {
        let action = if shaper != () && drawn_action.do == "answer" => map_set(drawn_action, "shaper", shaper) else => drawn_action
        let step_started_at = time.monotonic()
        let outcome = attempt(() => apply_fuzz_action(session, action))
        let took = time.monotonic() - step_started_at
        match outcome {
            Err(error) => return { done: done + [action], failure: { at: index + 1, kind: "raise", message: error } },
            Ok(pair) => {
                session = pair[0]
                done = done + [pair[1]]
            }
        }
        // the world outside answering what the step asked (`after`: a real
        // child the session talks to), before the frame is judged
        let after_step = opts.after
        if after_step != () => {
            match attempt(() => after_step(session)) {
                Err(error) => return { done: done, failure: { at: index + 1, kind: "raise", message: error } },
                Ok(answered_session) => { session = answered_session }
            }
        }
        if session.rt.quit != () => return { done: done, failure: () }
        // a wheel or a drag may take the view away from a field's caret,
        // as a person scrolling does: its caret is judged again once its
        // selection moves
        let verb = action.do
        if verb == "wheel" || verb == "drag" => { away = field_selections_by_window(session) }
        let problems_at_once = filter(invariants(session), (problem) => !is_problem_from_scrolling(session, away, problem))
        // a frame judged mid-animation (a panel sliding in with the focus
        // in it) is judged again once the animation has run: the clock
        // advanced, as a step of the session
        let problems = if len(problems_at_once) == 0 || !is_animation_running(session) => problems_at_once else => {
            let wait_action = { do: "advance", ms: ANIMATION_WAIT_MS }
            session = advance(session, ANIMATION_WAIT_MS)
            done = done + [wait_action]
            filter(invariants(session), (problem) => !is_problem_from_scrolling(session, away, problem))
        }
        if len(problems) > 0 => return { done: done, failure: { at: index + 1, kind: problems[0].kind, message: problems[0].detail } }
        if took > to_float(budget) => return { done: done, failure: { at: index + 1, kind: "slow", message: "the step " + fuzz_action_to_code(last_of_pair(done)) + " took " + to_string(to_int(took)) + " ms (budget " + to_string(budget) + ")" } }
    }
    { done: done, failure: () }
}

fn last_of_pair(items) = items[len(items) - 1]

// Every window's fields' selections, `#{ window: #{ key: selection } }`,
// each with what had the focus there (`" focus"`).
fn field_selections_by_window(session) = {
    let runtime = session.rt
    fold(runtime_window_keys(runtime), #{}, (by_window, window_key) => {
        let window = gui_window(session, window_key)
        let frame = window_frame(runtime, window_key)
        if window == () || frame == () => return by_window
        let fields = fold(filter(frame.nodes, (placement) => placement.op.edit != ()), #{}, (selections, placement) => map_set(selections, placement.gkey, gui.read(window, "selection", placement.gkey)))
        map_set(by_window, window_key, map_set(fields, FOCUS_KEY, gui.read(window, "focus")))
    })
}

// The focus of window `window_key` left where it was when the view last moved (a
// wheel, a drag): scrolled out of sight by the person, as a person may
// (in a window since gone behind another too: a tab opened over it).
fn is_focus_scrolled_away(session, away, window_key) = {
    let window = gui_window(session, window_key)
    let was = map_get(away, window_key) ?? #{}
    let focus = if window == () => () else => gui.read(window, "focus")
    focus != () && map_has_key(was, FOCUS_KEY) && map_get(was, FOCUS_KEY) == focus
}

// The focused field's caret in window `window_key` scrolled away by the person:
// its selection as it was when the view last moved.
fn is_caret_scrolled_away(session, away, window_key) = {
    let window = gui_window(session, window_key)
    let was = map_get(away, window_key) ?? #{}
    let focus = if window == () => () else => gui.read(window, "focus")
    focus != () && map_has_key(was, focus) && map_get(was, focus) == gui.read(window, "selection", focus)
}

// A problem that is the person's own scrolling: a caret or a focus out
// of sight in its window since the view there last moved.
fn is_problem_from_scrolling(session, away, problem) = problem.kind == "caret" && is_caret_scrolled_away(session, away, problem.window) || problem.kind == "focus" && is_focus_scrolled_away(session, away, problem.window)

// An animation running: an interval at a frame's rate (≤ 33 ms) subscribed.
fn is_animation_running(session) = len(filter(map_values(session.rt.subs ?? #{}), (subscription) => {
    let sub = subscription.sub
    sub.sub == "every" && sub.ms ?? 1000 <= ANIMATION_FRAME_MS
})) > 0

// The shortest prefix-and-subset of `actions` still failing as `kind`.
fn shrink_fuzz_actions(program, opts, actions, kind, budget) = {
    let mut kept = actions
    let mut tries = 0
    let mut chunk = max(1, len(kept) / 2)
    while chunk >= 1 && tries < budget {
        let mut position = 0
        let mut removed = false
        while position < len(kept) && tries < budget {
            let candidate = take(kept, position) + skip(kept, position + chunk)
            tries = tries + 1
            let failure = run_fuzz_session(program, opts, candidate).failure
            if failure != () && failure.kind == kind => {
                kept = take(candidate, failure.at)
                removed = true
            } else => { position = position + chunk }
        }
        if !removed => { chunk = chunk / 2 }
    }
    kept
}

fn fuzz_text_literal(value) = meta.lit(if str.length(value) > LITERAL_MOST_CHARACTERS => "…" + to_string(str.length(value)) + " characters…" else => value)

fn fuzz_point_literal(action, x_key, y_key) = "(" + str.fixed(map_get(action, x_key), 1) + ", " + str.fixed(map_get(action, y_key), 1) + ")"

/// An action as the driver's call that does it.
share fn fuzz_action_to_code(action) = {
    let verb = action.do
    if verb == "press" => "press(" + meta.lit(action.chord) + ")"
    else if verb == "type" => "type_text(" + fuzz_text_literal(action.text) + ")"
    else if verb == "paste" => "paste(" + fuzz_text_literal(action.text) + ")"
    else if verb == "compose" => "compose(" + meta.lit(action.pre) + ", " + fuzz_text_literal(action.text) + ")"
    else if verb == "target" => if action.key == () => "/* no target on screen */" else => "click_at(" + str.fixed(action.x, 1) + ", " + str.fixed(action.y, 1) + ")  // " + action.key
    else if verb == "click" => if action.x == () => "/* a click */" else => "click_at(" + str.fixed(action.x, 1) + ", " + str.fixed(action.y, 1) + ")"
    else if verb == "wheel" => if action.x == () => "/* a wheel */" else => "scroll_at(" + str.fixed(action.x, 1) + ", " + str.fixed(action.y, 1) + ", " + to_string(action.dy) + ")"
    else if verb == "hover" => if action.x == () => "/* a hover */" else => "hover(" + fuzz_point_literal(action, "x", "y") + ")"
    else if verb == "drag" => if action.x == () => "/* a drag */" else => "drag(" + fuzz_point_literal(action, "x", "y") + ", " + fuzz_point_literal(action, "x1", "y1") + ")"
    else if verb == "resize" => if action.w == () => "/* a resize */" else => "resize(" + to_string(action.w) + ", " + to_string(action.h) + ")"
    else if verb == "scale" => "scale(" + to_string(action.factor) + ")"
    else if verb == "advance" => "advance(" + to_string(action.ms) + ")"
    else if verb == "invoke" => "invoke(" + meta.lit(action.id) + ")"
    else if verb == "close" => "close()"
    else if action.tag == () => "/* nothing in flight to answer */"
    else => "answer(" + meta.lit(action.tag) + ", " + fuzz_text_literal(show(action.result)) + ")"
}

/// Fuzz `program` without raising: `#{ ok, rounds, steps, failure }`, a
/// failure `#{ round, seed, kind, message, steps, shrunk_from, code }`.
share fn fuzz_report(program, options = #{}) = {
    let rounds = options.rounds ?? 10
    let steps = options.steps ?? 30
    let seed = options.seed ?? 1
    let vocab = fuzz_vocabulary(program)
    let ids = map(program.commands ?? [], (command) => command.id)
    for round_index in 0..rounds {
        let actions = fuzz_actions(seed * ROUND_SEED_STEP + round_index, steps, vocab, ids)
        let first_run = run_fuzz_session(program, options, actions)
        let failure = first_run.failure
        if failure != () => {
            let failing = take(actions, failure.at)
            let small = shrink_fuzz_actions(program, options, failing, failure.kind, options.shrink_budget ?? 120)
            let again = run_fuzz_session(program, options, small)
            let final_failure = again.failure ?? failure
            let done = if again.failure == () => first_run.done else => again.done
            let code = "drive(PROGRAM, " + meta.lit({ size: options.size ?? DEFAULT_WINDOW_SIZE, unanswered: "pending" }) + ")" + join(map(done, (action) => "\n    |> " + fuzz_action_to_code(action)), "")
            return { ok: false, rounds: round_index + 1, steps: steps, failure: { round: round_index, seed: seed, kind: final_failure.kind, message: final_failure.message, steps: done, shrunk_from: len(failing), code: code } }
        }
    }
    { ok: true, rounds: rounds, steps: steps, failure: () }
}

/// Fuzz `program` (see the module notes) and fail with the shrunk session
/// when anything breaks. Answers the number of steps run otherwise.
share fn fuzz(program, options = #{}) = {
    let report = fuzz_report(program, options)
    if report.ok => return report.rounds * report.steps
    let failure = report.failure
    refuse("loom.fuzz: " + failure.kind + " after " + to_string(len(failure.steps)) + " steps (shrunk from " + to_string(failure.shrunk_from) + ", round " + to_string(failure.round) + ", seed " + to_string(failure.seed) + "):\n  " + failure.message + "\nreproduce with:\n  " + failure.code)
    0
}

test "a dialog answers a list of paths only when it chooses many" {
    for x in 0..300 {
        for sub in ["folder", "open", "save"] {
            match fuzz_effect_answer(x, "dialog", sub) { Ok(v) => assert(typeof(v) != "List"), Err(e) => assert(true) }
        }
    }
    assert(len(filter(0..300, (x) => match fuzz_effect_answer(x, "dialog", "open_many") { Ok(v) => typeof(v) == "List", Err(e) => false })) > 0)
}
