//! run — the real loop: windows through `gui`, effects through the
//! performer, one turn per batch of the inbox.
//!
//! A relay task carries `gui.events()` into the inbox (the performer's
//! answers arrive there too); the loop waits on the inbox until the next
//! timer, takes everything waiting as one batch, runs a turn, and does
//! what the turn asked: open and close windows, apply their patches, set
//! the macOS menu bar, perform and cancel effects.

use lib.engine { new_runtime, boot_runtime, run_runtime_turn, drain_runtime_outputs, next_due_time, window_frame, scroll_caret_into_sight, is_focused_field_partly_hidden, render_runtime_frame }
use lib.view { key_of }
use lib.perform { perform, cancel_request, perform_direct, write_stream_to, resize_stream_to, routed_performer, performer_added_kinds, performer_takes_effect }
use lib.record { record_open, record_turn, record_end }
use lib.terminal { run_terminal }
use lib.fonts { register_fonts }
use lib.watch { runtime_with_timed_program, new_watch_state, begin_watched_turn, finish_watched_turn }
use lib.inspector { INSPECTOR_ON, set_inspector_window_handles, keep_window_engine_handles, note_window_pointer }
use lib.commands { use_standard_edit }
use lib.debug { is_map_or_record, has_debug_flag }

fn loop_clock_ms() = to_int(time.monotonic())

// The turns timed while a program asks (`frame_times_on`): `()` off, else
// the last FRAME_TIMES_KEPT `[at, turn_ms, apply_ms]` — the turn (the
// program's update, its view, the layout and the patch) and the engine's
// apply. Off, a turn pays one read of this cell.
let FRAME_TIMES_CELL = cell(())
let FRAME_TIMES_KEPT = 600

// The most the loop takes from the inbox as one batch.
let INBOX_BATCH_LIMIT = 5000
// How often the menu bar is set again, each time without the keys the
// platform refused.
let MENU_BAR_TRIES = 24
// The frames a caret is followed for after one turn.
let CARET_FOLLOW_FRAMES = 3
// An idle loop wakes this often at most (SPEC §14).
let IDLE_WAKE_MS = 1000

// What `run` answers or exits with.
let EXIT_FAILED = 1            // a window not opened, no `gui`, no display
let EXIT_REFUSED = 2           // the program refused at boot
let EXIT_SCRIPT_FAILED = 3     // a script's condition not met
let EXIT_STOPPED_BY_ERROR = 70 // the program raised

// A program's faces, and the arguments that ask for each.
let FACE_WINDOW = "window"
let FACE_TERMINAL = "terminal"
let WINDOW_FLAG = "--window"
let TERMINAL_FLAG = "--terminal"

// A node's box as `scrolled_node_box` answers it: `(x, y, w, h, seen)`.
let BOX_X = 0
let BOX_Y = 1
let BOX_WIDTH = 2
let BOX_HEIGHT = 3
let BOX_SEEN = 4

// A script's defaults: an input item's `wait`, an `until` item's
// `timeout` and how often it is checked between turns.
let SCRIPT_WAIT_MS = 30
let SCRIPT_UNTIL_TIMEOUT_MS = 30000
let SCRIPT_UNTIL_CHECK_MS = 50
// A `scroll_to` item: the wheels it may send, how near `top` is there,
// and the least a wheel moves a region not at its end.
let SCRIPT_SCROLL_TRIES = 12
let SCRIPT_SCROLL_NEAR = 2.0
let SCRIPT_SCROLL_STUCK = 1.0
// The most parents walked from a node to its window.
let NODE_PARENT_HOPS = 128

/// Time the real loop's turns from now (`true`), or stop (`false`, what
/// was kept forgotten). A program that draws its own performance reads them with `frame_times`. Main
/// thread only (a cell): from an arm, never from a task.
share fn frame_times_on(on) = {
    let was = cell.get(FRAME_TIMES_CELL)
    cell.set(FRAME_TIMES_CELL, if on => (was ?? []) else => ())
    on
}

/// The turns timed since `frame_times_on(true)`, oldest first: `[at,
/// turn_ms, apply_ms]` each (`at` the loop's clock in ms), at most the
/// last 600; `()` while off. Headless runs (tests) have none: the driver
/// is not the real loop.
share fn frame_times() = cell.get(FRAME_TIMES_CELL)

// The loop's own state, handed over once when a program asks
// (`loop_peek_ask`): `()` none asked, `"ask"` asked, else what the loop
// held after the turn that asked. Kept only until taken: a second
// reference to the runtime's state would make every turn after copy what
// it extends in place.
let LOOP_PEEK_CELL = cell(())
let LOOP_PEEK_ASKED = "ask"

/// Ask the real loop for its own state after this turn: the runtime
/// (`rt`: windows, their laid-out frames and memos, the model), the
/// watchdog's ring of turns (`ring`) and the effects in flight (`io`),
/// for a program measuring where its memory is. Main thread only: from an arm.
share fn loop_peek_ask() = { cell.set(LOOP_PEEK_CELL, LOOP_PEEK_ASKED); () }

/// What the loop handed over since `loop_peek_ask` (`#{ rt, ring, io }`),
/// or `()`: not asked, not a turn of the real loop since (headless runs
/// have none). Taking it lets it go. Main thread only.
share fn loop_peek_take() = {
    let held = cell.take(LOOP_PEEK_CELL)
    if is_map_or_record(held) => held else => ()
}

// Carry the engine's events into the inbox until `stop` says to: the
// engine's channel is the process's, and a relay left reading it would
// take the events of whatever ran next. It blocks (an idle program wakes
// for nothing); `gui.wake()` is what tells it to look at `stop`. Reads no
// cell.
fn relay_engine_events(events, inbox, stop) = {
    let mut going = true
    while going {
        match chan.recv(events) {
            Ok(event) => {
                if event.kind == "wake" => { if match chan.try_recv(stop) { Ok(v) => v != (), Err(e) => false } => { going = false } }
                else => { let _ = chan.send(inbox, { src: "gui", event: event }) }
            },
            Err(e) => { going = false }
        }
    }
    ()
}

fn take_inbox_batch(inbox, first) = {
    let mut items = [first]
    let mut going = true
    while going && len(items) < INBOX_BATCH_LIMIT {
        match chan.try_recv(inbox) {
            Ok(()) => { going = false },
            Ok(v) => { items = items + [v] },
            Err(e) => { going = false }
        }
    }
    items
}

/// The state the loop keeps beside the runtime: the engine's handle of
/// each window by key, the key of each engine window id, the effects in
/// flight.
fn new_loop_io(log = ()) = { handles: #{}, keys: #{}, fx: #{}, errors: [], log: log }

// A line said where a person sees it: the output, and the run's log
// (`log`, a file a program names: an application's output goes nowhere),
// each line stamped there.
fn say_to_output_and_log(log, line) = {
    println(line)
    if log != () => {
        let _w = attempt(() => fs.append_file(log, show(dates.stamp()) + " " + line + "\n"))
    }
}

// The window options each needs the engine to say it can (`gui.platform()`).
let WINDOW_OPTION_CAPABILITIES = { tabbing: "window_tabs", tab_of: "window_tabs", at: "window_position", titlebar: "window_titlebar" }

/// A window's options as an engine with these capabilities (`gui.platform()`)
/// takes them: one it may not know left out, so a newer Loom opens its
/// windows on an older olang (without tabs).
share fn window_options_for_engine(window_options, capabilities) = fold(map_keys(WINDOW_OPTION_CAPABILITIES), window_options, (kept, option) => if map_get(kept, option) != () && map_get(capabilities, map_get(WINDOW_OPTION_CAPABILITIES, option)) != true => map_remove(kept, option) else => kept)

/// Open a window through `gui`: the real thing, or headless when
/// `headless` is a size (or `"window"`: at the size the window asks). A
/// headless window says its size as it opens (a `resize` event), as
/// `gui.open`'s does at once: the program hears `loom.resize` on one path.
share fn open_window(io, window_key, window_options, headless) = {
    // what this engine cannot take is left out (an older olang refuses an
    // option it does not know: the window opens without it)
    let engine_options = window_options_for_engine(window_options, gui.platform())
    // a window joining another's tabs names it by its key: the engine's id
    let host = if engine_options.tab_of == () => () else => map_get(io.handles, show(engine_options.tab_of))
    let open_options = if engine_options.tab_of == () => engine_options else if host == () => map_remove(engine_options, "tab_of") else => map_set(engine_options, "tab_of", host.id)
    let opened = if headless != () => Ok(gui.headless(if headless == "window" => open_options else => map_set(open_options, "size", headless))) else => gui.open(open_options)
    match opened {
        Ok(window) => {
            if headless != () => {
                let window_size = gui.read(window, "size")
                gui.input(window, { kind: "resize", width: window_size[0], height: window_size[1] })
            }
            #{ ...io, "handles": map_set(io.handles, window_key, window), "keys": map_set(io.keys, to_string(window.id), window_key) }
        },
        Err(reason) => map_set(io, "errors", io.errors + ["window \"" + window_key + "\": " + reason])
    }
}

/// How a node's context menu shows on an engine with these capabilities
/// (`gui.platform()`): the platform's own (`"native"`), Loom's drawn
/// action menu on an older engine (`"drawn"`), or kept as state when the
/// windows are headless (`"state"`).
share fn context_menu_mode(capabilities, headless) = if headless != () => "state" else if capabilities.context_menu == true => "native" else => "drawn"

/// How the menu bar shows on an engine with these capabilities
/// (`gui.platform()`): `"off"` where the platform has its own
/// (`native_menu`: `gui.menu` sets it) and in headless windows, `"drawn"`
/// elsewhere (Linux, Windows): Loom's own bar in each window
/// (lib/menubar.ol). `LOOM_DEBUG=menubar` draws it on any platform, to
/// see it on a Mac.
share fn menu_bar_mode(capabilities, headless) = if headless != () => "off" else if has_debug_flag("menubar") => "drawn" else if capabilities.native_menu == true => "off" else => "drawn"

// A context menu's items without their keys (and their submenus').
// The menu bar set. Keys the platform cannot spell on a menu item (a
// chord a person bound in their keys file: ⌘ä, ⌘→) are left off the items
// that have them, each said once — the key still reaches the window — and
// a menu the platform refuses whole is said, never the program ended.
fn set_menu_bar(menu, log) = {
    let mut menu_now = menu
    let mut tries = 0
    let mut done = false
    while !done && tries < MENU_BAR_TRIES {
        tries = tries + 1
        match attempt(() => gui.menu(menu_now)) {
            Ok(_) => { done = true },
            Err(reason) => {
                let refused_keys = menu_error_keys(show(reason))
                if refused_keys == () => {
                    say_to_output_and_log(log, "loom: the menu bar was not set: " + show(reason))
                    done = true
                } else => {
                    say_to_output_and_log(log, "loom: the menu cannot show the keys \"" + refused_keys + "\" (they still work in the window)")
                    menu_now = map(menu_now, (one_menu) => if !is_map_or_record(one_menu) || one_menu.items == () => one_menu else => map_set(one_menu, "items", menu_items_without_chord(one_menu.items, refused_keys)))
                }
            }
        }
    }
}

// The keys a menu error names (`keys "mod+ä": …`), or `()`.
fn menu_error_keys(message) = {
    let start = str.index_of(message, "keys \"")
    if start == () => return ()
    let rest = str.substring(message, start + 6, str.length(message))
    let end = str.index_of(rest, "\":")
    if end == () => () else => str.substring(rest, 0, end)
}

fn menu_items_without_chord(items, chord) = map(items, (item) => if !is_map_or_record(item) => item else => {
    let kept = if item.keys == chord => map_remove(item, "keys") else => item
    if kept.submenu == () => kept else => map_set(kept, "submenu", menu_items_without_chord(kept.submenu, chord))
})

fn menu_items_without_any_keys(items) = map(items, (item) => if !is_map_or_record(item) => item else => {
    let kept = map_remove(item, "keys")
    if kept.submenu == () => kept else => map_set(kept, "submenu", menu_items_without_any_keys(kept.submenu))
})

fn perform_window_operation(io, effect) = {
    let handle = map_get(io.handles, show(effect.key))
    if handle != () && effect.op == "raise" => { gui.set(handle, { focus: true }) }
    // the window's tab bar (macOS): next, previous, merge, detach, bar
    if handle != () && effect.op == "tab" && gui.platform().window_tabs == true => { gui.set(handle, { tab: show(effect.tab) }) }
    // full screen, in or out (macOS)
    if handle != () && effect.op == "fullscreen" => { gui.set(handle, { fullscreen: "toggle" }) }
    ()
}

/// Do what a drained turn asks: windows, patches, the menu, effects.
/// `headless` is `()` for real windows, or the size of headless ones
/// (`"window"`: each at the size it asks).
/// `performer` performs a request (`perform`, or a test's stub).
share fn flush_drained_turn(io_before, drained, inbox, headless, performer) = {
    let mut io = io_before
    for (window_key, opts) in drained.opens {
        io = open_window(io, window_key, opts, headless)
        // a headless window has no system to read: it takes the settings
        // the session runs in (its pictures stand still under reduced
        // motion)
        let handle = map_get(io.handles, window_key)
        let settings = drained.ctx
        if headless != () && handle != () && settings != () => {
            gui.input(handle, { kind: "appearance", dark: settings.dark == true, contrast: settings.contrast == true, reduce_motion: settings.reduce_motion == true,
                            reduce_transparency: settings.reduce_transparency == true, accent: settings.accent })
        }
    }
    for (window_key, patch) in drained.patches {
        let handle = map_get(io.handles, window_key)
        if handle != () => {
            match gui.apply(handle, patch) {
                Ok(v) => (),
                Err(reason) => { io = map_set(io, "errors", io.errors + ["window \"" + window_key + "\": " + reason]) }
            }
        }
    }
    for window_key in drained.closes {
        let handle = map_get(io.handles, window_key)
        if handle != () => {
            gui.close(handle)
            io = io |> map_set("handles", map_remove(io.handles, window_key)) |> map_set("keys", map_remove(io.keys, to_string(handle.id)))
        }
    }
    // the text size: each window lays out in larger units
    for (window_key, zoom) in drained.zooms ?? [] {
        let handle = map_get(io.handles, window_key)
        if handle != () => { gui.set(handle, { zoom: zoom }) }
    }
    // the appearance the program chose: the title bar and the platform's
    // own controls in it too
    // a window's title, and its document's unsaved edits (the close button's dot)
    for (window_key, said) in drained.sets ?? [] {
        let handle = map_get(io.handles, window_key)
        if handle != () => { gui.set(handle, said) }
    }
    for (window_key, appearance) in drained.looks ?? [] {
        let handle = map_get(io.handles, window_key)
        if handle != () => { gui.set(handle, { appearance: appearance }) }
    }
    let menu = drained.menu
    if menu != () && headless == () => { set_menu_bar(menu, io.log) }
    // a node's context menu, the platform's own: what it chose comes back
    // as a `context` event (one it could not show, as dismissed)
    for asked_menu in drained.context_menus ?? [] {
        let (window_key, items, x, y) = asked_menu
        let handle = map_get(io.handles, window_key)
        if handle != () && headless == () => {
            let at = { x: x, y: y }
            let shown = match attempt(() => gui.context_menu(handle, items, at)) {
                Ok(v) => v == true,
                // keys this engine cannot spell: the menu without them
                Err(e) => match attempt(() => gui.context_menu(handle, menu_items_without_any_keys(items), at)) { Ok(v) => v == true, Err(e2) => false }
            }
            if !shown => { let _ = chan.send(inbox, { src: "gui", event: { kind: "context", window: handle.id, id: () } }) }
        }
    }
    // a spelling's menu chosen: a guess replaces the word in its field
    // (one edit its undo takes back); Learn and Ignore go to the
    // platform's speller — only a real window's (a test's are recorded)
    for spelling in drained.spells ?? [] {
        let handle = map_get(io.handles, spelling.window)
        if handle != () && spelling.op == "fix" => { let _r = attempt(() => gui.replace_text(handle, spelling.key, { from: spelling.from, to: spelling.to, text: spelling.text })) }
        else if handle != () && headless == () && (spelling.op == "learn" || spelling.op == "ignore") => { let _r = attempt(() => gui.spell(spelling.op, spelling.word)) }
    }
    // a key the drawn menu bar's Edit rows press (Undo, Copy, Paste…): given
    // to its window as the key itself would be
    for input in drained.inputs ?? [] {
        let handle = map_get(io.handles, input.window)
        if handle != () => { let _sent = attempt(() => gui.input(handle, input.event)) }
    }
    // what the layout found wrong is said, once each, where a person sees it
    if headless == () => { for problem in drained.problems ?? [] { say_to_output_and_log(io.log, "loom: " + problem) } }
    // the app's performer (`performer` in lib/perform.ol) takes the kinds
    // it claims; the rest go to Loom's own, whose workers start only
    // when it is handed one. `mine`: the requests the app took, while it
    // takes only some kinds
    let routed = routed_performer(performer)
    let mut handles = io.fx
    let mut mine = io.mine ?? #{}
    for id in drained.cancels {
        handles = cancel_loop_request(routed, mine, id, handles)
        mine = map_remove(mine, to_string(id))
    }
    // a request whose last answer came: its handle let go (a finished
    // command's process was kept for the session's life; a performer's
    // drop guard in it fires)
    for id in drained.ended ?? [] {
        handles = map_remove(handles, to_string(id))
        mine = map_remove(mine, to_string(id))
    }
    for request in drained.requests {
        if performer_takes_effect(routed, request.fx) => {
            let app_perform = routed.perform
            handles = app_perform(request, inbox, handles)
            if !routed.all => { mine = map_set(mine, to_string(request.id), true) }
        } else => { handles = perform(request, inbox, handles) }
    }
    // Headless windows are a test's: what would reach the world outside
    // (the clipboard, a browser, the file manager) is only recorded.
    for effect in drained.direct {
        match effect.fx {
            "window_op" => {
                perform_window_operation(io, effect)
                // a headless window raised is made key, as the platform makes
                // a real one: its `loom.front` follows
                let handle = map_get(io.handles, show(effect.key))
                if headless != () && handle != () && effect.op == "raise" => { gui.input(handle, { kind: "window_focus", on: true }) }
            }
            "write_stream" => { if is_request_of_app_performer(routed, mine, effect.id) => { let app_write = routed.write_stream; app_write(handles, effect) } else => write_stream_to(handles, effect) }
            "resize_stream" => { if is_request_of_app_performer(routed, mine, effect.id) => { let app_resize = routed.resize_stream; app_resize(handles, effect) } else => resize_stream_to(handles, effect) }
            _ if headless == () => perform_direct(effect)
            _ => ()
        }
    }
    io |> map_set("fx", handles) |> map_set("mine", mine)
}

// Whether the request `id` is the app's performer's.
fn is_request_of_app_performer(routed, mine, id) = routed.all || map_has_key(mine, to_string(id))

// The request `id` let go: by the performer that took it; its handle
// removed either way (a drop guard in it fires).
fn cancel_loop_request(routed, mine, id, handles) = {
    let remaining = if is_request_of_app_performer(routed, mine, id) => { let app_cancel = routed.cancel; app_cancel(id, handles) } else => cancel_request(id, handles)
    map_remove(remaining ?? handles, to_string(id))
}

/// The inbox items of a batch, `gui` events turned into input for the
/// window they came from.
share fn translate_engine_events(io, items) = map(items, (item) => {
    if item.src != "gui" => item else => {
        let event = item.event
        let window_id = event.window
        let keys = io.keys
        // a window's tabs said by the engine's ids: the program's keys
        let program_event = if event.kind != "tabs" => event else => map_set(event, "tabs", filter(map(event.tabs ?? [], (i) => map_get(keys, to_string(i))), (k) => k != ()))
        let window_key = if window_id == () => () else => map_get(keys, to_string(window_id))
        // where the pointer is in its window, for a program that reads it (`window_pointer`)
        if event.kind == "pointer" && event.x != () && window_key != () => { note_window_pointer(window_key, event.x, event.y, event.action) }
        { src: "input", event: program_event, window: window_key }
    }
})

/// After a frame the keyboard moved a field's text or caret in
/// (`caret_follow`): the caret as the engine drew it kept in sight in the
/// region around the field; the frame made again when that scrolled.
/// Answers `(runtime, drained)` — `drained` the scroll's frame to flush, or `()`.
share fn keep_caret_in_sight(io, runtime) = {
    let window_key = runtime.caret_follow
    if window_key == () => return (runtime, ())
    // a field wholly in sight keeps its own caret: nothing asked of the engine
    if !is_focused_field_partly_hidden(runtime, window_key) => return (map_set(runtime, "caret_follow", ()), ())
    let handle = map_get(io.handles, window_key)
    // where the focused field's caret is, drawn or not (the input method's
    // place: the caret's box, scrolled out of sight or not)
    // (the drawn caret read first: the engine lays the frame out, so the
    // box is the frame's, not the one before)
    let caret = if handle == () => () else => match attempt(() => { let _drawn = gui.read(handle, "caret"); gui.read(handle, "ime") }) { Ok(v) => v, Err(e) => () }
    // kept while it scrolls: the frame it makes is followed again (its
    // caret's box the new frame's), until the scroll stops moving
    let scrolled = scroll_caret_into_sight(map_set(runtime, "caret_follow", ()), window_key, caret)
    let following = if scrolled.dirty == true => map_set(scrolled, "caret_follow", window_key) else => scrolled
    if following.dirty != true => (following, ()) else => {
        let drained = drain_runtime_outputs(render_runtime_frame(following))
        (drained.rt, drained)
    }
}

/// Whether a batch's items moved what is on the screen with no patch of
/// the program's (the engine scrolls a region by the wheel itself, a
/// window resized): what is under a still pointer is asked again after
/// it. Answers from the program and every other input change the screen
/// only by a patch.
share fn has_screen_moving_input(items) = {
    let mut moved = false
    for item in items {
        let kind = if item.src == "gui" || item.src == "input" => item.event.kind else => ()
        if kind == "wheel" || kind == "scrolled" || kind == "pinch" || kind == "resize" => { moved = true }
    }
    moved
}

/// After a turn, on the one path the real loop and the test driver share:
/// what the drained turn `drained` asks done (`flush_drained_turn`), the caret kept in sight
/// (`keep_caret_in_sight`, and the frame that made flushed), and what is under
/// a still pointer asked again after a frame that patched the windows or
/// a turn whose input moved the screen itself (`moved`: `has_screen_moving_input`). Answers `(runtime, io, caret_drained)`, `caret_drained` the
/// caret's frames drained (the last, with every one's `asked`) or `()`.
share fn flush_after_turn(io_before, drained, inbox, headless, performer, moved) = {
    let mut io = flush_drained_turn(io_before, drained, inbox, headless, performer)
    // the caret followed until the frame drawn shows it (a field's caret
    // box is the frame's: one scrolled to may be drawn elsewhere, a long
    // line wrapped again), at most three frames
    let mut caret_runtime = drained.rt
    let mut caret_drained = ()
    let mut tries = 0
    while tries < CARET_FOLLOW_FRAMES {
        let (followed, scroll_drained) = keep_caret_in_sight(io, caret_runtime)
        caret_runtime = followed
        tries = if scroll_drained == () => CARET_FOLLOW_FRAMES else => tries + 1
        if scroll_drained != () => {
            io = flush_drained_turn(io, scroll_drained, inbox, headless, performer)
            // what each frame asked, kept (the last frame's drain, with them all)
            caret_drained = if caret_drained == () => scroll_drained else => map_set(scroll_drained, "asked", (caret_drained.asked ?? []) + (scroll_drained.asked ?? []))
        }
    }
    let caret_runtime = map_set(caret_runtime, "caret_follow", ())
    if len(drained.patches) > 0 || moved => { refresh_pointer_hover(io, caret_runtime) }
    (caret_runtime, io, caret_drained)
}

/// After a frame: what is under the pointer again. A frame that moved
/// things (a row drawn again, a region scrolled, a button gone) leaves the
/// pointer over something else though it never moved; the engine is asked
/// what is under it, and a move there is said when that differs from what
/// the last pointer event found, so hover (a row's controls, a help tag)
/// follows what is on the screen.
share fn refresh_pointer_hover(io, runtime) = {
    let seen = runtime.hover_target
    for (window_key, at) in entries(runtime.pointer_at ?? #{}) {
        let handle = map_get(io.handles, window_key)
        if handle != () && runtime.drag == () && runtime.dnd == () => {
            let hit = match attempt(() => gui.read(handle, "hit", at)) { Ok(v) => v, Err(e) => () }
            let was = if seen != () && seen[0] == window_key => seen[1] else => ()
            if show(hit) != show(was) => { gui.input(handle, { kind: "pointer", action: "move", x: at[0], y: at[1] }) }
        }
    }
    ()
}

// A script of input for the first window, played by the loop itself (on
// the main thread, between turns), as a person would:
//
// - an input item (`key`, `text`, `pointer`, …: a `gui.input` event) is
//   sent `wait` ms (default 30) after the item before it settled, and
//   settles when the loop has run the turn its events made and applied
//   that turn's patch — so the next item lands on the screen the last one
//   made, however slowly the machine runs (the engine routes input by
//   the scene it has: a key sent before the palette's patch went to the
//   editor);
// - `#{ "kind": "until", "until": (model) => Bool, "what": text,
//   "timeout": ms }` waits for the program's model to say something
//   (a child's answer, a file written, a task done), checked after every
//   turn and every 50 ms; not true within `timeout` (default 30000), the run ends with
//   code 3 and says what it waited for;
// - `#{ "kind": "end" }` ends the run there (code 0, or the program's);
// - an input item with `window` (a window's key) goes to that window of
//   the program's (one opened since: a tab, a window of its own);
// - any value of an input item may be a function of the model, asked as
//   the item is sent (a wheel's distance to a row the model places);
// - an input item with `at` (a node's key) instead of `x` and `y` lands
//   where that node shows as it is sent (its middle, after the scrolls
//   above it, or the fractions `ax`, `ay` of its box; `ox`, `oy` move it
//   from there), as a person aims at what is
//   on the screen; a node not laid out, or scrolled out of its region,
//   ends the run with code 3 (`nothing to press`);
// - `#{ "kind": "scroll_to", "at": key, "region": key, "top": px,
//   "guess": (model) => px }` wheels the region (over its left edge, `ox`
//   in) until the node sits `top` below the region's top: by where the
//   node is once it is laid out, by `guess` (the pixels still to go) while
//   it is not; twelve wheels at most;
// - a pointer item with `action: "click"` presses and releases at one
//   point, `clicks` times (2: a double click), as one item;
// - an `until` item with `shown` (a node's key) instead of `until` waits
//   for that node to show (laid out, inside its scroll regions), and with
//   `gone` for it not to.
//
// A settled input is known by a marker: a `menu` event the loop sends
// after the item's own, which comes back through the same stream after
// them and never reaches the program.
let SCRIPT_MARKER_PREFIX = "loom.script:"

fn new_loop_script(script) = { items: script, i: 0, since: loop_clock_ms(), pending: (), n: 0, failed: (), done: false }

// The script's next moment the loop must wake for (`()`: none, a marker
// or a turn is awaited).
fn loop_script_next_due_ms(script_state) = {
    if script_state == () || script_state.pending != () || script_state.done || script_state.failed != () => () else => {
        let items = script_state.items
        let index = script_state.i
        if index >= len(items) => () else => {
            let item = items[index]
            // checked after every turn, and every 50 ms between (a file
            // written, a process gone: no turn says so)
            if item.kind == "until" => min(script_state.since + (item.timeout ?? SCRIPT_UNTIL_TIMEOUT_MS), loop_clock_ms() + SCRIPT_UNTIL_CHECK_MS)
            else if item.kind == "end" => loop_clock_ms()
            else => script_state.since + (item.wait ?? SCRIPT_WAIT_MS)
        }
    }
}

// Advance the script as far as it can go now: send what is due, check
// what is awaited against the model.
// Where node `key` of the first window shows: `(x, y, w, h)` less the
// scrolls above it, or `()` when it is not laid out or a scroll region
// above it does not show it.
fn visible_node_box(runtime, key) = {
    let node_box = scrolled_node_box(runtime, key)
    if node_box == () || !node_box[BOX_SEEN] => () else => (node_box[BOX_X], node_box[BOX_Y], node_box[BOX_WIDTH], node_box[BOX_HEIGHT])
}

// Where node `key` of the first window is after the scrolls above it,
// shown or not: `(x, y, w, h, seen)`, `()` when it is not laid out.
fn scrolled_node_box(runtime, key) = {
    let window_key = first(runtime.order ?? [])
    let frame = if window_key == () => () else => window_frame(runtime, window_key)
    if frame == () => return ()
    let wanted = show(key)
    let mut nodes_by_key = #{}
    let mut hit = ()
    for node in frame.nodes {
        nodes_by_key = map_set(nodes_by_key, show(node.gkey), node)
        if hit == () && (show(node.gkey) == wanted || show(key_of(node.node)) == wanted) => { hit = node }
    }
    if hit == () => return ()
    let scrolls = runtime.scrolls ?? #{}
    let scrolls_across = runtime.scrolls_x ?? #{}
    // the regions above, nearest first
    let mut chain = []
    let mut parent_key = hit.parent
    let mut hops = 0
    while parent_key != () && hops < NODE_PARENT_HOPS {
        let node = map_get(nodes_by_key, show(parent_key))
        if node == () => { parent_key = () } else => {
            chain = chain + [node]
            parent_key = node.parent
            hops = hops + 1
        }
    }
    let offsets = map(chain, (node) => (to_float(map_get_or(scrolls_across, node.gkey, 0.0)), to_float(map_get_or(scrolls, node.gkey, 0.0))))
    let total_x = fold(offsets, 0.0, (total, offset) => total + offset[0])
    let total_y = fold(offsets, 0.0, (total, offset) => total + offset[1])
    let (x, y, width, height) = hit.abs
    let shown_x = x - total_x
    let shown_y = y - total_y
    let mut above_x = total_x
    let mut above_y = total_y
    let mut seen = true
    for (i, node) in enumerate(chain) {
        above_x = above_x - offsets[i][0]
        above_y = above_y - offsets[i][1]
        if node.op.scroll == true && seen => {
            let (region_x, region_y, region_width, region_height) = node.abs
            if shown_x + width <= region_x - above_x || shown_x >= region_x - above_x + region_width || shown_y + height <= region_y - above_y || shown_y >= region_y - above_y + region_height => { seen = false }
        }
    }
    (shown_x, shown_y, width, height, seen)
}

fn advance_loop_script(script_before, first_window, model, handles = #{}, runtime = ()) = {
    let mut script_state = script_before
    let mut going = script_state != () && first_window != ()
    while going {
        let items = script_state.items
        let index = script_state.i
        if script_state.pending != () || script_state.done || script_state.failed != () || index >= len(items) => { going = false }
        else => {
            let item = items[index]
            let now = loop_clock_ms()
            let kind = item.kind
            if kind == "end" => { script_state = map_set(script_state, "done", true); going = false }
            else if kind == "scroll_to" && now >= script_state.since + (item.wait ?? SCRIPT_WAIT_MS) => {
                // the region scrolled (a wheel over it) until the node sits
                // `top` below its top: by where the node is once laid out,
                // by `guess` (a function of the model: the pixels to go)
                // until then; a few wheels at most
                let named = (given) => if typeof(given) == "Function" => given(model) else => given
                let tries = script_state.tries ?? 0
                let node_box = if runtime == () || named(item.at) == () => () else => scrolled_node_box(runtime, named(item.at))
                let region_box = if runtime == () || named(item.region) == () => () else => visible_node_box(runtime, named(item.region))
                let top = to_float(item.top ?? 40.0)
                let delta = if region_box == () => () else if node_box != () => node_box[BOX_Y] - region_box[BOX_Y] - top else if item.guess != () => to_float((item.guess)(model)) else => ()
                // there, or shown and the region at its end (the wheel moved nothing)
                let stuck = script_state.last_delta != () && delta != () && math.abs(delta - script_state.last_delta) < SCRIPT_SCROLL_STUCK
                if region_box != () && node_box != () && node_box[BOX_SEEN] && (delta > 0.0 - SCRIPT_SCROLL_NEAR && delta < SCRIPT_SCROLL_NEAR || stuck) => { script_state = script_state |> map_set("i", index + 1) |> map_set("since", now) |> map_set("tries", 0) |> map_set("last_delta", ()) }
                else if tries >= SCRIPT_SCROLL_TRIES || delta == () => {
                    script_state = map_set(script_state, "failed", "could not scroll \"" + show(named(item.at)) + "\" into view (item " + to_string(index) + ")")
                    going = false
                } else => {
                    let x = region_box[BOX_X] + to_float(item.ox ?? 12.0)
                    let y = region_box[BOX_Y] + region_box[BOX_HEIGHT] * 0.5
                    gui.input(first_window, { kind: "pointer", action: "move", x: x, y: y })
                    gui.input(first_window, { kind: "wheel", dx: 0.0, dy: 0.0 - delta, mods: { mod: false } })
                    let mark = SCRIPT_MARKER_PREFIX + to_string(script_state.n)
                    gui.input(first_window, { kind: "menu", id: mark })
                    script_state = script_state |> map_set("pending", mark) |> map_set("n", script_state.n + 1) |> map_set("tries", tries + 1) |> map_set("last_delta", if node_box == () => () else => delta)
                    going = false
                }
            }
            else if kind == "until" => {
                let condition = item.until
                let named = (given) => if typeof(given) == "Function" => given(model) else => given
                let met = if item.shown != () => runtime != () && named(item.shown) != () && visible_node_box(runtime, named(item.shown)) != ()
                    else if item.gone != () => runtime != () && (named(item.gone) == () || visible_node_box(runtime, named(item.gone)) == ())
                    else => condition(model)
                if met => { script_state = map_set(map_set(script_state, "i", index + 1), "since", now) }
                else if now - script_state.since >= item.timeout ?? SCRIPT_UNTIL_TIMEOUT_MS => {
                    script_state = map_set(script_state, "failed", "waited " + to_string(item.timeout ?? SCRIPT_UNTIL_TIMEOUT_MS) + " ms for " + (item.what ?? "a condition (item " + to_string(index) + ")"))
                    going = false
                } else => { going = false }
            } else if now >= script_state.since + (item.wait ?? SCRIPT_WAIT_MS) => {
                // `window`: another of the program's windows (by its key), else the first
                let window_key = item.window
                let target_window = if window_key == () => first_window else => map_get_or(handles, window_key, first_window)
                // a value given as a function of the model is asked now (a
                // node the script cannot name before it runs, a wheel's
                // distance to a row)
                let filled_item = fold(entries(item), item, (filled, key_and_value) => if typeof(key_and_value[1]) == "Function" => map_set(filled, key_and_value[0], (key_and_value[1])(model)) else => filled)
                // `at`: where the node shows now
                let aim = filled_item.at
                let box = if aim == () || runtime == () => () else => visible_node_box(runtime, aim)
                if item.at != () && box == () => {
                    script_state = map_set(script_state, "failed", "nothing to press: \"" + show(aim) + "\" is not on the screen (item " + to_string(index) + ")")
                    return script_state
                }
                let event_unaimed = map_remove(map_remove(filled_item, "wait"), "window")
                let event = if box == () => event_unaimed else => event_unaimed |> map_remove("at") |> map_remove("ox") |> map_remove("oy") |> map_remove("ax") |> map_remove("ay")
                    |> map_set("x", box[BOX_X] + box[BOX_WIDTH] * to_float(filled_item.ax ?? 0.5) + to_float(filled_item.ox ?? 0.0)) |> map_set("y", box[BOX_Y] + box[BOX_HEIGHT] * to_float(filled_item.ay ?? 0.5) + to_float(filled_item.oy ?? 0.0))
                // `click`: a press and release at one point, `clicks` times
                // (a double click: the second press says 2)
                if event.kind == "pointer" && event.action == "click" => {
                    for click in range(1, to_int(event.clicks ?? 1) + 1) {
                        gui.input(target_window, event |> map_set("action", "down") |> map_set("clicks", click) |> map_set("button", event.button ?? "left"))
                        gui.input(target_window, event |> map_set("action", "up") |> map_set("clicks", click) |> map_set("button", event.button ?? "left"))
                    }
                } else => {
                    gui.input(target_window, event)
                    // a chord's modifiers let go after it, as a person's are
                    // (else a later press reads as ⌥- or ⇧-clicked)
                    if event.kind == "key" && event.mods != () && map_len(event.mods) > 0 => { gui.input(target_window, { kind: "modifiers" }) }
                }
                let mark = SCRIPT_MARKER_PREFIX + to_string(script_state.n)
                gui.input(target_window, { kind: "menu", id: mark })
                script_state = map_set(map_set(map_set(script_state, "i", index + 1), "pending", mark), "n", script_state.n + 1)
                going = false
            } else => { going = false }
        }
    }
    script_state
}

// A batch's items without the script's markers; whether the one awaited came.
fn split_script_markers(script_state, items) = {
    let is_mark = (item) => item.src == "gui" && item.event.kind == "menu" && str.starts_with(show(item.event.id), SCRIPT_MARKER_PREFIX)
    let marks = filter(items, is_mark)
    let rest = filter(items, (item) => !is_mark(item))
    let awaited = script_state.pending
    let came = awaited != () && len(filter(marks, (item) => item.event.id == awaited)) > 0
    (rest, came)
}

/// The problems the engine contained (a panic in a platform callback or
/// a `gui` builtin, a `problem` event: the window goes on) said where a
/// person sees them, as the program's own contained raises are.
share fn report_engine_problems(items, log) = {
    for item in items {
        if item.src == "gui" && item.event.kind == "problem" => {
            say_to_output_and_log(log, "loom: the engine contained a problem in " + show(item.event.where) + " (the program goes on): " + show(item.event.message))
        }
    }
}

// gui.turn in a function of its own: called inline, an engine without it
// (an older olang) would leave the whole loop off the bytecode tier.
fn mark_engine_turn(on) = gui.turn(on)

// An external quit (the Dock's, AppleScript's, a logout's) held for the
// program while it finishes its quit, where the engine can (`quit_hold`).
fn hold_external_quit(on) = gui.hold_quit(on)

// One turn of the loop (`run_window_loop`): the batch through the program, its
// frame drained and flushed, the watchdog told. Answers `(runtime, io, watch_state)`.
fn run_loop_turn(runtime_before, io_before, watch_state, items, due, at, env, watch) = {
    let inbox = env.inbox
    let headless = env.headless
    let performer = env.perform
    let recording = env.rec
    let mut runtime = runtime_before
    let mut io = io_before
    let (watch_begun, batch, runtime_begun) = begin_watched_turn(watch_state, runtime, translate_engine_events(io, items) + [{ src: "tick", now: at }])
    // a turn is recorded when something arrived or the clock fired a
    // timer: the turns that change nothing are left out
    let fired = due != () && due <= at
    let timing = cell.get(FRAME_TIMES_CELL) != () && (len(items) > 0 || fired)
    let turn_started = if timing => time.monotonic() else => 0.0
    if watch => { mark_engine_turn(true) }
    runtime = run_runtime_turn(runtime_begun, batch)
    if len(items) > 0 || fired => record_turn(recording, at, batch, runtime.model)
    let drained = drain_runtime_outputs(runtime)
    runtime = drained.rt
    if cell.get(LOOP_PEEK_CELL) == LOOP_PEEK_ASKED => { cell.set(LOOP_PEEK_CELL, { rt: runtime, ring: watch_begun, io: io }) }
    let turn_ended = time.monotonic()
    let (runtime_after, io_after, _caret_drained) = flush_after_turn(io, drained, inbox, headless, performer, has_screen_moving_input(items))
    if watch => { mark_engine_turn(false) }
    runtime = runtime_after
    io = io_after
    // a slow turn said (the watchdog); the batch kept for a contained error's replay
    let watch_finished = finish_watched_turn(watch_begun, runtime, drained, if len(items) > 0 || fired => batch else => (), at, turn_ended)
    if timing => {
        let kept = cell.take(FRAME_TIMES_CELL)
        // turned off by the turn itself: stays off
        if kept != () => {
            let row = [at, turn_ended - turn_started, time.monotonic() - turn_ended]
            cell.set(FRAME_TIMES_CELL, if len(kept) >= FRAME_TIMES_KEPT => skip(kept, len(kept) - FRAME_TIMES_KEPT + 1) + [row] else => kept + [row])
        }
    }
    (runtime, io, watch_finished)
}

// The first frame of the loop (`run_window_loop`), drained and flushed: `(runtime, io)`.
fn flush_first_frame(runtime, env) = {
    let drained = drain_runtime_outputs(runtime)
    (drained.rt, flush_drained_turn(new_loop_io(env.log), drained, env.inbox, env.headless, env.perform))
}

// The loop: `(runtime, code, io)`. `env` holds the inbox, `headless` (a size,
// or `()` for real windows), the performer, the recording, the script.
fn run_window_loop(runtime_before, env) = {
    let inbox = env.inbox
    let headless = env.headless
    let performer = env.perform
    let recording = env.rec
    // the update timed (a slow turn says whose), the instruments LOOM_DEBUG asks for
    let mut runtime = boot_runtime(runtime_with_timed_program(map_set(runtime_before, "now", env.t0)))
    if runtime.refused != () => return (runtime, EXIT_REFUSED, new_loop_io())
    let mut watch_state = new_watch_state(env.log, runtime.program.name, runtime.program.spec.module)
    // the first frame drained and flushed in a function of its own: its
    // drain (the first frame's state) is let go, not held by the loop
    // (a binding left holding it would keep it for the whole run)
    let mut first_frame = flush_first_frame(runtime, env)
    runtime = first_frame[0]
    let mut io = first_frame[1]
    first_frame = ()
    // LOOM_TRACE=launch: when the first frame reached the windows, from
    // the process's start (SPEC §14: under 250 ms)
    if match os.get_env("LOOM_TRACE") { Ok(v) => v == "launch", Err(e) => false } => { println("loom: first frame applied at " + to_string(loop_clock_ms()) + " ms") }
    if len(io.errors) > 0 => return (runtime, EXIT_FAILED, io)
    let script = env.script
    let handles = map_values(io.handles)
    let first_window = first(handles)
    let mut script_state = if script != () && first_window != () => new_loop_script(script) else => ()
    // a real window a script drives takes its input from the script only:
    // the person's mouse passing over it (they are using the machine) is
    // not the script's drag
    if script_state != () && headless == () => { gui.set(first_window, { scripted: true }) }
    let stop_at = if env.max_ms == () => () else => loop_clock_ms() + env.max_ms
    // a real window's engine watches each turn (`gui.turn`): one that runs
    // long is shown in the windows while it runs (an older olang has none)
    let watch = headless == () && match attempt(() => gui.platform()) { Ok(p) => p.turn_watch == true, Err(e) => false }
    if headless == () && match attempt(() => gui.platform()) { Ok(p) => p.quit_hold == true, Err(e) => false } => { hold_external_quit(true) }
    while runtime.quit == () && (stop_at == () || loop_clock_ms() < stop_at) && (script_state == () || (!script_state.done && script_state.failed == ())) {
        script_state = advance_loop_script(script_state, first_window, runtime.model, io.handles ?? #{}, runtime)
        let now = loop_clock_ms()
        let runtime_due = next_due_time(runtime)
        let script_due = loop_script_next_due_ms(script_state)
        let due = if script_due == () => runtime_due else if runtime_due == () => script_due else => min(runtime_due, script_due)
        let wait = if due == () => IDLE_WAKE_MS else => clamp(due - now, 0, IDLE_WAKE_MS)
        // nothing due and no deadline: wait for the next event, waking for
        // nothing (SPEC §14: an idle program presents no frames, wakes at
        // most once a second)
        let got = if due == () && stop_at == () => chan.recv(inbox) else => chan.recv_timeout(inbox, { timeout_ms: if stop_at == () => wait else => clamp(stop_at - now, 0, wait) })
        let batch_items = match got { Ok(v) => take_inbox_batch(inbox, v), Err(e) => [] }
        let (items, came) = split_script_markers(script_state, batch_items)
        report_engine_problems(items, env.log)
        let at = loop_clock_ms()
        if INSPECTOR_ON => { set_inspector_window_handles(io.handles) }
        keep_window_engine_handles(io.handles)
        // the turn in a function of its own: what it held (the state
        // before the turn, its batch, its drain) is let go when it ends,
        // not kept in the loop's registers until the next turn — a window
        // laid out again would otherwise be held twice, its frame before
        // and after
        let mut turn = run_loop_turn(runtime, io, watch_state, items, due, at, env, watch)
        runtime = turn[0]
        io = turn[1]
        watch_state = turn[2]
        turn = ()
        // the script's input settled: its turn run and its patch applied
        if came => { script_state = map_set(map_set(script_state, "pending", ()), "since", loop_clock_ms()) }
    }
    if script_state.failed != () => { println("loom: script: " + script_state.failed) }
    // the program is ending: stop what is still running, close the windows
    // (each request in flight, and each handle kept, by its performer)
    let routed = routed_performer(env.perform)
    let mut effect_handles = io.fx
    let mine = io.mine ?? #{}
    let mut ids = #{}
    for (request_key, handle) in entries(effect_handles) { ids = map_set(ids, request_key, true) }
    for (request_key, request) in entries(runtime.inflight) { ids = map_set(ids, to_string(request.id), true) }
    for (request_key, is_wanted) in entries(ids) { effect_handles = cancel_loop_request(routed, mine, to_int(request_key), effect_handles) }
    for (window_key, handle) in entries(io.handles) { gui.close(handle) }
    (runtime, if script_state.failed != () => EXIT_SCRIPT_FAILED else => runtime.quit, io)
}

// The face to run: `--terminal` or `--window` among the arguments, else
// LOOM_FACE, else the window — or the terminal, when the program declares
// it and there is no display to open a window on.
fn choose_program_face(faces, args, opts) = {
    let env_face = unwrap_or(os.get_env("LOOM_FACE"), "")
    let asked = if contains(args, TERMINAL_FLAG) => FACE_TERMINAL else if contains(args, WINDOW_FLAG) => FACE_WINDOW else if env_face != "" => env_face else => opts.face
    let has_terminal = contains(faces, FACE_TERMINAL)
    let has_window = contains(faces, FACE_WINDOW)
    let no_display = opts.headless == () && match attempt(() => gui.available()) { Ok(v) => v != true, Err(e) => true }
    if asked == FACE_TERMINAL && has_terminal => FACE_TERMINAL
    else if asked == FACE_WINDOW && has_window => FACE_WINDOW
    else if !has_window && has_terminal => FACE_TERMINAL
    else if has_terminal && no_display => FACE_TERMINAL
    else => FACE_WINDOW
}

/// Run `program` in windows — or, when it declares `"faces": ["window",
/// "terminal"]`, in the terminal with `--terminal`, LOOM_FACE=terminal,
/// or no display (SPEC §12; lib/terminal.ol). Answers the exit code when `options.exit` is
/// false; otherwise exits with it. A program refused at boot names
/// every problem and exits 2; one that raises reports the error and
/// exits 70.
///
/// `options`: `args`; `exit`; `record` (a path to record the session to,
/// as LOOM_RECORD does: lib/replay.ol plays it back); `log` (a file the
/// problems and the error that stopped the program are added to, each
/// stamped: an application's output goes nowhere a person sees);
/// `contain` (default: a real window does, a headless run does not — an
/// arm that raises drops its message and keeps the model, a view that
/// raises keeps its last frame, each said as a problem and told to a
/// program claiming `loom.raised`, rather than the program ended); and for running the
/// real loop without a display — a test of the loop itself, or a
/// recording made by script — `headless` (the windows' size), `script`
/// (input for the first window, each a `gui.input` event with an
/// optional `wait` in ms after the one before settled; `until` items wait
/// on the model, `end` ends the run: see `advance_loop_script`; a condition
/// not met ends it with code 3), `perform` (the performer: by default
/// Loom's own, lib/perform.ol's `perform`; a function takes every
/// asynchronous kind, a record made by `performer` the kinds it names,
/// kinds of its own too: SPEC.md §8.1), and `max_ms` (stop after this
/// long).
/// Where the error that stopped the program went: olang's frames for it
/// (`runtime.last_error()`), innermost first, each `at file:line in fn`
/// — a path under the working folder said from there. Empty when this
/// olang keeps no trace.
share fn last_error_trace_text() = {
    let last_error = match attempt(() => runtime.last_error()) { Ok(v) => v, Err(x) => () }
    if last_error == () || !is_map_or_record(last_error) => return ""
    let frames = last_error.frames ?? []
    if len(frames) == 0 => return ""
    let cwd_answer = unwrap_or(attempt(() => os.cwd()), "")
    let cwd = if typeof(cwd_answer) == "String" => cwd_answer else => match cwd_answer { Ok(v) => show(v), Err(x) => "" }
    let lines = map(frames, (frame) => {
        let full_path = if frame.path == () => "?" else => show(frame.path)
        let file = if cwd != "" && str.starts_with(full_path, cwd + "/") => str.substring(full_path, str.length(cwd) + 1, str.length(full_path)) else => full_path
        let place = if frame.line ?? 0 > 0 => file + ":" + to_string(frame.line) else => file
        "  at " + place + (if frame.function == () => "" else => " in " + show(frame.function))
    })
    "\n" + join(lines, "\n")
}

// A host taking programs instead of running them (`run_capture`): `()`
// off, else the programs `run` was handed meanwhile.
let CAPTURED_PROGRAMS_CELL = cell(())

/// `run_capture(true)`: from now `run` takes the programs it is handed
/// instead of running them (nothing opens, nothing exits); answers `[]`.
/// `run_capture(false)`: back to running them; answers the programs
/// taken meanwhile. A host loading another program's main file as a
/// module (an editor's live preview) reads the program its top-level
/// `run(#{ … })` would have started. The host calls `runtime.load_module`
/// itself, between the two: a module's imports resolve from where it is
/// loaded.
share fn run_capture(on) = {
    let taken = cell.get(CAPTURED_PROGRAMS_CELL) ?? []
    let _k = cell.set(CAPTURED_PROGRAMS_CELL, if on == true => [] else => ())
    if on == true => [] else => taken
}

share fn run(program, options = #{}) = {
    let held = cell.get(CAPTURED_PROGRAMS_CELL)
    if held != () => { let _k = cell.set(CAPTURED_PROGRAMS_CELL, held + [program]); return () }
    let name = program.name ?? "Loom"
    let faces = program.faces ?? [FACE_WINDOW]
    let given_args = options.args ?? skip(os.args(), 1)
    if choose_program_face(faces, given_args, options) == FACE_TERMINAL => {
        let code = run_terminal(program, map_merge(options, { args: filter(given_args, (a) => a != TERMINAL_FLAG) }))
        return if options.exit == false => code else => os.exit(code ?? 0)
    }
    // An olang built without the engine has no `gui` at all.
    let headless = options.headless
    let display = if headless != () => true else => match attempt(() => gui.available()) { Ok(v) => v, Err(e) => () }
    if display == () => {
        println("loom: " + name + " needs an olang with the `gui` module (olang built with its \"gui\" feature: the feat/gui-l0 branch for now)")
        return if options.exit == false => EXIT_FAILED else => os.exit(EXIT_FAILED)
    }
    if !display => {
        println("loom: " + name + " needs a display (on Linux, a Wayland session)")
        return if options.exit == false => EXIT_FAILED else => os.exit(EXIT_FAILED)
    }
    // a real window: the platform's start (AppKit's, on the main thread)
    // and the fonts' (decompressed and registered on their own thread)
    // run while the program boots and draws its first frame, not before
    if headless == () => { gui.prepare() }
    // a real window's menus: the Mac's standard Edit items where the
    // engine makes them
    let _std = use_standard_edit(headless == ())
    let args = filter(given_args, (a) => a != WINDOW_FLAG)
    let inbox = chan.new()
    let events = gui.events()
    let _fonts = register_fonts(program, headless == ())
    let stop = chan.new()
    let relay = spawn relay_engine_events(events, inbox, stop)
    // the system's settings as they are now; changes arrive as events
    let system_context = if headless != () => options.context ?? #{} else => map_merge(gui.context(), options.context ?? #{})
    // a node's context menu: the platform's own where the engine has one,
    // Loom's drawn action menu on an older one, kept for a script headless
    let menu_mode = context_menu_mode(gui.platform(), headless)
    // a real window contains an arm or a view that raises (said as a
    // problem, the session kept); a headless run, a test's, stops on it
    let routed = routed_performer(options.perform)
    let runtime_before = new_runtime(program, { args: args, context: system_context, context_menus: menu_mode, menu_bar: menu_bar_mode(gui.platform(), headless), contain: options.contain ?? (headless == ()), kinds: routed.adds })
    let started_at = loop_clock_ms()
    let record_path = options.record ?? (match os.get_env("LOOM_RECORD") { Ok(v) => v, Err(e) => () })
    let recording = if record_path == () || record_path == "" => () else => record_open(record_path, { program: name, module: program.module, args: args, clock: started_at })
    let env = { inbox: inbox, headless: headless, perform: routed, rec: recording, t0: started_at,
                 script: options.script, max_ms: options.max_ms, log: options.log }
    let result = attempt(() => run_window_loop(runtime_before, env))
    let mut code = 0
    match result {
        Ok(answer) => {
            let (runtime, exit_code, io) = answer
            if runtime.refused != () => { println("loom: " + name + " refused to start:\n  - " + join(runtime.refused, "\n  - ")) }
            if len(io.errors) > 0 => { println("loom: " + name + ": " + join(io.errors, "\n")) }
            code = exit_code ?? 0
            record_end(recording, code, runtime, ())
        },
        Err(reason) => {
            say_to_output_and_log(options.log, "loom: " + name + " stopped with an error:\n" + reason + last_error_trace_text())
            code = EXIT_STOPPED_BY_ERROR
            record_end(recording, code, (), reason)
        }
    }
    let _s = chan.send(stop, true)
    gui.wake()
    let _j = task.join(relay)
    if options.exit == false => code else => os.exit(code)
}

test "a menu item whose keys the platform cannot spell (a person's ⌘ä) loses only those keys, and the menu bar is set" {
    assert_eq(menu_error_keys("gui.menu: keys \"mod+ä\": Couldn't recognize \"Ä\""), "mod+ä")
    assert_eq(menu_error_keys("gui.menu: the spec is a list of menus"), ())
    let items = [{ id: "a", keys: "mod+ä" }, "separator", { id: "b", keys: "mod+b", submenu: [{ id: "c", keys: "mod+ä" }] }]
    assert_eq(menu_items_without_chord(items, "mod+ä"), [{ id: "a" }, "separator", { id: "b", keys: "mod+b", submenu: [{ id: "c" }] }])
    // the menu set for real: no raise, whatever the keys
    set_menu_bar([{ title: "File", items: [{ id: "a", label: "A", keys: "mod+ä" }, { id: "b", label: "B", keys: "mod+→" }, { id: "c", label: "C", keys: "mod+k" }] }], ())
    assert(true)
}
