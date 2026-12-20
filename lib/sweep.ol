//! sweep — every state at every size, scale, and theme, against the
//! invariants (SPEC §10).
//!
//! `sweep(program, states, options)` renders each state — a model, or a
//! session from `drive` (its focus, scroll, and open layers kept) — at
//! window sizes from the declared minimum to 2560×1600 in every context
//! of SPEC §11: light, dark, and high contrast on each, the text at 200%,
//! Reduce Motion, Reduce Transparency (dark, where it shows most), and
//! right to left when the program declares `"rtl": true`; the light
//! context also at scale factors 1.5 and 2 (a scale changes the pixels,
//! not the layout). At each it checks lib/invariants.ol in full: text
//! cut, the focus on screen with a 3:1 indicator, text contrast of 4.5:1
//! (3:1 large), pointer targets of 24×24 that the keyboard reaches,
//! pictures that say what they show, one modal window at a time, and a
//! focused field's caret. `options.themes` adds token sets of its own (a
//! map of name to tokens over the program's), each swept in light.
//!
//! The default grid is the minimum and four common widths by the minimum
//! and four common heights; `options.full` (or LOOM_SWEEP=full) walks a
//! finer one, and `options.sizes` names the sizes itself; `options.contexts`
//! names the contexts.

use lib.test { drive, set_model, resize_scaled, retheme, set_context }
use lib.invariants { invariants }
use lib.message { refuse }
use lib.debug { is_map_or_record }

/// The widths of the default sweep beyond the declared minimum.
share let SWEEP_WIDTHS = [640, 1024, 1440, 2560]
/// The heights of the default sweep beyond the declared minimum.
share let SWEEP_HEIGHTS = [480, 768, 1080, 1600]
/// The scale factors every size is checked at in the first context.
share let SWEEP_SCALES = [1.0, 1.5, 2.0]

/// The contexts every size is checked in: `#{ name, dark, contrast, text,
/// rtl }`.
share let SWEEP_CONTEXTS = [
    { name: "light" },
    { name: "dark", dark: true },
    { name: "contrast", contrast: true },
    { name: "contrast dark", dark: true, contrast: true },
    { name: "text 200%", text: 2.0 },
    { name: "reduce motion", reduce_motion: true },
    { name: "reduce transparency", reduce_transparency: true, dark: true }
]

// The least size of a window that declares none.
let LEAST_SIZE_UNDECLARED = (320, 240)
// The size a model's window opens at before each size is visited.
let SWEEP_OPENING_SIZE = (800, 600)
// The full sweep's grid: from a step past the least size to the largest, by a stride.
let FULL_SWEEP_LARGEST_WIDTH = 2560
let FULL_SWEEP_FIRST_WIDTH_STEP = 80
let FULL_SWEEP_WIDTH_STRIDE = 160
let FULL_SWEEP_LARGEST_HEIGHT = 1600
let FULL_SWEEP_FIRST_HEIGHT_STEP = 60
let FULL_SWEEP_HEIGHT_STRIDE = 120

// A program whose windows are all laid out right to left.
fn program_with_rtl_windows(program) = map_set(program, "view", (model) => {
    let windows = map_get(program, "view")(model)
    let flip = (w) => if w == () => w else => map_set(w, "props", map_set(w.props, "dir", "rtl"))
    if typeof(windows) == "List" => map(windows, flip) else => flip(windows)
})

fn is_full_sweep_requested() = match os.get_env("LOOM_SWEEP") { Ok(v) => v == "full", Err(e) => false }

fn least_window_size(program, session) = {
    let runtime = session.rt
    let keys = runtime.order
    let props = if len(keys) == 0 => #{} else => map_get(runtime.windows, keys[0]).props ?? #{}
    let declared = props.min
    if declared == () => LEAST_SIZE_UNDECLARED else => (to_int(declared[0]), to_int(declared[1]))
}

/// The sizes a sweep visits under `options` for a window whose least size
/// is `least`.
share fn sweep_sizes(options, least) = {
    if options.sizes != () => return options.sizes
    let full = options.full == true || is_full_sweep_requested()
    let widths = [least[0]] + filter(if full => range(least[0] + FULL_SWEEP_FIRST_WIDTH_STEP, FULL_SWEEP_LARGEST_WIDTH + 1, FULL_SWEEP_WIDTH_STRIDE) + [FULL_SWEEP_LARGEST_WIDTH] else => SWEEP_WIDTHS, (w) => w > least[0])
    let heights = [least[1]] + filter(if full => range(least[1] + FULL_SWEEP_FIRST_HEIGHT_STEP, FULL_SWEEP_LARGEST_HEIGHT + 1, FULL_SWEEP_HEIGHT_STRIDE) + [FULL_SWEEP_LARGEST_HEIGHT] else => SWEEP_HEIGHTS, (h) => h > least[1])
    let mut sizes = []
    for width in widths { for height in heights { sizes = sizes + [(width, height)] } }
    sizes
}

// A state as a session: a session is used as it is; a model is shown by
// a fresh one, its window opened at 800×600 (each size is visited from there).
fn sweep_state_to_session(program, state) = if is_map_or_record(state) && state.rt != () && state.io != () => state
    else => set_model(drive(program, { unanswered: "pending", size: SWEEP_OPENING_SIZE }), state)

/// Every problem of every state at every size, scale, and theme: a list
/// of `#{ state, size, scale, theme, kind, window, detail }` (empty when
/// the program is sound).
share fn sweep_report(program, states, options = #{}) = {
    let scales = options.scales ?? SWEEP_SCALES
    let rtl = program.rtl == true
    let contexts = (options.contexts ?? SWEEP_CONTEXTS + (if rtl => [{ name: "right to left", rtl: true }] else => [])) +
        map(entries(options.themes ?? #{}), (name_and_tokens) => { name: name_and_tokens[0], tokens: name_and_tokens[1] })
    let mut problems = []
    for (state_index, state) in enumerate(states) {
        for (context_index, context) in enumerate(contexts) {
            // a session in the context: right to left is the program's own
            // layout, so it starts afresh; the rest are the system's settings
            let base = if context.rtl == true => sweep_state_to_session(program_with_rtl_windows(program), if is_map_or_record(state) && state.rt != () => state.rt.model else => state) else => sweep_state_to_session(program, state)
            let themed = if context.tokens != () => retheme(base, context.tokens) else => base
            let session_in_context = set_context(themed, { dark: context.dark == true, contrast: context.contrast == true, text: context.text ?? 1.0,
                                            reduce_motion: context.reduce_motion == true, reduce_transparency: context.reduce_transparency == true })
            let sizes = sweep_sizes(options, least_window_size(program, session_in_context))
            for size in sizes {
                for scale in (if context_index == 0 => scales else => [1.0]) {
                    let session = resize_scaled(session_in_context, size[0], size[1], scale)
                    // every size starts from the same state while the engine's
                    // window keeps the last size's patch, so what the engine
                    // holds is not this frame's: the checks read the frame
                    for problem in invariants(session, { full: true, lost: false }) {
                        problems = problems + [map_merge(problem, { state: state_index, size: size, scale: scale, theme: context.name })]
                    }
                }
            }
        }
    }
    problems
}

fn describe_sweep_problem(problem) = "state " + to_string(problem.state) + " at " + to_string(problem.size[0]) + "×" + to_string(problem.size[1]) +
    " ×" + to_string(problem.scale) + " (" + problem.theme + "): " + problem.kind + ": " + problem.detail

/// Sweep `program` over `states` (see the module notes) and fail with the
/// problems found, the first of each kind named with where it showed.
/// Answers the number of frames checked when there are none.
share fn sweep(program, states, options = #{}) = {
    let problems = sweep_report(program, states, options)
    if len(problems) == 0 => return len(states)
    let mut kinds = []
    for problem in problems { if !contains(kinds, problem.kind) => { kinds = kinds + [problem.kind] } }
    let firsts = map(kinds, (kind) => describe_sweep_problem(filter(problems, (p) => p.kind == kind)[0]))
    let counts = map(kinds, (kind) => kind + " ×" + to_string(len(filter(problems, (p) => p.kind == kind))))
    refuse("loom.sweep: " + to_string(len(problems)) + " problems (" + join(counts, ", ") + "); the first of each:\n  - " + join(firsts, "\n  - "))
    0
}
