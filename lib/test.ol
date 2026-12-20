//! test — driving a program without a display (SPEC §10's `loom.test`;
//! the fuzzer is lib/fuzz.ol, the sweep lib/sweep.ol, record and replay
//! lib/replay.ol).
//!
//!   let s = drive(PROGRAM, #{ "size": (480, 320), "effects": #{ "load": Ok("…") } })
//!   let s2 = s |> click("save") |> settle()
//!   assert_eq(model(s2).saved, true)
//!
//! A session is a moment, not a copy: its windows are the engine's, so
//! reading an earlier session after later input reads the windows as they
//! are now. Read (or snapshot) each moment before moving on from it.
//!
//! `drive` runs the real runtime and the real engine — layout, text, the
//! accessibility tree — against headless windows, with a controlled
//! clock. Input goes through `gui.input`, the path a platform window
//! takes. Effects are answered by tag from `effects` (`Ok(value)` or
//! `Err(text)`); one with no answer fails the test by its tag, unless
//! `unanswered: "pending"` leaves it in flight for `answer` (the fuzzer's
//! way). A file dialog is an effect, so it is stubbed the same way.
//!
//! Input: `press`, `type_text`, `paste`, `paste_image`, `compose`, `click`, `click_at`,
//! `hover`, `drag`, `drag_hold`/`drag_more`/`release` (a drag under way,
//! into another window too: `place_window`), `hover_files`, `drop_files`,
//! `cancel_files` (files from another program), `act` (an assistive
//! action), `right_click`, `choose` and `dismiss_context` (a context
//! menu), `scroll_by`, `scroll_at`, `resize`, `scale`, `invoke` (a command
//! by id, as its menu item would), `post` (a message, as `send` would),
//! `close`, `advance`, `answer`.
//! Reading: `model`, `text_of`, `bounds`, `focused`, `find`, `find_role`,
//! `node`, `windows`, `menus`, `a11y`, `actions_of`, `context_items`,
//! `context_shown`, `announced`, `tree_text`, `problems`,
//! `pixels`. Snapshots: `tree_snapshot` (the accessibility tree as text)
//! and `snapshot` (pixels).

use lib.engine { new_runtime, boot_runtime, run_runtime_turn, drain_runtime_outputs, render_runtime_frame, runtime_window_keys, window_frame, next_due_time, set_runtime_context, theme_merged, run_message_queue }
use lib.run { flush_drained_turn, translate_engine_events, flush_after_turn, has_screen_moving_input }
use lib.perform { performer_added_kinds }
use lib.layout { placement }
use lib.view { key_of, window, column }
use lib.message { refuse, message_of }
use lib.fonts { register_fonts }
use lib.debug { DEBUG_INSTRUMENTS_ON, report_driven_turn, is_map_or_record }
use lib.inspector { INSPECTOR_ON, set_inspector_window_handles, keep_window_engine_handles, run_inspector_turn }
use lib.watch { runtime_with_timed_program }
use lib.terminal { terminal_program, terminal_chord_text, terminal_window_keys, app_model }
use heddle.test { drive as h_drive, press as h_press, type as h_type, paste as h_paste, click as h_click, model as h_model,
                  focused as h_focused, node as h_node, advance as h_advance, settle as h_settle, answer as h_answer,
                  resize as h_resize, exit_code as h_exit_code, performed as h_performed, screen_text as h_screen_text }

// The effects the driver answers itself when a test gives no answer.
let EFFECTS_ANSWERED_BY_DRIVER = ["clipboard_image", "image_info"]
// The key of a subscription's stream starts with this.
let STREAM_KEY_PREFIX = "sub:stream:"
// A terminal session's size in cells when none is given, and a cell in
// Loom's logical pixels.
let TERMINAL_CELLS_DEFAULT = (80, 24)
let CELL_WIDTH_PIXELS = 8
let CELL_HEIGHT_PIXELS = 16
// `settle` gives up after this many turns.
let SETTLE_ROUNDS_MAX = 100
// How far up the tree a node's scrollers are looked for.
let SCROLL_PARENT_HOPS_MAX = 64
let PASTE_CHORD = "mod+v"
// The pointer moves a drag makes on its way: `drag_hold`'s, `drag_more`'s.
let DRAG_HOLD_STEPS = 4
let DRAG_MORE_STEPS = 2
// `locate_node_placement` answers `(window key, placement)`.
let HIT_WINDOW_KEY = 0
let HIT_PLACEMENT = 1
// A box is `(x, y, width, height)`.
let BOX_WIDTH = 2
let BOX_HEIGHT = 3
// A node of a text group this narrow or narrower is a space between words.
let WORD_GAP_WIDTH_MAX = 6.0
// The settings an `appearance` event carries.
let APPEARANCE_SETTINGS = ["dark", "contrast", "reduce_motion", "reduce_transparency", "accent"]
let SNAPSHOT_ACTUAL_SUFFIX = ".actual.png"
let SNAPSHOT_DIFF_SUFFIX = ".diff.png"
// `render_view`'s defaults: logical pixels, and the picture's scale.
let RENDER_VIEW_WIDTH = 640
let RENDER_VIEW_HEIGHT_MAX = 1600
let RENDER_VIEW_SCALE = 2.0
let RENDER_VIEW_PAD = 12

// What the driver answers itself when a test gives no answer by tag:
// the clipboard's image from the one `paste_image` put there (never the
// user's), and a picture's size read from its file (a local read, the
// same on every machine).
fn answer_effect_locally(effect, clip_image) = {
    let kind = effect.fx
    if kind == "clipboard_image" => (if clip_image == () => Err("the clipboard holds no image") else => Ok(clip_image))
    else if kind == "image_info" => gui.image_info(effect.src)
    else => ()
}

fn is_effect_answered_by_driver(effect) = contains(EFFECTS_ANSWERED_BY_DRIVER, effect.fx)

fn new_stub_performer(answers, clip_image = ()) = (request, inbox, handles) => {
    let effect = request.fx
    let given = if is_stream_effect(effect) => () else => map_get(answers, show(effect.tag))
    let result = if given == () && is_effect_answered_by_driver(effect) => answer_effect_locally(effect, clip_image) else => given
    if result != () => {
        let answer_record = match result {
            Ok(value) => { id: request.id, kind: "done", ok: true, value: value },
            Err(error) => { id: request.id, kind: "done", ok: false, error: error }
        }
        let _ = chan.send(inbox, { src: "fx", answer: answer_record })
    }
    handles
}

// A stream (a subscription's child) runs until it ends: it is fed by
// `stream_line`, not answered.
fn is_stream_effect(effect) = effect.fx == "cmd" && (effect.opts ?? #{}).stream == true && str.starts_with(show(effect.key), STREAM_KEY_PREFIX)

fn session_with_unanswered_effects(session, drained) = {
    let answers = session.answers
    let missing = filter(drained.requests, (request) => map_get(answers, show(request.fx.tag)) == () && !is_effect_answered_by_driver(request.fx) && !is_stream_effect(request.fx))
    if len(missing) > 0 && session.pending != true => {
        let tags = map(missing, (request) => show(request.fx.tag))
        assert(false, "loom.test: no answer for the effect " + join(map(tags, (tag) => "\"" + tag + "\""), ", ") + " (give drive an answer by its tag in \"effects\", or pass \"unanswered\": \"pending\" and answer it)")
    }
    // a session that performs its effects keeps none waiting
    if session.perform != () => session else => map_set(session, "unanswered", session.unanswered + map(missing, (request) => request.fx))
}

// After a turn (`moved`: its input moved the screen: `has_screen_moving_input`), as the real loop does
// it (`flush_after_turn`): the turn's asks done, the caret kept in sight,
// what is under the pointer asked again.
fn flush_session_turn(session, moved = false) = {
    // a frame with two nodes of one key stops the test at once, saying where
    let duplicate_keys = session.rt.dup_keys ?? []
    if len(duplicate_keys) > 0 => refuse("loom.test: " + duplicate_keys[0])
    let drained = drain_runtime_outputs(session.rt)
    let next_session = session_with_unanswered_effects(map_set(session, "rt", drained.rt), drained)
    let (runtime_after, io, caret_drained) = flush_after_turn(next_session.io, drained, next_session.inbox, next_session.size, next_session.perform ?? new_stub_performer(next_session.answers, next_session.clip_image), moved)
    if DEBUG_INSTRUMENTS_ON => report_driven_turn()
    #{ ...next_session, "rt": runtime_after, "io": io, "asked": next_session.asked + drained.asked + (if caret_drained == () => [] else => caret_drained.asked), "said": (next_session.said ?? []) + (drained.announce ?? []), "natives": (next_session.natives ?? []) + (drained.context_menus ?? []) } |> map_set("spelled", (next_session.spelled ?? []) + (drained.spells ?? []))
}

// Everything waiting: the engine's events and the stubs' answers.
fn take_waiting_session_items(session) = {
    let mut items = []
    let mut going = true
    while going {
        match chan.try_recv(session.events) {
            Ok(()) => { going = false },
            Ok(event) => { items = items + [{ src: "gui", event: event }] },
            Err(error) => { going = false }
        }
    }
    let mut more = true
    while more {
        match chan.try_recv(session.inbox) {
            Ok(()) => { more = false },
            Ok(answer_item) => { items = items + [answer_item] },
            Err(error) => { more = false }
        }
    }
    items
}

/// A session: the program booted against headless windows of `options.size`
/// (each at the size its window asks when none is given), settled; each
/// window says its size as it opens, as a real one does. `options`: `size`, `effects` (answers by
/// tag), `unanswered` (`"pending"` to leave unanswered effects in
/// flight), `args`, `now`, `theme` (tokens over the program's), `real`
/// (true: the windows open on the screen, at the program's sizes),
/// `context` (the system's settings: `dark`, `contrast`, `reduce_motion`,
/// `reduce_transparency`, `accent`, `text`, over `DEFAULT_CONTEXT`),
/// `menu_bar` (`"drawn"`: Loom's own menu bar in each window, as on a
/// platform without one: lib/menubar.ol),
/// `perform` (a performer, lib/perform.ol's `perform`: the effects done
/// for real, their answers read as the session settles — a host driving
/// a program headless in a process of its own).
share fn drive(program, options = #{}) = {
    // the terminal face: the same program through Heddle's driver
    if options.face == "terminal" => return { face: "terminal", program: program,
        h: h_drive(terminal_program(program), { size: options.cells ?? TERMINAL_CELLS_DEFAULT, effects: options.effects ?? #{},
                                                   args: options.args ?? [], default_effect: if options.unanswered == "pending" => "pending" else => () }) }
    // the bundled fonts, as a real window has them: a snapshot looks the
    // same on every machine
    let _fonts = register_fonts(program)
    let events = gui.events()
    // events of earlier sessions' windows are not this one's
    let mut stale = true
    while stale { match chan.try_recv(events) { Ok(()) => { stale = false }, Ok(event) => (), Err(error) => { stale = false } } }
    let own = program.theme
    let themed_program = if options.theme == () => program else => map_set(program, "theme", theme_merged(own, options.theme))
    let unbooted_runtime = new_runtime(themed_program, { args: options.args ?? [], now: options.now ?? 0, context: options.context ?? #{},
                           context_menus: options.context_menus ?? "state", menu_bar: options.menu_bar ?? "off", contain: options.contain == true, kinds: performer_added_kinds(options.perform) })
    // LOOM_DEBUG: the instruments a real loop has (memo, why, hud) here too
    let runtime = boot_runtime(if DEBUG_INSTRUMENTS_ON => runtime_with_timed_program(unbooted_runtime) else => unbooted_runtime)
    // `real: true`: the windows open on the screen (a display's), driven
    // the same way — the platform's own windows, places and events;
    // headless, at `size` or each at its own, each says its size as it
    // opens as a real one does (lib/run.ol's open_window)
    let session = { rt: runtime, io: { handles: #{}, keys: #{}, fx: #{}, errors: [] }, size: if options.real == true => () else => options.size ?? "window",
               events: events, inbox: chan.new(), answers: options.effects ?? #{},
               unanswered: [], asked: [], now: options.now ?? 0, pending: options.unanswered == "pending" || options.perform != (), perform: options.perform }
    if runtime.refused != () => session else => {
        let next_session = flush_session_turn(session)
        if next_session.now != 0 => { set_window_clocks(next_session, next_session.now) }
        settle(next_session)
    }
}

/// Run turns until no event, answer, or message is waiting.
share fn settle(start_session) = {
    if is_terminal_session(start_session) => return session_with_heddle_driver(start_session, h_settle(start_session.h))
    let mut session = start_session
    let mut rounds = 0
    let mut going = true
    while going && rounds < SETTLE_ROUNDS_MAX {
        let items = take_waiting_session_items(session)
        if len(items) == 0 => { going = false }
        else => {
            // LOOM_DEBUG=inspect: its chords and the pointer, as the loop's
            if INSPECTOR_ON => { set_inspector_window_handles(session.io.handles) }
            keep_window_engine_handles(session.io.handles)
            let (batch, inspected_runtime) = run_inspector_turn(session.rt, translate_engine_events(session.io, items) + [{ src: "tick", now: session.now }])
            let runtime = run_runtime_turn(inspected_runtime, batch)
            session = flush_session_turn(map_set(session, "rt", runtime), has_screen_moving_input(items))
            rounds = rounds + 1
        }
    }
    session
}

/// Move the clock `milliseconds` forward and settle, stopping at each moment a
/// timer or an interval is due on the way, as the real loop would. The
/// windows' clocks move with it: an animated picture shows the frame of
/// its time.
share fn advance(start_session, milliseconds) = {
    if is_terminal_session(start_session) => return session_with_heddle_driver(start_session, h_advance(start_session.h, milliseconds))
    let target = start_session.now + milliseconds
    let mut session = start_session
    let mut going = true
    while going {
        let due = next_due_time(session.rt)
        let at = if due == () || due > target => target else => max(due, session.now)
        set_window_clocks(session, at)
        let runtime = run_runtime_turn(session.rt, [{ src: "tick", now: at }])
        session = settle(flush_session_turn(#{ ...session, "rt": runtime, "now": at }))
        if at >= target => { going = false }
    }
    session
}

// Every window's clock at `now` (ms): a headless window's animations
// move only with the test's.
fn set_window_clocks(session, now) = {
    if session.size != () => {
        for window_key in runtime_window_keys(session.rt) {
            let window_handle = session_window_handle(session, window_key)
            if window_handle != () => { gui.input(window_handle, { kind: "clock", ms: now }) }
        }
    }
    ()
}

/// Transitions run in the session's windows (`enabled`), on the test's clock
/// (`advance` moves them), or not (a headless window's default: every
/// transition lands at once, so a frame never waits on a clock the test
/// does not move). Nothing on an engine without transitions.
share fn session_with_motion(session, enabled = true) = {
    if session.size != () && gui.platform().transitions == true => {
        for window_key in runtime_window_keys(session.rt) {
            let window_handle = session_window_handle(session, window_key)
            if window_handle != () => { gui.set(window_handle, { motion: enabled }) }
        }
    }
    session
}

/// What moves in a window now (its first, or `window_key`'s): `#{ moving,
/// nodes, leaving }` (the nodes with a transition, the nodes drawn
/// leaving), or `()` on an engine without transitions.
share fn motion_of(session, window_key = ()) = {
    let window_handle = session_window_handle(session, window_key)
    if window_handle == () || gui.platform().transitions != true => () else => gui.read(window_handle, "motion", ())
}

/// An animated picture as its window last drew it: `#{ frames, frame,
/// paused, button }` (`button` the box of its play button, when it has
/// one: under reduced motion), or `()`.
share fn animation_of(session, key) = {
    let hit = locate_node_placement(session, key)
    if hit == () => () else => gui.read(session_window_handle(session, hit[HIT_WINDOW_KEY]), "animation", hit[HIT_PLACEMENT].gkey)
}

fn session_window_handle(session, wkey) = {
    let keys = runtime_window_keys(session.rt)
    let window_key = wkey ?? (if len(keys) == 0 => () else => keys[0])
    if window_key == () => () else => map_get(session.io.handles, window_key)
}

fn first_window_key(session) = {
    let keys = runtime_window_keys(session.rt)
    if len(keys) == 0 => () else => keys[0]
}

// Keys and text go to the window the test last pointed at (as they go to
// the window in front), the first one until then.
fn send_key_window_input(session, input_event) = {
    let window_handle = key_window_handle(session)
    if window_handle != () => { gui.input(window_handle, input_event) }
    settle(session)
}

// The window keys and text go to: the one the test last pointed at, the
// first until then (a composition's marked text and its commit, a paste's
// clipboard and its chord, all go there: one window).
fn key_window_handle(session) = {
    let front = session.front
    if front != () && contains(runtime_window_keys(session.rt), front) => session_window_handle(session, front) else => session_window_handle(session, ())
}

/// Window `window_key` made key, as its title bar pressed or the Dock would:
/// the program hears `loom.front` (with `runtime_messages`), and keys go
/// there from now.
share fn bring_front(session, window_key) = {
    let next_session = map_set(session, "front", window_key)
    let window_handle = session_window_handle(next_session, window_key)
    if window_handle != () => { gui.input(window_handle, { kind: "window_focus", on: true }) }
    settle(next_session)
}

/// The engine handle of window `window_key` (the first by default), for input
/// a test sends itself or a read the driver does not offer.
share fn gui_window(session, window_key = ()) = session_window_handle(session, window_key)

/// Press a key: `"enter"`, `"a"`, `"mod+s"`, `"shift+tab"`.
share fn press(session, chord) = {
    if is_terminal_session(session) => return session_with_heddle_driver(session, h_press(session.h, terminal_chord_text(chord)))
    let parts = str.split(chord, "+")
    let key = parts[len(parts) - 1]
    let mods = take(parts, len(parts) - 1)
    let text_ = if len(key) == 1 && len(mods) == 0 => key else if key == "space" && len(mods) == 0 => " " else => ()
    send_key_window_input(session, { kind: "key", key: key, text: text_,
                   mods: { mod: contains(mods, "mod"), ctrl: contains(mods, "ctrl"), alt: contains(mods, "alt"), shift: contains(mods, "shift"), super: contains(mods, "super") } })
}

/// Take the focused field's caret to its text's end, or its start, by
/// the platform's chord: ⌘↓ and ⌘↑ on macOS, ctrl+end and ctrl+home on
/// Windows and Linux (where ctrl+↓ is a line down). A test that means
/// "the end of the text" says this, and passes everywhere.
share fn move_caret_to_text_end(session) = press(session, if is_terminal_session(session) || os.os_type() == "macos" => "mod+down" else => "mod+end")
share fn move_caret_to_text_start(session) = press(session, if is_terminal_session(session) || os.os_type() == "macos" => "mod+up" else => "mod+home")

/// Type `text` into the focused field (as an input method would commit it).
share fn type_text(session, typed) = if is_terminal_session(session) => session_with_heddle_driver(session, h_type(session.h, typed)) else => send_key_window_input(session, { kind: "text", text: typed })

// `(wkey, placement)` of the node with view key `key` (or engine key)
// in any open window, the first window first; or `()`.
fn locate_node_placement(session, key) = {
    for wkey in runtime_window_keys(session.rt) {
        let frame = window_frame(session.rt, wkey)
        if frame != () => {
            let direct = placement(frame, show(key))
            if direct != () => return (wkey, direct)
            for placed in frame.nodes { if key_of(placed.node) == key => return (wkey, placed) }
        }
    }
    ()
}

/// The placement of the node with view key `key` (or engine key) in any
/// open window, or `()`.
share fn find(session, key) = {
    let hit = locate_node_placement(session, key)
    if hit == () => () else => hit[HIT_PLACEMENT]
}

/// Click the middle of the node with `key`, in whichever window shows it
/// (`modifiers`: the modifiers held through the press, `#{ alt: true }`).
share fn click(session, key, modifiers = ()) = {
    if is_terminal_session(session) => return session_with_heddle_driver(session, h_click(session.h, key))
    let hit = locate_node_placement(session, key)
    if hit == () => { assert(false, "loom.test: no node \"" + show(key) + "\" to click"); return session }
    let wkey = hit[HIT_WINDOW_KEY]
    let (window_handle, center_x, center_y) = target_to_window_point(session, key)
    // the modifiers held through the press (`#{ alt: true }`: an ⌥-click;
    // none unless said, whatever a chord pressed before left down), let go after
    gui.input(window_handle, map_set(modifiers ?? #{}, "kind", "modifiers"))
    gui.input(window_handle, { kind: "pointer", action: "down", x: center_x, y: center_y })
    gui.input(window_handle, { kind: "pointer", action: "up", x: center_x, y: center_y })
    if modifiers != () => { gui.input(window_handle, { kind: "modifiers" }) }
    settle(map_set(session, "front", wkey))
}

// How far the scrollers above engine key `gkey` have moved what they
// hold, `(across, down)`.
fn scroll_offset_above(session, wkey, gkey) = {
    let runtime = session.rt
    let by_key = fold(window_frame(runtime, wkey).nodes, #{}, (nodes_by_key, placed) => map_set(nodes_by_key, show(placed.gkey), placed))
    let across_scrolls = runtime.scrolls_x ?? #{}
    let mut dx = 0.0
    let mut dy = 0.0
    let mut at = gkey
    let mut hops = 0
    while at != () && hops < SCROLL_PARENT_HOPS_MAX {
        dy = dy + to_float(map_get_or(runtime.scrolls, at, 0.0))
        dx = dx + to_float(map_get_or(across_scrolls, at, 0.0))
        let placed = map_get(by_key, show(at))
        at = placed.parent
        hops = hops + 1
    }
    (dx, dy)
}

// `(window handle, x, y)` of a target: a node's key (its middle, where it
// shows after scrolling) or a point `(x, y)` in the first window; `()`
// when there is no such node.
fn target_to_window_point(session, target) = {
    if typeof(target) == "Tuple" => {
        let window_handle = session_window_handle(session, ())
        if window_handle == () => () else => (window_handle, to_float(target[0]), to_float(target[1]))
    } else => {
        let hit = locate_node_placement(session, target)
        if hit == () => () else => {
            let (wkey, placed) = hit
            let (x, y, placed_width, placed_height) = placed.abs
            // where it is on screen: less what the scrollers above it scrolled
            let (dx, dy) = scroll_offset_above(session, wkey, placed.parent)
            (session_window_handle(session, wkey), x - dx + placed_width / 2.0, y - dy + placed_height / 2.0)
        }
    }
}

/// Paste `text` into the focused node: it goes on the window's own
/// clipboard (never the user's), then the platform's paste chord.
share fn paste(session, pasted) = {
    if is_terminal_session(session) => return session_with_heddle_driver(session, h_paste(session.h, pasted))
    let window_handle = key_window_handle(session)
    if window_handle != () => { gui.input(window_handle, { kind: "clipboard", text: pasted }) }
    press(session, PASTE_CHORD)
}

/// Put an image on the session's clipboard (`png`: PNG Bytes, never the
/// user's clipboard), then press the platform's paste chord: a program
/// that reads it (`clipboard_image`) gets `#{ png, width, height }`.
share fn paste_image(session, png) = {
    let info = unwrap(gui.image_info(png))
    let next_session = map_set(session, "clip_image", { png: png, width: info.width, height: info.height })
    press(next_session, PASTE_CHORD)
}

// The point of `target` (a node's key: its middle; `(x, y)` in the first
// window; `(window key, x, y)`), for files from another program.
fn file_drop_spot(session, target) = {
    let spot = target_to_window_key_point(session, target)
    if spot == () => { assert(false, "loom.test: no node \"" + show(target) + "\" for the files"); () } else => spot
}

/// Files from another program hovering over `target` (a node's key, a
/// point, or `(window key, x, y)`): every zone in the window that takes
/// files is outlined until they are dropped or `cancel_files`.
share fn hover_files(session, target, paths) = {
    let spot = file_drop_spot(session, target)
    if spot == () => session else => {
        let (wkey, x, y) = spot
        gui.input(session_window_handle(session, wkey), { kind: "files", action: "hover", paths: paths, x: x, y: y })
        settle(map_set(session, "front", wkey))
    }
}

/// Files from another program (`paths`) dropped on `target`, as a file
/// manager drops them: the zone there (`on_files`) hears them.
share fn drop_files(session, target, paths) = {
    let spot = file_drop_spot(session, target)
    if spot == () => session else => {
        let (wkey, x, y) = spot
        let window_handle = session_window_handle(session, wkey)
        gui.input(window_handle, { kind: "files", action: "hover", paths: paths, x: x, y: y })
        gui.input(window_handle, { kind: "files", action: "drop", paths: paths, x: x, y: y })
        settle(map_set(session, "front", wkey))
    }
}

/// Files hovering over the first window went away undropped.
share fn cancel_files(session) = {
    let window_handle = session_window_handle(session, ())
    if window_handle != () => { gui.input(window_handle, { kind: "files", action: "cancel" }) }
    settle(session)
}

/// An input method composing `preedit` (shown, not yet typed), then
/// committing `commit`.
share fn compose(session, preedit, commit) = {
    let window_handle = key_window_handle(session)
    if window_handle != () => { gui.input(window_handle, { kind: "compose", text: preedit }) }
    send_key_window_input(session, { kind: "commit", text: commit })
}

/// Move the pointer over `target` (a key, or a point `(x, y)`).
share fn hover(session, target) = {
    let at = target_to_window_point(session, target)
    if at == () => { assert(false, "loom.test: no node \"" + show(target) + "\" to hover"); return session }
    let (window_handle, x, y) = at
    gui.input(window_handle, { kind: "pointer", action: "move", x: x, y: y })
    settle(session)
}

/// Press on `from`, move to `to` in steps, and let go (each a key or a
/// point; see `drag_hold` for a drag into another window).
share fn drag(session, from, to) = release(drag_hold(session, from, to))

// `(window key, x, y)` of a target: a node's key (its middle, where it
// shows), a point `(x, y)` in the first window, or `(window key, x, y)`.
fn target_to_window_key_point(session, target) = {
    if typeof(target) == "Tuple" && len(target) == 3 => (target[0], to_float(target[1]), to_float(target[2]))
    else if typeof(target) == "Tuple" => (first_window_key(session), to_float(target[0]), to_float(target[1]))
    else => {
        let hit = locate_node_placement(session, target)
        if hit == () => () else => {
            let (wkey, placed) = hit
            let (x, y, placed_width, placed_height) = placed.abs
            let (dx, dy) = scroll_offset_above(session, wkey, placed.parent)
            (wkey, x - dx + placed_width / 2.0, y - dy + placed_height / 2.0)
        }
    }
}

// Window `wkey`'s place on the screen as the runtime knows it.
fn window_screen_origin(session, wkey) = map_get_or(session.rt.origins, wkey, (0.0, 0.0))

/// Put window `window_key` at `(x, y)` on the screen, as a person moves a
/// window: a drag from one window into another finds it by its place.
share fn place_window(session, window_key, x, y) = {
    let window_handle = session_window_handle(session, window_key)
    if window_handle != () => { gui.input(window_handle, { kind: "place", x: x, y: y }) }
    settle(session)
}

/// Press on `from` and move to `to` in steps, holding the button: a drag
/// under way (`release` lets go; Escape cancels it). Each is a key, a
/// point `(x, y)` in the first window, or `(window key, x, y)`. A `to`
/// in another window is reached as a platform reports it: the moves go to
/// the window pressed in, at the place on the screen relative to it
/// (`place_window` sets where the windows are).
share fn drag_hold(session, from, to) = {
    let from_spot = target_to_window_key_point(session, from)
    let to_spot = target_to_window_key_point(session, to)
    if from_spot == () || to_spot == () => { assert(false, "loom.test: no node to drag " + (if from_spot == () => "from \"" + show(from) else => "to \"" + show(to)) + "\""); return session }
    let (from_window_key, start_x, start_y) = from_spot
    let (to_window_key, to_x, to_y) = to_spot
    let text_scale = to_float(session.rt.ctx.text)
    let from_origin = window_screen_origin(session, from_window_key)
    let to_origin = window_screen_origin(session, to_window_key)
    let end_x = if from_window_key == to_window_key => to_x else => (to_origin[0] + to_x * text_scale - from_origin[0]) / text_scale
    let end_y = if from_window_key == to_window_key => to_y else => (to_origin[1] + to_y * text_scale - from_origin[1]) / text_scale
    let window_handle = session_window_handle(session, from_window_key)
    // a press holds no modifiers a chord before left down (an ⌥ chord
    // pressed before made the drag an ⌥-drag)
    gui.input(window_handle, { kind: "modifiers" })
    gui.input(window_handle, { kind: "pointer", action: "down", x: start_x, y: start_y })
    let next_session = settle(map_set(session, "front", from_window_key))
    for step in 1..(DRAG_HOLD_STEPS + 1) {
        let fraction = to_float(step) / to_float(DRAG_HOLD_STEPS)
        gui.input(window_handle, { kind: "pointer", action: "move", x: start_x + (end_x - start_x) * fraction, y: start_y + (end_y - start_y) * fraction })
    }
    map_set(settle(next_session), "held", (from_window_key, end_x, end_y))
}

/// Move a held pointer (`drag_hold`) on to `to`, still holding.
share fn drag_more(session, to) = {
    let held = session.held
    let to_spot = target_to_window_key_point(session, to)
    if held == () || to_spot == () => { assert(false, "loom.test: no drag held, or no \"" + show(to) + "\" to move to"); return session }
    let (from_window_key, start_x, start_y) = held
    let (to_window_key, to_x, to_y) = to_spot
    let text_scale = to_float(session.rt.ctx.text)
    let from_origin = window_screen_origin(session, from_window_key)
    let to_origin = window_screen_origin(session, to_window_key)
    let end_x = if from_window_key == to_window_key => to_x else => (to_origin[0] + to_x * text_scale - from_origin[0]) / text_scale
    let end_y = if from_window_key == to_window_key => to_y else => (to_origin[1] + to_y * text_scale - from_origin[1]) / text_scale
    let window_handle = session_window_handle(session, from_window_key)
    for step in 1..(DRAG_MORE_STEPS + 1) {
        let fraction = to_float(step) / to_float(DRAG_MORE_STEPS)
        gui.input(window_handle, { kind: "pointer", action: "move", x: start_x + (end_x - start_x) * fraction, y: start_y + (end_y - start_y) * fraction })
    }
    map_set(settle(session), "held", (from_window_key, end_x, end_y))
}

/// Let go of the pointer `drag_hold` holds, where it is.
share fn release(session) = {
    let held = session.held
    if held == () => session else => {
        let (held_window_key, x, y) = held
        let window_handle = session_window_handle(session, held_window_key)
        if window_handle != () => { gui.input(window_handle, { kind: "pointer", action: "up", x: x, y: y }) }
        settle(map_set(session, "held", ()))
    }
}

/// Right-click the middle of the node with `key` (as a ⌃-click does): its
/// context menu opens, kept in the session for `context_shown`,
/// `context_items` and `choose` (a headless window shows no native menu).
share fn right_click(session, key) = {
    let hit = locate_node_placement(session, key)
    if hit == () => { assert(false, "loom.test: no node \"" + show(key) + "\" to right-click"); return session }
    let (window_handle, center_x, center_y) = target_to_window_point(session, key)
    gui.input(window_handle, { kind: "pointer", action: "down", x: center_x, y: center_y, button: "right" })
    gui.input(window_handle, { kind: "pointer", action: "up", x: center_x, y: center_y, button: "right" })
    settle(map_set(session, "front", hit[HIT_WINDOW_KEY]))
}

// The open context menu's items as a person reads them: `#{ label,
// enabled, keys, checked, submenu }` or `"separator"`.
fn readable_menu_items(items) = map(items, (item) => if item == "separator" => item else =>
    { label: item.label, enabled: item.enabled, keys: item.keys, checked: item.checked,
       submenu: if item.submenu == () => () else => readable_menu_items(item.submenu) })

/// The context menu open now (a right click, ⇧F10, `show_context`): its
/// items (`#{ label, enabled, keys, checked, submenu }` or
/// `"separator"`), or `()` when none is.
share fn context_shown(session) = {
    let context_menu = session.rt.ctx_menu
    if context_menu == () => () else => readable_menu_items(context_menu.items)
}

/// The context menu of the node with `key` as a right click there opens
/// it (`[]` when it has none).
share fn context_items(session, key) = {
    let got = context_shown(right_click(session, key))
    got ?? []
}

// The item labelled `label` (a submenu's too, or `"Parent > Child"`).
fn find_menu_item_by_label(items, label) = {
    let parts = str.split(label, " > ")
    let mut here = items
    let mut found = ()
    for (i, part) in enumerate(parts) {
        let hits = filter(here, (item) => item != "separator" && item.label == part)
        if len(hits) == 0 && len(parts) == 1 => {
            // anywhere, submenus included
            for item in here {
                if found == () && item != "separator" && item.submenu != () => { found = find_menu_item_by_label(item.submenu, label) }
            }
            return found
        }
        if len(hits) == 0 => return ()
        found = hits[0]
        here = found.submenu ?? []
    }
    found
}

/// Choose `label` in the context menu of the node with `key` (a right
/// click there opens it; `key` `()`: the menu open now): its message is
/// sent. A label missing or disabled fails the test, saying the items.
share fn choose(session, key, label) = {
    let next_session = if key == () => session else => right_click(session, key)
    let context_menu = next_session.rt.ctx_menu
    if context_menu == () => { assert(false, "loom.test: no context menu open" + (if key == () => "" else => " on \"" + show(key) + "\"")); return next_session }
    let chosen = find_menu_item_by_label(context_menu.items, label)
    let labels = map(filter(context_menu.items, (item) => item != "separator"), (item) => item.label)
    if chosen == () => { assert(false, "loom.test: the context menu has no \"" + label + "\" (it has " + show(labels) + ")"); return next_session }
    if chosen.enabled != true => { assert(false, "loom.test: \"" + label + "\" is disabled in the context menu"); return next_session }
    let runtime = run_runtime_turn(next_session.rt, [{ src: "input", window: context_menu.window, event: { kind: "context", id: chosen.id } }, { src: "tick", now: next_session.now }])
    settle(flush_session_turn(map_set(next_session, "rt", runtime)))
}

/// What a spelling's menu asked of the platform's speller in this
/// session: `#{ op, word }` each (`"learn"`, `"ignore"`), in order — a
/// test's windows never teach the person's dictionary.
share fn spelled(session) = map(filter(session.spelled ?? [], (spelling) => spelling.op != "fix"), (spelling) => { op: spelling.op, word: spelling.word })

/// Dismiss the context menu open now (Escape, a press beside it).
share fn dismiss_context(session) = {
    let context_menu = session.rt.ctx_menu
    if context_menu == () => session else => {
        let runtime = run_runtime_turn(session.rt, [{ src: "input", window: context_menu.window, event: { kind: "context", id: () } }, { src: "tick", now: session.now }])
        settle(flush_session_turn(map_set(session, "rt", runtime)))
    }
}

/// Choose the assistive action `label` of the node with `key`, as a
/// screen reader does (the node's `actions`).
share fn act(session, key, label) = {
    let hit = locate_node_placement(session, key)
    if hit == () => { assert(false, "loom.test: no node \"" + show(key) + "\" to act on"); return session }
    let (wkey, placed) = hit
    let window_handle = session_window_handle(session, wkey)
    let engine_key = placed.gkey
    let mine = filter(gui.read(window_handle, "a11y"), (entry) => entry.key == engine_key)
    let labels = if len(mine) == 0 => [] else => first(mine).custom ?? []
    let action_index = col.index_of(labels, label)
    if action_index == () => { assert(false, "loom.test: \"" + show(key) + "\" has no action \"" + label + "\" (it has " + show(labels) + ")"); return session }
    gui.input(window_handle, { kind: "a11y", key: engine_key, action: "custom", index: action_index })
    settle(map_set(session, "front", wkey))
}

/// Ask the node with `key` (a view key, or an engine key: a list's row
/// `"files:41"`) for a standard assistive action, as a screen reader
/// does: `"click"`, `"increment"`, `"decrement"`, `"expand"`,
/// `"collapse"`, `"scroll_down"` (a page; `_up`, `_left`, `_right`),
/// `"scroll_into_view"`, `"focus"`.
share fn assist(session, key, action) = {
    let hit = locate_node_placement(session, key)
    let (wkey, engine_key) = if hit == () => (session.front, show(key)) else => (hit[HIT_WINDOW_KEY], hit[HIT_PLACEMENT].gkey)
    let window_handle = session_window_handle(session, wkey)
    if window_handle == () => { assert(false, "loom.test: no window for \"" + show(key) + "\""); return session }
    gui.input(window_handle, { kind: "a11y", key: engine_key, action: action })
    settle(map_set(session, "front", wkey))
}

/// What a screen reader is given for the node with engine key `engine_key`
/// (`gui.read`'s `a11y` entry: role, name, value, `in_set`, `row`,
/// `column`, actions, `bounds`…), or `()`.
share fn a11y_of(session, engine_key) = first(filter(a11y(session), (entry) => entry.key == engine_key))

/// The assistive actions of the node with `key`, by label.
share fn actions_of(session, key) = {
    let hit = locate_node_placement(session, key)
    if hit == () => [] else => {
        let mine = filter(gui.read(session_window_handle(session, hit[HIT_WINDOW_KEY]), "a11y"), (entry) => entry.key == hit[HIT_PLACEMENT].gkey)
        if len(mine) == 0 => [] else => first(mine).custom ?? []
    }
}

/// What the program has announced (`announce`), oldest first.
share fn announced(session) = session.said ?? []

/// Change the first window's scale factor (moving it to another
/// display), its size kept.
share fn scale(session, factor) = {
    let window_handle = session_window_handle(session, ())
    if window_handle == () => session else => {
        let (window_width, window_height, _scale_now) = gui.read(window_handle, "size")
        send_key_window_input(session, { kind: "resize", width: window_width, height: window_height, scale: factor })
    }
}

/// Run the command `command_id` from the table, as choosing its menu item does.
share fn invoke(session, command_id) = {
    let window_handle = session_window_handle(session, ())
    if window_handle != () => { gui.input(window_handle, { kind: "menu", id: command_id }) }
    settle(session)
}

/// The application asked to open `paths` (files and folders), as the
/// Finder's Open With or a drop on the Dock icon asks: the program hears
/// `loom.open`.
share fn open_paths(session, paths) = {
    let window_handle = session_window_handle(session, ())
    if window_handle != () => { gui.input(window_handle, { kind: "open", paths: paths }) }
    settle(session)
}

/// The application asked to open `urls` in a scheme it declares (`open
/// myapp://…`, a link in a browser): the program hears `loom.urls`.
share fn open_urls(session, urls) = {
    let window_handle = session_window_handle(session, ())
    if window_handle != () => { gui.input(window_handle, { kind: "open_url", urls: urls }) }
    settle(session)
}

/// A quit from outside the program (the Dock's Quit, AppleScript's
/// `quit`, a logout; `why` says which): the program hears the message ⌘Q
/// sends.
share fn quit_requested(session, why = "quit") = {
    let window_handle = session_window_handle(session, ())
    if window_handle != () => { gui.input(window_handle, { kind: "quit", why: why }) }
    settle(session)
}

/// The tab bar's + button pressed: the program hears `loom.new_tab`.
share fn new_tab_pressed(session) = {
    let window_handle = session_window_handle(session, ())
    if window_handle != () => { gui.input(window_handle, { kind: "new_tab" }) }
    settle(session)
}

/// Ask the window `window_key` (the first by default) to close, as its close
/// button does.
share fn close(session, window_key = ()) = {
    let window_handle = session_window_handle(session, window_key)
    if window_handle != () => { gui.input(window_handle, { kind: "close" }) }
    settle(session)
}

/// Answer the effect in flight with tag `tag` (the oldest, when several
/// are) with `result`: `Ok(value)` or `Err(text)`. For a session driven
/// with `unanswered: "pending"`.
share fn answer(session, tag, result) = {
    if is_terminal_session(session) => return session_with_heddle_driver(session, h_answer(session.h, tag, result))
    let in_flight = filter(map_values(session.rt.inflight), (request) => show(request.tag) == show(tag))
    if len(in_flight) == 0 => session else => {
        let oldest_id = sort(map(in_flight, (request) => request.id))[0]
        let oldest_request = filter(in_flight, (request) => request.id == oldest_id)[0]
        let answer_record = match result {
            Ok(value) => { id: oldest_request.id, kind: "done", ok: true, value: value },
            Err(error) => { id: oldest_request.id, kind: "done", ok: false, error: error }
        }
        let _ = chan.send(session.inbox, { src: "fx", answer: answer_record })
        settle(session)
    }
}

// The request of the stream `tag` running now, or `()`.
fn running_stream_request(session, tag) = {
    let in_flight = filter(map_values(session.rt.inflight), (request) => show(request.tag) == show(tag) && is_stream_effect(request.fx))
    last(in_flight)
}

/// The stream `tag` (a subscription's child) says `line`: the program
/// hears it as the child's output. A test plays a recorded child this way.
share fn stream_line(session, tag, line) = {
    let stream_request = running_stream_request(session, tag)
    if stream_request == () => { refuse("loom.test: no stream \"" + show(tag) + "\" is running"); return session }
    let _ = chan.send(session.inbox, { src: "fx", answer: { id: stream_request.id, kind: "line", line: line } })
    settle(session)
}

/// The stream `tag`'s child exits with `code` (a crash: not 0).
share fn stream_end(session, tag, code = 0) = {
    let stream_request = running_stream_request(session, tag)
    if stream_request == () => session else => {
        let _ = chan.send(session.inbox, { src: "fx", answer: { id: stream_request.id, kind: "done", ok: code == 0, code: code, stdout: "", stderr: "", error: if code == 0 => () else => "exit " + to_string(code) } })
        settle(session)
    }
}

/// The file at `path` changed (as a `watch_file` subscription notices):
/// the program hears its message. No watch on it: nothing happens.
share fn file_changed(session, path) = {
    // every watch of the file hears it, as each does in a real loop
    let in_flight = filter(map_values(session.rt.inflight), (request) => request.fx.watch == path && request.fx.tree != true)
    if len(in_flight) == 0 => session else => {
        for request in in_flight { let _ = chan.send(session.inbox, { src: "fx", answer: { id: request.id, kind: "line", line: path } }) }
        settle(session)
    }
}

/// The tree under `root` changed (as a `watch_tree` subscription hears
/// it): `events` a list of `#{ path, kind, dir }` (or `(path, kind)`
/// pairs; `dir` false unless said), `rescan` the folders to read again.
/// No watch of that folder: nothing happens.
share fn tree_changed(session, root, events, rescan = []) = {
    let in_flight = filter(map_values(session.rt.inflight), (request) => request.fx.watch == root && request.fx.tree == true)
    if len(in_flight) == 0 => session else => {
        let event_records = map(events, (event) => if typeof(event) == "Tuple" => { path: event[0], kind: event[1], dir: if len(event) > 2 => event[2] == true else => false } else => { path: event.path, kind: event.kind, dir: event.dir == true })
        let _ = chan.send(session.inbox, { src: "fx", answer: { id: first(in_flight).id, kind: "line", line: { root: root, events: event_records, rescan: rescan } } })
        settle(session)
    }
}

/// The watch of the tree under `root` is up (`ready`: the program may
/// stop polling what it covers). No watch of that folder: nothing.
share fn tree_ready(session, root) = {
    let in_flight = filter(map_values(session.rt.inflight), (request) => request.fx.watch == root && request.fx.tree == true)
    if len(in_flight) == 0 => session else => {
        let _ = chan.send(session.inbox, { src: "fx", answer: { id: first(in_flight).id, kind: "line", line: { root: root, events: [], rescan: [], ready: true } } })
        settle(session)
    }
}

/// The watch of the tree under `root` could not start: the program
/// hears `error` (and then polls). No watch of that folder: nothing.
share fn tree_watch_failed(session, root, error = "no fs.watch") = {
    let in_flight = filter(map_values(session.rt.inflight), (request) => request.fx.watch == root && request.fx.tree == true)
    if len(in_flight) == 0 => session else => {
        let _ = chan.send(session.inbox, { src: "fx", answer: { id: first(in_flight).id, kind: "line", line: { root: root, events: [], rescan: [], error: error } } })
        settle(session)
    }
}

/// Whether the stream `tag` is running.
share fn stream_running(session, tag) = running_stream_request(session, tag) != ()

/// Everything written to the stream `tag` so far (`write_stream`), in
/// order.
share fn stream_writes(session, tag) = map(filter(performed(session), (effect) => effect.fx == "write_stream" && show(effect.tag) == show(tag)), (effect) => effect.text)

/// The tags of the effects in flight, oldest first.
share fn effects_in_flight(session) = {
    let in_flight = map_values(session.rt.inflight)
    map(sort(map(in_flight, (request) => request.id)), (id) => filter(in_flight, (request) => request.id == id)[0].tag)
}

/// `message` handed to the program as an effect's `send` would hand it
/// (a tag, or `msg(tag, arg)`): its update run, its effects done (or
/// answered), the session settled — what a program's own message does,
/// where a test has no node or command that sends it.
share fn post(session, message) = {
    let normalized = message_of(message)
    let runtime = run_message_queue(map_set(session.rt, "queue", (session.rt.queue ?? []) + [map_set(normalized, "at", normalized.at ?? session.now)]))
    settle(flush_session_turn(map_set(session, "rt", render_runtime_frame(runtime))))
}

/// Click at `(x, y)` in the first window (logical pixels).
share fn click_at(session, x, y) = {
    let window_handle = session_window_handle(session, ())
    gui.input(window_handle, { kind: "modifiers" })
    gui.input(window_handle, { kind: "pointer", action: "down", x: x, y: y })
    gui.input(window_handle, { kind: "pointer", action: "up", x: x, y: y })
    // the window clicked is the one keys go to next, as `click`'s is
    settle(map_set(session, "front", first_window_key(session)))
}

/// Scroll the node with `key` by `delta_y` pixels (a wheel over its middle;
/// positive scrolls down).
share fn scroll_by(session, key, delta_y) = {
    let hit = locate_node_placement(session, key)
    if hit == () => { assert(false, "loom.test: no node \"" + show(key) + "\" to scroll"); return session }
    let (wkey, placed) = hit
    let window_handle = session_window_handle(session, wkey)
    let (x, y, placed_width, placed_height) = placed.abs
    gui.input(window_handle, { kind: "pointer", action: "move", x: x + placed_width / 2.0, y: y + placed_height / 2.0 })
    gui.input(window_handle, { kind: "wheel", dx: 0, dy: 0 - delta_y })
    settle(session)
}

/// A wheel turn of `delta_y` pixels (positive scrolls down) with the pointer at
/// `(x, y)` in the first window.
share fn scroll_at(session, x, y, delta_y) = {
    let window_handle = session_window_handle(session, ())
    if window_handle != () => {
        gui.input(window_handle, { kind: "pointer", action: "move", x: x, y: y })
        gui.input(window_handle, { kind: "wheel", dx: 0, dy: 0 - delta_y })
    }
    settle(session)
}

/// A wheel (a trackpad's two fingers) of `(delta_x, delta_y)` pixels with the
/// pointer at `(x, y)` in the first window, as the engine says it:
/// positive moves the view up and left. `modifiers`: `#{ mod, shift, alt,
/// ctrl }` held (`mod` the platform's command key).
share fn wheel_at(session, x, y, delta_x, delta_y, modifiers = #{}) = {
    let window_handle = session_window_handle(session, ())
    if window_handle != () => {
        gui.input(window_handle, { kind: "pointer", action: "move", x: x, y: y })
        gui.input(window_handle, { kind: "wheel", dx: delta_x, dy: delta_y, mods: map_merge({ mod: false }, modifiers) })
    }
    settle(session)
}

/// A trackpad's pinch at `(x, y)` in the first window: `delta` the change
/// of magnification (positive zooms in).
share fn pinch_at(session, x, y, delta) = {
    let window_handle = session_window_handle(session, ())
    if window_handle != () => {
        gui.input(window_handle, { kind: "pointer", action: "move", x: x, y: y })
        gui.input(window_handle, { kind: "pinch", delta: delta, phase: "move" })
    }
    settle(session)
}

/// The pointer's `action` (`"down"`, `"move"`, `"up"`) at `(x, y)` in the
/// first window: a press, a drag, and a release on a canvas, step by step.
share fn pointer_at(session, action, x, y, button = ()) = {
    let window_handle = session_window_handle(session, ())
    // a press holds no modifiers a chord before left down
    if window_handle != () && action == "down" => { gui.input(window_handle, { kind: "modifiers" }) }
    if window_handle != () => { gui.input(window_handle, if button == () => { kind: "pointer", action: action, x: x, y: y } else => { kind: "pointer", action: action, x: x, y: y, button: button }) }
    settle(session)
}

/// The engine keys of the rows laid out for list or table `key`, in order.
share fn rows_shown(session, key) = {
    let hit = locate_node_placement(session, key)
    if hit == () => [] else => {
        let frame = window_frame(session.rt, hit[HIT_WINDOW_KEY])
        // a row of nodes names its list beside its own node
        map(filter(frame.nodes, (entry) => entry.row != () && (key_of(entry.node) == key || key_of(entry.list) == key)), (entry) => entry.row)
    }
}

/// Resize the first window.
share fn resize(session, width, height) = if is_terminal_session(session) => session_with_heddle_driver(session, h_resize(session.h, max(1, to_int(width / CELL_WIDTH_PIXELS)), max(1, to_int(height / CELL_HEIGHT_PIXELS)))) else => send_key_window_input(session, { kind: "resize", width: width, height: height })

/// Resize the first window and set its scale factor at once.
share fn resize_scaled(session, width, height, factor) = send_key_window_input(session, { kind: "resize", width: width, height: height, scale: factor })

// A new frame of the runtime `rt`, sent to the windows.
fn session_with_new_frame(session, runtime) = settle(flush_session_turn(map_set(session, "rt", render_runtime_frame(map_set(runtime, "dirty", true)))))

/// The session showing model `new_model` instead: the same windows, focus, and
/// scroll. A sweep's way to visit a state without the input to reach it.
share fn set_model(session, new_model) = session_with_new_frame(session, map_set(session.rt, "model", new_model))

/// The session in another theme: `tokens` over the program's. Every
/// window is laid out afresh.
share fn retheme(session, tokens) = {
    let runtime = session.rt
    let program = runtime.program
    let own = program.theme
    let fresh_windows = fold(entries(runtime.windows), #{}, (windows_so_far, key_and_window) => map_set(windows_so_far, key_and_window[0], map_set(key_and_window[1], "memo", #{})))
    session_with_new_frame(session, #{ ...runtime, "program": map_set(program, "theme", theme_merged(own, tokens)), "windows": fresh_windows })
}

/// The system's settings changing as a platform reports them: `context` has
/// any of `dark`, `contrast`, `reduce_motion`, `reduce_transparency`,
/// `accent` (`"#rrggbb"`, or `()`) — an `appearance` event through every
/// window, as a real one hears it the moment the person changes them —
/// and `text`, the text size (as `mod+=` sets it, from 0.85 to 2).
share fn set_context(session, context) = {
    let window_handle = session_window_handle(session, ())
    let current = session.rt.ctx
    let look = map_merge(current, context)
    let changed = filter(APPEARANCE_SETTINGS, (setting) => map_get(look, setting) != map_get(current, setting))
    let next_session = if window_handle != () && len(changed) > 0 => {
        let appearance_event = { kind: "appearance", dark: look.dark, contrast: look.contrast, reduce_motion: look.reduce_motion,
                    reduce_transparency: look.reduce_transparency == true, accent: look.accent }
        for window_key in runtime_window_keys(session.rt) { gui.input(session_window_handle(session, window_key), appearance_event) }
        settle(session)
    } else => session
    if context.text == () || context.text == next_session.rt.ctx.text => next_session
    else => session_with_new_frame(next_session, set_runtime_context(next_session.rt, { text: context.text }))
}

/// The system's settings the session runs in now.
share fn context_of(session) = session.rt.ctx

/// The box `(x, y, w, h)` of the node with `key` in its window, logical
/// pixels, as laid out (before scrolling); `()` when it is not shown.
share fn bounds(session, key) = {
    let placed = find(session, key)
    placed.abs
}

/// The engine's node for `key`: its role, text, name, `bounds` (after
/// scrolling), and `visible` (what of it shows), or `()`.
share fn node(session, key) = {
    let hit = locate_node_placement(session, key)
    if hit == () => () else => gui.read(session_window_handle(session, hit[HIT_WINDOW_KEY]), "node", hit[HIT_PLACEMENT].gkey)
}

/// The first node in any window with engine role `role` whose name (or
/// text) is `name`, as a screen reader would find it; or `()`.
share fn find_role(session, role, name) = {
    let mut found = ()
    for wkey in runtime_window_keys(session.rt) {
        let frame = window_frame(session.rt, wkey)
        if found == () && frame != () => {
            for placed in frame.nodes {
                let operation = placed.op
                let said = operation.name ?? operation.text
                if found == () && operation.role == role && said == name => { found = placed }
            }
        }
    }
    found
}

/// The menu bar the program declares now: `[#{ title, items }]`.
share fn menus(session) = session.rt.menu_sent ?? []

/// The model now.
share fn model(session) = if is_terminal_session(session) => app_model(h_model(session.h)) else => session.rt.model

/// The keys of the windows open, in view order.
share fn windows(session) = if is_terminal_session(session) => terminal_window_keys(session.program, model(session)) else => runtime_window_keys(session.rt)

/// The engine key focused in the first window, or `()`.
share fn focused(session) = {
    if is_terminal_session(session) => return h_focused(session.h)
    let window_handle = session_window_handle(session, ())
    if window_handle == () => () else => gui.read(window_handle, "focus")
}

/// What a node shows: a field's value, else its text.
share fn text_of(session, key) = {
    if is_terminal_session(session) => {
        let heddle_node = h_node(session.h, key)
        return if heddle_node == () => () else if heddle_node.props.state != () => heddle_node.props.state.value
            else => heddle_node.props.content ?? heddle_node.props.label
    }
    let placed = find(session, key)
    if placed == () => return ()
    let window_handle = session_window_handle(session, ())
    let value = gui.read(window_handle, "value", placed.gkey)
    let shown = value ?? placed.op.text
    if shown != () || placed.op.role != "group" => return shown
    // a group of texts (the kit's words and numbers): their texts in order,
    // a space where the words left room
    let hit = locate_node_placement(session, key)
    let frame = window_frame(session.rt, hit[HIT_WINDOW_KEY])
    let prefix = placed.gkey + ":"
    let parts = filter(frame.nodes, (part) => str.starts_with(show(part.gkey), prefix) && (part.op.text != () || part.op.role == "group"))
    if len(parts) == 0 => return ()
    join(map(parts, (part) => part.op.text ?? (if part.abs[BOX_WIDTH] > 0.0 && part.abs[BOX_WIDTH] <= WORD_GAP_WIDTH_MAX => " " else => "")), "")
}

/// A field's selection `(anchor, focus)` in characters, as the engine
/// has it, or `()`.
share fn selection_of(session, key) = {
    let placed = find(session, key)
    if placed == () => () else => gui.read(session_window_handle(session, ()), "selection", placed.gkey)
}

/// Where the first window drew its caret, `(x, y, w, h)` in logical
/// pixels, or `()` when none shows.
share fn caret_at(session) = gui.read(session_window_handle(session, ()), "caret")

/// Where the input method's candidate window goes in the first window:
/// `(x, y, w, h)` in the platform's logical pixels, or `()` (no field).
share fn input_method_area(session) = gui.read(session_window_handle(session, ()), "ime")

/// The first window's pixels as a PNG.
share fn pixels(session) = gui.read(session_window_handle(session, ()), "pixels")

/// The first window's accessibility tree.
share fn a11y(session) = gui.read(session_window_handle(session, ()), "a11y")

/// The first window's accessibility tree as text: one line a node,
/// indented by depth — its role, its name in quotes, its value, and its
/// states. What a screen reader is given, as a test can pin it.
share fn tree_text(session) = {
    let lines = map(a11y(session), (entry) => {
        let pad = str.repeat("  ", entry.depth)
        let name = if entry.name == () => "" else => " \"" + entry.name + "\""
        let value = if entry.value == () || entry.value == "" => "" else => " = " + entry.value
        let states = filter([
            if entry.focused => "focused" else => (),
            if entry.disabled => "disabled" else => (),
            if entry.checked == true => "checked" else => (),
            if entry.selected == true => "selected" else => ()
        ], (x) => x != ())
        pad + entry.role + name + value + (if len(states) == 0 => "" else => " [" + join(states, ", ") + "]")
    })
    // Groups with nothing to say are layout, not meaning: left out.
    join(filter(lines, (line) => str.trim(line) != "GenericContainer"), "\n")
}

/// What the first window's last layout found wrong: text cut short, a
/// picture that says nothing. A view a test passes should answer `[]`.
share fn problems(session) = {
    let frame = window_frame(session.rt, first_window_key(session))
    if frame == () => [] else => frame.problems ?? []
}

fn is_snapshot_update_requested() = {
    let is_set = (variable) => match os.get_env(variable) { Ok(value) => value != "" && value != "0", Err(error) => false }
    is_set("LOOM_UPDATE_SNAPSHOTS") || is_set("OLANG_UPDATE_SNAPSHOTS")
}

/// A pixel snapshot: the first window drawn by the software renderer,
/// against `__snapshots__/<name>.png` beside the test. Text is drawn from
/// the bundled fonts (lib/fonts.ol) by the same rasterizer everywhere, so
/// one image holds on every platform. The first run writes it; after, a
/// difference past `options` (`threshold`, `ratio`: gui.compare's) fails the
/// test and writes `<name>.actual.png` and a `.diff.png` marking what
/// changed. LOOM_UPDATE_SNAPSHOTS=1 accepts the new pixels.
/// `options.window`: another window's key (a settings window) to draw.
share fn snapshot(session, name, options = #{}) = {
    let png = if options.window == () => pixels(session) else => gui.read(session_window_handle(session, options.window), "pixels")
    let dir = testing.snapshot_dir()
    let base = fs.join(dir, name)
    let path = base + ".png"
    if !fs.exists(path) || is_snapshot_update_requested() => {
        let _d = fs.create_dir_all(dir)
        let _w = fs.write_bytes(path, png)
        return session
    }
    let comparison = gui.compare(unwrap(fs.read_bytes(path)), png, options)
    if comparison.same => {
        for stale in [base + SNAPSHOT_ACTUAL_SUFFIX, base + SNAPSHOT_DIFF_SUFFIX] { if fs.exists(stale) => { let _r = fs.remove_file(stale) } }
    } else => {
        let _a = fs.write_bytes(base + SNAPSHOT_ACTUAL_SUFFIX, png)
        if comparison.diff != () => { let _f = fs.write_bytes(base + SNAPSHOT_DIFF_SUFFIX, comparison.diff) }
        let how = if comparison.sizes != () => "the size changed (" + comparison.sizes + ")"
            else => to_string(comparison.differing) + " of " + to_string(comparison.total) + " pixels differ (worst " + to_string(comparison.worst) + ")"
        // said to a runner that shows it (olang test --format json)
        // a map: olang 1.0.0-rc.9's `testing.snapshot_failed` reads a record's
        // facts as one line of text, so a runner got no paths (the OL issue
        // "testing.snapshot_failed reads only a map")
        // allow: rule_record_as_map
        let _said = testing.snapshot_failed(#{ "name": name, "baseline": path, "actual": base + SNAPSHOT_ACTUAL_SUFFIX, "diff": if comparison.diff != () => base + SNAPSHOT_DIFF_SUFFIX else => (),
                                               "differing": comparison.differing, "total": comparison.total, "worst": comparison.worst, "sizes": comparison.sizes })
        assert(false, "loom.test: the snapshot \"" + name + "\" changed: " + how + "; see " + base + ".actual.png and .diff.png, or set LOOM_UPDATE_SNAPSHOTS=1 to accept it")
    }
    session
}

/// Pin the first window's accessibility tree under `__snapshots__/` as
/// `name` (written the first run, compared after; OLANG_UPDATE_SNAPSHOTS=1
/// refreshes).
share fn tree_snapshot(session, name) = testing.snapshot(name, tree_text(session))

/// Why the program was refused at boot, or `()`.
share fn refused(session) = session.rt.refused

/// Every effect the program asked for, in order.
share fn performed(session) = if is_terminal_session(session) => h_performed(session.h) else => session.asked

/// The quit code, or `()` while the program runs.
share fn quit_code(session) = if is_terminal_session(session) => h_exit_code(session.h) else => session.rt.quit

// ── the terminal face ────────────────────────────────────────────────

fn is_terminal_session(session) = is_map_or_record(session) && session.face == "terminal"

fn session_with_heddle_driver(session, heddle_session) = map_set(session, "h", heddle_session)

/// The face a session drives: `"window"` or `"terminal"`.
share fn face_of(session) = if is_terminal_session(session) => "terminal" else => "window"

/// The terminal as it shows now (a terminal session).
share fn screen(session) = if is_terminal_session(session) => h_screen_text(session.h) else => { refuse("loom.test: screen() reads a terminal session; this one is a window's"); "" }

/// Run `run_on_face(session)` against every face `program` declares, each driven
/// with `options`: a test written with the semantic readers (`press`,
/// `type_text`, `click`, `model`, `text_of`, `focused`, `windows`) holds
/// in a window and in the terminal alike. Answers the faces run.
share fn drive_each(program, options, run_on_face) = {
    let faces = program.faces ?? ["window"]
    for face in faces { run_on_face(drive(program, map_set(options, "face", face))) }
    faces
}

/// A view drawn headless to a picture, at its natural size: `node` (a
/// view node, not a window) laid out within `options.width` logical pixels
/// (default 640) and at most `options.max_height` (1600) high, in the theme
/// `options.dark` and `options.contrast` ask for, at `options.scale` (2.0) — the
/// way an editor shows a view a REPL evaluated (`olang repl --serve`'s
/// `render`). Answers `#{ png, width, height }` (logical pixels; the
/// picture is `scale` times that).
share fn render_view(node, options = #{}) = {
    let width = to_float(options.width ?? RENDER_VIEW_WIDTH)
    let max_height = to_float(options.max_height ?? RENDER_VIEW_HEIGHT_MAX)
    let scale = to_float(options.scale ?? RENDER_VIEW_SCALE)
    let pad = to_float(options.pad ?? RENDER_VIEW_PAD)
    let box = column({ key: "loom:render:box", width: "fit", height: "fit" }, [node])
    let page = column({ key: "loom:render:page", pad: pad, align: "start", width: "fill", height: "fill", style: { bg: "bg" } }, [box])
    let program = { name: "render", init: (args) => (#{}, []), update: (state, message) => (state, []),
                     view: (state) => window("loom:render", { title: "", size: (to_int(width), to_int(max_height)) }, page) }
    let start_session = drive(program, { size: (to_int(width), to_int(max_height)),
                               context: { dark: options.dark == true, contrast: options.contrast == true } })
    let box_bounds = bounds(start_session, "loom:render:box")
    let fitted_width = if box_bounds == () => width else => min(width, math.ceil(box_bounds[BOX_WIDTH] + 2.0 * pad))
    let fitted_height = if box_bounds == () => max_height else => min(max_height, math.ceil(box_bounds[BOX_HEIGHT] + 2.0 * pad))
    let next_session = settle(resize_scaled(start_session, fitted_width, fitted_height, scale))
    { png: pixels(next_session), width: fitted_width, height: fitted_height }
}

