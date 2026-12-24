//! engine — the runtime: messages, effects, ownership, windows, one frame
//! per turn.
//!
//! Heddle's engine (heddle/lib/engine.ol) with windows for a terminal.
//! The runtime is a state machine over plain data, so the real loop
//! (lib/run.ol) and the test driver (lib/test.ol) run the same code:
//!
//!   new_runtime(program, options) a runtime for `program` (see `program_of`)
//!   boot_runtime(runtime)        the boot check, `init`, the first frame
//!   run_runtime_turn(runtime, items) one turn over a batch of inbox items:
//!                           `#{ src: "input", event, window }` (a `gui`
//!                           event and the key of its window),
//!                           `#{ src: "fx", answer }`, `#{ src: "tick", now }`
//!   drain_runtime_outputs(runtime)       what the turn asks of the outside world:
//!                           windows to open and close, patches to apply,
//!                           effects to perform, requests to cancel
//!
//! **Windows are part of the view.** `view(model)` answers window nodes;
//! a window opens when its key appears and closes when it leaves. The
//! close button sends the window's `on_close`; with none, closing the
//! last open window quits.
//!
//! **Effects** leave as requests (`#{ id, fx }`) and come back as answers
//! (`#{ id, kind, … }`), keyed: a request under a key in flight cancels
//! the older one (its late answer is dropped), and an effect whose
//! `owner` — a node key or a window key — leaves the view is cancelled.

use lib.view { role_of, key_of, prop, prop_or, children_of, windows_of, tree_rows, start_memo_frame, memo_size }
use lib.layout { layout, layout_ctx, placement, focus_order, mirror_frame, ring_frame, reset_layout_model_reads, layout_model_read_count }
use lib.diff { frame_patch_of }
use lib.commands { command_table_of, command_for_key_event, command_by_id, check_commands, menu_base, menu_checked, menu_checks, menu_toggles, chord_of }
use lib.message { msg, message_of, refuse }
use lib.effects { ASYNC_EFFECTS, DIRECT_EFFECTS }
use lib.theme { theme }
use lib.fonts { theme_fonts }
use lib.debug { DEBUG_INSTRUMENTS_ON, DEBUG_HUD_ON, record_window_laid_out, has_debug_flag, is_map_or_record }
use lib.hud { hud_layer }
use lib.inspector { INSPECTOR_ON, inspector_layer }
use lib.menubar { menu_bar_menu_for_chord, MENU_BAR_KEY, MENU_BAR_MENU_KEY, MENU_BAR_OPEN, MENU_BAR_HOVER, MENU_BAR_PICK, MENU_BAR_CLOSE, menu_bar_view, menu_bar_menu_view, menu_bar_rows, menu_has_rows, menus_with_edit, key_input_of_chord, next_choosable_row, next_menu_title, menu_bar_item_key }
use lib.dnd { DRAG_SLOP, zone_accepts_drag_kind, drag_ghost_of_node, drag_overlay_layers, drag_overlay_layer, drop_zone_outline, drop_insertion_among_rows, drop_side_at_point, drop_side_box, tree_row_drag_ghost, tree_row_drag_ghost_width }

// ── programs ─────────────────────────────────────────────────────────

fn present_arm_tables(table_1, table_2, table_3, table_4, table_5, table_6, table_7, table_8) = filter([table_1, table_2, table_3, table_4, table_5, table_6, table_7, table_8], (t) => t != ())

/// Tables of arms merged into one `update`: each table maps a message tag
/// to `(model, msg) => (model, effects)`. A tag two tables both claim is
/// refused when the program boots. A message no arm claims leaves the
/// model as it is.
share fn arms(table_1, table_2 = (), table_3 = (), table_4 = (), table_5 = (), table_6 = (), table_7 = (), table_8 = ()) = {
    let tables = present_arm_tables(table_1, table_2, table_3, table_4, table_5, table_6, table_7, table_8)
    let mut merged = #{}
    let mut problems = []
    for (i, arm_table) in enumerate(tables) {
        for (tag, arm) in entries(arm_table) {
            if map_has_key(merged, tag) => { problems = problems + ["the tag \"" + tag + "\" is claimed by two tables of arms (" + to_string(i + 1) + " and an earlier one)"] }
            else => { merged = map_set(merged, tag, arm) }
        }
    }
    let update = (model, message) => {
        let arm = map_get(merged, message.tag)
        if arm == () => (model, []) else => arm(model, message)
    }
    { arms: true, update: update, tags: sort(map_keys(merged)), problems: problems }
}

/// A program spec with its defaults: `init`, `update` (a function or
/// `arms(...)`), `view`, `subscriptions`, `commands`, `name`, `theme`,
/// `appearance` (`"system"`, the default: the theme follows the system's
/// appearance; `"light"` or `"dark"`; or a function of the model
/// answering one), `handles` (the tags `update` handles, for the boot
/// check), `builtin_commands` (default true), `runtime_messages` (deliver
/// `loom.resize`, `loom.focused`, `loom.settings`, `loom.front` (a
/// window made key, its key the message's `win`), and the application's
/// own: `loom.open` with the paths it was asked to open, `loom.urls` with
/// the URLs in a scheme it declares it was asked to open, `loom.new_tab`
/// from a tab bar's + button, `loom.tabs` with a window's tabs as they
/// stand, `#{ window, tabs }`, `loom.history` with "back" or "forward"
/// when the mouse's button of that name is pressed, its `win` the window). A quit from outside (the Dock's Quit,
/// AppleScript's, a logout or a shutdown; an engine with `quit_hold`)
/// sends what ⌘Q sends: the program's command bound to it, else
/// `loom.quit`; the application ends once the program has. A message a window's input made says which
/// window (`win`).
share fn program_of(spec) = {
    let update = spec.update
    let is_arms = is_map_or_record(update) && update.arms == true
    {
        init: spec.init ?? ((args) => (#{}, [])),
        update: if is_arms => update.update else => update ?? ((model, message) => (model, [])),
        tags: if is_arms => update.tags else => spec.handles,
        arm_problems: if is_arms => update.problems else => [],
        view: spec.view,
        subscriptions: spec.subscriptions,
        commands: spec.commands ?? [],
        builtin_commands: spec.builtin_commands != false,
        name: spec.name ?? "Loom",
        theme: spec.theme,
        appearance: spec.appearance,
        runtime_messages: spec.runtime_messages == true,
        spec: spec
    }
}

fn program_field(runtime, field_name) = map_get(runtime.program, field_name)

/// The appearance the program shows in: its `appearance` (`"light"`,
/// `"dark"`, or `"system"`; or a function of the model answering one),
/// `"system"` when it says none.
share fn runtime_appearance(runtime) = {
    let appearance = program_field(runtime, "appearance")
    let chosen = if typeof(appearance) == "Function" => appearance(runtime.model) else => appearance
    if chosen == "light" || chosen == "dark" => chosen else => "system"
}

/// The settings the theme is made in: the system's, the dark appearance
/// as the program chose when it overrides the system's.
share fn runtime_theme_settings(runtime) = {
    let appearance = runtime_appearance(runtime)
    let context = runtime.ctx
    if appearance == "system" => context else => map_set(context, "dark", appearance == "dark")
}

/// The program's own tokens now: its `theme` — a map, or a function of
/// the model answering one (a theme chosen while it runs: an editor's
/// colour themes, a plugin's). A change lays every window out again.
share fn program_theme_tokens(runtime) = {
    let own_theme = program_field(runtime, "theme")
    if typeof(own_theme) == "Function" => own_theme(runtime.model) else => own_theme
}

/// The theme now: the set the settings ask for (the system's, or the
/// appearance the program chose), the program's tokens over it.
share fn runtime_theme(runtime) = theme(program_theme_tokens(runtime), runtime_theme_settings(runtime))

// A theme's type made the engine's (lib/fonts.ol): its own function, as
// a newer engine's call is (the frame stays on the bytecode tier).
fn register_theme_token_fonts(over) = {
    let tokens = if is_map_or_record(over) => over else => #{}
    theme_fonts({ font_files: tokens.font_files, font_body: tokens.font_body, font_mono: tokens.font_mono })
}

/// `tokens` over a program's `theme` (a map, or a function of the model).
share fn theme_merged(own, tokens) = {
    if typeof(own) == "Function" => return (model) => map_merge(tokens_or_empty(own(model)), tokens)
    map_merge(tokens_or_empty(own), tokens)
}

fn tokens_or_empty(tokens) = tokens ?? #{}

// Every window laid out afresh: the memo holds operations styled by the
// theme it was made in.
fn forget_all_window_layouts(runtime) = #{ ...runtime, "windows": fold(entries(runtime.windows), #{}, (windows_so_far, key_and_window) => map_set(windows_so_far, key_and_window[0], map_set(key_and_window[1], "memo", #{}))), "dirty": true }

/// The system's settings changed (an `appearance` event, or a test):
/// `context` over the current ones. A change of set lays everything out
/// again, and the program hears `loom.settings` (the settings now: `dark`,
/// `contrast`, `reduce_motion`, `reduce_transparency`, `accent`, `text`;
/// once at boot too) when it takes the runtime's messages.
share fn set_runtime_context(runtime, context) = {
    let old = runtime.ctx
    let next = map_merge(old, context)
    if next == old => runtime else => {
        let relaid = forget_all_window_layouts(map_set(runtime, "ctx", next))
        let text_size = next.text
        let zoomed = if text_size != old.text => map_set(relaid, "zooms", relaid.zooms + map(relaid.order, (k) => (k, text_size))) else => relaid
        if runtime.booted == true && program_field(runtime, "runtime_messages") => enqueue_message(zoomed, map_set(msg("loom.settings", next), "source", "runtime")) else => zoomed
    }
}

// The next text size up (`direction` 1), down (-1), or the actual size (0).
fn step_text_size(runtime, direction) = {
    let current = runtime.ctx.text
    let text_size = if direction == 0 => 1.0
        else if direction > 0 => fold(TEXT_STEPS, TEXT_STEPS[len(TEXT_STEPS) - 1], (nearest, step) => if step > current + 0.001 && step < nearest => step else => nearest)
        else => fold(TEXT_STEPS, TEXT_STEPS[0], (nearest, step) => if step < current - 0.001 && step > nearest => step else => nearest)
    set_runtime_context(runtime, { text: text_size })
}

// Is window `window_key` laid out right to left?
fn is_window_right_to_left(runtime, window_key) = {
    let window = runtime_window(runtime, window_key)
    window.props.dir == "rtl"
}

/// The system's settings a runtime starts in (SPEC §11): the appearance,
/// high contrast, reduced motion, reduced transparency, the accent colour
/// the person chose (`"#rrggbb"`, or `()` when the platform does not say),
/// and the text size.
share let DEFAULT_CONTEXT = { dark: false, contrast: false, reduce_motion: false, reduce_transparency: false, accent: (), text: 1.0 }

/// The text sizes `mod+=` and `mod+-` step through.
share let TEXT_STEPS = [0.85, 1.0, 1.15, 1.3, 1.5, 1.75, 2.0]

/// A runtime for `spec`. `options`: `now` (ms), `args`, `context` (the
/// system's settings, over `DEFAULT_CONTEXT`), `context_menus` (how a
/// node's `context` menu shows: `"native"` the platform's, `"drawn"`
/// Loom's action menu, `"state"` kept for a test to read — the default),
/// `menu_bar` (`"drawn"`: the menu bar drawn in each window, lib/menubar.ol,
/// where the platform has none of its own; `"off"`, the default: the
/// menus are only said, for the platform's bar or a test).
share fn new_runtime(spec, options = #{}) = {
    let program = program_of(spec)
    {
        program: program, model: (), table: command_table_of(program.commands, program.builtin_commands),
        now: options.now ?? 0, args: options.args ?? [],
        windows: #{}, order: [], revs: #{}, scrolls: #{}, ats: #{}, ranges: #{}, scroll_owner: #{}, scroll_ops: [], open: #{}, unfollow: #{}, drag: (), canvas_hover: (), canvas_grab: (), focus_req: (), menu_sent: (),
        dnd: (), files: (), origins: #{}, fronts: [], actions_menu: (), say: (), said: 0, view_cache: (),
        ctx_mode: options.context_menus ?? "state", ctx_menu: (), context_menus: [],
        menu_bar: { mode: options.menu_bar ?? "off", open: () },
        inflight: #{}, next_id: 1, timers: [], subs: #{},
        queue: [], dirty: true, frames: 0,
        opens: [], closes: [], patches: [], requests: [], cancels: [], ended: [], direct: [], announce: [], problems: [], reported: #{}, menu: (),
        quit: (), refused: (), dropped: 0, booted: false, asked: [], last_msg: (),
        ctx: map_merge(DEFAULT_CONTEXT, options.context ?? #{}), zooms: [], looks: [], sets: [], look: (),
        contain: options.contain == true, raised: 0,
        // the asynchronous kinds an app's performer adds (lib/perform.ol's
        // `performer`): requests as Loom's own are, not refused
        fx_kinds: options.kinds ?? []
    }
}

// ── the boot check ───────────────────────────────────────────────────

// A message spelled `"a:b"` reads as tag `a` with argument `b`. When no
// arm claims `a` but one claims the whole `"a:b"`, the spelling meant
// the tag and the message would go nowhere, silently.
fn colon_tag_problem(tags, spelled, where) = {
    if tags == () || typeof(spelled) != "String" => return ()
    let colon_at = str.index_of(spelled, ":")
    if colon_at == () => return ()
    let head = str.substring(spelled, 0, colon_at)
    if contains(tags, head) || !contains(tags, spelled) => ()
    else => where + ": the message \"" + spelled + "\" reads as the tag \"" + head + "\" with the argument \"" + str.substring(spelled, colon_at + 1, str.length(spelled)) + "\", and no arm claims \"" + head + "\"; the arm \"" + spelled + "\" never hears it — name the tag without a colon (\"" + str.replace(spelled, ":", ".") + "\")"
}

// Every message a view spells (a prop named `msg` or `on_…`), as
// `(node key, prop, spelling)`.
fn view_message_spellings(node, spellings_so_far) = {
    if !is_map_or_record(node) && typeof(node) != "Object" && typeof(node) != "JsonObject" => return spellings_so_far
    let props = node.props
    let mut spellings = spellings_so_far
    if props != () => {
        for prop_name in map_keys(props) {
            if prop_name == "msg" || str.starts_with(prop_name, "on_") => {
                let spelled = map_get(props, prop_name)
                if typeof(spelled) == "String" => { spellings = spellings + [(show(key_of(node)), prop_name, spelled)] }
            }
        }
    }
    for child in children_of(node) { spellings = view_message_spellings(child, spellings) }
    spellings
}

// The colon problems in a view, for the boot check.
fn view_colon_tag_problems(tags, view) = {
    let mut problems = []
    for window_node in windows_of(view) {
        for (key, prop_name, spelled) in view_message_spellings(window_node, []) {
            let problem = colon_tag_problem(tags, spelled, "node \"" + key + "\" (" + prop_name + ")")
            if problem != () => { problems = problems + [problem] }
        }
    }
    problems
}

// The first view's colon problems — only a program with a tag spelled
// with a colon can have one (a message "a:b" that reads as the tag "a"
// is a problem only when "a:b" is itself a tag), so for any other the
// view is neither made nor walked here: the boot pays for one view, the
// first frame's.
fn first_view_colon_tag_problems(tags, view, model) = {
    if tags == () || !has_colon_tags(tags) => return []
    view_colon_tag_problems(tags, view(model))
}

// Whether a tag is spelled with a colon, once a process for a list of tags.
fn has_colon_tags(tags) = {
    let cached = cell.get(COLON_TAGS_CACHE)
    if cached != () && is_safely_equal(cached[0], tags) => return cached[1]
    let has_colon = len(filter(tags, (t) => typeof(t) == "String" && str.contains(t, ":"))) > 0
    let _stored = cell.set(COLON_TAGS_CACHE, (tags, has_colon))
    has_colon
}

let COLON_TAGS_CACHE = cell(())

/// Every reason the program must not start.
share fn boot_problems(runtime) = {
    let program = runtime.program
    let missing_view = if program.view == () => ["the program has no view"] else => []
    missing_view + program.arm_problems + cached_command_problems(runtime.table, program.tags)
}

// The table's check, once a process for a table and its tags: a pure
// function of the two, and a suite or a bench boots one program hundreds
// of times (the last one checked is kept).
fn cached_command_problems(table, tags) = {
    let cached = cell.get(COMMAND_PROBLEMS_CACHE)
    if cached != () && is_safely_equal(cached[0], table) && is_safely_equal(cached[1], tags) => return cached[2]
    let problems = check_commands(table, tags)
    let _stored = cell.set(COMMAND_PROBLEMS_CACHE, (table, tags, problems))
    problems
}

let COMMAND_PROBLEMS_CACHE = cell(())

// Whether two values are equal, for a cache or a change test: a value
// that holds a function has no equality in olang (`==` raises on it, as
// on the function), so it reads as changed; the same value is equal to
// itself at once.
fn is_safely_equal(left, right) = unwrap_or(attempt(() => left == right), false)

/// Whether two view trees are the same tree: `==` where it answers, and
/// where a part holds a function (a context menu, a source's `_in` form)
/// that part compared piece by piece — a named function the same by its
/// name, a lambda never (it may capture anything). A window
/// shown again with the same tree keeps last frame's layout.
// How often a window that compares dearer than it lays out tries the
// comparison again (`render_runtime_frame`): every eighth frame.
let TREE_COMPARE_RETRY_FRAMES = 8

// A cost kept as a moving average (`()`: none yet).
fn moving_average_cost(previous, ms) = if previous == () => ms else => 0.7 * previous + 0.3 * ms

share fn is_same_view_tree(left, right) = match attempt(() => left == right) {
    Ok(same) => same,
    Err(_) => is_same_view_tree_part(left, right)
}

fn is_same_view_tree_part(left, right) = {
    let left_type = typeof(left)
    if left_type != typeof(right) => return false
    if left_type == "Function" => { let shown_name = show(left); return shown_name != "<function>" && shown_name == show(right) }
    if left_type == "List" || left_type == "Tuple" => {
        if len(left) != len(right) => return false
        let mut i = 0
        while i < len(left) { if !is_same_view_tree(left[i], right[i]) => return false; i = i + 1 }
        return true
    }
    if left_type == "Map" || left_type == "Object" || left_type == "JsonObject" => {
        let left_keys = map_keys(left)
        if len(left_keys) != len(map_keys(right)) => return false
        for k in left_keys { if !map_has_key(right, k) || !is_same_view_tree(map_get(left, k), map_get(right, k)) => return false }
        return true
    }
    false
}

// The menu bar's base for a table, once a process (a pure function of the
// table and the app's name, as the check is).
fn cached_menu_base(table, name) = {
    let cached = cell.get(MENU_BASE_CACHE)
    if cached != () && is_safely_equal(cached[0], table) && is_safely_equal(cached[1], name) => return cached[2]
    let base = menu_base(table, name)
    let _stored = cell.set(MENU_BASE_CACHE, (table, name, base, menu_toggles(base)))
    base
}

// The toggles of a base `cached_menu_base` made (kept with it), or found.
fn cached_menu_toggles(base) = {
    let cached = cell.get(MENU_BASE_CACHE)
    if cached != () && is_safely_equal(cached[2], base) => cached[3] else => menu_toggles(base)
}

let MENU_BASE_CACHE = cell(())

// The engine reads what a frame's placements say in one pass
// (`gui.flat_index`); an older one leaves it to render_runtime_frame's loop. The
// call is a function of its own: on an engine without it, only this
// function is left uncompiled, not render_runtime_frame with it.
let ENGINE_HAS_FLAT_INDEX = gui.platform().flat_index == true
// an engine that draws continuous corners (`gui.set`'s `corner`)
let ENGINE_HAS_CONTINUOUS_CORNERS = gui.platform().corner == true
// colours past sRGB (the theme's `wide`: its P3 tokens by their sRGB
// ones), on an engine that draws them (`gui.platform().wide_color`)
let ENGINE_HAS_WIDE_COLOR = gui.platform().wide_color == true
fn engine_flat_index(nodes, window_key) = gui.flat_index(nodes, window_key)

// ── messages and effects ─────────────────────────────────────────────

fn unpack_model_and_effects(what, returned, message) = {
    if typeof(returned) != "Tuple" || len(returned) != 2 => {
        refuse("loom: " + what + " must return (model, effects), got " + typeof(returned) + (if message == () => "" else => " for the message \"" + show(message.tag) + "\""))
        (returned, [])
    } else => {
        let effects = returned[1]
        (returned[0], if effects == () => [] else if typeof(effects) == "List" => effects else => [effects])
    }
}

fn cancel_effect_in_flight(runtime, key) = {
    let inflight_record = map_get(runtime.inflight, key)
    if inflight_record == () => runtime else => #{ ...runtime, "inflight": map_remove(runtime.inflight, key), "cancels": runtime.cancels + [inflight_record.id] }
}

fn cancel_timers_with_key(runtime, key) = map_set(runtime, "timers", filter(runtime.timers, (t) => t.key != key))

fn add_runtime_timer(runtime, due, key, message, kind, id, owner = ()) = {
    let cleared = cancel_timers_with_key(runtime, key)
    let timer = { due: due, key: key, msg: message, kind: kind, id: id, seq: cleared.next_id, owner: owner }
    #{ ...cleared, "timers": cleared.timers + [timer], "next_id": cleared.next_id + 1 }
}

fn enqueue_message(runtime, message) = map_set(runtime, "queue", runtime.queue + [message])

// The message ⌘Q sends: the command bound to it (the program's own, else
// Loom's `loom.quit`).
fn quit_command_message(runtime) = {
    let quit_chord = chord_of("mod+q")
    let found = filter(runtime.table ?? [], (command) => len(filter(command.keys ?? [], (k) => chord_of(k) == quit_chord)) > 0)
    if len(found) > 0 => first(found).msg else => msg("loom.quit")
}

// Writes kept for streams not started yet, at most.
share let WAITING_STREAM_WRITES_MAX = 256

fn newest_list_items(items, most) = if len(items) > most => skip(items, len(items) - most) else => items

fn apply_effect(runtime, effect) = {
    if !is_map_or_record(effect) || effect.fx == () => { refuse("loom: an effect must be a map from cmd, after, quit, …; got " + typeof(effect) + ": " + show(effect)); return runtime }
    let runtime_asked = map_set(runtime, "asked", runtime.asked + [effect])
    let kind = effect.fx
    let now = runtime_asked.now
    if kind == "quit" => map_set(runtime_asked, "quit", effect.code ?? 0)
    else if kind == "focus" => #{ ...runtime_asked, "focus_req": effect.key, "dirty": true }
    // a region following its end again (the frame scrolls it there)
    // a region scrolled to a place (`scroll_to`: put there when its window is next laid out)
    else if kind == "scroll_to" => runtime_asked |> map_set("scroll_want", map_set(runtime_asked.scroll_want ?? #{}, if typeof(effect.key) == "String" => effect.key else => show(effect.key), to_float(effect.y ?? 0.0))) |> map_set("dirty", true)
    else if kind == "scroll_end" => runtime_asked |> map_set("unfollow", map_remove(runtime_asked.unfollow, if typeof(effect.key) == "String" => effect.key else => show(effect.key))) |> map_set("dirty", true)
    else if kind == "announce" => announce_text(map_set(runtime_asked, "announce", runtime_asked.announce + [show(effect.text)]), show(effect.text), effect.urgent == true)
    else if kind == "show_actions" => open_actions_menu_for_key(runtime_asked, effect.key)
    else if kind == "show_context" => open_context_menu_for_key(runtime_asked, effect.key)
    else if kind == "send" => enqueue_message(runtime_asked, effect.msg)
    // where a window is on the screen: its content's top left and its size
    // (points), or `()` before the platform has said
    else if kind == "window_place" => {
        let window_key = effect.window ?? first(map_keys(runtime_asked.windows))
        let origin = if window_key == () => () else => map_get(runtime_asked.origins, window_key)
        let window = if window_key == () => () else => runtime_window(runtime_asked, window_key)
        let place = if origin == () || window.size == () => () else => (origin[0], origin[1], window.size[0], window.size[1])
        enqueue_message(runtime_asked, map_set(msg(effect.tag, place), "source", "runtime"))
    }
    else if kind == "commands" => {
        // the command table replaced (keys remapped while running): taken
        // when the boot check finds nothing wrong with it, else kept as it
        // was and the problems said
        let table = command_table_of(effect.commands, program_field(runtime_asked, "builtin_commands"))
        let problems = cached_command_problems(table, program_field(runtime_asked, "tags"))
        if len(problems) > 0 => { for problem in problems { println("loom: the new command table: " + problem) }; runtime_asked } else => runtime_asked |> map_set("table", table) |> map_set("menu_base", ()) |> map_set("dirty", true)
    }
    else if kind == "after" => add_runtime_timer(runtime_asked, now + max(0, effect.ms), effect.key, effect.msg, "after", (), effect.owner)
    else if kind == "cancel" => cancel_timers_with_key(cancel_effect_in_flight(runtime_asked, effect.key), "after:" + show(effect.key))
    else if kind == "write_stream" || kind == "resize_stream" => {
        // the stream's request: its child's input is written by the loop
        let mut id = ()
        for (key, inflight_record) in entries(runtime_asked.inflight) {
            let started_effect = inflight_record.fx
            if id == () && started_effect.tag == effect.tag && (started_effect.opts ?? #{}).stream == true => { id = inflight_record.id }
        }
        // a stream not started yet (listed by this turn's subscriptions)
        // takes it once it starts
        // a write before its stream starts waits for it — at most the last
        // WAITING_STREAM_WRITES_MAX (a stream that never starts, a session ended,
        // kept every write for the process's life)
        if id == () => map_set(runtime_asked, "stream_wait", newest_list_items((runtime_asked.stream_wait ?? []) + [effect], WAITING_STREAM_WRITES_MAX))
        else => map_set(runtime_asked, "direct", runtime_asked.direct + [map_set(effect, "id", id)])
    }
    else if contains(DIRECT_EFFECTS, kind) => map_set(runtime_asked, "direct", runtime_asked.direct + [effect])
    else if contains(ASYNC_EFFECTS, kind) => start_effect_request(runtime_asked, effect, now)
    // a kind the app's performer adds: keyed by `key`, else its tag
    else if contains(runtime_asked.fx_kinds ?? [], kind) => start_effect_request(runtime_asked, if effect.key == () => map_set(effect, "key", effect.tag) else => effect, now)
    else => { refuse("loom: unknown effect \"" + show(kind) + "\" (a kind of the app's own is named in its performer's `kinds`: lib/perform.ol's `performer`)"); runtime_asked }
}

fn start_effect_request(runtime, effect, now) = {
    let key = effect.key
    let without_older = cancel_effect_in_flight(runtime, key)
    let id = without_older.next_id
    let inflight_record = { id: id, fx: effect, owner: effect.owner, started: now, tag: effect.tag }
    let with_request = #{ ...without_older, "inflight": map_set(without_older.inflight, key, inflight_record), "next_id": id + 1, "requests": without_older.requests + [{ id: id, fx: effect }] }
    let timeout_ms = if effect.fx == "cmd" => (effect.opts ?? #{}).timeout_ms else if contains(runtime.fx_kinds ?? [], effect.fx) => effect.timeout_ms else => ()
    if timeout_ms != () => add_runtime_timer(with_request, now + timeout_ms, "timeout:" + to_string(id), (), "timeout", id) else => with_request
}

fn apply_effects(runtime, effects) = fold(effects, runtime, (runtime_so_far, effect) => if effect == () => runtime_so_far else => apply_effect(runtime_so_far, effect))

// A message the program took. The frame is made again only when the
// model it answered is not the one it was given (an arm that changes
// nothing hands the same model back, which compares equal at once): a
// scroll that asks for rows already asked for, a focus the model
// already knew, cost no view.
fn update_program_with_message(runtime, given_message) = {
    let model_before = runtime.model
    // every message says when it was taken (the runtime's clock: a test's
    // is the driver's), so a program needs no clock of its own
    let message = if given_message != () && (is_map_or_record(given_message) || typeof(given_message) == "Object") && given_message.at == () => map_set(given_message, "at", runtime.now) else => given_message
    // a real window contains an arm that raises (`contain`, set by run):
    // the message is dropped, the model kept as it was, and the raise said
    // as a problem, rather than the person's whole session ended with it
    let update = program_field(runtime, "update")
    let outcome = if runtime.contain == true => attempt(() => unpack_model_and_effects("update", update(model_before, message), message)) else => Ok(unpack_model_and_effects("update", update(model_before, message), message))
    let (next_model, effects) = match outcome { Ok(unpacked) => unpacked, Err(raised) => return report_program_raise(runtime, "update", message, raised) }
    let moved = runtime.dirty || !is_safely_equal(next_model, model_before)
    let updated = #{ ...runtime, "model": next_model, "dirty": moved, "last_msg": message }
    apply_effects(updated, effects)
}

// The program raised in `what` (its update for `message`, its view):
// said once a distinct raise, counted in `raised`. A program that claims
// `loom.raised` is told (`#{ what, tag, error }`), to say so to the
// person; never for a raise in that arm itself.
fn report_program_raise(runtime_before, what, message, raised) = {
    let message_tag = message.tag
    let tag = if message_tag == () => "" else => " for \"" + show(message_tag) + "\""
    // where it raised (olang's last error: its innermost frames), so the
    // place is known from the log alone
    let last_error = match attempt(() => runtime.last_error()) { Ok(found) => found, Err(_unread) => () }
    let frames = map(take((last_error ?? #{}).frames ?? [], 5), (frame) => show(frame.function ?? frame.name ?? "?") + " (" + fs.basename(show(frame.file ?? frame.path ?? "?")) + ":" + show(frame.line ?? "?") + ")")
    let said = "the program's " + what + " raised" + tag + " (the message dropped, the model kept): " + show(raised) + (if len(frames) == 0 => "" else => " — at " + join(frames, " < "))
    let counted = map_set(runtime_before, "raised", (runtime_before.raised ?? 0) + 1)
    let tags = runtime_before.program.tags ?? []
    let told = if message_tag == "loom.raised" || !contains(tags, "loom.raised") => counted
            else => enqueue_message(counted, map_set(msg("loom.raised", { what: what, tag: message_tag, error: show(raised) }), "source", "runtime"))
    if map_has_key(told.reported ?? #{}, said) => told
    else => told |> map_set("reported", map_set(told.reported ?? #{}, said, true)) |> map_set("problems", (told.problems ?? []) + [said])
}

fn find_effect_in_flight(runtime, id) = {
    let mut found = ()
    for (key, inflight_record) in entries(runtime.inflight) { if found == () && inflight_record.id == id => { found = (key, inflight_record) } }
    found
}

fn effect_answer_message(effect, answer, own = false) = {
    let kind = effect.fx
    let tag = effect.tag
    let ok = answer.ok == true
    let base = #{ ...msg(tag), "source": "effect", "key": effect.key }
    if kind == "cmd" => {
        let stream = (effect.opts ?? #{}).stream == true
        let answer_tag = if stream => tag + ".done" else => tag
        let with_output = #{ ...base, "tag": answer_tag, "code": answer.code ?? (if ok => 0 else => -1), "stdout": answer.stdout ?? "", "stderr": answer.stderr ?? "" }
        // how long the child ran, when the performer timed it
        let timed = if answer.ms == () => with_output else => map_set(with_output, "ms", answer.ms)
        if ok => map_set(timed, "result", answer.value ?? (answer.stdout ?? "")) else => map_set(timed, "error", answer.error ?? "failed")
    }
    else if ok => map_set(base, "result", answer.value)
    // a kind the app's performer adds: its error as it said it (a record
    // with its kind and detail); Loom's own kinds say a String
    else if own => map_set(base, "error", answer.error ?? "failed")
    else => map_set(base, "error", show(answer.error ?? "failed"))
}

/// Apply one answer. One whose id is no longer in flight (superseded,
/// cancelled, its owner gone) is dropped and counted.
share fn apply_effect_answer(runtime, answer) = {
    let found = find_effect_in_flight(runtime, answer.id)
    if found == () => map_set(runtime, "dropped", runtime.dropped + 1)
    else if answer.kind == "line" => {
        let (key, inflight_record) = found
        let effect = inflight_record.fx
        if effect.watch != () => {
            let subscription = map_get(runtime.subs, effect.sub)
            if subscription == () => runtime else => update_program_with_message(runtime, #{ ...subscription.sub.msg, "arg": answer.line, "source": "sub" })
        } else => update_program_with_message(runtime, #{ ...msg(effect.tag, answer.line), "source": "effect", "stream": true, "key": effect.key })
    }
    else => {
        let (key, inflight_record) = found
        // its last answer: what the performer holds for it is let go
        // (`ended`, drained: a finished child's process kept for the
        // session's life, one a command)
        let ended = map_set(runtime, "ended", (runtime.ended ?? []) + [inflight_record.id])
        let settled = cancel_timers_with_key(map_set(ended, "inflight", map_remove(ended.inflight, key)), "timeout:" + to_string(answer.id))
        update_program_with_message(settled, effect_answer_message(inflight_record.fx, answer, contains(runtime.fx_kinds ?? [], inflight_record.fx.fx)))
    }
}

/// Apply every queued message, oldest first (each may queue more).
share fn run_message_queue(runtime_before) = {
    let mut runtime = runtime_before
    let mut taken = 0
    while len(runtime.queue) > 0 {
        let queue = runtime.queue
        let message = queue[0]
        runtime = map_set(runtime, "queue", skip(queue, 1))
        let tag = message.tag
        runtime = if tag == "loom.quit" => map_set(runtime, "quit", 0)
            else if tag == "loom.larger" => step_text_size(runtime, 1)
            else if tag == "loom.smaller" => step_text_size(runtime, -1)
            else if tag == "loom.actual_size" => step_text_size(runtime, 0)
            else if tag == "loom.actions.close" => close_actions_menu(runtime)
            else if tag == MENU_BAR_OPEN => press_menu_bar_title(runtime, message)
            else if tag == MENU_BAR_HOVER => hover_menu_bar_title(runtime, message)
            else if tag == MENU_BAR_PICK => pick_menu_bar_row(runtime, message)
            else if tag == MENU_BAR_CLOSE => close_menu_bar_menu(runtime)
            // a spelling's menu chosen: a guess put in, a word learnt or
            // ignored — the loop's to do (`spells`)
            else if tag == "loom.spell" => map_set(runtime, "spells", (runtime.spells ?? []) + [message.arg])
            // a link the runtime follows itself (`made_with`): the browser
            // opens, the program is not asked
            else if show(message.tag) == "loom.open_url" => apply_effect(runtime, { fx: "open_url", url: show(message.arg) })
            else if starts_with(show(message.tag), "loom.") => (if program_field(runtime, "runtime_messages") => update_program_with_message(runtime, message) else => runtime)
            else => update_program_with_message(runtime, message)
        taken = taken + 1
        if taken > 10000 => {
            let said = "more than 10000 messages in one turn; the last was \"" + show(message.tag) + "\" — a message that sends itself?"
            // contained: the rest of the turn's messages dropped, the session kept
            if runtime.contain == true => { runtime = report_program_raise(map_set(runtime, "queue", []), "update", message, said) } else => { refuse("loom: " + said) }
            break
        }
    }
    runtime
}

// ── input ────────────────────────────────────────────────────────────

fn runtime_window(runtime, window_key) = map_get(runtime.windows, window_key)
fn set_runtime_window(runtime, window_key, window) = map_set(runtime, "windows", map_set(runtime.windows, window_key, window))

// The placement the engine key `engine_key` names in window `window_key`, or `()`.
fn window_placement(runtime, window_key, engine_key) = {
    let window = runtime_window(runtime, window_key)
    if window == () || engine_key == () => () else => map_get(window.index ?? #{}, engine_key)
}

fn node_message(node, spec, arg, source) = {
    let message = message_of(spec)
    if message == () => () else => {
        let keyed = if message.key == () => map_set(message, "key", key_of(node)) else => message
        let with_arg = if arg != () && keyed.arg == () => map_set(keyed, "arg", arg) else => keyed
        let sourced = map_set(with_arg, "source", source)
        // the spelling it came from, for the colon check
        if typeof(spec) == "String" => map_set(sourced, "spelled", spec) else => sourced
    }
}

fn enqueue_message_if_any(runtime, message) = if message == () => runtime else => enqueue_message(report_colon_tag_message(runtime, message), message)

// A styled field's message (lib/editor.ol): what happened (`what`:
// changed, select, key), with what the engine said of it — the
// selection, what changed by line (`delta`), where the caret is
// (`caret`), its revision — and the clock.
fn styled_field_message(runtime, message, event, what) = if message == () => () else => message
    |> map_set("what", what) |> map_set("selection", event.selection) |> map_set("delta", event.delta)
    |> map_set("caret", event.caret) |> map_set("rev", event.rev) |> map_set("at", runtime.now)
    |> map_set("top", event.top) |> map_set("click_mod", event.click_mod == true) |> map_set("place", event.place)
    |> map_set("clicks", event.clicks ?? 0)

// A message sent from a node whose spelling put its tag before a colon
// it meant to keep (see `colon_tag_problem`): said once a run.
fn report_colon_tag_message(runtime, message) = {
    let spelled = message.spelled
    let problem = colon_tag_problem(runtime.program.tags, spelled, "node \"" + show(message.key) + "\"")
    if problem == () || map_has_key(runtime.reported ?? #{}, problem) => runtime
    else => runtime |> map_set("reported", map_set(runtime.reported ?? #{}, problem, true)) |> map_set("problems", (runtime.problems ?? []) + [problem])
}

// Whether a node that takes the plain chords (`pass_keys: "plain"`)
// takes `chord`: one without ⌘ that it does not keep for the program.
// Off the Mac `mod` is the control key, which a terminal's programs need
// (ctrl+c, ctrl+d): there it takes ctrl with a key, and the chords with
// shift too stay commands, as in other terminals. So do the text size's.
fn takes_plain_chord(node, chord) = {
    let spelled = show(chord)
    let keeps = map(prop_or(node, "keep_keys", []), control_as_mod)
    if contains(keeps, control_as_mod(spelled)) => false
    else if !str.contains(spelled, "mod+") => true
    else => SYSTEM_NAME != "macos" && !str.contains(spelled, "shift+") && !contains(["mod+=", "mod+-", "mod+0"], spelled)
}

// A chord with ctrl spelled `mod` where they are one key.
fn control_as_mod(chord) = if SYSTEM_NAME == "macos" => chord else => chord_of(str.replace(show(chord), "ctrl+", "mod+"))

// The focused node of the front window when it takes the plain chords
// (`pass_keys: "plain"`: a terminal), else ().
fn plain_chord_capturer(runtime) = {
    let fronts = runtime.fronts ?? []
    let window_key = if len(fronts) > 0 => fronts[0] else => {
        let window_keys = runtime_window_keys(runtime)
        if len(window_keys) == 0 => () else => window_keys[0]
    }
    let window = if window_key == () => () else => runtime_window(runtime, window_key)
    let focus_key = window.focus
    let placed = if focus_key == () => () else => window_placement(runtime, window_key, focus_key)
    if placed == () => () else => {
        let node = placed.node
        if prop(node, "on_key") != () && prop(node, "pass_keys") == "plain" => (window_key, focus_key, node) else => ()
    }
}

// A chord the menu bar took as a key equivalent, said to the node that
// takes it (`pass_keys: "plain"`), as a key event would say it: its
// name and modifiers.
fn menu_chord_key_message(runtime, node, chord) = {
    let parts = str.split(chord, "+")
    let key_name = parts[len(parts) - 1]
    let mods = { ctrl: contains(parts, "ctrl"), alt: contains(parts, "alt"), shift: contains(parts, "shift"), super: contains(parts, "mod") }
    let message = styled_field_message(runtime, node_message(node, prop(node, "on_key"), chord, "key"), #{}, "key")
    if message == () => () else => message |> map_set("text", ()) |> map_set("key_name", key_name) |> map_set("mods", mods)
}

// The command bound to the same chord as `command` for the focused node's role
// (a key equivalent gives way to it: ⌘K in a terminal clears it), else ().
fn focused_role_command(runtime, command) = {
    let keys = map(command.keys ?? [], chord_of)
    if len(keys) == 0 => return ()
    let fronts = runtime.fronts ?? []
    let window_key = if len(fronts) > 0 => fronts[0] else => {
        let window_keys = runtime_window_keys(runtime)
        if len(window_keys) == 0 => () else => window_keys[0]
    }
    let window = if window_key == () => () else => runtime_window(runtime, window_key)
    let focus_key = window.focus
    if focus_key == () => return ()
    let contexts = key_lookup_contexts(runtime, window_key, focus_key)
    let model = runtime.model
    for candidate in runtime.table {
        let candidate_context = candidate.context
        if candidate_context != "global" && contains(contexts, candidate_context) && candidate.id != command.id && len(filter(candidate.keys, (k) => contains(keys, chord_of(k)))) > 0
           && (candidate.when == () || (candidate.when)(model) == true) => return candidate
    }
    ()
}

// The focused node of the front window when it takes every chord
// (`on_key` with `pass_keys: "all"`: a shortcut recorder), else ().
fn all_chords_capturer(runtime) = {
    let fronts = runtime.fronts ?? []
    let window_key = if len(fronts) > 0 => fronts[0] else => {
        let window_keys = runtime_window_keys(runtime)
        if len(window_keys) == 0 => () else => window_keys[0]
    }
    let window = if window_key == () => () else => runtime_window(runtime, window_key)
    let focus_key = window.focus
    let placed = if focus_key == () => () else => window_placement(runtime, window_key, focus_key)
    if placed == () => () else => {
        let node = placed.node
        if prop(node, "on_key") != () && prop(node, "pass_keys") == "all" => node else => ()
    }
}

// The pointer over groups that say `on_hover`: each one's message when
// the pointer comes into its box (`over: true`) and when it leaves (`over:
// false`) — once each, never a message a move. A group holds the pointer
// while it is anywhere in its box, over a group inside it too (a cell's
// row and a button in it are both over), so a group that shows its
// controls on hover keeps them while the pointer goes to one.
fn update_hover_groups(runtime, window_key, event) = {
    let action = event.action
    let target = event.target
    // a move over the node the last one was over changes nothing: the
    // walk up its ancestors is skipped (a canvas's crosshair moves a lot)
    let seen = runtime.hover_target
    if action == "move" && seen != () && seen[0] == window_key && seen[1] == target => return runtime
    let noted = map_set(runtime, "hover_target", if action == "leave" => () else => (window_key, target))
    move_hover_to_target(noted, window_key, action, target)
}

// The groups with `on_hover` from `engine_key` up, innermost first.
fn hover_group_chain(runtime, window_key, engine_key) = {
    let mut chain = []
    let mut at = engine_key
    let mut hops = 0
    while at != () && hops < 256 {
        let placed = window_placement(runtime, window_key, at)
        if placed == () => { at = () } else => {
            if role_of(placed.node) == "group" && prop(placed.node, "on_hover") != () => { chain = chain + [at] }
            at = placed.parent
            hops = hops + 1
        }
    }
    chain
}

fn move_hover_to_target(runtime, window_key, action, target) = {
    let old_groups = runtime.hover_groups ?? []
    let chain_now = if action == "leave" || target == () => [] else => hover_group_chain(runtime, window_key, target)
    let keep = filter(old_groups, (hovered) => hovered.window == window_key && contains(chain_now, hovered.key))
    let gone = filter(old_groups, (hovered) => !(hovered.window == window_key && contains(chain_now, hovered.key)))
    if len(gone) == 0 && len(keep) == len(chain_now) => return runtime
    // left, innermost first; then entered, outermost first
    let mut updated = fold(gone, runtime, (runtime_so_far, hovered) => if hovered.leave == () => runtime_so_far else => enqueue_message_if_any(runtime_so_far, hovered.leave))
    let held = map(keep, (hovered) => hovered.key)
    let mut added = []
    for group_key in col.reverse(filter(chain_now, (k) => !contains(held, k))) {
        let placed = window_placement(updated, window_key, group_key)
        let message = node_message(placed.node, prop(placed.node, "on_hover"), (), "pointer")
        if message != () => { updated = enqueue_message_if_any(updated, map_set(message, "over", true)) }
        // the leave kept as it came: said even when the group is gone
        added = added + [{ window: window_key, key: group_key, leave: if message == () => () else => map_set(message, "over", false) }]
    }
    map_set(updated, "hover_groups", col.reverse(added) + keep)
}

// The groups the pointer was over for which `is_left(hovered)` holds are left: each
// one's message said with `over: false` (kept from the coming, so a group
// gone from the view is left too), and the next move finds the groups
// under the pointer afresh.
fn leave_hover_groups(runtime, is_left) = {
    let hover_groups = runtime.hover_groups ?? []
    let gone = filter(hover_groups, is_left)
    if len(gone) == 0 => runtime else => {
        let updated = runtime |> map_set("hover_groups", filter(hover_groups, (hovered) => !is_left(hovered))) |> map_set("hover_target", ())
        fold(gone, updated, (runtime_so_far, hovered) => if hovered.leave == () => runtime_so_far else => enqueue_message_if_any(runtime_so_far, hovered.leave))
    }
}

// After a frame: a group the pointer was over no longer laid out (its
// cell drawn again without it, a row gone) is left, as the pointer
// leaving it would.
fn leave_removed_hover_groups(runtime) = if len(runtime.hover_groups ?? []) == 0 => runtime else => leave_hover_groups(runtime, (hovered) => window_placement(runtime, hovered.window, hovered.key) == ())

// A scroll region moved under the pointer: the groups inside it that the
// pointer is no longer over (their box moved from under it, or cut away
// by a region) are left; one still under it is held, as it is (it was
// left and entered again on every wheel: a notebook's cell under a still
// pointer said both, and its program drew two frames a wheel). The next
// move looks again at what is under the pointer (`refresh_pointer_hover` asks it
// after the frame), and enters what came under it.
fn leave_hover_groups_scrolled_away(runtime, window_key, scroller_key) = if len(runtime.hover_groups ?? []) == 0 => runtime
    else => {
        let pointer = map_get(runtime.pointer_at ?? #{}, window_key)
        let updated = leave_hover_groups(runtime, (hovered) => hovered.window == window_key && show(hovered.key) != show(scroller_key) && nearest_key_at_or_above(runtime, window_key, hovered.key, (g) => show(g) == show(scroller_key)) != ()
                                       && !is_pointer_still_over(runtime, window_key, hovered.key, pointer))
        map_set(updated, "hover_target", ())
    }

// Whether the pointer at `pointer` (window points) is over placement `engine_key` as
// the window shows it now (its regions' offsets taken).
fn is_pointer_still_over(runtime, window_key, engine_key, pointer) = {
    if pointer == () => return false
    let placed = window_placement(runtime, window_key, engine_key)
    placed != () && is_point_inside_box(placement_shown_box(runtime, window_key, placed), pointer[0], pointer[1]) && is_point_unclipped(runtime, window_key, placed, pointer[0], pointer[1])
}

fn activate_placement(runtime, placed, source, window_key = ()) = {
    if placed == () => return runtime
    let node = placed.node
    let role = role_of(node)
    let list = placed.list
    if list != () && placed.row != () => (if prop(list, "disabled") == true => runtime else => enqueue_message_if_any(runtime, node_message(list, prop(list, "on_select"), placed.row, source)))
    else if prop(node, "disabled") == true => runtime
    else if role == "button" || role == "group" && prop(node, "msg") != () => enqueue_message_if_any(runtime, node_message(node, prop(node, "msg"), (), source))
    else if role == "checkbox" || role == "switch" => enqueue_message_if_any(runtime, node_message(node, prop(node, "msg"), prop(node, "checked") != true, source))
    else if (role == "list" || role == "table") && placed.row != () => enqueue_message_if_any(runtime, node_message(node, prop(node, "on_select"), placed.row, source))
    else if role == "table" && placed.column != () => enqueue_message_if_any(runtime, node_message(node, prop(node, "on_head") ?? prop(node, "on_sort"), placed.column, source))
    else if role == "select" => set_select_open(runtime, window_key, placed.gkey, map_get(runtime.open, placed.gkey) != true)
    else if role == "menuitem" => choose_menu_item(runtime, window_key, node)
    else if role == "tab" => enqueue_message_if_any(runtime, node_message(node, prop(node, "on_change"), prop(node, "index"), source))
    // A tree's arrow toggles; its row selects.
    else if role == "tree" && placed.tree_id != () && ends_with(placed.gkey, ":disc") => enqueue_message_if_any(runtime, node_message(node, prop(node, "on_toggle"), placed.tree_id, source))
    else if role == "tree" && placed.tree_id != () => enqueue_message_if_any(runtime, node_message(node, prop(node, "on_select"), placed.tree_id, source))
    else => runtime
}

fn source_row_count(source) = if source == () => 0 else if typeof(source) == "List" => len(source) else => source.count ?? 0

// A key the focused list or table takes: up, down, home, end, page up
// and down. Answers `(message, (scroller key, offset))` — the selection to
// send, and where to scroll so it shows — or `()`.
fn list_key_selection(runtime, placed, chord) = {
    let node = placed.node
    let is_table = role_of(node) == "table"
    let row_count = source_row_count(prop(node, if is_table => "rows" else => "items"))
    let at = prop_or(node, "at", 0)
    let row_height = to_float(prop_or(node, "row_height", 32))
    let view_height = placed.abs[3] - 2.0 - (if is_table => row_height else => 0.0)
    let page = max(1, to_int(view_height / row_height) - 1)
    let target = if chord == "down" => at + 1 else if chord == "up" => at - 1 else if chord == "home" => 0 else if chord == "end" => row_count - 1
        else if chord == "pagedown" => at + page else if chord == "pageup" => at - page else => ()
    if target == () || row_count == 0 || prop(node, "on_select") == () => () else => {
        let row_index = clamp(target, 0, row_count - 1)
        let scroller_key = if is_table => placed.gkey + ":body" else => placed.gkey
        let offset = to_float(map_get_or(runtime.scrolls, scroller_key, 0.0))
        let top = to_float(row_index) * row_height
        let next_offset = if top < offset => top else if top + row_height > offset + view_height => top + row_height - view_height else => offset
        (node_message(node, prop(node, "on_select"), row_index, "key"), (scroller_key, next_offset))
    }
}

// ── trees ────────────────────────────────────────────────────────────

// A key on a focused tree: up and down (home, end) move the selection;
// right opens a closed branch or goes to the first child; left closes an
// open branch or goes to the parent; Enter toggles. The selection is
// scrolled into view. `()` for a key the tree does not take.
fn apply_tree_key(runtime, window_key, placed, chord) = {
    let node = placed.node
    let rows = tree_rows(prop_or(node, "roots", []), prop_or(node, "open", []))
    let row_count = len(rows)
    let ids = map(rows, (r) => r.id)
    let found_at = col.index_of(ids, prop(node, "at"))
    let at = found_at ?? 0
    let current = if row_count == 0 => () else => rows[at]
    let select_row = (row_index) => node_message(node, prop(node, "on_select"), ids[clamp(row_index, 0, row_count - 1)], "key")
    let toggle_branch = (id) => node_message(node, prop(node, "on_toggle"), id, "key")
    let message = if row_count == 0 => ()
        else if chord == "down" => select_row(at + 1)
        else if chord == "up" => select_row(at - 1)
        else if chord == "home" => select_row(0)
        else if chord == "end" => select_row(row_count - 1)
        else if chord == "enter" && current.branch => toggle_branch(current.id)
        else if chord == "enter" && prop(node, "on_activate") != () => node_message(node, prop(node, "on_activate"), current.id, "key")
        else if chord == "right" && current.branch && !current.expanded => toggle_branch(current.id)
        else if chord == "right" && current.expanded => select_row(at + 1)
        else if chord == "left" && current.expanded => toggle_branch(current.id)
        else if chord == "left" && current.parent != () => select_row(col.index_of(ids, current.parent))
        else => ()
    if message == () => () else => {
        // Keep the newly selected row in view.
        let row_index = if message.tag == prop(node, "on_select") || show(message_of(prop(node, "on_select")).tag) == show(message.tag) => col.index_of(ids, message.arg) else => at
        let row_height = to_float(prop_or(node, "row_height", 32))
        let view_height = placed.abs[3] - 2.0
        let scroller_key = placed.gkey
        let offset = to_float(map_get_or(runtime.scrolls, scroller_key, 0.0))
        let top = to_float(row_index ?? at) * row_height
        let next_offset = if top < offset => top else if top + row_height > offset + view_height => top + row_height - view_height else => offset
        let scrolled = set_scroller_offset(enqueue_message_if_any(runtime, message), window_key, scroller_key, next_offset)
        map_set(scrolled, "scroll_ops", scrolled.scroll_ops + [(window_key, scroller_key, next_offset)])
    }
}

// ── the split's divider, dragged ─────────────────────────────────────

// The nearest engine key at or above `engine_key` that `accepts` holds for, or `()`.
fn nearest_key_at_or_above(runtime, window_key, engine_key, accepts) = {
    if engine_key == () => ()
    else if accepts(engine_key) => engine_key
    else => {
        let placed = window_placement(runtime, window_key, engine_key)
        if placed == () => () else => nearest_key_at_or_above(runtime, window_key, placed.parent, accepts)
    }
}

// ── canvases that hear the pointer ───────────────────────────────────

// The placement of `engine_key` when it is a canvas that asked for the pointer
// (`on_pointer`), else ().
fn pointer_canvas_placement(runtime, window_key, engine_key) = {
    let placed = window_placement(runtime, window_key, engine_key)
    if placed == () => () else => {
        let node = placed.node
        if role_of(node) == "canvas" && prop(node, "on_pointer") != () => placed else => ()
    }
}

// How far the scrollers above `engine_key` have moved what they hold, down.
fn scrolled_down_above(runtime, window_key, engine_key) = scrolled_offsets_above(runtime, window_key, engine_key)[1]

// How far the scrollers above `engine_key` have moved what they hold, `(across,
// down)`: a board that scrolls sideways moves its columns' boxes too.
fn scrolled_offsets_above(runtime, window_key, engine_key) = {
    let mut scrolled_across = 0.0
    let mut scrolled_down = 0.0
    let mut at = engine_key
    let mut hops = 0
    let offsets_across = runtime.scrolls_x ?? #{}
    while at != () && hops < 64 {
        scrolled_down = scrolled_down + to_float(map_get_or(runtime.scrolls, at, 0.0))
        scrolled_across = scrolled_across + to_float(map_get_or(offsets_across, at, 0.0))
        let placed = window_placement(runtime, window_key, at)
        at = placed.parent
        hops = hops + 1
    }
    (scrolled_across, scrolled_down)
}

// The canvas `engine_key`'s message for pointer event `event`: where the pointer
// is in the canvas's own pixels (it may be outside while held) and in the
// window's (`wx`, `wy`: steady while a grip moves the canvas it is), its
// size, the button and clicks of a press.
fn canvas_pointer_message(runtime, window_key, engine_key, event, action) = {
    let placed = window_placement(runtime, window_key, engine_key)
    if placed == () => () else => {
        let node = placed.node
        let (box_x, box_y, width, height) = placed.abs
        let (scrolled_across, scrolled_down) = scrolled_offsets_above(runtime, window_key, placed.parent)
        let shown_x = box_x - scrolled_across
        let top = box_y - scrolled_down
        let pointer_x = if event.x == () => -1.0 else => event.x - shown_x
        let pointer_y = if event.y == () => -1.0 else => event.y - top
        // the hit region under the pointer, when it is over this canvas
        let hit = if event.target == engine_key => event.hit else => ()
        // `held`: a press on this canvas is still down (a move is a drag)
        let grab = runtime.canvas_grab
        let held = grab != () && grab.window == window_key && grab.key == engine_key
        node_message(node, prop(node, "on_pointer"),
            { action: action, x: pointer_x, y: pointer_y, w: width, h: height, button: event.button, clicks: event.clicks, hit: hit,
               wx: event.x, wy: event.y, mods: event.mods, held: held }, "pointer")
    }
}

// The wheel or a pinch over a canvas that hears them (`on_wheel`,
// `on_pinch`): its message, the point in the canvas's own pixels. A
// canvas that says only `on_wheel` hears a pinch as a ⌘-wheel's zoom.
fn send_canvas_gesture(runtime, window_key, event, kind) = {
    let placed = window_placement(runtime, window_key, event.key)
    if placed == () => runtime else => {
        let node = placed.node
        let (box_x, box_y, width, height) = placed.abs
        let (scrolled_across, scrolled_down) = scrolled_offsets_above(runtime, window_key, placed.parent)
        let shown_x = box_x - scrolled_across
        let top = box_y - scrolled_down
        let pointer_x = event.x - shown_x
        let pointer_y = event.y - top
        let pinch_spec = prop(node, "on_pinch")
        if kind == "wheel" => enqueue_message_if_any(runtime, node_message(node, prop(node, "on_wheel"),
            { dx: event.dx, dy: event.dy, x: pointer_x, y: pointer_y, w: width, h: height,
               mod: event.mod == true, shift: event.shift == true, alt: event.alt == true, ctrl: event.ctrl == true }, "pointer"))
        else if pinch_spec != () => enqueue_message_if_any(runtime, node_message(node, pinch_spec,
            { delta: event.delta, phase: event.phase, x: pointer_x, y: pointer_y, w: width, h: height }, "pointer"))
        else => enqueue_message_if_any(runtime, node_message(node, prop(node, "on_wheel"),
            { dx: 0.0, dy: to_float(event.delta) * 200.0, x: pointer_x, y: pointer_y, w: width, h: height, mod: true, shift: false, alt: false, ctrl: false, pinch: true }, "pointer"))
    }
}

// A pointer event as the canvases hear it: the one under the pointer
// (or the one a press holds, until the release) hears the move, the
// press, and the release; the one the pointer left hears `leave`.
fn send_pointer_to_canvases(runtime, window_key, event) = {
    let action = event.action
    let grab_before = runtime.canvas_grab
    let grab = if grab_before != () && grab_before.window == window_key => grab_before.key else => ()
    let hover_before = runtime.canvas_hover
    let hover = if hover_before != () && hover_before.window == window_key => hover_before.key else => ()
    let under = pointer_canvas_placement(runtime, window_key, event.target)
    let under_key = under.gkey
    let destination = if action == "leave" => () else => grab ?? under_key
    let mut updated = runtime
    if hover != () && hover != destination => { updated = enqueue_message_if_any(updated, canvas_pointer_message(updated, window_key, hover, event, "leave")) }
    if destination != () => { updated = enqueue_message_if_any(updated, canvas_pointer_message(updated, window_key, destination, event, action)) }
    let next_grab = if action == "down" && under_key != () => { window: window_key, key: under_key }
        else if action == "up" || action == "leave" => () else => grab_before
    let next_hover = if action == "leave" => ()
        else if action == "up" => (if under_key == () => () else => { window: window_key, key: under_key })
        else if destination == () => () else => { window: window_key, key: destination }
    // after a release outside, the canvas that held the press hears leave
    if action == "up" && grab != () && under_key != grab => { updated = enqueue_message_if_any(updated, canvas_pointer_message(updated, window_key, grab, event, "leave")) }
    #{ ...updated, "canvas_grab": next_grab, "canvas_hover": next_hover }
}

// The pointer's shape over what is under it: a divider's resize arrows
// (across a row split, up and down a column's), or the `cursor` a node
// asks for (a canvas grip); else the arrow. Said to the window only when
// it changes; a drag keeps the shape it started with.
fn update_pointer_cursor(runtime, window_key, event) = {
    let action = event.action
    let target = event.target
    let dragging = runtime.drag != () || (runtime.canvas_grab != () && action == "move")
    if dragging && action != "up" => return runtime
    let want = if action == "leave" || target == () => "default" else => {
        let divider_key = nearest_key_at_or_above(runtime, window_key, target, (g) => ends_with(show(g), ":divider"))
        let divider_placed = if divider_key == () => () else => window_placement(runtime, window_key, divider_key)
        if divider_placed != () => (if prop_or(divider_placed.node, "dir", "row") == "row" => "ew-resize" else => "ns-resize")
        else => {
            let asks = nearest_key_at_or_above(runtime, window_key, target, (candidate_key) => {
                let placed = window_placement(runtime, window_key, candidate_key)
                placed != () && prop(placed.node, "cursor") != () && show(key_of(placed.node)) == show(candidate_key)
            })
            if asks == () => "default" else => prop(window_placement(runtime, window_key, asks).node, "cursor")
        }
    }
    let current = map_get(runtime.cursors ?? #{}, window_key)
    if current == want || (current == () && want == "default") => runtime
    else => runtime |> map_set("cursors", map_set(runtime.cursors ?? #{}, window_key, want)) |> map_set("sets", runtime.sets + [(window_key, { cursor: want })])
}

fn handle_pointer_event(runtime_given, window_key, event) = {
    // where the pointer is in each window (`pointer_at`): the loop asks
    // the engine what is under it after a frame (`refresh_pointer_hover`)
    let pointer_places = runtime_given.pointer_at ?? #{}
    let runtime_located = if event.action == "leave" => map_set(runtime_given, "pointer_at", map_remove(pointer_places, window_key))
        else if event.x != () && event.y != () => map_set(runtime_given, "pointer_at", map_set(pointer_places, window_key, (to_float(event.x), to_float(event.y))))
        else => runtime_given
    // the mouse's back and forward buttons are the program's own
    // (`loom.history`, "back" or "forward", in the window they were
    // pressed in): never a press on what is under the pointer
    if event.button == "back" || event.button == "forward" => return if event.action == "down" && program_field(runtime_located, "runtime_messages")
            => enqueue_message(runtime_located, #{ ...msg("loom.history", event.button), "key": window_key, "win": window_key, "source": "runtime" })
        else => runtime_located
    // a press outside the drawn menu bar's open menu closes it, and is
    // that alone: what is under it is not pressed (`swallow_click`, as a
    // drag's release)
    if event.action == "down" && runtime_located.menu_bar.open != () && !starts_with(show(event.target), MENU_BAR_KEY + ":") => return map_set(close_menu_bar_menu(runtime_located), "swallow_click", true)
    let (runtime_after_drag, taken) = handle_drag_pointer_event(learn_window_origin(runtime_located, window_key, event), window_key, event)
    if taken => return runtime_after_drag
    let runtime_hovered = update_hover_groups(update_pointer_cursor(send_pointer_to_canvases(runtime_after_drag, window_key, event), window_key, event), window_key, event)
    let runtime = handle_alt_click(runtime_hovered, window_key, event)
    let action = event.action
    let target = event.target
    let drag = runtime.drag
    let divider_key = if target == () => () else => nearest_key_at_or_above(runtime, window_key, target, (g) => ends_with(show(g), ":divider"))
    let grip = if target == () || action != "down" => () else => nearest_key_at_or_above(runtime, window_key, target, (g) => ends_with(show(g), ":colgrip"))
    if grip != () => {
        // a table's column edge: the column's width follows the pointer
        let grip_key = show(grip)
        let head_key = str.substring(grip_key, 0, str.length(grip_key) - str.length(":colgrip"))
        let parts = str.split(head_key, ":")
        let column_index = to_int(parts[len(parts) - 1])
        let table_key = str.substring(head_key, 0, str.length(head_key) - str.length(":head:" + parts[len(parts) - 1]))
        let head = window_placement(runtime, window_key, head_key)
        let table_placed = window_placement(runtime, window_key, table_key)
        if head == () || table_placed == () => runtime else => map_set(runtime, "drag", { window: window_key, table: table_placed, col: column_index, x0: event.x, w0: head.abs[2] })
    }
    else if action == "move" && drag != () && drag.window == window_key && drag.table != () => {
        let node = drag.table.node
        let dragged_width = drag.w0 + (event.x - drag.x0) * (if is_window_right_to_left(runtime, window_key) => -1.0 else => 1.0)
        enqueue_message_if_any(runtime, node_message(node, prop(node, "on_resize"), (drag.col, max(24.0, dragged_width)), "pointer"))
    }
    else if action == "down" && divider_key != () && to_int(event.clicks ?? 1) == 2 => {
        // a double click on a divider: its split's `on_reset`, or its
        // `on_resize` with "reset" (the program puts its default back)
        let divider_placed = window_placement(runtime, window_key, divider_key)
        let split_placed = if divider_placed == () => () else => window_placement(runtime, window_key, divider_placed.parent)
        if split_placed == () => runtime else => {
            let node = split_placed.node
            let reset_sent = if prop(node, "on_reset") != () => enqueue_message_if_any(runtime, node_message(node, prop(node, "on_reset"), (), "pointer"))
                    else => enqueue_message_if_any(runtime, node_message(node, prop(node, "on_resize"), "reset", "pointer"))
            map_set(reset_sent, "drag", ())
        }
    }
    else if action == "down" && divider_key != () => {
        let divider_placed = window_placement(runtime, window_key, divider_key)
        let split_placed = if divider_placed == () => () else => window_placement(runtime, window_key, divider_placed.parent)
        if split_placed == () => runtime else => map_set(runtime, "drag", { window: window_key, split: split_placed })
    }
    else if action == "move" && drag != () && drag.window == window_key => {
        let split_placed = drag.split
        let node = split_placed.node
        let (split_x, split_y, split_width, split_height) = split_placed.abs
        let is_row = prop_or(node, "dir", "row") == "row"
        let bar = to_float(prop_or(node, "bar", 8.0))
        let from_left = (event.x - split_x - bar / 2.0) / max(1.0, split_width - bar)
        let ratio = if is_row => (if is_window_right_to_left(runtime, window_key) => 1.0 - from_left else => from_left) else => (event.y - split_y - bar / 2.0) / max(1.0, split_height - bar)
        // a split sized in pixels (`size`) is told pixels
        let along = if is_row => event.x - split_x - bar / 2.0 else => event.y - split_y - bar / 2.0
        let said = if prop(node, "size") == () => clamp(ratio, 0.0, 1.0) else if prop(node, "fixed") == "second" => (if is_row => split_width else => split_height) - bar - along else => along
        enqueue_message_if_any(runtime, node_message(node, prop(node, "on_resize"), said, "pointer"))
    }
    else if action == "up" || action == "leave" => map_set(runtime, "drag", ())
    else => runtime
}

// An ⌥-click (the left button released with option held): the nearest
// node at or above the pointer that hears one (`on_alt_click`) is told,
// whatever the press did besides (a field under it places its caret).
fn handle_alt_click(runtime, window_key, event) = {
    if event.action != "up" || (event.button ?? "left") != "left" || event.target == () || (event.mods ?? #{}).alt != true => return runtime
    let source_key = nearest_key_at_or_above(runtime, window_key, event.target, (g) => is_own_placement_with_prop(runtime, window_key, g, "on_alt_click"))
    if source_key == () => runtime else => {
        let node = window_placement(runtime, window_key, source_key).node
        enqueue_message_if_any(runtime, node_message(node, prop(node, "on_alt_click"), (), "pointer"))
    }
}

// ── drag and drop (lib/dnd.ol) ───────────────────────────────────────

// The window's content origin on the screen, learnt from a pointer event
// (its place in the window and on the screen) when the engine says both.
fn learn_window_origin(runtime, window_key, event) = {
    let screen_x = event.sx
    let x = event.x
    if screen_x == () || x == () || event.action == "leave" => runtime else => {
        let text_size = to_float(runtime.ctx.text)
        let origin = (screen_x - x * text_size, event.sy - event.y * text_size)
        let current = map_get(runtime.origins, window_key)
        if current != () && absolute_float(current[0] - origin[0]) < 0.5 && absolute_float(current[1] - origin[1]) < 0.5 => runtime
        else => map_set(runtime, "origins", map_set(runtime.origins, window_key, origin))
    }
}

fn absolute_float(value) = if value < 0.0 => 0.0 - value else => value

fn note_input_window(runtime, window_key) = if runtime.input_window == window_key => runtime else => map_set(runtime, "input_window", window_key)

// Where placement `placed` of window `window_key` shows now: its box less what the
// scrollers above it scrolled.
fn placement_shown_box(runtime, window_key, placed) = {
    let (x, y, width, height) = placed.abs
    let (scrolled_across, scrolled_down) = scrolled_offsets_above(runtime, window_key, placed.parent)
    (x - scrolled_across, y - scrolled_down, width, height)
}

fn is_point_inside_box(box, x, y) = x >= box[0] && y >= box[1] && x < box[0] + box[2] && y < box[1] + box[3]

// Is a point in placement `placed`'s box seen, not cut away by a scroller
// above it?
fn is_point_unclipped(runtime, window_key, placed, x, y) = {
    let mut at = placed.parent
    let mut ok = true
    let mut hops = 0
    while ok && at != () && hops < 64 {
        let ancestor = window_placement(runtime, window_key, at)
        if ancestor == () => { at = () } else => {
            let ancestor_op = ancestor.op ?? #{}
            if ancestor_op.scroll == true && !is_point_inside_box(placement_shown_box(runtime, window_key, ancestor), x, y) => { ok = false }
            at = ancestor.parent
        }
        hops = hops + 1
    }
    ok
}

// Is placement `engine_key` the node's own (not a part placed for it)?
fn is_own_placement_with_prop(runtime, window_key, engine_key, prop_name) = {
    let placed = window_placement(runtime, window_key, engine_key)
    if placed == () => false else => {
        let node = placed.node
        let key = key_of(node)
        prop(node, prop_name) != () && key != () && show(key) == show(engine_key) && prop(node, "disabled") != true
    }
}

// A press on window `window_key`'s node `target`: the nearest node at or above
// it that can be dragged, as the drag-to-be; `()` when none.
fn drag_from_press(runtime, window_key, event) = {
    let target = event.target
    let source_key = if target == () => () else => nearest_key_at_or_above(runtime, window_key, target, (g) => is_own_placement_with_prop(runtime, window_key, g, "drag"))
    if source_key == () => tree_row_drag_from_press(runtime, window_key, event) else => {
        let placed = window_placement(runtime, window_key, source_key)
        let node = placed.node
        let drag_prop = prop(node, "drag")
        { phase: "press", window: window_key, gkey: source_key, key: key_of(node), x0: event.x, y0: event.y,
           kind: drag_prop.kind, data: drag_prop.data, label: drag_prop.label, node: node, box: placement_shown_box(runtime, window_key, placed),
           at: (), zone: () }
    }
}

// A press on a row of a tree with `drag_rows` (a kind): the row as the
// drag-to-be, its id the data, its picture its icon and label (a row is
// the tree's drawing, not a node of its own); `()` when none.
fn tree_row_drag_from_press(runtime, window_key, event) = {
    let mut at = event.target
    let mut found = ()
    let mut hops = 0
    // the row at or above what was pressed (its chevron, icon, ends)
    while found == () && at != () && hops < 4 {
        let placed = window_placement(runtime, window_key, at)
        if placed == () => { at = () } else if placed.tree_id != () && placed.row != () => { found = placed } else => { at = placed.parent }
        hops = hops + 1
    }
    if found == () => return ()
    let tree = found.node
    let kind = prop(tree, "drag_rows")
    if kind == () || prop(tree, "disabled") == true || role_of(tree) != "tree" => return ()
    let tree_placed = window_placement(runtime, window_key, found.parent)
    let (scrolled_across, scrolled_down) = scrolled_offsets_above(runtime, window_key, tree_placed.parent)
    let (row_x, row_y, row_width, row_height) = found.abs
    let label = found.op.text
    let ghost_width = tree_row_drag_ghost_width(label, max(row_width, 120.0))
    // the picture below and to the right of the pointer, as the Finder
    // draws it: the row under the pointer (where it lands) stays readable
    { phase: "press", window: window_key, gkey: found.gkey, key: key_of(tree), x0: event.x, y0: event.y,
       kind: kind, data: found.tree_id, label: label, node: tree_row_drag_ghost(found.gkey, label, found.tree_icon),
       box: (event.x + 12.0, event.y + 10.0, ghost_width, row_height), at: (), zone: () }
}

// The window under a pointer event of the drag's window `window_key`, and the
// point in it: the front-most window whose box on the screen holds the
// point (windows in the order they last took the focus, the rest after,
// the latest opened first), else `window_key`'s own (outside every window).
fn locate_drag_window(runtime, window_key, event) = {
    let x = event.x
    let y = event.y
    let screen_x = event.sx
    let screen_y = event.sy
    let text_size = to_float(runtime.ctx.text)
    let order = runtime.order
    let fronts = filter(runtime.fronts, (k) => contains(order, k))
    let mut found = ()
    for candidate_key in fronts + col.reverse(filter(order, (k) => !contains(fronts, k))) {
        if found == () => {
            let (width, height) = window_size_or_default(runtime_window(runtime, candidate_key))
            let origin = map_get(runtime.origins, candidate_key)
            let point = if candidate_key == window_key => (x, y) else if origin == () || screen_x == () => () else => ((screen_x - origin[0]) / text_size, (screen_y - origin[1]) / text_size)
            if point != () && point[0] >= 0.0 && point[1] >= 0.0 && point[0] < width && point[1] < height => { found = (candidate_key, point[0], point[1]) }
        }
    }
    found ?? (window_key, x, y)
}

// The zone of window `window_key` under `(x, y)` that takes a drag of `kind`:
// `#{ gkey, node, box, index, line, side, outline }` (`index` and `line`
// where a list's rows or a zone's slots part, `side` the part of a zone
// with `drop_sides` it is over, `outline` the box drawn), or `()`.
fn drop_zone_at(runtime, window_key, x, y, kind, data = ()) = {
    let window = runtime_window(runtime, window_key)
    let mut hit = ()
    for engine_key in window.zones ?? [] {
        let placed = window_placement(runtime, window_key, engine_key)
        if placed != () && zone_accepts_drag_kind(placed.node, kind) => {
            let box = placement_shown_box(runtime, window_key, placed)
            if is_point_inside_box(box, x, y) && is_point_unclipped(runtime, window_key, placed, x, y) => { hit = (engine_key, placed, box) }
        }
    }
    if hit == () => () else => {
        let (engine_key, placed, box) = hit
        let node = placed.node
        let pairs = map_get_or(window.zone_rows ?? #{}, engine_key, [])
        let across = prop(node, "drop_axis") == "x"
        let quiet = prop(node, "drop_outline") == false
        if role_of(node) == "tree" => return tree_drop_zone(runtime, window_key, engine_key, placed, box, pairs, y, quiet, data)
        if role_of(node) != "list" && len(pairs) == 0 => {
            let sides = prop(node, "drop_sides")
            let side = if sides == () => () else => drop_side_at_point(box, x, y, sides)
            { gkey: engine_key, node: node, box: box, index: (), line: (), side: side,
               outline: if quiet => () else if side == () => box else => drop_side_box(box, side) }
        }
        else => {
            let rows = map(pairs, (pair) => {
                let row_box = placement_shown_box(runtime, window_key, window_placement(runtime, window_key, pair[1]))
                if across => (pair[0], row_box[0], row_box[0] + row_box[2]) else => (pair[0], row_box[1], row_box[1] + row_box[3])
            })
            // rows cut away by the list's own scroll are not where it lands
            let seen = if across => filter(rows, (r) => r[2] > box[0] && r[1] < box[0] + box[2]) else => filter(rows, (r) => r[2] > box[1] && r[1] < box[1] + box[3])
            let (insert_index, at) = drop_insertion_among_rows(seen, if across => x else => y, if across => box[0] else => box[1])
            let line = if quiet => () else if across => (clamp(at, box[0] + 2.0, box[0] + box[2] - 2.0) - 1.0, box[1] + 4.0, 3.0, max(0.0, box[3] - 8.0))
                else => (box[0] + 6.0, clamp(at, box[1] + 2.0, box[1] + box[3] - 2.0), box[2] - 12.0)
            { gkey: engine_key, node: node, box: box, index: insert_index, line: line, side: (), outline: if quiet => () else => box }
        }
    }
}

// A tree as a zone: what lands goes into a folder — the row under the
// pointer when it is a branch, else its parent (`()`: the top, below
// the rows or a top row that is a leaf). Outlined: that folder's row and
// what shows of it under it (the whole tree for the top), at the row's
// corner, a hairline. `row` is the row under the pointer, `into` the
// folder. A tree's `drop_into` (`(model, data, into) => Bool`) says a
// folder that will not take it: nothing outlined there (the drop is
// still said, for the program to say why).
fn tree_drop_zone(runtime, window_key, engine_key, placed, box, pairs, y, quiet, data = ()) = {
    let (scrolled_across, scrolled_down) = scrolled_offsets_above(runtime, window_key, placed.parent)
    let all_rows = map(col.sort_by(pairs, (pair) => pair[0]), (pair) => {
        let row_placed = window_placement(runtime, window_key, pair[1])
        let row_abs = row_placed.abs
        { id: row_placed.tree_id, parent: row_placed.tree_parent, level: row_placed.op.level ?? 1, branch: row_placed.op.expanded != (), box: (row_abs[0] - scrolled_across, row_abs[1] - scrolled_down, row_abs[2], row_abs[3]) }
    })
    let rows = filter(all_rows, (r) => r.box[1] + r.box[3] > box[1] && r.box[1] < box[1] + box[3])
    let row = first(filter(rows, (r) => y >= r.box[1] && y < r.box[1] + r.box[3]))
    let into = if row == () => () else if row.branch => row.id else => row.parent
    let accepts_into = prop(placed.node, "drop_into")
    let refused = accepts_into != () && (accepts_into)(runtime.model, data, into) != true
    let outline = if quiet || refused => () else if into == () || row == () => box else => {
        let folder_index = col.index_of(map(rows, (r) => r.id), into)
        // the folder's row, else (scrolled above the top) from the top
        let folder_level = if folder_index == () => row.level - 1 else => rows[folder_index].level
        let first_index = folder_index ?? -1
        let mut last_index = first_index
        let mut next_index = (folder_index ?? -1) + 1
        let mut going = true
        while going && next_index < len(rows) {
            if rows[next_index].level > folder_level => { last_index = next_index; next_index = next_index + 1 } else => { going = false }
        }
        let top = if first_index < 0 => box[1] else => max(box[1], rows[first_index].box[1])
        let bottom = if last_index < 0 => top else => min(box[1] + box[3], rows[last_index].box[1] + rows[last_index].box[3])
        (row.box[0], top, row.box[2], max(0.0, bottom - top))
    }
    { gkey: engine_key, node: placed.node, box: box, index: (), line: (), side: (), row: row.id,
       into: into, outline: outline, radius: 5, border: 1 }
}

// A pointer event as a drag hears it: `(runtime, taken)` — taken when the
// drag used it (a move or the release of a drag that started), so
// nothing else does. A press on a draggable node readies a drag; moving
// past `DRAG_SLOP` starts it; the release drops it on the zone under the
// pointer, in whichever window. A right press on a node with actions
// opens its action menu.
fn handle_drag_pointer_event(runtime, window_key, event) = {
    let action = event.action
    let drag = runtime.dnd
    if action == "down" && event.button == "right" => {
        let target = event.target
        // the node's context menu (at the pointer), else its action menu
        let context_opened = if target == () => () else => open_context_menu(runtime, window_key, target, (to_float(event.x ?? 0.0), to_float(event.y ?? 0.0)), "pointer", event.spelling)
        let opened = if context_opened != () || target == () => context_opened else => open_actions_menu(runtime, window_key, target)
        if opened == () => (runtime, false) else => (opened, true)
    }
    else if action == "down" => {
        let pressed_drag = if event.button ?? "left" == "left" => drag_from_press(runtime, window_key, event) else => ()
        let unswallowed = if runtime.swallow_click == true => map_set(runtime, "swallow_click", false) else => runtime
        (if pressed_drag == () && drag == () => unswallowed else => map_set(unswallowed, "dnd", pressed_drag), false)
    }
    else if drag == () || drag.window != window_key => (runtime, false)
    else if action == "move" => {
        let x = event.x
        let y = event.y
        let started = drag.phase == "drag"
        if !started && absolute_float(x - drag.x0) < DRAG_SLOP && absolute_float(y - drag.y0) < DRAG_SLOP => (runtime, false) else => {
            let started_drag = if started => drag else => {
                let box = drag.box
                drag |> map_set("phase", "drag") |> map_set("ghost", drag_ghost_of_node(drag.node)) |> map_set("node", ())
                  |> map_set("grab", (drag.x0 - box[0], drag.y0 - box[1]))
            }
            let (target_window, target_x, target_y) = locate_drag_window(runtime, window_key, event)
            let zone = drop_zone_at(runtime, target_window, target_x, target_y, started_drag.kind, started_drag.data)
            // ⌥ held: the program may copy what it moves (said with `over`)
            let alt = (event.mods ?? #{}).alt == true
            let located_drag = started_drag |> map_set("at", (target_window, target_x, target_y)) |> map_set("zone", zone) |> map_set("alt", alt)
            // where it would land, said to the program as it changes (a
            // row of tabs making room)
            let moved = !started || drag_landing_place(started_drag.zone, started_drag.at) != drag_landing_place(zone, (target_window, target_x, target_y)) || started_drag.alt != alt
            let dragging = #{ ...runtime, "dnd": located_drag, "dirty": true }
            // near a scroller's edge: it starts moving toward it
            let waiting = len(filter(dragging.timers, (t) => t.key == "loom:autoscroll")) > 0
            let with_autoscroll = if waiting || len(drag_autoscroll_plan(dragging, target_window, target_x, target_y)) == 0 => dragging else => add_runtime_timer(dragging, dragging.now + AUTOSCROLL_TICK, "loom:autoscroll", (), "autoscroll", ())
            let started_sent = if started => with_autoscroll else => send_drag_message(with_autoscroll, "start", located_drag)
            (if moved => send_drag_message(started_sent, "over", located_drag) else => started_sent, true)
        }
    }
    else if action == "up" => {
        if drag.phase != "drag" => (map_set(runtime, "dnd", ()), false) else => {
            let zone = drag.zone
            let target_window = drag.at[0]
            // the release that ends a drag is not also a click
            let ended = cancel_timers_with_key(runtime, "loom:autoscroll") |> map_set("dnd", ()) |> map_set("dirty", true) |> map_set("drag", ()) |> map_set("swallow_click", true)
            let arg = { kind: drag.kind, data: drag.data, index: zone.index, side: zone.side, row: zone.row, into: zone.into,
                         alt: (event.mods ?? #{}).alt == true,
                         zone: if zone == () => () else => key_of(zone.node), from: drag.key, from_window: window_key, window: target_window }
            let dropped = if zone == () => send_drag_message(ended, "cancel", drag) else => send_drag_message(enqueue_message_if_any(ended, node_message(zone.node, prop(zone.node, "on_drop"), arg, "pointer")), "drop", drag)
            (dropped, true)
        }
    }
    // the pointer leaving the window mid-drag is the drag going elsewhere
    else => (runtime, drag.phase == "drag")
}

// ── a drag's autoscroll ──────────────────────────────────────────────

/// How near a scroller's edge (px) a drag starts it moving, and how
/// often it moves (ms).
share let AUTOSCROLL_EDGE = 44.0
share let AUTOSCROLL_TICK = 16

// What a scroller placement `placed` scrolls through: its `content`, else its
// child's box.
fn scroller_content_size(runtime, window_key, placed) = {
    let content = (placed.op ?? #{}).content
    if content != () => (to_float(content[0]), to_float(content[1])) else => {
        let window = runtime_window(runtime, window_key)
        let engine_key = placed.gkey
        let children = filter(window.frame.nodes, (q) => q.parent == engine_key)
        if len(children) == 0 => (0.0, 0.0) else => { let child_abs = first(children).abs; (child_abs[2], child_abs[3]) }
    }
}

// How far a step moves at `depth` px into an edge `edge` px wide: faster the
// nearer the edge (about 120 to 1,100 px a second).
fn autoscroll_speed(depth, edge) = 2.0 + 16.0 * clamp(depth / max(1.0, edge), 0.0, 1.0)

/// What a drag held at `(x, y)` in window `window_key` moves, a step: the
/// innermost scroller along each axis that can still move toward the
/// edge the point is near — `[(engine key, dx, dy)]`.
share fn drag_autoscroll_plan(runtime, window_key, x, y) = {
    let window = runtime_window(runtime, window_key)
    let frame = window.frame
    if frame == () => [] else => {
        let mut across_scroller = ()
        let mut down_scroller = ()
        for placed in frame.nodes {
            if (placed.op ?? #{}).scroll == true => {
                let box = placement_shown_box(runtime, window_key, placed)
                if is_point_inside_box(box, x, y) && is_point_unclipped(runtime, window_key, placed, x, y) => {
                    let engine_key = placed.gkey
                    let (box_x, box_y, box_width, box_height) = box
                    let (content_width, content_height) = scroller_content_size(runtime, window_key, placed)
                    let offset_across = scroller_offset_across(runtime, engine_key)
                    let offset_down = to_float(map_get_or(runtime.scrolls, engine_key, 0.0))
                    let edge_x = min(AUTOSCROLL_EDGE, box_width / 4.0)
                    let edge_y = min(AUTOSCROLL_EDGE, box_height / 4.0)
                    let speed_x = if content_width <= box_width + 0.5 => 0.0
                        else if x < box_x + edge_x && offset_across > 0.0 => 0.0 - autoscroll_speed(box_x + edge_x - x, edge_x)
                        else if x > box_x + box_width - edge_x && offset_across < content_width - box_width => autoscroll_speed(x - (box_x + box_width - edge_x), edge_x)
                        else => 0.0
                    let speed_y = if content_height <= box_height + 0.5 => 0.0
                        else if y < box_y + edge_y && offset_down > 0.0 => 0.0 - autoscroll_speed(box_y + edge_y - y, edge_y)
                        else if y > box_y + box_height - edge_y && offset_down < content_height - box_height => autoscroll_speed(y - (box_y + box_height - edge_y), edge_y)
                        else => 0.0
                    // a scroller inside another comes later: it wins its axis
                    if speed_x != 0.0 => { across_scroller = (engine_key, speed_x, content_width - box_width) }
                    if speed_y != 0.0 => { down_scroller = (engine_key, speed_y, content_height - box_height) }
                }
            }
        }
        let across_steps = if across_scroller == () => [] else => [(across_scroller[0], across_scroller[1], 0.0, across_scroller[2], 0.0)]
        let down_steps = if down_scroller == () => [] else => [(down_scroller[0], 0.0, down_scroller[1], 0.0, down_scroller[2])]
        across_steps + down_steps
    }
}

// A step of the drag's autoscroll: each scroller the plan names moves,
// the place it lands is found again under the resting pointer, and the
// next step is due — until the pointer leaves the edges or the drag ends.
fn run_autoscroll_step(runtime) = {
    let drag = runtime.dnd
    let at = if drag.phase != "drag" => () else => drag.at
    if at == () => runtime else => {
        let (target_window, target_x, target_y) = at
        let plan = drag_autoscroll_plan(runtime, target_window, target_x, target_y)
        if len(plan) == 0 => runtime else => {
            let mut stepped = runtime
            for (engine_key, speed_x, speed_y, most_x, most_y) in plan {
                if speed_x != 0.0 => {
                    let next_x = clamp(scroller_offset_across(stepped, engine_key) + speed_x, 0.0, max(0.0, most_x))
                    stepped = map_set(stepped, "scrolls_x", map_set(stepped.scrolls_x ?? #{}, engine_key, next_x))
                }
                if speed_y != 0.0 => {
                    let next_y = clamp(to_float(map_get_or(stepped.scrolls, engine_key, 0.0)) + speed_y, 0.0, max(0.0, most_y))
                    stepped = set_scroller_offset(stepped, target_window, engine_key, next_y)
                }
                stepped = map_set(stepped, "scroll_ops", stepped.scroll_ops + [(target_window, engine_key, to_float(map_get_or(stepped.scrolls, engine_key, 0.0)))])
            }
            let zone = drop_zone_at(stepped, target_window, target_x, target_y, drag.kind, drag.data)
            let rezoned = #{ ...stepped, "dnd": map_set(drag, "zone", zone), "dirty": true }
            add_runtime_timer(rezoned, rezoned.now + AUTOSCROLL_TICK, "loom:autoscroll", (), "autoscroll", ())
        }
    }
}

// The program hears `loom.drag` (`#{ phase, kind, data }`, phase
// "start", "over", "drop", or "cancel") when it takes the runtime's
// messages; "over" says where it would land as that changes: `zone`
// (its key, `()` over none), `index`, `side`, `window`.
fn send_drag_message(runtime, phase, drag) = {
    let zone = drag.zone
    let argument = { phase: phase, kind: drag.kind, data: drag.data }
    let full_argument = if phase != "over" => argument else => argument |> map_set("zone", if zone == () => () else => key_of(zone.node)) |> map_set("index", zone.index) |> map_set("side", zone.side)
                                               |> map_set("row", zone.row) |> map_set("into", zone.into) |> map_set("alt", drag.alt == true)
                                               |> map_set("window", if drag.at == () => () else => drag.at[0])
    enqueue_message(runtime, map_set(msg("loom.drag", full_argument), "source", "runtime"))
}

// Where a drag would land, to compare: the window, the zone, the index, the side.
fn drag_landing_place(zone, at) = if zone == () => (if at == () => () else => at[0]) else => (at[0], zone.gkey, zone.index, zone.side, zone.row, zone.into)

// Escape mid-drag: nothing lands, the picture goes.
fn cancel_drag(runtime) = {
    let drag = runtime.dnd
    let cleared = #{ ...cancel_timers_with_key(runtime, "loom:autoscroll"), "dnd": (), "dirty": true }
    if drag.phase == "drag" => send_drag_message(cleared, "cancel", drag) else => cleared
}

// What a drag draws over window `window_key` (a window it is not in: three
// empty overlays, so the window's tree keeps its shape for the drag).
fn drag_overlays(runtime, window_key, window_width, accent, solid = false) = {
    let drag = runtime.dnd
    if drag.phase != "drag" => [] else => {
        let at = drag.at
        if at == () || at[0] != window_key => [drag_overlay_layer("loom:drop", 0.0, 0.0, 0.0, 0.0, ()), drag_overlay_layer("loom:drop:line", 0.0, 0.0, 0.0, 0.0, ()), drag_overlay_layer("loom:drag", 0.0, 0.0, 0.0, 0.0, ())] else => {
            let zone = drag.zone
            let right_to_left = is_window_right_to_left(runtime, window_key)
            let flip = (x, width) => if right_to_left => window_width - x - width else => x
            let box = drag.box
            let grab = drag.grab
            let zone_box = if zone.outline == () => () else => { let outline = zone.outline; (flip(outline[0], outline[2]), outline[1], outline[2], outline[3]) }
            let line_box = if zone.line == () => () else => { let line = zone.line; if len(line) == 4 => (flip(line[0], line[2]), line[1], line[2], line[3]) else => (flip(line[0], line[2]), line[1], line[2]) }
            let ghost_x = if right_to_left => window_width - at[1] - (box[2] - grab[0]) else => at[1] - grab[0]
            drag_overlay_layers(zone_box, line_box, drag.ghost, ghost_x, at[2] - grab[1], box[2], box[3], accent, solid, zone.radius ?? 8, zone.border ?? 2)
        }
    }
}

// ── files from other programs ────────────────────────────────────────

// The zone files dropped at `target` (a node key, at `(x, y)`) of window
// `window_key` land on: the nearest node at or above it with `on_files`; else
// the zone whose box holds the point; else the window's one zone, when
// it has exactly one (a platform that cannot say where the files are).
fn dropped_files_zone(runtime, window_key, target, x, y) = {
    let window = runtime_window(runtime, window_key)
    let zones = window.file_zones ?? []
    let above = if target == () => () else => nearest_key_at_or_above(runtime, window_key, target, (g) => contains(zones, g))
    if above != () => above else => {
        let under = filter(zones, (engine_key) => {
            let placed = window_placement(runtime, window_key, engine_key)
            placed != () && x != () && is_point_inside_box(placement_shown_box(runtime, window_key, placed), x, y) && is_point_unclipped(runtime, window_key, placed, x, y)
        })
        if len(under) > 0 => last(under) else if len(zones) == 1 => zones[0] else => ()
    }
}

// A `files` event: while files hover over a window, every zone in it
// that takes them is outlined; a drop sends the zone's `on_files` with
// `#{ paths, window, zone, x, y }`; the hover going away, or a drop,
// ends the outline.
fn handle_files_event(runtime, window_key, event) = {
    let action = event.action
    if action == "hover" => #{ ...runtime, "files": { window: window_key, paths: event.paths ?? [] }, "dirty": true }
    else if action == "cancel" => (if runtime.files == () => runtime else => #{ ...runtime, "files": (), "dirty": true })
    else => {
        let cleared = #{ ...runtime, "files": (), "dirty": true }
        let engine_key = dropped_files_zone(cleared, window_key, event.target, event.x, event.y)
        let placed = if engine_key == () => () else => window_placement(cleared, window_key, engine_key)
        if placed == () => cleared else => {
            let node = placed.node
            let arg = { paths: event.paths ?? [], window: window_key, zone: key_of(node), x: event.x, y: event.y }
            enqueue_message_if_any(cleared, node_message(node, prop(node, "on_files"), arg, "pointer"))
        }
    }
}

// What files hovering over window `window_key` draw: each zone that takes
// them, outlined (`[]` when none hover here).
fn hovering_files_overlays(runtime, window_key, window_width, accent) = {
    let files = runtime.files
    if files == () || files.window != window_key => [] else => {
        let right_to_left = is_window_right_to_left(runtime, window_key)
        let zones = runtime_window(runtime, window_key).file_zones ?? []
        map(zones, (engine_key) => {
            let placed = window_placement(runtime, window_key, engine_key)
            let box = if placed == () => (0.0, 0.0, 0.0, 0.0) else => placement_shown_box(runtime, window_key, placed)
            let box_x = if right_to_left => window_width - box[0] - box[2] else => box[0]
            drop_zone_outline("loom:files:" + engine_key, (box_x, box[1], box[2], box[3]), accent)
        })
    }
}

// ── assistive actions and the action menu ───────────────────────────

// The message of action `action` (`#{ label, msg }`) of node `node`, keyed by the
// node unless the message names its own key.
fn node_action_message(node, action, source) = {
    let message = message_of(action.msg)
    if message == () => () else => map_set(if message.key == () => map_set(message, "key", key_of(node)) else => message, "source", source)
}

// The node at or above `target` that has actions, and its menu opened
// over it; `()` when there is none.
fn open_actions_menu(runtime, window_key, target) = {
    let at = nearest_key_at_or_above(runtime, window_key, target, (g) => is_own_placement_with_prop(runtime, window_key, g, "actions"))
    if at == () => () else => {
        let node = window_placement(runtime, window_key, at).node
        let actions = filter(prop(node, "actions"), (action) => action != ())
        if len(actions) == 0 => () else => {
            let items = map(actions, (action) => { label: action.label, msg: node_action_message(node, action, "menu"), disabled: action.disabled == true })
            // a list's actions are about its selected row: the menu opens there
            let selected = if role_of(node) == "list" || role_of(node) == "table" => prop(node, "at") else => ()
            let rows = if selected == () => [] else => filter(window_frame(runtime, window_key).nodes ?? [], (placed) => placed.parent == at && placed.row == selected)
            let anchor = if len(rows) == 0 => at else => first(rows).gkey
            runtime |> map_set("actions_menu", { window: window_key, anchor: anchor, back: at, items: items }) |> map_set("focus_req", "loom:actions:0") |> map_set("dirty", true)
        }
    }
}

// `show_actions(key)`: the action menu of node `key`, in the window that
// shows it.
fn open_actions_menu_for_key(runtime, key) = {
    let mut opened = ()
    for window_key in runtime.order {
        if opened == () && window_placement(runtime, window_key, show(key)) != () => { opened = open_actions_menu(runtime, window_key, show(key)) }
    }
    opened ?? runtime
}

fn close_actions_menu(runtime) = {
    let menu = runtime.actions_menu
    if menu == () => runtime else => runtime |> map_set("actions_menu", ()) |> map_set("focus_req", menu.back) |> map_set("dirty", true)
}

// The action menu's layer for window `window_key`, or `[]`.
fn actions_menu_layer(runtime, window_key) = {
    let menu = runtime.actions_menu
    if menu == () || menu.window != window_key => [] else => [{ role: "menu", key: "loom:actions",
        props: { anchor: menu.anchor, rect: menu.rect, items: menu.items, on_close: "loom.actions.close", name: "Actions" }, children: [] }]
}

// ── the drawn menu bar (lib/menubar.ol) ──────────────────────────────
//
// `runtime.menu_bar`: its `mode` (`"drawn"` where the platform has no
// menu bar of its own: lib/run.ol's `menu_bar_mode`; else `"off"`) and
// `open`, the menu showing: `{ window, index, back, keys }` — `back` the
// node that had the focus as it opened (it gets the focus back), `keys`
// whether the keyboard has moved through its rows (until then the focus
// in it is not drawn: a menu opened by the pointer shows no row chosen).

// The system the keys are spelled for.
let SYSTEM_NAME = os.os_type()

/// Whether window node `window_node` gets the drawn menu bar (`menu_bar:
/// false` on a window leaves it out: a small window that is not a
/// document's).
share fn window_has_menu_bar(runtime, window_node) = runtime.menu_bar.mode == "drawn" && window_node.props.menu_bar != false

// The menus as last made (what a platform's bar would be given) that
// have a row to show: one holding only the Mac's standard Edit items
// (a Mac drawing the bar: `LOOM_DEBUG=menubar`) has no title.
fn menu_bar_menus(runtime) = filter(menus_with_edit(runtime.menu_sent ?? []), menu_has_rows)

// The open menu's rows as the model stands, or `[]`.
fn open_menu_rows(runtime) = {
    let showing = runtime.menu_bar.open
    let menus = menu_bar_menus(runtime)
    if showing == () || showing.index >= len(menus) => [] else => menu_bar_rows(menus[showing.index], runtime.table, runtime.model, SYSTEM_NAME)
}

fn set_open_menu(runtime, showing) = #{ ...runtime, "menu_bar": { mode: runtime.menu_bar.mode, open: showing }, "dirty": true }

// Menu `index` shown in window `window_key`: the focus goes into it (its
// first row that can be chosen), drawn there only when the keyboard
// opened it.
fn show_menu_bar_menu(runtime, window_key, index, by_keys) = {
    let menus = menu_bar_menus(runtime)
    if index < 0 || index >= len(menus) => return runtime
    let showing = runtime.menu_bar.open
    let back = if showing != () && showing.window == window_key => showing.back else => runtime_window(runtime, window_key).focus
    let opened = set_open_menu(runtime, { window: window_key, index: index, back: back, keys: by_keys })
    let first_row = next_choosable_row(open_menu_rows(opened), (), 1)
    if first_row == () => opened else => map_set(opened, "focus_req", menu_bar_item_key(first_row))
}

/// The open menu closed, the focus back where it was.
share fn close_menu_bar_menu(runtime) = {
    let showing = runtime.menu_bar.open
    if showing == () => runtime else => map_set(set_open_menu(runtime, ()), "focus_req", showing.back ?? runtime.focus_req)
}

// A title pressed: its menu opened, or closed when it is the one open.
fn press_menu_bar_title(runtime, message) = {
    let window_key = message.win ?? first(runtime.order)
    let showing = runtime.menu_bar.open
    if showing != () && showing.window == window_key && showing.index == message.arg => close_menu_bar_menu(runtime)
    else => show_menu_bar_menu(runtime, window_key, message.arg, message.source == "key")
}

// The pointer over a title while a menu is open: that title's menu.
fn hover_menu_bar_title(runtime, message) = {
    let showing = runtime.menu_bar.open
    // (a title in another window is not this menu's neighbour)
    if showing == () || message.over != true || showing.index == message.arg || (message.win != () && message.win != showing.window) => runtime
    else => show_menu_bar_menu(runtime, showing.window, message.arg, showing.keys)
}

// A row chosen: the menu closed, then what a platform's bar says of its
// item (`apply_input_event`'s `menu`), with the focus where it was before
// the menu took it — a command for the focused role runs as it would there.
fn pick_menu_bar_row(runtime, message) = {
    let showing = runtime.menu_bar.open
    if showing == () => return runtime
    let rows = open_menu_rows(runtime)
    let chosen = if typeof(message.arg) != "Int" || message.arg < 0 || message.arg >= len(rows) => () else => rows[message.arg]
    let closed = close_menu_bar_menu(runtime)
    if chosen == () || chosen == "separator" || !chosen.enabled => return closed
    let window = runtime_window(closed, showing.window)
    let focused_as_before = if window == () => closed else => set_runtime_window(closed, showing.window, map_set(window, "focus", showing.back))
    // one of the bar's own Edit rows: its chord pressed in that window, by the loop (`inputs`)
    if chosen.chord != () => return map_set(focused_as_before, "inputs", (focused_as_before.inputs ?? []) + [{ window: showing.window, event: key_input_of_chord(chosen.chord) }])
    apply_input_event(focused_as_before, showing.window, { kind: "menu", id: chosen.id })
}

// A key while a menu is open: ↑ ↓ through its rows, ← → to the title
// beside it; `()` when the key is not the menu's.
fn handle_menu_bar_key(runtime, window_key, chord, target) = {
    let showing = runtime.menu_bar.open
    if showing == () || showing.window != window_key => return ()
    // Alt with another title's letter: that menu
    let menu_by_letter = menu_bar_menu_for_chord(menu_bar_menus(runtime), chord)
    if menu_by_letter != () => return show_menu_bar_menu(runtime, window_key, menu_by_letter, true)
    let moved_by_keys = set_open_menu(runtime, map_set(showing, "keys", true))
    if chord == "left" || chord == "right" => return show_menu_bar_menu(moved_by_keys, window_key,
        next_menu_title(showing.index, len(menu_bar_menus(runtime)), if chord == "right" => 1 else => -1), true)
    if chord != "up" && chord != "down" => return ()
    let rows = open_menu_rows(runtime)
    let row_key_prefix = MENU_BAR_MENU_KEY + ":i"
    let target_key = show(target)
    let focused_row = if target == () || !starts_with(target_key, row_key_prefix) => ()
        else => unwrap_or(str.parse_int(str.substring(target_key, str.length(row_key_prefix), str.length(target_key))), ())
    // the first key after the pointer opened it shows the row the focus is on
    let next_row = if !showing.keys && focused_row != () => focused_row else => next_choosable_row(rows, focused_row, if chord == "down" => 1 else => -1)
    if next_row == () => moved_by_keys else => map_set(moved_by_keys, "focus_req", menu_bar_item_key(next_row))
}

// The bar over window `window_key`'s content, and its open menu's layer.
fn menu_bar_node(runtime, window_key) = {
    let showing = runtime.menu_bar.open
    // (its letters underlined while the keyboard walks it: opened by F10 or by Alt with a letter)
    menu_bar_view(menu_bar_menus(runtime), if showing != () && showing.window == window_key => showing.index else => (),
                  showing != () && showing.window == window_key && showing.keys == true)
}

fn menu_bar_menu_layer(runtime, window_key) = {
    let showing = runtime.menu_bar.open
    let menus = menu_bar_menus(runtime)
    if showing == () || showing.window != window_key || showing.index >= len(menus) => []
    else => [menu_bar_menu_view(showing.index, menus[showing.index].title, open_menu_rows(runtime), showing.keys)]
}

// What the bar shows, for a window that skips its frame: the titles and
// which is open.
fn menu_bar_signature(runtime, window_key) = {
    let showing = runtime.menu_bar.open
    (map(menu_bar_menus(runtime), (menu) => menu.title), if showing != () && showing.window == window_key => showing.index else => ())
}

// The bar's titles are pressed, never tabbed to (a menu bar is not in a
// window's focus order: F10 opens it): their placements, the first after
// the root's, made unfocusable.
fn unfocus_menu_bar_titles(frame) = {
    let nodes = frame.nodes
    let mut head = []
    let mut count = 0
    let mut going = true
    while going && count < len(nodes) {
        let placed = nodes[count]
        if count == 0 || starts_with(placed.gkey, MENU_BAR_KEY) => {
            head = head + [if placed.focusable != true => placed else =>
                #{ ...placed, "focusable": false, "op": map_set(placed.op, "focusable", false), "gop": map_set(placed.gop, "focusable", false) }]
            count = count + 1
        } else => { going = false }
    }
    map_set(frame, "nodes", head + skip(nodes, count))
}

// ── context menus ──────────────────────────────────────────────────
//
// A node's `context`: its menu's items, `#{ label, msg, keys?, enabled?,
// checked?, submenu?, command? }` or `"separator"` (`()` items are left
// out), or a function `(model, arg) => items` read when the menu opens —
// `arg` the row under the pointer (a tree's id, a list's index) or the
// node's `context_arg`. `command` takes the label, message, keys and
// `when` of that command. A list's message without an argument takes
// `arg`. Shown natively (`gui.context_menu`) on a right press, a
// ⌃-click, ⇧F10 or the Menu key, or `show_context(key)`.
//
// On a spell-checked field's misspelled word (the engine says it with the
// press or the key: `spelling`), the menu starts with the speller's
// guesses, then Ignore Spelling and Learn Spelling (`loom.spell`), before
// the field's own items — a field with none has those alone.

// The node at or above `target` with a `context`, the row it is for, and
// its menu opened at `at` (the pointer; `()`: under the focused row or
// node); `()` when there is none or it has no items.
fn open_context_menu(runtime_before, window_key, target, at, source, spelling = ()) = {
    let found_key = nearest_key_at_or_above(runtime_before, window_key, target, (g) => is_own_placement_with_prop(runtime_before, window_key, g, "context"))
    let spelling_here = if spelling == () || window_placement(runtime_before, window_key, show(spelling.key)) == () => () else => spelling
    if found_key == () && spelling_here == () => return ()
    let context_key = found_key ?? show(spelling_here.key)
    // what the press said before it (a field's caret moved there, the
    // focus) is the model's before the menu reads it
    let runtime = if len(runtime_before.queue) > 0 => run_message_queue(runtime_before) else => runtime_before
    let placed = window_placement(runtime, window_key, context_key)
    let node = placed.node
    let arg = if source == "key" => context_argument_of_selection(node) else => context_argument_at_target(runtime, window_key, target, context_key, node)
    let context = prop(node, "context")
    let own = if found_key == () || context == () => [] else if typeof(context) == "List" => context else => context(runtime.model, arg)
    let raw = spelling_menu_items(window_key, spelling_here) + (if spelling_here == () => [] else => ["separator"]) + (own ?? [])
    let items = normalized_context_items(runtime, raw, "", node, arg)
    if len(filter(items, (item) => item != "separator")) == 0 => return ()
    let (x, y) = at ?? keyboard_context_menu_place(runtime, window_key, context_key, node, target)
    let menu = { window: window_key, key: context_key, arg: arg, x: x, y: y, items: items }
    let mode = runtime.ctx_mode
    if mode == "native" => runtime |> map_set("ctx_menu", menu) |> map_set("context_menus", runtime.context_menus + [(window_key, context_items_for_engine(items), x, y)])
    // drawn: Loom's menu at the same point (the pointer, the caret, the row)
    else if mode == "drawn" => runtime |> map_set("ctx_menu", ()) |> map_set("actions_menu", { window: window_key, anchor: context_key, rect: (to_float(x), to_float(y), 0.0, 0.0), back: context_key, items: context_items_for_drawn_menu(items, "") })
                               |> map_set("focus_req", "loom:actions:0") |> map_set("dirty", true)
    else => map_set(runtime, "ctx_menu", menu)
}

// The spelling's items (`[]` with none): each guess (at most eight)
// replacing the word, else a disabled "No Guesses Found"; then Ignore
// Spelling and Learn Spelling, as AppKit's text views offer them.
fn spelling_menu_items(window_key, spelling) = if spelling == () => [] else => {
    let base = { window: window_key, key: spelling.key, word: spelling.word, from: spelling.from, to: spelling.to }
    let shown_guesses = take(spelling.guesses ?? [], 8)
    let guesses = if len(shown_guesses) == 0 => [{ label: "No Guesses Found", enabled: false }]
        else => map(shown_guesses, (guess) => { label: guess, msg: { tag: "loom.spell", arg: #{ ...base, "op": "fix", "text": guess } } })
    guesses + ["separator",
        { label: "Ignore Spelling", msg: { tag: "loom.spell", arg: map_set(base, "op", "ignore") } },
        { label: "Learn Spelling", msg: { tag: "loom.spell", arg: map_set(base, "op", "learn") } }]
}

// The row a press at `target` is on, under context node `context_key`: a tree's
// id, a list's or a table's index; else the node's `context_arg`.
fn context_argument_at_target(runtime, window_key, target, context_key, node) = {
    let mut at = target
    let mut hops = 0
    while at != () && at != context_key && hops < 64 {
        let placed = window_placement(runtime, window_key, at)
        if placed == () => { at = () } else => {
            if placed.tree_id != () => return placed.tree_id
            if placed.row != () && placed.parent == context_key => return placed.row
            at = placed.parent
        }
        hops = hops + 1
    }
    prop(node, "context_arg")
}

// The row the keyboard's menu is for: a tree's or a list's selected one.
fn context_argument_of_selection(node) = {
    let role = role_of(node)
    if (role == "tree" || role == "list" || role == "table") && prop(node, "at") != () => prop(node, "at") else => prop(node, "context_arg")
}

// Where a styled field's caret was last said to be (logical pixels in
// the window), by window and field: a menu the keyboard opens there.
fn note_field_caret(runtime, window_key, event) = {
    let caret = event.caret
    if caret == () || event.key == () => runtime else => map_set(runtime, "carets", map_set(runtime.carets ?? #{}, show(window_key) + "|" + show(event.key), caret))
}

// The caret of field `key` when it is inside the field's bounds (scrolled
// out of view, it is not where the person looks).
fn caret_inside_field(runtime, window_key, key) = {
    let caret = map_get(runtime.carets ?? #{}, show(window_key) + "|" + show(key))
    let placed = if caret == () => () else => window_placement(runtime, window_key, show(key))
    let box = placed.abs
    if box == () => () else => {
        let (x, y, width, height) = (to_float(caret[0]), to_float(caret[1]), to_float(caret[2]), to_float(caret[3]))
        if x >= to_float(box[0]) && x <= to_float(box[0]) + to_float(box[2]) && y >= to_float(box[1]) && y + height <= to_float(box[1]) + to_float(box[3]) => (x, y + height) else => ()
    }
}

// Where the keyboard's menu opens: under a field's caret (the focus, or
// the node itself), else under the selected row, else inside the node's
// top left.
fn keyboard_context_menu_place(runtime, window_key, context_key, node, target = ()) = {
    let at_caret = if target != () && caret_inside_field(runtime, window_key, target) != () => caret_inside_field(runtime, window_key, target) else => caret_inside_field(runtime, window_key, context_key)
    if at_caret != () => return at_caret
    let selected = context_argument_of_selection(node)
    let nodes = window_frame(runtime, window_key).nodes ?? []
    let rows = if selected == () => [] else => filter(nodes, (placed) => placed.parent == context_key && (placed.tree_id == selected || placed.row == selected))
    let placed = if len(rows) > 0 => first(rows) else => window_placement(runtime, window_key, context_key)
    let box = placed.abs
    if box == () => (0.0, 0.0) else if len(rows) > 0 => (to_float(box[0]) + 12.0, to_float(box[1]) + to_float(box[3])) else => (to_float(box[0]) + 12.0, to_float(box[1]) + min(24.0, to_float(box[3])))
}

// `items` made whole: an id each (`"0"`, a submenu's `"2.0"`), a
// command's label, message, keys and state, keys as the menu bar spells
// them, `enabled` and `checked` read; separators only between items.
fn normalized_context_items(runtime, items, prefix, node, arg) = {
    let table = runtime.table
    let model = runtime.model
    let mut normalized = []
    let mut item_number = 0
    for item in items {
        if item == () => ()
        else if item == "separator" || (is_map_or_record(item) && item.separator == true) => {
            if len(normalized) > 0 && last(normalized) != "separator" => { normalized = normalized + ["separator"] }
        }
        else => {
            let id = prefix + to_string(item_number)
            let command_id = item.command
            let command = if command_id == () => () else => command_by_id(table, command_id)
            let label = if item.label != () => context_item_text(item.label) else if command != () => command.label else => show(command_id)
            let given_message = if item.msg != () => message_of(item.msg) else => command.msg
            let keyed = if given_message == () => () else if given_message.key == () && key_of(node) != () && command == () => map_set(given_message, "key", key_of(node)) else => given_message
            let message = if keyed == () || command != () || arg == () || keyed.arg != () || typeof(prop(node, "context")) != "List" => keyed else => map_set(keyed, "arg", arg)
            let given_keys = item.keys ?? (if command != () => command.keys else => [])
            // a key that types (a letter, a space, shift and a letter) is
            // never a menu's; F2, Enter, ⌘⌫ are
            let chords = filter(map(if typeof(given_keys) == "String" => [given_keys] else => given_keys, chord_of), (k) => is_context_menu_chord(k))
            let when = command.when
            let enabled = item.enabled != false && item.disabled != true && (when == () || when(model) == true)
            let checked = if item.checked != () => item.checked == true else if command.checked != () => (command.checked)(model) == true else => ()
            let given_submenu = item.submenu
            let submenu_items = if given_submenu == () => () else => normalized_context_items(runtime, given_submenu, id + ".", node, arg)
            normalized = normalized + [{ id: id, label: label, msg: message, keys: first(chords), enabled: enabled && (message != () || submenu_items != ()),
                            checked: checked, submenu: submenu_items }]
        }
        item_number = item_number + 1
    }
    if len(normalized) > 0 && last(normalized) == "separator" => take(normalized, len(normalized) - 1) else => normalized
}

fn is_context_menu_chord(chord) = {
    let parts = str.split(chord, "+")
    let key = parts[len(parts) - 1]
    let mods = filter(take(parts, len(parts) - 1), (p) => p != "shift")
    (len(mods) > 0 || str.length(key) > 1) && key != "space" && key != "tab"
}

fn context_item_text(label) = if typeof(label) == "String" => label else => show(label)

// The items as `gui.context_menu` takes them (no messages).
fn context_items_for_engine(items) = map(items, (item) => if item == "separator" => item else => {
    let base = { id: item.id, label: item.label, enabled: item.enabled }
    let with_keys = if item.keys == () => base else => map_set(base, "keys", item.keys)
    let with_checked = if item.checked == () => with_keys else => map_set(with_keys, "checked", item.checked)
    if item.submenu == () => with_checked else => map_set(with_checked, "submenu", context_items_for_engine(item.submenu))
})

// The items as Loom's own action menu draws them (an older engine): a
// submenu's items flattened under its name, no separators.
fn context_items_for_drawn_menu(items, lead) = fold(items, [], (drawn, item) => if item == "separator" => drawn
    else if item.submenu != () => drawn + context_items_for_drawn_menu(item.submenu, lead + item.label + " › ")
    else => drawn + [{ label: lead + item.label, msg: set_field_if_present(item.msg, "source", "context"), disabled: item.enabled != true }])

fn set_field_if_present(message, field, value) = if message == () => () else => map_set(message, field, value)

// The item with `id` among `items` (and their submenus), or `()`.
fn find_context_item(items, id) = {
    for item in items {
        if item != "separator" => {
            if item.id == id => return item
            if item.submenu != () => {
                let found = find_context_item(item.submenu, id)
                if found != () => return found
            }
        }
    }
    ()
}

// The context menu closed with item `id` chosen (`()`: dismissed): its
// message is sent.
fn choose_context_item(runtime, id) = {
    let menu = runtime.ctx_menu
    let closed = map_set(runtime, "ctx_menu", ())
    if menu == () || id == () => closed else => {
        let item = find_context_item(menu.items, id)
        if item.enabled != true || item.msg == () => closed else => enqueue_message(closed, map_set(item.msg, "source", "context"))
    }
}

// `show_context(key)`: the context menu of node `key`, in the window
// that shows it, as the keyboard opens it.
fn open_context_menu_for_key(runtime, key) = {
    let mut opened = ()
    for window_key in runtime.order {
        if opened == () && window_placement(runtime, window_key, show(key)) != () => { opened = open_context_menu(runtime, window_key, show(key), (), "key") }
    }
    opened ?? runtime
}

// Assistive action `action_index` of a node whose context menu is a list: its
// labelled items outside submenus, in order (what the engine says).
fn send_context_assistive_action(runtime, window_key, placed, action_index) = {
    let node = placed.node
    let context = prop(node, "context")
    if typeof(context) != "List" || action_index == () || action_index < 0 => return runtime
    let actions = filter(context, (item) => is_map_or_record(item) && typeof(item.label) == "String" && item.submenu == ())
    if action_index >= len(actions) => runtime else => {
        let items = normalized_context_items(runtime, [actions[action_index]], "", node, prop(node, "context_arg"))
        let item = if len(items) == 0 => () else => items[0]
        if item.enabled != true || item.msg == () => runtime else => enqueue_message(runtime, map_set(item.msg, "source", "a11y"))
    }
}

// ── announcements ──────────────────────────────────────────────────

// `announce(text)`: a status said once by assistive output, in the
// window the last input came from (a polite live region, drawn as
// nothing; each under a key of its own, so the same words are said
// again).
fn announce_text(runtime, text_, urgent = false) = {
    let count = runtime.said + 1
    runtime |> map_set("said", count) |> map_set("say", { text: text_, n: count, urgent: urgent }) |> map_set("dirty", true)
}

fn announcement_layer(runtime, window_key) = {
    let say = runtime.say
    let order = runtime.order
    let input_window = runtime.input_window
    let home = if input_window != () && contains(order, input_window) => input_window else if len(order) > 0 => order[0] else => ()
    if say == () || home != window_key => [] else => [{ role: "overlay", key: "loom:say:" + to_string(say.n),
        props: { x: 0, y: 0, width: 1, height: 1, say: say.text, urgent: say.urgent == true }, children: [] }]
}

// ── layers: selects, menus, popovers, dialogs ────────────────────────

// Open or close select `engine_key`; its placement is redone either way.
fn set_select_open(runtime, window_key, engine_key, on) = {
    let open = if on => map_set(runtime.open, engine_key, true) else => map_remove(runtime.open, engine_key)
    let updated = #{ ...runtime, "open": open, "dirty": true }
    let relaid = forget_layout_along_path(updated, window_key, placement_path(updated, window_key, engine_key))
    // Opening moves the focus to the option chosen now; closing, back.
    if on => map_set(relaid, "focus_req", engine_key + ":options:" + to_string(prop_or(window_placement(runtime, window_key, engine_key).node, "at", 0)))
    else => map_set(relaid, "focus_req", engine_key)
}

// The layer with engine key `engine_key` in window `window_key`'s frame, or `()`.
fn window_layer(runtime, window_key, engine_key) = {
    let frame = window_frame(runtime, window_key)
    if frame == () => () else => {
        let hits = filter(frame.layers ?? [], (l) => l.gkey == engine_key)
        first(hits)
    }
}

// The topmost modal layer of a window, or `()`.
fn top_modal_layer(runtime, window_key) = {
    let frame = window_frame(runtime, window_key)
    let modal = if frame == () => [] else => filter(frame.layers ?? [], (l) => l.modal)
    last(modal)
}

fn close_window_layer(runtime, window_key, layer) = {
    let node = layer.node
    if role_of(node) == "select_options" => set_select_open(runtime, window_key, prop(node, "select"), false)
    else => enqueue_message_if_any(runtime, node_message(node, prop(node, "on_close"), (), "key"))
}

// A menu or popover closed by Escape hands the focus back to what opened
// it (its anchor), as a Mac's menus do; the program's own focus, said as
// it hears the close, comes after and wins. (A select does its own.)
fn return_focus_to_anchor(runtime, layer) = {
    let node = layer.node
    let anchor = prop(node, "anchor")
    if anchor == () || role_of(node) == "select_options" => runtime else => #{ ...runtime, "focus_req": show(anchor), "dirty": true }
}

// A menu item chosen: a select's option (on_change, then closed), or a
// menu's item (its message, then on_close).
fn choose_menu_item(runtime, window_key, item) = {
    let layer = window_layer(runtime, window_key, prop(item, "of"))
    if layer == () => runtime else => {
        let layer_node = layer.node
        let item_index = prop(item, "item")
        if role_of(layer_node) == "select_options" => {
            let select_node = prop(layer_node, "node")
            let sent = enqueue_message_if_any(runtime, node_message(select_node, prop(select_node, "on_change"), item_index, "key"))
            set_select_open(sent, window_key, prop(layer_node, "select"), false)
        } else => {
            let chosen = prop_or(layer_node, "items", [])[item_index]
            // an item's own source stands (a drawn context menu's says "context", as a native one's item does:
            // a program tells a menu's pick from a key by it)
            let sent = enqueue_message_if_any(runtime, node_message(layer_node, chosen.msg, (), message_of(chosen.msg).source ?? "key"))
            enqueue_message_if_any(sent, node_message(layer_node, prop(layer_node, "on_close"), (), "key"))
        }
    }
}

// Up and down between the items of one menu.
fn move_menu_focus(runtime, window_key, placed, delta) = {
    let of = prop(placed.node, "of")
    let frame = window_frame(runtime, window_key)
    let items = map(filter(frame.nodes, (candidate) => role_of(candidate.node) == "menuitem" && prop(candidate.node, "of") == of && candidate.focusable), (candidate) => candidate.gkey)
    let at = col.index_of(items, placed.gkey)
    if len(items) == 0 || at == () => runtime else => #{ ...runtime, "focus_req": items[((at + delta) % len(items) + len(items)) % len(items)], "dirty": true }
}

// Forget the placed subtrees on the way to the node at `path`, so the
// next frame places them again: a scroll or an edit changed what they
// show without changing the view.
fn forget_layout_along_path(runtime, window_key, path) = {
    let window = runtime_window(runtime, window_key)
    if window == () || path == () || path == "" => runtime else => {
        let parts = str.split(path, ".")
        let memo = window.memo ?? #{}
        let mut table = memo.table ?? #{}
        let mut prefix = ""
        let mut gone = false
        for (i, part) in enumerate(parts) {
            prefix = if i == 0 => part else => prefix + "." + part
            // only what is there: removing copies the table
            if map_has_key(table, "p|" + prefix) => { table = map_remove(table, "p|" + prefix); gone = true }
        }
        if gone => set_runtime_window(runtime, window_key, map_set(window, "memo", map_set(memo, "table", table))) else => runtime
    }
}

// The path of the placement that owns engine key `engine_key`: its own, or
// (a row, a list's body) the nearest placement above it that has one.
fn placement_path(runtime, window_key, engine_key) = {
    let placed = window_placement(runtime, window_key, engine_key)
    if placed == () => ()
    else if placed.path ?? "" != "" => placed.path
    else => placement_path(runtime, window_key, placed.parent)
}

// What scroller `scroller_key` has been scrolled across (the engine said so).
fn scroller_offset_across(runtime, scroller_key) = to_float(map_get_or(runtime.scrolls_x ?? #{}, scroller_key, 0.0))

// Where an anchored region (`anchor`: the keys of children it may hold
// still, in order) is to be scrolled so what its reader saw stays put:
// the first of them the last frame showed at or under the region's top
// (`offset`), moved since within what the region holds (a child above it
// grew, shrank, came or went), moves the region by as much. `()` when it
// did not move, or when no anchor showed then and shows now.
fn anchored_scroll_offset(old_index, index, engine_key, offset) = {
    if old_index == () => return ()
    let region_before = map_get(old_index, engine_key)
    let region_now = map_get(index, engine_key)
    if region_before == () || region_now == () => return ()
    let top_before = region_before.abs[1]
    let top_now = region_now.abs[1]
    for anchor_key in prop(region_now.node, "anchor") ?? [] {
        let key = show(anchor_key)
        let before = map_get(old_index, key)
        if before != () && before.abs[1] - top_before + before.abs[3] > offset => {
            let now = map_get(index, key)
            if now == () => return ()
            let moved = (now.abs[1] - top_now) - (before.abs[1] - top_before)
            return if math.abs(moved) < 0.5 => () else => max(0.0, offset + moved)
        }
    }
    ()
}

// The regions of window `window_key` (in `index`) a program scrolled with
// `scroll_to`: their offsets set and their scroll ops, `(runtime, ops)`; a
// region not in this window waits for its own.
fn apply_wanted_scrolls(runtime, window_key, index) = {
    let want = runtime.scroll_want
    if want == () || map_len(want) == 0 => return (runtime, [])
    let mut updated = runtime
    let mut ops = []
    for key in map_keys(want) {
        let placed = map_get(index, key)
        if placed.op.scroll == true => {
            let offset = max(0.0, to_float(map_get(want, key)))
            updated = set_scroller_offset(updated, window_key, key, offset) |> map_set("scroll_want", map_remove(updated.scroll_want, key))
            ops = ops + [{ op: "scroll", key: key, to: (scroller_offset_across(updated, key), offset) }]
        }
    }
    (updated, ops)
}

// Record a scroller's offset and mark what shows it to be placed again.
// The node `key` focused by the program, shown: the nearest region it is
// in (not a list's: those keep their selection in view) scrolled the least
// that brings it into view, a little room around it. `(runtime, scroll ops)`.
fn reveal_focused_node(runtime, window_key, index, key, by_caret = false) = {
    let placed = map_get(index, key)
    if placed == () => return (runtime, [])
    let (node_x, node_y, node_width, node_height) = placed.abs
    let mut at = placed.parent
    let mut steps = 0
    while at != () && steps < 64 {
        let region = map_get(index, at)
        if region == () => return (runtime, [])
        if role_of(region.node) == "region" && region.op.scroll == true && prop(region.node, "follow") != true => {
            let (region_x, region_y, region_width, region_height) = region.abs
            // a region with no height (a pane a maximized panel covers, one
            // sliding back) shows nothing: revealed once it has room
            if region_height < 1.0 => return (runtime, [])
            // a field taller than the region, typed in: its caret is what shows
            if by_caret && node_height + 48.0 > region_height => return (runtime, [])
            let offset = to_float(map_get_or(runtime.scrolls, at, 0.0))
            let top = node_y - region_y
            let next_offset = if top - offset < 0.0 => max(0.0, top - 24.0)
                else if top + node_height - offset > region_height => (if node_height + 48.0 > region_height => max(0.0, top - 24.0) else => top + node_height - region_height + 24.0)
                else => offset
            if next_offset == offset => return (runtime, [])
            let scrolled = set_scroller_offset(runtime, window_key, at, next_offset)
            return (scrolled, [{ op: "scroll", key: at, to: (scroller_offset_across(scrolled, at), next_offset) }])
        }
        at = region.parent
        steps = steps + 1
    }
    (runtime, [])
}

// Whether the region nearest the node `key` (the focus: a field a person
// types in, a control the keys work) is not the height it was a frame
// before (shorter, or given room again after none).
fn has_focus_region_shrunk(before, index, key) = {
    let placed = map_get(index, key)
    if placed == () => return false
    let mut at = placed.parent
    let mut steps = 0
    while at != () && steps < 64 {
        let region = map_get(index, at)
        if region == () => return false
        if role_of(region.node) == "region" && region.op.scroll == true => {
            let region_before = map_get(before, at)
            return region_before != () && (region.abs[3] + 0.5 < region_before.abs[3] || region_before.abs[3] < 1.0 && region.abs[3] >= 1.0)
        }
        at = region.parent
        steps = steps + 1
    }
    false
}

/// Whether the focused field of window `window_key` reaches past what the
/// nearest region around it shows (a field wholly shown keeps its own
/// caret in sight: nothing to follow).
share fn is_focused_field_partly_hidden(runtime, window_key) = {
    let window = runtime_window(runtime, window_key)
    let focus_key = window.focus
    let placed = if focus_key == () => () else => window_placement(runtime, window_key, focus_key)
    if placed == () || (role_of(placed.node) != "textarea" && role_of(placed.node) != "input") => return false
    let mut at = placed.parent
    let mut steps = 0
    while at != () && steps < 64 {
        let region = window_placement(runtime, window_key, at)
        if region == () => return false
        if region.op.scroll == true && prop(region.node, "follow") != true => {
            let offset = to_float(map_get_or(runtime.scrolls, at, 0.0))
            let shown_y = placed.abs[1] - offset
            return shown_y < region.abs[1] || shown_y + placed.abs[3] > region.abs[1] + region.abs[3]
        }
        at = region.parent
        steps = steps + 1
    }
    false
}

/// The focused field's caret, at `caret` (the window's points, as the
/// engine drew it), kept in sight: the nearest region around the field
/// that scrolls is moved the least that shows it (8 points clear). A
/// field that grows as it is typed in (a notebook's cell) keeps its caret
/// on the screen as a file's editor does. Answers the runtime, dirty when
/// it scrolled.
share fn scroll_caret_into_sight(runtime, window_key, caret) = {
    let window = runtime_window(runtime, window_key)
    let focus_key = window.focus
    let placed = if focus_key == () || caret == () => () else => window_placement(runtime, window_key, focus_key)
    if placed == () || (role_of(placed.node) != "textarea" && role_of(placed.node) != "input") => return runtime
    let (caret_x, caret_y, caret_width, caret_height) = caret
    let mut at = placed.parent
    let mut steps = 0
    while at != () && steps < 64 {
        let region = window_placement(runtime, window_key, at)
        if region == () => return runtime
        if region.op.scroll == true && prop(region.node, "follow") != true => {
            let (region_x, region_y, region_width, region_height) = region.abs
            let above = scrolled_offsets_above(runtime, window_key, region.parent)[1]
            let top = region_y - above
            let offset = to_float(map_get_or(runtime.scrolls, at, 0.0))
            // only a caret not wholly shown moves it (then 8 points clear),
            // never past the region's content
            let most = if region.op.content != () => max(0.0, to_float(region.op.content[1]) - region_height) else => 1000000000.0
            let next_offset = if caret_y < top => max(0.0, offset - (top + 8.0 - caret_y))
                else if caret_y + caret_height > top + region_height && caret_height + 16.0 <= region_height => min(most, offset + (caret_y + caret_height - (top + region_height - 8.0)))
                else => offset
            if math.abs(next_offset - offset) < 0.5 => return runtime
            let scrolled = set_scroller_offset(runtime, window_key, at, next_offset)
            return map_set(scrolled, "scroll_ops", scrolled.scroll_ops + [(window_key, at, next_offset)])
        }
        at = region.parent
        steps = steps + 1
    }
    runtime
}

// A region that asks where it is scrolled (`on_scroll`) and was moved
// by the person (the wheel, a drag of its bar, the keys) hears its new
// offset at once, with its height and its content's as the last frame
// laid them out: the program's answer and the scroll are laid out in one
// frame. (Said after the frame, as a region the frame scrolled is, it
// made a second: a notebook's wheel laid everything out twice.) The
// frame says it again only when its layout moved the heights.
fn send_scroll_message(runtime, window_key, key, y) = {
    let was = map_get(runtime.scroll_said ?? #{}, key)
    if was == () => return runtime
    let placed = window_placement(runtime, window_key, key)
    let node = placed.node
    let spec = prop(node, "on_scroll")
    if placed == () || spec == () || placed.op.scroll != true || show(key_of(node)) != show(placed.gkey) => return runtime
    let said = (to_float(y), was[1], was[2])
    if said == was => runtime
    else => enqueue_message_if_any(map_set(runtime, "scroll_said", map_set(runtime.scroll_said, key, said)), node_message(node, spec, { y: said[0], h: said[1], total: said[2] }, "runtime"))
}

fn set_scroller_offset(runtime, window_key, scroller_key, offset) = {
    let updated = runtime |> map_set("scrolls", map_set(runtime.scrolls, scroller_key, offset)) |> map_set("scroll_owner", map_set(runtime.scroll_owner ?? #{}, scroller_key, window_key)) |> map_set("dirty", true)
    forget_layout_along_path(updated, window_key, placement_path(updated, window_key, scroller_key))
}

// The contexts a key on the focused node is looked up in: the role it
// presents (a row of a list made of a row of nodes says "row"), then the
// node's own role.
fn key_lookup_contexts(runtime, window_key, target) = {
    let placed = window_placement(runtime, window_key, target)
    if placed == () => [] else => {
        let own = role_of(placed.node)
        let shown = (placed.op ?? #{}).role
        if shown == () || shown == own => [own] else => [shown, own]
    }
}

fn handle_key_event(runtime, window_key, event) = {
    let target = event.target
    let raw_chord = event.chord
    // Right to left, the arrows that move between tabs, a divider, or a
    // tree's levels go the other way; a text field's are the engine's.
    let chord = if is_window_right_to_left(runtime, window_key) && (raw_chord == "left" || raw_chord == "right") => (if raw_chord == "left" => "right" else => "left") else => raw_chord
    let drag = runtime.dnd
    if chord == "escape" && drag != () => return cancel_drag(runtime)
    // a field that hears some keys itself (`on_key`, its `pass_keys`):
    // a styled field's Enter, its suggestions' arrows, its own undo
    let focused_placed = window_placement(runtime, window_key, target)
    if focused_placed != () && prop(focused_placed.node, "on_key") != () => {
        let focused_node = focused_placed.node
        let mod_chord = event.mod_chord
        let pass_keys = prop_or(focused_node, "pass_keys", [])
        // `pass_keys: "all"`: every chord is the node's (a shortcut recorder);
        // `"plain"`: every chord without ⌘ but those it keeps for the
        // program (`keep_keys`), a terminal: ⌘'s stay commands (off the
        // Mac, ctrl+shift's: see `takes_plain_chord`)
        let all = pass_keys == "all" || (pass_keys == "plain" && takes_plain_chord(focused_node, if mod_chord == () => raw_chord else => chord_of(mod_chord)))
        // (a recorder hears the chord as a command table spells it: `mod+p`)
        let heard = if all && mod_chord != () => [chord_of(mod_chord), raw_chord] else => [raw_chord, if mod_chord == () => () else => chord_of(mod_chord)]
        let said = filter(heard, (c) => c != () && (all || (typeof(pass_keys) == "List" && contains(pass_keys, c))))
        if len(said) > 0 => {
            let key_message = styled_field_message(runtime, node_message(focused_node, prop(focused_node, "on_key"), first(said), "key"), event, "key")
            // a terminal reads the key itself: its name, what it types, the modifiers
            let terminal_message = if pass_keys != "plain" || key_message == () => key_message else => key_message |> map_set("text", event.text) |> map_set("key_name", event.key) |> map_set("mods", event.mods)
            return enqueue_message_if_any(runtime, terminal_message)
        }
    }
    let top = top_modal_layer(runtime, window_key)
    // the drawn menu bar's menu is not a modal layer: Escape closes it here
    if chord == "escape" && top == () && runtime.menu_bar.open != () => return close_menu_bar_menu(runtime)
    if chord == "escape" && top != () => return return_focus_to_anchor(close_window_layer(runtime, window_key, top), top)
    if (chord == "shift+f10" || chord == "contextmenu") && top == () => {
        let context_opened = open_context_menu(runtime, window_key, target, (), "key", event.spelling)
        if context_opened != () => return context_opened
        let actions_opened = open_actions_menu(runtime, window_key, target)
        if actions_opened != () => return actions_opened
    }
    if runtime.menu_bar.open != () => {
        let moved_in_menu = handle_menu_bar_key(runtime, window_key, chord, target)
        if moved_in_menu != () => return moved_in_menu
    }
    let target_placed = window_placement(runtime, window_key, target)
    if (chord == "down" || chord == "up") && target_placed != () && role_of(target_placed.node) == "menuitem" => return move_menu_focus(runtime, window_key, target_placed, if chord == "down" => 1 else => -1)
    if (chord == "left" || chord == "right") && target_placed != () && role_of(target_placed.node) == "tab" => {
        let tab_node = target_placed.node
        let tab_index = clamp(prop(tab_node, "index") + (if chord == "right" => 1 else => -1), 0, prop(tab_node, "count") - 1)
        let sent = enqueue_message_if_any(runtime, node_message(tab_node, prop(tab_node, "on_change"), tab_index, "key"))
        return #{ ...sent, "focus_req": show(prop(tab_node, "of")) + ":tab:" + to_string(tab_index), "dirty": true }
    }
    if target_placed != () && role_of(target_placed.node) == "tree" => {
        let tree_handled = apply_tree_key(runtime, window_key, target_placed, chord)
        if tree_handled != () => return tree_handled
    }
    if target_placed != () && role_of(target_placed.node) == "split" && contains(["left", "right", "up", "down"], chord) => {
        let split_node = target_placed.node
        let is_row = prop_or(split_node, "dir", "row") == "row"
        let step = if (is_row && chord == "right") || (!is_row && chord == "down") => 0.05 else if (is_row && chord == "left") || (!is_row && chord == "up") => -0.05 else => 0.0
        let pixels = prop(split_node, "size")
        let sign = if prop(split_node, "fixed") == "second" => -1.0 else => 1.0
        return if step == 0.0 => runtime else if pixels != () => enqueue_message_if_any(runtime, node_message(split_node, prop(split_node, "on_resize"), to_float(pixels) + sign * step * 320.0, "key"))
            else => enqueue_message_if_any(runtime, node_message(split_node, prop(split_node, "on_resize"), clamp(to_float(prop_or(split_node, "ratio", 0.5)) + step, 0.0, 1.0), "key"))
    }
    let command = command_for_key_event(runtime.table, event, key_lookup_contexts(runtime, window_key, target), runtime.model)
    if command != () => return enqueue_message(runtime, map_set(command.msg, "source", "key"))
    // F10, when no command of the program's takes it: the drawn menu bar's first menu
    if chord == "f10" && top == () && runtime.menu_bar.mode == "drawn" && map_get(runtime.windows, window_key).props.menu_bar != false => return show_menu_bar_menu(runtime, window_key, 0, true)
    // Alt with a title's letter, when no command of the program's takes it: that title's menu (lib/menubar.ol's `menu_bar_mnemonics`)
    if top == () && runtime.menu_bar.mode == "drawn" && map_get(runtime.windows, window_key).props.menu_bar != false => {
        let menu_by_letter = menu_bar_menu_for_chord(menu_bar_menus(runtime), chord)
        if menu_by_letter != () => return show_menu_bar_menu(runtime, window_key, menu_by_letter, true)
    }
    let placed = window_placement(runtime, window_key, target)
    let selection = if placed != () && (role_of(placed.node) == "list" || role_of(placed.node) == "table") => list_key_selection(runtime, placed, event.chord) else => ()
    if selection == () => runtime else => {
        let (message, scroll) = selection
        let scrolled = set_scroller_offset(enqueue_message_if_any(runtime, message), window_key, scroll[0], scroll[1])
        map_set(scrolled, "scroll_ops", scrolled.scroll_ops + [(window_key, scroll[0], scroll[1])])
    }
}

/// Apply one input event from `gui` (see docs/stdlib.md's `gui` events)
/// that arrived for window `window_key`.
share fn apply_input_event(runtime_before, window_key, event) = {
    let kind = event.kind
    if kind == "menu" => {
        let command = command_by_id(runtime_before.table, event.id)
        // a key equivalent while a shortcut recorder has the focus is the
        // recorder's chord, not the command (the menu bar took the key)
        let capturer = all_chords_capturer(runtime_before)
        if command != () && capturer != () && len(command.keys ?? []) > 0 => return enqueue_message_if_any(runtime_before, styled_field_message(runtime_before, node_message(capturer, prop(capturer, "on_key"), chord_of(command.keys[0]), "key"), #{}, "key"))
        // a chord without ⌘ while a terminal has the focus is the terminal's
        // (⌃G, ⌃J, ⌃Space), unless it keeps it for the program. Only the
        // Mac's menu bar takes keys: elsewhere this is an item chosen
        let plain = if SYSTEM_NAME != "macos" || command == () || len(command.keys ?? []) == 0 => () else => plain_chord_capturer(runtime_before)
        if plain != () && takes_plain_chord(plain[2], chord_of(command.keys[0])) => return enqueue_message_if_any(runtime_before, menu_chord_key_message(runtime_before, plain[2], chord_of(command.keys[0])))
        // the focused role's own command for the same chord
        let own = if command == () => () else => focused_role_command(runtime_before, command)
        if own != () => return enqueue_message(runtime_before, map_set(own.msg, "source", "key"))
        // the item chosen is its own command, never its chord's: a command
        // whose `when` does not hold is never run (an item whose chord
        // others take turns at is greyed and keyless while it does not
        // apply, so that key reaches the window; a test's invoke is the
        // item chosen)
        if command == () || (command.when != () && (command.when)(runtime_before.model) != true) => return runtime_before
        return enqueue_message(runtime_before, map_set(command.msg, "source", "menu"))
    }
    // the application's own: files and folders it was asked to open (the
    // Finder, its Dock icon), the tab bar's + button, a window's tabs as
    // they stand (macOS)
    if kind == "open" => return enqueue_message(runtime_before, map_set(msg("loom.open", event.paths ?? []), "source", "runtime"))
    // URLs in a scheme it declares (`[bundle] url_schemes`: `open myapp://…`,
    // a link in a browser), as `loom.urls`: what they ask is the program's to check
    if kind == "open_url" => return enqueue_message(runtime_before, map_set(msg("loom.urls", event.urls ?? []), "source", "runtime"))
    if kind == "new_tab" => return enqueue_message(runtime_before, map_set(msg("loom.new_tab", window_key), "source", "runtime"))
    // a quit from outside (the Dock's Quit, AppleScript's `quit`, a logout
    // or a shutdown; `gui.hold_quit`): the message ⌘Q sends, so the
    // program's own quit runs — its session saved, its children stopped
    if kind == "quit" => return enqueue_message(runtime_before, map_set(quit_command_message(runtime_before), "source", "runtime"))
    if kind == "tabs" => return enqueue_message(runtime_before, map_set(msg("loom.tabs", { window: window_key, tabs: event.tabs ?? [] }), "source", "runtime"))
    // an event of a window this runtime does not have (one an earlier
    // session opened: it hears it is no longer key) is not its own
    let window = if window_key == () => () else => runtime_window(runtime_before, window_key)
    if window == () => return runtime_before
    let runtime_noted = if kind == "key" || (kind == "pointer" && event.action == "down") => note_input_window(runtime_before, window_key) else => runtime_before
    // a field's text or caret moved by the keyboard (or the window
    // resized under it): once the frame is applied its caret is kept in
    // sight in the region around the field
    // (`scroll_caret_into_sight`, asked by the loop)
    let runtime = if kind == "changed" || kind == "change" || kind == "select" || kind == "key" || kind == "text" || kind == "preedit" || kind == "resize" => map_set(runtime_noted, "caret_follow", window_key) else => runtime_noted
    if kind == "resize" => {
        let resized_window = #{ ...window, "size": (event.width, event.height), "scale": event.scale ?? 1.0, "titlebar": event.titlebar }
        let resized = map_set(set_runtime_window(runtime, window_key, resized_window), "dirty", true)
        // `scale`: display pixels to a logical pixel, for a picture shown
        // at its own size (one image pixel to one display pixel);
        // `titlebar`: a unified title bar's `#{ height, left }` to keep
        // clear (`()` without one, or in full screen)
        // `win`: the window it is, so a program of several windows sets the
        // size of that one, not of the one in front
        enqueue_message(resized, #{ ...msg("loom.resize", (event.width, event.height)), "key": window_key, "win": window_key, "source": "runtime", "scale": event.scale ?? 1.0, "titlebar": event.titlebar })
    }
    else if kind == "appearance" => set_runtime_context(runtime, { dark: event.dark == true, contrast: event.contrast == true, reduce_motion: event.reduce_motion == true,
                                                          reduce_transparency: event.reduce_transparency == true, accent: event.accent })
    else if kind == "close_requested" => {
        let on_close = window.props.on_close
        if on_close != () => enqueue_message(runtime, #{ ...message_of(on_close), "key": window_key, "source": "runtime" })
        else if map_len(runtime.windows) <= 1 => map_set(runtime, "quit", 0)
        else => runtime
    }
    else if kind == "activate" && runtime.swallow_click == true && event.source ?? "pointer" == "pointer" => map_set(runtime, "swallow_click", false)
    else if kind == "activate" => activate_placement(runtime, window_placement(runtime, window_key, event.key), event.source ?? "pointer", window_key)
    else if kind == "outside" => {
        let layer = window_layer(runtime, window_key, event.key)
        // A press outside a popover, a menu, or a select's options closes
        // it; a dialog stays until it is answered, unless it is a sheet
        // that a press beside it dismisses (`dismiss: true`).
        if layer == () || (layer.role == "dialog" && prop(layer.node, "dismiss") != true) => runtime else => close_window_layer(runtime, window_key, layer)
    }
    else if kind == "changed" => {
        let engine_key = event.key
        let placed = window_placement(runtime, window_key, engine_key)
        let noted = forget_layout_along_path(map_set(note_field_caret(runtime, window_key, event), "revs", map_set(runtime.revs, engine_key, event.rev)), window_key, placement_path(runtime, window_key, engine_key))
        if placed == () => noted else => enqueue_message_if_any(noted, styled_field_message(noted, node_message(placed.node, prop(placed.node, "on_change"), event.value, "key"), event, "changed"))
    }
    else if kind == "select" => {
        // a styled field's selection moved (it asked: `report`)
        let placed = window_placement(runtime, window_key, event.key)
        let caret_noted = note_field_caret(runtime, window_key, event)
        if placed == () => caret_noted else => {
            let node = placed.node
            enqueue_message_if_any(caret_noted, styled_field_message(caret_noted, node_message(node, prop_or(node, "on_select", prop(node, "on_change")), event.selection, "key"), event, "select"))
        }
    }
    else if kind == "viewport" => {
        // a styled field's first line in view moved a band (the wheel)
        let placed = window_placement(runtime, window_key, event.key)
        let caret_noted = note_field_caret(runtime, window_key, event)
        if placed == () => caret_noted else => {
            let node = placed.node
            enqueue_message_if_any(caret_noted, styled_field_message(caret_noted, node_message(node, prop_or(node, "on_select", prop(node, "on_change")), event.top, "key"), event, "viewport"))
        }
    }
    else if kind == "lens" || kind == "hover" => {
        // a press in a code field's lens (its line, the operation's `hit`
        // under it), or the character the pointer rests on (`hover`)
        let placed = window_placement(runtime, window_key, event.key)
        if placed == () => runtime else => {
            let node = placed.node
            let tag = if kind == "hover" => prop_or(node, "on_hover", prop_or(node, "on_select", prop(node, "on_change"))) else => prop_or(node, "on_select", prop(node, "on_change"))
            // olang's lines and columns count from 1; a field's from 0
            // (a hover that left the text: -1, the gutter's column: -2)
            let line = if event.line == () => -1 else => event.line - 1
            let column_at = if kind == "lens" => () else if event.column != () => event.column - 1 else if event.gutter == true => -2 else => -1
            let message = styled_field_message(runtime, node_message(node, tag, if kind == "lens" => event.hit else => line, "pointer"), event, kind)
            enqueue_message_if_any(runtime, if message == () => () else => message |> map_set("line", line) |> map_set("col", column_at) |> map_set("lens", event.id)
                                                     |> map_set("x", event.x) |> map_set("y", event.y) |> map_set("rect", event.rect)
                                                     |> map_set("clicks", event.clicks))
        }
    }
    else if kind == "text" || kind == "preedit" => {
        // the input method's text for a node that takes the keyboard as it
        // is (`input`: a terminal), committed or being composed
        let placed = window_placement(runtime, window_key, event.key)
        let spec = if placed == () => () else => prop(placed.node, "on_text")
        if spec == () => runtime else => enqueue_message_if_any(runtime, map_set(node_message(placed.node, spec, event.text ?? "", "key"), "what", kind))
    }
    else if kind == "submit" => {
        let placed = window_placement(runtime, window_key, event.key)
        if placed == () => runtime else => enqueue_message_if_any(runtime, node_message(placed.node, prop(placed.node, "on_submit"), (), "key"))
    }
    else if kind == "files" => handle_files_event(runtime, window_key, event)
    else if kind == "key" => handle_key_event(runtime, window_key, event)
    else if kind == "pointer" => handle_pointer_event(runtime, window_key, event)
    else if kind == "wheel" || kind == "pinch" => send_canvas_gesture(runtime, window_key, event, kind)
    else if kind == "scrolled" => {
        // across is the engine's to draw (nothing is laid out again for
        // it); down may show other rows
        let key = event.key
        let offsets_across = runtime.scrolls_x ?? #{}
        let across = to_float(event.x ?? 0.0)
        let runtime_across = if across == 0.0 && !map_has_key(offsets_across, key) => runtime else => map_set(runtime, "scrolls_x", map_set(offsets_across, key, across))
        let same_y = map_has_key(runtime.scrolls, key) && to_float(map_get(runtime.scrolls, key)) == to_float(event.y)
            || !map_has_key(runtime.scrolls, key) && to_float(event.y) == 0.0
        let scrolled = if same_y => runtime_across else => send_scroll_message(leave_hover_groups_scrolled_away(set_scroller_offset(runtime_across, window_key, key, event.y), window_key, key), window_key, key, event.y)
        let placed = window_placement(scrolled, window_key, event.key)
        let follow_height = map_get(scrolled.follow_h ?? #{}, event.key)
        if placed == () || !(role_of(placed.node) == "log" || follow_height != ()) => scrolled else => {
            // A log (or a region that follows) follows its end until the
            // reader scrolls up, and again once they scroll back down to it.
            let node = placed.node
            let row_height = to_float(prop_or(node, "row_height", 20))
            // a region's end is its content's height less its own: within
            // 2 pixels of it is at the end (a scroll the frame made there
            // too, which the engine says back)
            let at_end = if follow_height != () => event.y + placed.abs[3] >= to_float(follow_height) - 2.0
                else => event.y + placed.abs[3] - 2.0 >= to_float(source_row_count(prop(node, "items"))) * row_height + 6.0
            let unfollow = if at_end => map_remove(scrolled.unfollow, event.key) else => map_set(scrolled.unfollow, event.key, true)
            map_set(scrolled, "unfollow", unfollow)
        }
    }
    else if kind == "focus" => {
        // a field focused (by the program: a page closed back onto a cell
        // its region had scrolled past) has its caret kept in sight too
        let focused = map_set(set_runtime_window(runtime, window_key, map_set(window, "focus", event.key)), "caret_follow", window_key)
        // the focus inside the drawn menu bar's menu is Loom's own: to the
        // program it is still where it was, as under a platform's menu
        if starts_with(show(event.key), MENU_BAR_KEY) => return focused
        enqueue_message(focused, #{ ...msg("loom.focused", event.key), "key": window_key, "source": "runtime" })
    }
    else if kind == "moved" => map_set(runtime, "origins", map_set(runtime.origins, window_key, (event.x, event.y)))
    // a window made key (its title bar pressed, the Dock, ⌘`, the
    // system): the program hears `loom.front` with its key, so the
    // window it acts for follows the one in front without a key or a
    // press inside it first
    else if kind == "window_focus" => (if event.on == true => enqueue_message(map_set(runtime, "fronts", [window_key] + filter(runtime.fronts, (k) => k != window_key)),
                                                                     #{ ...msg("loom.front", window_key), "key": window_key, "win": window_key, "source": "runtime" })
        // (a window left takes the drawn menu bar's open menu with it)
        else => leave_hover_groups(if runtime.menu_bar.open != () && runtime.menu_bar.open.window == window_key => close_menu_bar_menu(runtime) else => runtime, (h) => h.window == window_key))
    else if kind == "context" => {
        // the platform's menu as it showed it, for a program that asks
        // (`runtime_messages`: a live check reads what was shown)
        let chosen = choose_context_item(runtime, event.id)
        // (a script's pick also says where it asked, `at`, and where the
        // platform put the menu, `frame`: the window's content points)
        if event.items == () => chosen else => enqueue_message(chosen, map_set(msg("loom.context", { id: event.id, items: event.items, picked: event.picked == true,
                                                                                              at: event.at, frame: event.frame, size: event.size }), "source", "runtime"))
    }
    else if kind == "a11y" && event.action == "custom" => {
        let placed = window_placement(runtime, window_key, event.key)
        let actions = if placed == () => () else => prop(placed.node, "actions")
        let action_index = event.index
        // no actions: a context menu given as a list is its actions
        if actions == () && placed != () => send_context_assistive_action(runtime, window_key, placed, action_index)
        else if actions == () || typeof(actions) != "List" || action_index == () || action_index < 0 || action_index >= len(actions) => runtime
        else => enqueue_message_if_any(runtime, node_action_message(placed.node, actions[action_index], "a11y"))
    }
    else if kind == "a11y" && event.action == "set_value" => {
        let placed = window_placement(runtime, window_key, event.key)
        if placed == () => runtime else => enqueue_message_if_any(runtime, node_message(placed.node, prop(placed.node, "on_change"), event.value, "a11y"))
    }
    // a stepper stepped by assistive output: its `on_increment` or
    // `on_decrement` (kit_stepper's + and −)
    else if kind == "a11y" && (event.action == "increment" || event.action == "decrement") => {
        let placed = window_placement(runtime, window_key, event.key)
        if placed == () => runtime else => enqueue_message_if_any(runtime, node_message(placed.node, prop(placed.node, "on_" + event.action), (), "a11y"))
    }
    // a tree's row opened or closed (its chevron's toggle), or a
    // disclosure (its own press)
    else if kind == "a11y" && (event.action == "expand" || event.action == "collapse") => {
        let placed = window_placement(runtime, window_key, event.key)
        if placed == () => runtime
        else if placed.tree_id != () && role_of(placed.node) == "tree" => enqueue_message_if_any(runtime, node_message(placed.node, prop(placed.node, "on_toggle"), placed.tree_id, "a11y"))
        else => activate_placement(runtime, placed, "a11y", window_key)
    }
    else => runtime
}

// ── the clock and subscriptions (Heddle's) ───────────────────────────

/// The clock reads `now`: every timer due fires, oldest first, and every
/// interval subscription due ticks once.
share fn advance_runtime_clock(runtime_before, now) = {
    let mut runtime = map_set(runtime_before, "now", max(now, runtime_before.now))
    let due = col.sort_by(filter(runtime.timers, (timer) => timer.due <= now), (timer) => timer.due * 1000000 + timer.seq)
    if len(due) > 0 => {
        let due_seqs = map(due, (timer) => timer.seq)
        runtime = map_set(runtime, "timers", filter(runtime.timers, (timer) => !contains(due_seqs, timer.seq)))
        for timer in due {
            if timer.kind == "timeout" => {
                let found = find_effect_in_flight(runtime, timer.id)
                if found != () => {
                    let (key, inflight_record) = found
                    let effect = inflight_record.fx
                    let timeout_ms = (effect.opts ?? #{}).timeout_ms
                    runtime = enqueue_message(cancel_effect_in_flight(runtime, key), effect_answer_message(effect, { ok: false, error: "timed out after " + to_string(timeout_ms) + "ms", code: -1 }))
                }
            } else if timer.kind == "autoscroll" => { runtime = run_autoscroll_step(runtime) }
            else => { runtime = enqueue_message(runtime, map_set(timer.msg, "source", "timer")) }
        }
    }
    let mut subs = runtime.subs
    for (id, running) in entries(subs) {
        if running.sub.sub == "every" && running.next <= now => {
            let interval_ms = running.sub.ms
            let behind = (now - running.next) / interval_ms
            subs = map_set(subs, id, map_set(running, "next", running.next + (behind + 1) * interval_ms))
            runtime = enqueue_message(runtime, map_set(running.sub.msg, "source", "sub"))
        }
    }
    map_set(runtime, "subs", subs)
}

/// When the runtime next needs the clock, or `()` when input alone will do.
share fn next_due_time(runtime) = {
    let mut best = ()
    for timer in runtime.timers { if best == () || timer.due < best => { best = timer.due } }
    for (id, running) in entries(runtime.subs) {
        let next_due = running.next
        if next_due != () && (best == () || next_due < best) => { best = next_due }
    }
    best
}

fn refresh_subscriptions(runtime) = {
    let list_subscriptions = program_field(runtime, "subscriptions")
    if list_subscriptions == () => return runtime
    sync_subscriptions_from(runtime, list_subscriptions)
}

fn sync_subscriptions_from(runtime, list_subscriptions) = {
    let wanted = list_subscriptions(runtime.model)
    let list = wanted ?? []
    let mut ids = #{}
    for listed in list { ids = map_set(ids, to_string(listed.id), true) }
    let mut updated = runtime
    let mut subs = runtime.subs
    for (id, running) in entries(subs) {
        if !map_has_key(ids, to_string(id)) => {
            subs = map_remove(subs, id)
            if running.sub.sub != "every" => { updated = cancel_effect_in_flight(updated, "sub:" + id) }
        }
    }
    updated = map_set(updated, "subs", subs)
    for subscription in list {
        let id = subscription.id
        if !map_has_key(updated.subs, id) => {
            let kind = subscription.sub
            let now = updated.now
            if kind == "every" => { updated = map_set(updated, "subs", map_set(updated.subs, id, { sub: subscription, next: now + subscription.ms })) }
            else if kind == "watch" => {
                updated = map_set(updated, "subs", map_set(updated.subs, id, { sub: subscription, next: () }))
                updated = apply_effect(updated, { fx: "cmd", tag: "loom.watch", argv: [], watch: subscription.path, ms: subscription.ms ?? 500, opts: #{}, key: "sub:" + id, owner: (), sub: id,
                                   tree: subscription.tree == true, wopts: subscription.opts ?? #{} })
            }
            else if kind == "stream" => {
                updated = map_set(updated, "subs", map_set(updated.subs, id, { sub: subscription, next: () }))
                updated = apply_effect(updated, { fx: "cmd", tag: subscription.tag, argv: subscription.argv, opts: map_set(subscription.opts ?? #{}, "stream", true), key: "sub:" + id, owner: () })
                // what was written to it before it started
                let inflight_record = map_get(updated.inflight, "sub:" + id)
                let waiting = updated.stream_wait ?? []
                let mine = filter(waiting, (w) => w.tag == subscription.tag)
                if inflight_record != () && len(mine) > 0 => {
                    updated = map_set(updated, "direct", updated.direct + map(mine, (w) => map_set(w, "id", inflight_record.id)))
                    updated = map_set(updated, "stream_wait", filter(waiting, (w) => w.tag != subscription.tag))
                }
            }
        }
    }
    updated
}

// ── the frame ────────────────────────────────────────────────────────

fn window_size_or_default(window) = {
    let size = window.size
    if size != () => size else => {
        let props_size = window.props.size
        if props_size == () => (800.0, 600.0) else => (to_float(props_size[0]), to_float(props_size[1]))
    }
}

// The engine's window options from a window node's props.
fn engine_window_options(props, name) = {
    let mut options = #{ "title": props.title ?? name }
    for option in ["size", "min", "at", "resizable", "background", "tabbing", "tab_of", "titlebar"] {
        if map_get(props, option) != () => { options = map_set(options, option, map_get(props, option)) }
    }
    options
}

fn cancel_effects_of_absent_owners(runtime, present) = {
    let mut updated = runtime
    for (key, inflight_record) in entries(runtime.inflight) {
        let owner = inflight_record.owner
        if owner != () && !map_has_key(present, show(owner)) => { updated = cancel_effect_in_flight(updated, key) }
    }
    for timer in runtime.timers {
        let owner = timer.owner
        if owner != () && !map_has_key(present, show(owner)) => { updated = cancel_timers_with_key(updated, timer.key) }
    }
    updated
}

// After a list or table placement `placed` of window `window_key`: the selection it
// showed is remembered (so the next frame keeps a moved one in view),
// and when rows it shows are not held and it has `on_range`, that is
// sent with `#{ first, last }` — once for the same rows until all of
// them are held.
fn note_list_rows_seen(runtime, window_key, placed) = {
    let engine_key = placed.gkey
    let noted = map_set(runtime, "ats", map_set(runtime.ats, engine_key, placed.at_seen))
    let node = placed.node
    let on_range = prop(node, "on_range")
    if on_range == () => noted
    else if !placed.holes => (if map_has_key(noted.ranges, engine_key) => map_set(noted, "ranges", map_remove(noted.ranges, engine_key)) else => noted)
    else if map_get(noted.ranges, engine_key) == placed.range => noted
    else => {
        let (first_row, last_row) = placed.range
        let ranged = map_set(noted, "ranges", map_set(noted.ranges, engine_key, placed.range))
        enqueue_message_if_any(ranged, node_message(node, on_range, { first: first_row, last: last_row }, "runtime"))
    }
}

// The menus as the table says them made once a table; the toggles read
// a frame, and the menus made again only when one of them changed (a
// keystroke reads a few booleans, not every menu's items).
fn make_runtime_menus(runtime) = {
    let stored_base = runtime.menu_base
    let base = stored_base ?? cached_menu_base(runtime.table, program_field(runtime, "name"))
    let toggles = if stored_base == () || runtime.menu_toggles == () => cached_menu_toggles(base) else => runtime.menu_toggles
    let checks = menu_checks(toggles, runtime.model)
    let menu = if stored_base == () || checks != runtime.menu_checks => menu_checked(base, runtime.model) else => runtime.menu_sent
    let with_menu = if menu != runtime.menu_sent => #{ ...runtime, "menu": menu, "menu_sent": menu } else => runtime
    with_menu |> map_set("menu_base", base) |> map_set("menu_toggles", toggles) |> map_set("menu_checks", checks)
}

/// Compute the frame if anything changed: the view once; per window its
/// layout, the patch against last frame, the focus asked for; windows
/// that appeared open and those that left close.
share fn render_runtime_frame(runtime_before) = {
    if !runtime_before.dirty => return runtime_before
    // the appearance the program chose changed: everything in the other
    // set, and each window's title bar with it
    let appearance = runtime_appearance(runtime_before)
    let mut runtime = if appearance == runtime_before.look => runtime_before else => {
        let relaid = if runtime_before.look == () => runtime_before else => forget_all_window_layouts(runtime_before)
        #{ ...relaid, "look": appearance, "looks": relaid.looks + map(relaid.order, (k) => (k, appearance)) }
    }
    // the program's tokens changed (a theme chosen while it runs):
    // everything laid out again in them
    let over = program_theme_tokens(runtime)
    let seen = runtime.theme_seen
    if seen == () => { runtime = map_set(runtime, "theme_seen", [over])
        register_theme_token_fonts(over) }
    else if !is_safely_equal(seen[0], over) => { runtime = map_set(forget_all_window_layouts(runtime), "theme_seen", [over])
        register_theme_token_fonts(over) }
    // the view is a function of the model alone: a frame made for the
    // pointer (a drag, a scroll) over the same model reuses it
    let model = runtime.model
    let view_cache = runtime.view_cache
    let windows = if view_cache != () && is_safely_equal(view_cache[0], model) => view_cache[1] else if runtime.contain == true && view_cache != () => {
        // contained: a view that raises shows the last frame it made
        start_memo_frame()
        let view = program_field(runtime, "view")
        match attempt(() => windows_of(view(model))) { Ok(v) => v, Err(raised) => { runtime = report_program_raise(runtime, "view", (), raised)
            view_cache[1] } }
    } else => {
        start_memo_frame()
        windows_of((program_field(runtime, "view"))(model))
    }
    runtime = map_set(runtime, "view_cache", (model, windows))
    let mut keep = #{}
    let mut present = #{}
    let mut order = []
    // a drawn menu bar shows the menus as the model stands now
    if runtime.menu_bar.mode == "drawn" => { runtime = make_runtime_menus(runtime) }
    for window_node in windows {
        if role_of(window_node) != "window" => { refuse("loom: view must answer window nodes (window(key, props, child)), got a " + show(role_of(window_node))); break }
        let window_key = show(key_of(window_node))
        if map_has_key(keep, window_key) => { refuse("loom: two windows have the key \"" + window_key + "\""); break }
        let old = runtime_window(runtime, window_key)
        // the theme's wide colours, said to the window when they change
        // (it opens, the set changes with the appearance, a theme's own)
        let window_theme = runtime_theme(runtime)
        let wide = if ENGINE_HAS_WIDE_COLOR => window_theme.wide else => ()
        let window_kept = if old == () => { key: window_key, props: window_node.props, size: (), scale: 1.0, ops: #{}, focus: () } else => map_set(old, "props", window_node.props)
        let window_start = map_set(window_kept, "wide", wide)
        if !is_safely_equal(wide, old.wide) => { runtime = map_set(runtime, "sets", runtime.sets + [(window_key, { wide: wide })]) }
        // a title, or the document's edited mark, changed on an open
        // window (or the window opens edited): said to the window
        let new_props = window_node.props
        let old_props = if old == () => #{} else => old.props
        let title_said = if old != () && new_props.title != old_props.title && new_props.title != () => { title: new_props.title } else => #{}
        let said = if (new_props.edited == true) != (old_props.edited == true) => map_set(title_said, "edited", new_props.edited == true) else => title_said
        if map_len(said) > 0 => { runtime = map_set(runtime, "sets", runtime.sets + [(window_key, said)]) }
        if old == () => {
            runtime = map_set(runtime, "opens", runtime.opens + [(window_key, engine_window_options(window_node.props, program_field(runtime, "name")))])
            if appearance != "system" => { runtime = map_set(runtime, "looks", runtime.looks + [(window_key, appearance)]) }
            // the theme's corners: the Mac's continuous ones, on an engine
            // that draws them (`gui.platform().corner`)
            if ENGINE_HAS_CONTINUOUS_CORNERS && window_theme.corner == "continuous" => { runtime = map_set(runtime, "sets", runtime.sets + [(window_key, { corner: "continuous" })]) }
            let text_size = runtime.ctx.text
            if text_size != 1.0 => { runtime = map_set(runtime, "zooms", runtime.zooms + [(window_key, text_size)]) }
        }
        let (window_width, window_height) = window_size_or_default(window_start)
        let content = children_of(window_node)[0]
        let background = window_node.props.background ?? window_theme.bg
        // the menu bar drawn over the content, where the platform has none
        let has_menu_bar = window_has_menu_bar(runtime, window_node)
        let menu_bar_shown = if has_menu_bar => menu_bar_signature(runtime, window_key) else => ()
        // The content is a page that scrolls when it outgrows the window (a
        // small window, or the text at 200%), rather than cut.
        let extra = drag_overlays(runtime, window_key, window_width, window_theme.accent, window_theme.solid == true) + hovering_files_overlays(runtime, window_key, window_width, window_theme.accent) + actions_menu_layer(runtime, window_key) + announcement_layer(runtime, window_key)
            + (if has_menu_bar => menu_bar_menu_layer(runtime, window_key) else => [])
            + (if DEBUG_HUD_ON => hud_layer(window_key, window_width) else => [])
            + (if INSPECTOR_ON => inspector_layer(window_key, window_width, window_height, old.frame) else => [])
        // A window that says what it shows depends on (`same`: everything
        // its view and its lists' sources read) shown again with the same,
        // at the same size, scroll, and open selects, nothing over it:
        // last frame's placements stand, and it costs nothing this frame.
        let same = window_node.props.same
        let ctx_in = (same, window_width, window_height, window_theme, background, window_node.props.dir, runtime.scrolls, runtime.open, runtime.unfollow, runtime.ats, menu_bar_shown)
        // A window that says nothing of it, shown again with the very same
        // tree (identity, or equal: `is_same_view_tree`) in the same context:
        // the same, unless last frame's layout read the model through a
        // list's source (`reads_model`) and the model moved.
        let auto_in = (window_width, window_height, window_theme, background, window_node.props.dir, runtime.scrolls, runtime.open, runtime.unfollow, runtime.ats, runtime.revs, menu_bar_shown)
        let auto_maybe = same == () && old != () && len(extra) == 0 && old.frame != () && old.content != () && old.reads_model != true && old.extra_n == 0 &&
                   is_safely_equal(old.auto_in, auto_in) && is_safely_equal(old.memo, old.memo_kept)
        // Comparing the trees walks them, and a big one that is the same
        // (a terminal's screen, a frame for each chunk streamed) can cost
        // more than laying it out again from the memo. Each window keeps
        // what each has cost it lately and compares only while comparing
        // is the cheaper, trying again every TREE_COMPARE_RETRY_FRAMES frames.
        let cost = if old == () => #{} else => old.tree_cost ?? #{}
        let tick = cost.tick ?? 0
        let compared = auto_maybe && (cost.cmp == () || cost.lay == () || cost.cmp <= cost.lay || tick >= TREE_COMPARE_RETRY_FRAMES - 1)
        let compare_started = if compared => time.monotonic() else => 0.0
        let auto = compared && is_same_view_tree(old.content, content)
        let cost_compared = if compared => #{ ...cost, "cmp": moving_average_cost(cost.cmp, time.monotonic() - compare_started), "tick": 0 }
            else => if auto_maybe => #{ ...cost, "tick": tick + 1 } else => cost
        let mut layout_ms = ()
        let reuse = auto || (same != () && old != () && len(extra) == 0 && old.frame != () && is_safely_equal(old.ctx_in, ctx_in) && is_safely_equal(old.memo, old.memo_kept))
        if auto => { runtime = map_set(runtime, "reused_n", (runtime.reused_n ?? 0) + 1) }
        let mut window_made = window_start
        let mut patch = []
        let mut first_focus = []
        if reuse => {
            let index = old.index
            // the first window's taken whole (a merge into nothing copies every key)
            present = if len(order) == 0 => old.present ?? #{} else => map_merge(present, old.present ?? #{})
            let focus_request = runtime.focus_req
            let wants_focus = focus_request != () && map_has_key(index, show(focus_request))
            // the node focused shown: a region around it scrolled to it
            let (runtime_revealed, shown) = if wants_focus => reveal_focused_node(runtime, window_key, index, show(focus_request)) else => (runtime, [])
            let (runtime_scrolled, wanted) = apply_wanted_scrolls(runtime_revealed, window_key, index)
            runtime = runtime_scrolled
            let scrolls_here = map(filter(runtime.scroll_ops, (scroll_op) => scroll_op[0] == window_key && map_has_key(index, scroll_op[1])), (scroll_op) => { op: "scroll", key: scroll_op[1], to: (scroller_offset_across(runtime, scroll_op[1]), scroll_op[2]) }) + wanted
            patch = (if wants_focus => [{ op: "focus", key: show(focus_request) }] else => []) + scrolls_here + shown
            if wants_focus => { runtime = map_set(runtime, "focus_req", ()) }
        } else => {
            let body = { role: "group", key: "loom:body", props: { dir: "stack" }, children: [content] + extra }
            let page = { role: "region", key: "loom:page", props: { a11y_role: "group" }, children: [body] }
            let root = if !has_menu_bar => { role: "group", key: "loom:root", props: { dir: "stack", style: { bg: background } }, children: [page] }
                else => { role: "group", key: "loom:root", props: { dir: "column", style: { bg: background } }, children: [menu_bar_node(runtime, window_key), map_set(page, "props", #{ ...page.props, "width": "fill", "height": "fill" })] }
            // LOOM_DEBUG: the layout timed, what it laid out again said (lib/debug.ol)
            let debug_started = if DEBUG_INSTRUMENTS_ON => time.monotonic() else => 0.0
            reset_layout_model_reads()
            let layout_started = time.monotonic()
            let laid_out = layout(root, window_width, window_height, layout_ctx(window_theme, runtime.revs, window_start.memo ?? #{}, runtime.scrolls, runtime.open, runtime.unfollow, runtime.ats, runtime.model))
            layout_ms = time.monotonic() - layout_started
            let reads_model = layout_model_read_count() > 0
            if DEBUG_INSTRUMENTS_ON => { record_window_laid_out(window_key, debug_started, window_start.index, laid_out) }
            // Right to left, the frame is mirrored: the memo keeps it as laid out.
            let ringed = ring_frame(if has_menu_bar => unfocus_menu_bar_titles(laid_out) else => laid_out, window_theme.accent)
            let frame = if window_node.props.dir == "rtl" => mirror_frame(ringed, window_width) else => ringed
            // a problem the layout found (a picture with no name, text cut
            // short, an unknown role) is said once a run, never silently
            // dropped: the drain carries it, the run prints it
            for problem in frame.problems ?? [] {
                let said = "window \"" + window_key + "\": " + problem
                if !map_has_key(runtime.reported ?? #{}, said) => {
                    runtime = runtime |> map_set("reported", map_set(runtime.reported ?? #{}, said, true)) |> map_set("problems", (runtime.problems ?? []) + [said])
                }
            }
            let (frame_patch, ops) = frame_patch_of(window_start.ops, frame)
            // what every placement says, read by the engine in one pass where
            // it can (`gui.flat_index`): the loop below then visits only the
            // placements that ask for more
            let flat = if ENGINE_HAS_FLAT_INDEX => engine_flat_index(frame.nodes, window_key) else => ()
            let mut index = if flat == () => #{} else => flat.index
            // the window's own key among what it shows: the frame's set is then
            // this one, taken as it is (a key added after would copy it)
            let mut window_present = if flat == () => map_set(#{}, window_key, true) else => flat.present
            let mut reveals = []
            let mut zones = []
            let mut file_zones = []
            let mut zone_rows = #{}
            let mut follows = []
            let mut restores = []
            // regions that keep what is read in place as what they hold
            // changes (`anchor`)
            let mut anchored = []
            // regions that follow their end (`follow`): their height, then
            // their child's (what they hold)
            let mut follow_regions = if flat == () => #{} else => flat.fregions
            let mut follow_content = if flat == () => #{} else => flat.fcontent
            let mut scroll_regions = if flat == () => #{} else => flat.sregions
            let mut scroll_content = if flat == () => #{} else => flat.scontent
            let old_ops = window_start.ops
            // Counted here, not asked of the maps: `map_len` is not the
            // VM's own (each call converts its map to the interpreter's
            // form), and this loop runs for every node of every frame.
            let mut follow_count = 0
            let mut scroll_count = 0
            let mut key_count = if flat == () => 0 else => flat.nkeys
            for placed in (if flat == () => frame.nodes else => flat.rare) {
                let engine_key = placed.gkey
                let placed_node = placed.node
                let node_props = placed_node.props
                if flat == () => {
                    if !map_has_key(index, engine_key) => { key_count = key_count + 1 }
                    index = map_set(index, engine_key, placed)
                    window_present = map_set(window_present, engine_key, true)
                    let given_key = placed_node.key
                    if given_key != () && given_key != engine_key => { window_present = map_set(window_present, if typeof(given_key) == "String" => given_key else => show(given_key), true) }
                    if follow_count > 0 && map_has_key(follow_regions, placed.parent) && !map_has_key(follow_content, placed.parent) => {
                        follow_content = map_set(follow_content, placed.parent, placed.abs[3])
                    }
                    if node_props.follow == true && role_of(placed_node) == "region" => {
                        follow_regions = map_set(follow_regions, engine_key, placed.abs[3])
                        follow_count = follow_count + 1
                    }
                    if scroll_count > 0 && map_has_key(scroll_regions, placed.parent) && !map_has_key(scroll_content, placed.parent) => {
                        scroll_content = map_set(scroll_content, placed.parent, placed.abs[3])
                    }
                }
                // most nodes are none of what follows
                if placed.list != () || placed.range != () || placed.reveal_to != () || placed.follow_to != ()
                    || placed.op.scroll == true
                    || (node_props != () && (node_props.on_drop != () || node_props.on_files != () || node_props.on_size != () || node_props.on_scroll != () || node_props.drop_slot != ())) => {
                // a log that follows its end; a scroller made again (a tab
                // shown again) put back where it was
                if placed.follow_to != () => { follows = follows + [{ op: "scroll", key: engine_key, to: (0.0, placed.follow_to) }] }
                if placed.op.scroll == true && node_props != () && node_props.anchor != () => { anchored = anchored + [engine_key] }
                if placed.op.scroll == true && !map_has_key(old_ops, engine_key) => {
                    let offset = map_get(runtime.scrolls, engine_key)
                    if offset != () && to_float(offset) > 0.0 => { restores = restores + [{ op: "scroll", key: engine_key, to: (0.0, to_float(offset)) }] }
                }
                let node = placed.node
                let view_key = key_of(node)
                // where a drag may land: a node's own placement with `on_drop`,
                // and the rows laid out of a list that is one
                if view_key != () && prop(node, "on_drop") != () && show(view_key) == show(engine_key) => { zones = zones + [engine_key] }
                // where files from another program may land: `on_files`
                if view_key != () && prop(node, "on_files") != () && show(view_key) == show(engine_key) && prop(node, "disabled") != true => { file_zones = file_zones + [engine_key] }
                // a tree that is one: its rows laid out (lib/layout.ol's), to find the one under a drag
                if placed.tree_id != () && placed.row != () && role_of(node) == "tree" && prop(node, "on_drop") != () => {
                    zone_rows = map_set(zone_rows, placed.parent, map_get_or(zone_rows, placed.parent, []) + [(placed.row, engine_key)])
                }
                let list_node = placed.list
                if list_node != () && placed.row != () && prop(list_node, "on_drop") != () => {
                    let list_key = placed.parent
                    zone_rows = map_set(zone_rows, list_key, map_get_or(zone_rows, list_key, []) + [(placed.row, engine_key)])
                }
                // a zone's own places to land between (`drop_slot`: a row of
                // tabs), under the nearest zone above it
                let slot = prop(node, "drop_slot")
                if slot != () => {
                    let mut zone_key = placed.parent
                    let mut hops = 0
                    while zone_key != () && hops < 32 && !contains(zones, zone_key) {
                        let above = map_get(index, zone_key)
                        zone_key = above.parent
                        hops = hops + 1
                    }
                    if zone_key != () && contains(zones, zone_key) => { zone_rows = map_set(zone_rows, zone_key, map_get_or(zone_rows, zone_key, []) + [(slot, engine_key)]) }
                }
                // a node that asks its size (`on_size`: a canvas, or a
                // group a program windows by) hears it when it changes. A
                // key is unique only within its window, so the size is kept
                // and said per window (`win`): two windows showing one key
                // at two sizes would otherwise trade one entry every frame
                // and say it again forever, to whichever window is in front.
                if view_key != () && prop(node, "on_size") != () && show(view_key) == show(engine_key) => {
                    let abs_box = placed.abs
                    let size = (abs_box[2], abs_box[3])
                    let sizes_by_window = map_get(runtime.canvas_sizes ?? #{}, engine_key) ?? #{}
                    if map_get(sizes_by_window, window_key) != size => {
                        let sizes = map_set(runtime.canvas_sizes ?? #{}, engine_key, map_set(sizes_by_window, window_key, size))
                        let message = node_message(node, prop(node, "on_size"), { w: size[0], h: size[1] }, "runtime")
                        let message_in_window = if message == () || message.win != () => message else => map_set(message, "win", window_key)
                        runtime = enqueue_message_if_any(map_set(runtime, "canvas_sizes", sizes), message_in_window)
                    }
                }
                // a region that asks where it is scrolled (`on_scroll`):
                // said after the pass, its content's height known
                if flat == () && view_key != () && placed.op.scroll == true && prop(node, "on_scroll") != () && show(view_key) == show(engine_key) => {
                    scroll_regions = map_set(scroll_regions, engine_key, (node, placed.abs[3], placed.op.content))
                    scroll_count = scroll_count + 1
                }
                // a list or a table: the selection it showed, the rows it
                // laid out, and where it moved to show the selection
                if placed.range != () => { runtime = note_list_rows_seen(runtime, window_key, placed) }
                let reveal_to = placed.reveal_to
                if reveal_to != () && to_float(map_get_or(runtime.scrolls, engine_key, 0.0)) != reveal_to => {
                    reveals = reveals + [{ op: "scroll", key: engine_key, to: (0.0, reveal_to) }]
                    runtime = runtime |> map_set("scrolls", map_set(runtime.scrolls, engine_key, reveal_to)) |> map_set("scroll_owner", map_set(runtime.scroll_owner ?? #{}, engine_key, window_key))
                }
                }
            }
            // a region that asks where it is scrolled hears its offset, its
            // height and its content's when one changes: a program that lays
            // out only what shows
            for engine_key in map_keys(scroll_regions) {
                let (node, view_height, content) = map_get(scroll_regions, engine_key)
                let total = if content != () => to_float(content[1]) else => to_float(map_get(scroll_content, engine_key) ?? view_height)
                let said = (to_float(map_get_or(runtime.scrolls, engine_key, 0.0)), view_height, total)
                if map_get(runtime.scroll_said ?? #{}, engine_key) != said => {
                    runtime = enqueue_message_if_any(map_set(runtime, "scroll_said", map_set(runtime.scroll_said ?? #{}, engine_key, said)),
                                  node_message(node, prop(node, "on_scroll"), { y: said[0], h: said[1], total: said[2] }, "runtime"))
                }
            }
            // a following region at its end, unless its reader scrolled up
            for engine_key in map_keys(follow_content) {
                let content_height = map_get(follow_content, engine_key)
                runtime = map_set(runtime, "follow_h", map_set(runtime.follow_h ?? #{}, engine_key, content_height))
                if map_get(runtime.unfollow, engine_key) != true => {
                    let to = max(0.0, content_height - map_get(follow_regions, engine_key))
                    if to_float(map_get_or(runtime.scrolls, engine_key, 0.0)) != to => {
                        follows = follows + [{ op: "scroll", key: engine_key, to: (0.0, to) }]
                        runtime = runtime |> map_set("scrolls", map_set(runtime.scrolls, engine_key, to))
                    }
                }
            }
            let focus_request = runtime.focus_req
            let wants_focus = focus_request != () && map_has_key(index, show(focus_request))
            // the node focused shown: a region around it scrolled to it
            // (a region made shorter, a panel sliding in under it: the field
            // with the focus in it kept in view, as a field keeps its caret)
            let focus_key = window_start.focus
            let shrunk = !wants_focus && focus_key != () && old.index != () && has_focus_region_shrunk(old.index, index, show(focus_key))
            let reveal_key = if wants_focus => show(focus_request) else if shrunk => show(focus_key) else => ()
            let reveal_placed = if reveal_key == () => () else => map_get(index, reveal_key)
            let is_field = reveal_placed != () && (role_of(reveal_placed.node) == "textarea" || role_of(reveal_placed.node) == "input")
            // a text field is shown by its caret too (`keep_caret_in_sight`,
            // after the frame); one that has the focus already and is
            // taller than its region by its caret alone (shown by its
            // top, it lost the caret a paste had just been followed to)
            let own_caret = is_field && focus_key != () && show(focus_key) == reveal_key
            let (runtime_shown, shown) = if reveal_key == () => (runtime, []) else => reveal_focused_node(runtime, window_key, index, reveal_key, own_caret)
            let runtime_revealed = if is_field => map_set(runtime_shown, "caret_follow", window_key) else => runtime_shown
            let (runtime_scrolled, wanted) = apply_wanted_scrolls(runtime_revealed, window_key, index)
            runtime = runtime_scrolled
            // an anchored region kept where its reader was, in this frame;
            // never one the program, the focus or a follow moves now
            let moved_now = map(filter(runtime.scroll_ops, (scroll_op) => scroll_op[0] == window_key), (scroll_op) => show(scroll_op[1])) + map(restores + follows + reveals + wanted + shown, (o) => show(o.key))
            let mut anchors = []
            for engine_key in anchored {
                let offset = to_float(map_get_or(runtime.scrolls, engine_key, 0.0))
                let to = if contains(moved_now, show(engine_key)) => () else => anchored_scroll_offset(if old == () => () else => old.index, index, engine_key, offset)
                if to != () => {
                    anchors = anchors + [{ op: "scroll", key: engine_key, to: (scroller_offset_across(runtime, engine_key), to) }]
                    runtime = runtime |> map_set("scrolls", map_set(runtime.scrolls, engine_key, to)) |> map_set("scroll_owner", map_set(runtime.scroll_owner ?? #{}, engine_key, window_key))
                }
            }
            let scrolls_here = map(filter(runtime.scroll_ops, (scroll_op) => scroll_op[0] == window_key && map_has_key(index, scroll_op[1])), (scroll_op) => { op: "scroll", key: scroll_op[1], to: (scroller_offset_across(runtime, scroll_op[1]), scroll_op[2]) }) + map(restores + follows + reveals, (o) => map_set(o, "to", (scroller_offset_across(runtime, o.key), o.to[1]))) + wanted + anchors
            patch = (if wants_focus => frame_patch + [{ op: "focus", key: show(focus_request) }] else => frame_patch) + scrolls_here + shown
            if wants_focus => { runtime = map_set(runtime, "focus_req", ()) }
            // A first frame focuses the first field or control, as a dialog does.
            first_focus = if old == () && !wants_focus => {
                let focusables = focus_order(frame)
                if len(focusables) == 0 => [] else => [{ op: "focus", key: focusables[0].gkey }]
            } else => []
            // two nodes with one key (fewer keys than nodes): the engine's
            // tree would be a knot (a test's click or a tree read went round
            // it for ever); said, once a run, and a test stops at it
            if key_count != len(frame.nodes) => { runtime = report_first_duplicate_key(runtime, window_key, frame.nodes) }
            window_made = #{ ...window_start, "ops": ops, "frame": map_remove(frame, "memo"), "index": index, "memo": frame.memo, "zones": zones, "zone_rows": zone_rows } |> map_set("file_zones", file_zones)
                |> map_set("ctx_in", ctx_in) |> map_set("present", window_present) |> map_set("memo_kept", frame.memo)
                |> map_set("content", content) |> map_set("auto_in", auto_in) |> map_set("reads_model", reads_model) |> map_set("extra_n", len(extra))
            present = if len(order) == 0 => window_present else => map_merge(present, window_present)
        }
        let cost_laid = if layout_ms == () => cost_compared else => map_set(cost_compared, "lay", moving_average_cost(cost_compared.lay, layout_ms))
        keep = map_set(keep, window_key, map_set(window_made, "tree_cost", cost_laid))
        if !map_has_key(present, window_key) => { present = map_set(present, window_key, true) }
        order = order + [window_key]
        if len(patch) + len(first_focus) > 0 => { runtime = map_set(runtime, "patches", runtime.patches + [(window_key, patch + first_focus)]) }
    }
    for (window_key, window) in entries(runtime.windows) {
        if !map_has_key(keep, window_key) => {
            runtime = map_set(runtime, "closes", runtime.closes + [window_key])
            // its scrollers go with it, those of a tab not showing too: a
            // window opened again starts at the top
            let owner = runtime.scroll_owner ?? #{}
            let gone = filter(map_keys(owner), (k) => map_get(owner, k) == window_key)
            runtime = runtime |> map_set("scrolls", fold(gone, runtime.scrolls, (kept_so_far, k) => map_remove(kept_so_far, k))) |> map_set("scroll_owner", fold(gone, owner, (kept_so_far, k) => map_remove(kept_so_far, k)))
        }
    }
    runtime = leave_removed_hover_groups(cancel_effects_of_absent_owners(#{ ...runtime, "windows": keep, "order": order, "scroll_ops": [] }, present))
    // the tables kept by key, swept now and then; a table that only grows said (LOOM_DEBUG=tables)
    if runtime.frames % SWEEP_EVERY_FRAMES == 0 => {
        runtime = sweep_runtime_tables(runtime, present)
        if DEBUG_TABLES_ON => { runtime = check_runtime_table_growth(runtime) }
    }
    // (a drawn menu bar's were made before its windows were laid out)
    if runtime.menu_bar.mode != "drawn" => { runtime = make_runtime_menus(runtime) }
    // No window left after boot: the program is done.
    if len(order) == 0 && runtime.booted && runtime.quit == () => { runtime = map_set(runtime, "quit", 0) }
    #{ ...runtime, "frames": runtime.frames + 1, "dirty": false }
}

// ── bounded tables ───────────────────────────────────────────────────
//
// What the runtime keeps by a node's key (a scroller's offset, a field's
// revision, a list's selection seen, a select open, a size or an offset
// said) is kept while the node shows, and for a while after: a tab shown
// again is put back as it was. Of the keys no longer shown, the latest
// ABSENT_KEYS_MAX are kept, the older let go (a view whose keys change as it
// runs — a row per entry of a log, a cell per evaluation — left one entry
// a key in each, for the process's life). Swept every SWEEP_EVERY_FRAMES
// frames: a pass over each table, a thousandth of a frame's work.

share let ABSENT_KEYS_MAX = 256
share let SWEEP_EVERY_FRAMES = 64
// The problems said once a run (`reported`), at most; past it the older
// half is let go (one may be said again).
share let REPORTED_PROBLEMS_MAX = 1024

// The runtime's tables by node key.
share let TABLES_KEYED_BY_NODE = ["revs", "scrolls", "scrolls_x", "scroll_owner", "ats", "ranges", "open", "unfollow", "canvas_sizes", "scroll_said", "follow_h"]

// `table` with no more than `most` of its keys absent from `present`, the
// oldest absent ones let go first; `()` when nothing need go.
share fn table_without_oldest_absent(table, present, most) = {
    let mut absent = []
    for (key, value) in entries(table) { if !map_has_key(present, key) => { absent = absent + [key] } }
    if len(absent) <= most => () else => {
        let mut trimmed = table
        for key in take(absent, len(absent) - most) { trimmed = map_remove(trimmed, key) }
        trimmed
    }
}

// The newest `most` entries of `table`, or `()` when it holds no more.
fn newest_table_entries(table, most) = {
    let all_entries = entries(table)
    if len(all_entries) <= most => () else => {
        let mut newest = #{}
        for key_and_value in skip(all_entries, len(all_entries) - most) { newest = map_set(newest, key_and_value[0], key_and_value[1]) }
        newest
    }
}

/// The runtime's tables swept: every one kept by node key holds no more
/// than ABSENT_KEYS_MAX keys that `present` (the keys the windows show)
/// lacks; the carets noted by window and key the same; the problems said
/// once a run at most REPORTED_PROBLEMS_MAX.
share fn sweep_runtime_tables(runtime, present) = {
    let mut updated = runtime
    for table_name in TABLES_KEYED_BY_NODE {
        let table = map_get(updated, table_name)
        if table != () => {
            let swept = table_without_oldest_absent(table, present, ABSENT_KEYS_MAX)
            if swept != () => { updated = map_set(updated, table_name, swept) }
        }
    }
    // a caret is noted as "window|key"
    let carets = updated.carets
    if carets != () => {
        let mut gone = []
        for (caret_key, caret) in entries(carets) {
            let bar_at = str.index_of(caret_key, "|")
            let key = if bar_at < 0 => caret_key else => str.substring(caret_key, bar_at + 1, str.length(caret_key))
            if !map_has_key(present, key) => { gone = gone + [caret_key] }
        }
        if len(gone) > ABSENT_KEYS_MAX => {
            let mut kept_carets = carets
            for caret_key in take(gone, len(gone) - ABSENT_KEYS_MAX) { kept_carets = map_remove(kept_carets, caret_key) }
            updated = map_set(updated, "carets", kept_carets)
        }
    }
    let newest_reported = newest_table_entries(updated.reported ?? #{}, REPORTED_PROBLEMS_MAX)
    if newest_reported != () => { updated = map_set(updated, "reported", newest_table_entries(newest_reported, REPORTED_PROBLEMS_MAX / 2)) }
    let duplicate_keys = updated.dup_keys ?? []
    if len(duplicate_keys) > REPORTED_PROBLEMS_MAX => { updated = map_set(updated, "dup_keys", skip(duplicate_keys, len(duplicate_keys) - REPORTED_PROBLEMS_MAX / 2)) }
    updated
}

// LOOM_DEBUG=tables (beside memo, why, hud): every table the runtime
// holds is looked at each sweep, and one larger at each of the last
// TABLE_GROWTH_LOOKS looks is said once, as a problem.
let DEBUG_TABLES_ON = has_debug_flag("tables")
share let TABLE_GROWTH_LOOKS = 8

/// The sizes of the runtime's tables: each of its maps and lists by name,
/// `windows.memo` (the layout's tables, every window's together),
/// `windows.index`, and `view.memo` (the view's memo this frame).
share fn runtime_table_sizes(runtime) = {
    let mut sizes = #{}
    for (name, value) in entries(runtime) {
        let value_type = typeof(value)
        if name != "tables_seen" && (is_map_or_record(value) || value_type == "List") => { sizes = map_set(sizes, name, len(if value_type == "List" => value else => entries(value))) }
    }
    let mut memo = 0
    let mut index = 0
    for (window_key, window) in entries(runtime.windows) {
        memo = memo + len(entries(window.memo.table ?? #{}))
        index = index + len(entries(window.index ?? #{}))
    }
    sizes |> map_set("windows.memo", memo) |> map_set("windows.index", index) |> map_set("view.memo", memo_size())
}

/// One look at the tables (LOOM_DEBUG=tables, or a test): each one's
/// size kept, the last TABLE_GROWTH_LOOKS; one that grew at each of them, to
/// more than 64 entries, said once a run as a problem.
share fn check_runtime_table_growth(runtime) = {
    let sizes = runtime_table_sizes(runtime)
    let seen_before = runtime.tables_seen ?? #{}
    let mut seen = #{}
    let mut updated = runtime
    for (name, size) in entries(sizes) {
        let history = newest_list_items((map_get(seen_before, name) ?? []) + [size], TABLE_GROWTH_LOOKS)
        seen = map_set(seen, name, history)
        let mut grows = len(history) == TABLE_GROWTH_LOOKS && size > 64
        for i in 1..len(history) { if history[i] <= history[i - 1] => { grows = false } }
        if grows => {
            let said = "the runtime's table \"" + name + "\" only grows: " + to_string(size) + " entries, more at each of the last " + to_string(TABLE_GROWTH_LOOKS) + " looks (every " + to_string(SWEEP_EVERY_FRAMES) + " frames)"
            let once = "loom:grows:" + name
            if !map_has_key(updated.reported ?? #{}, once) => {
                updated = updated |> map_set("reported", map_set(updated.reported ?? #{}, once, true)) |> map_set("problems", (updated.problems ?? []) + [said])
            }
        }
    }
    map_set(updated, "tables_seen", seen)
}

// ── turns ────────────────────────────────────────────────────────────

/// Boot: the boot check, then `init(args)`, its effects, the
/// subscriptions, and the first frame. A refused program says why in
/// `refused` and starts nothing.
share fn boot_runtime(runtime_before) = {
    let problems = boot_problems(runtime_before)
    if len(problems) > 0 => return map_set(runtime_before, "refused", problems)
    let (model, effects) = unpack_model_and_effects("init", (program_field(runtime_before, "init"))(runtime_before.args), ())
    // the first view's messages: a tag spelled with a colon goes nowhere
    let colon_problems = first_view_colon_tag_problems(runtime_before.program.tags, program_field(runtime_before, "view"), model)
    if len(colon_problems) > 0 => return map_set(runtime_before, "refused", colon_problems)
    let runtime_started = apply_effects(map_set(runtime_before, "model", model), effects)
    // the settings it starts in, as later changes arrive
    let runtime_told = if program_field(runtime_before, "runtime_messages") => enqueue_message(runtime_started, map_set(msg("loom.settings", runtime_started.ctx), "source", "runtime")) else => runtime_started
    let runtime_subscribed = refresh_subscriptions(run_message_queue(runtime_told))
    map_set(render_settled_frame(map_set(runtime_subscribed, "dirty", true)), "booted", true)
}

/// One turn over a batch of inbox items, then every message they queued,
/// the subscriptions, and one frame.
share fn run_runtime_turn(runtime_before, items) = {
    let mut runtime = runtime_before
    for item in items {
        let source = item.src
        if source == "input" => {
            let window_key = item.window
            let queued_before = len(runtime.queue)
            runtime = apply_input_event(runtime, window_key, item.event)
            // what a window's input asked says which window (`win`): a
            // program with several windows of one kind knows where it came from
            if window_key != () && len(runtime.queue) > queued_before => { runtime = tag_queued_messages_with_window(runtime, queued_before, window_key) }
        }
        else if source == "fx" => { runtime = apply_effect_answer(runtime, item.answer) }
        else if source == "tick" => { runtime = advance_runtime_clock(runtime, item.now) }
        runtime = run_message_queue(runtime)
        if runtime.quit != () => break
    }
    render_settled_frame(refresh_subscriptions(runtime))
}

// The first key two of `nodes` share, said (`report_duplicate_key`).
fn report_first_duplicate_key(runtime, window_key, nodes) = {
    let mut seen = #{}
    for placed in nodes {
        let engine_key = placed.gkey
        if map_has_key(seen, engine_key) => return report_duplicate_key(runtime, window_key, engine_key, placed.path, map_get(seen, engine_key).path)
        seen = map_set(seen, engine_key, placed)
    }
    runtime
}

// Two nodes of window `window_key` with the key `engine_key` (at view paths `path`, `other_path`):
// a problem said once, kept in `dup_keys` (the test driver refuses it).
fn report_duplicate_key(runtime, window_key, engine_key, path, other_path) = {
    let said = "window \"" + window_key + "\": two nodes have the key \"" + show(engine_key) + "\" (at " + show(other_path) + " and " + show(path) + "): a key is unique in its window"
    // kept once, as it is said once (it was added again every frame the
    // two nodes stayed: a list without end in a running program)
    if map_has_key(runtime.reported ?? #{}, said) => runtime
    else => runtime |> map_set("dup_keys", (runtime.dup_keys ?? []) + [said]) |> map_set("reported", map_set(runtime.reported ?? #{}, said, true)) |> map_set("problems", (runtime.problems ?? []) + [said])
}

// The messages queued from `queued_before` on said to come from window `window_key`.
fn tag_queued_messages_with_window(runtime, queued_before, window_key) = {
    let queue = runtime.queue
    let mut tagged = take(queue, queued_before)
    for message in skip(queue, queued_before) { tagged = tagged + [if message.win == () => map_set(message, "win", window_key) else => message] }
    map_set(runtime, "queue", tagged)
}

// The frame, and once more if it queued messages (a list asking for the
// rows it shows and does not hold): those run, and the frame is made
// again when they moved the model.
fn render_settled_frame(runtime_before) = {
    let runtime = render_runtime_frame(runtime_before)
    if len(runtime.queue) == 0 || runtime.quit != () => runtime else => render_runtime_frame(refresh_subscriptions(run_message_queue(runtime)))
}

// The runtime's fields a drain takes out and leaves empty.
let DRAINED_OUTPUT_FIELDS = ["opens", "closes", "patches", "zooms", "looks", "sets", "requests", "cancels", "ended", "direct", "announce", "asked", "problems", "context_menus", "spells", "inputs"]

/// What the turns so far ask of the outside world, taken out of the
/// runtime: `#{ rt, opens, closes, patches, zooms, looks, sets, requests, cancels,
/// ended, direct, menu, announce, asked, problems, context_menus }` (`ended`: the
/// requests whose last answer came, their handles to let go; `context_menus`:
/// `(window key, items, x, y)` each, a native context menu to show) — `problems` the frames'
/// problems not reported before (each once a run).
share fn drain_runtime_outputs(runtime) = {
    let mut drained = map_set(runtime, "menu", ())
    let mut outputs = #{ "menu": runtime.menu, "ctx": runtime.ctx }
    for field in DRAINED_OUTPUT_FIELDS {
        outputs = map_set(outputs, field, map_get(runtime, field))
        drained = map_set(drained, field, [])
    }
    map_set(outputs, "rt", drained)
}

/// The keys of the windows open, in view order.
share fn runtime_window_keys(runtime) = runtime.order

/// The frame of window `window_key`, or `()`.
share fn window_frame(runtime, window_key) = {
    let window = runtime_window(runtime, window_key)
    window.frame
}
