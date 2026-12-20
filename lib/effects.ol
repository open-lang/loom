//! effects — what `init` and `update` ask the runtime to do, as data.
//!
//! An effect is a map with an `fx` field. `update` returns a list of
//! them beside the new model; the runtime performs each one and answers
//! with a message. Nothing here does anything by itself, so an update is
//! a pure function a test can call and compare. The shapes are Heddle's
//! where the two share an effect, so the terminal face (SPEC §12) passes
//! them through unchanged.
//!
//! | effect | answers with |
//! |---|---|
//! | `cmd(tag, argv, options)` | `tag`: `result` (stdout) when it exits 0, else `error`; `code`, `stdout`, `stderr` fields, and `ms` (the child's wall time, spawn to exit). With `stream: true`, each line as `tag` with the line in `arg`, then `tag + ".done"` |
//! | `after(delay_ms, given_message)` | `given_message` |
//! | `read_file(tag, path)` / `write_file(tag, path, text)` | `tag` with `result` or `error` |
//! | `http(tag, request)` | `tag` with the response (`status`, `body`, `headers`) in `result`, or `error` |
//! | `task(tag, fn)` | `tag` with `fn()`'s value in `result`, run off the UI thread |
//! | `open_file(tag, options)` / `save_file(tag, options)` / `pick_folder(tag, options)` | `tag` with the path (a list for `open_file` with `many: true`), or `()` when cancelled |
//! | `alert(tag, options)` | `tag` with the button chosen (`"ok"`, `"cancel"`, `"yes"`, `"no"`) |
//! | `clipboard_write(text)` / `clipboard_read(tag)` | nothing / `tag` with the text |
//! | `clipboard_image(tag)` | `tag` with `#{ png, width, height }` (the clipboard's image as PNG Bytes), or `error` when it holds none |
//! | `image_info(tag, source)` | `tag` with `#{ width, height, format }` of a picture (a path or Bytes), read off the UI thread |
//! | `open_url(url)` / `open_path(path)` / `reveal(path)` | nothing (the browser; the file's own program; the file manager) |
//! | `focus(key)` / `announce(text)` | nothing (`announce` is said by assistive output, in the window last used) |
//! | `write_stream(tag, text)` | nothing: the text goes to the input of the stream `tag` (listed with `stdin: "open"`) |
//! | `show_actions(key)` | nothing: the node's action menu opens |
//! | `show_context(key)` | nothing: the node's context menu opens |
//! | `window_op(key, op)` | nothing: `raise`; `fullscreen` (a toggle); `minimize`, `maximize`, `center` not yet |
//! | `window_tab(key, tab_action)` | nothing: the tab bar's `next`, `previous`, `merge`, `detach`, `bar` (macOS) |
//! | `quit(code)` | nothing: every window closes and the program ends |
//!
//! **Ownership.** Every asynchronous effect has a key — its tag, or
//! `options.key`. A new effect with the same key cancels the one in flight
//! and its late answer is dropped. `options.owner` names a node key or a
//! window key: when it leaves the view the effect is cancelled. A
//! cancelled child process is ended with everything it started.

use lib.message { message_of }
use lib.debug { is_map_or_record }

// How often `watch_file` looks at its file, in milliseconds: when the
// program does not say, and the least it may say.
let DEFAULT_WATCH_MS = 500
let SHORTEST_WATCH_MS = 20

fn effect_options(opts) = opts ?? #{}
fn effect_key(tag, opts) = if effect_options(opts).key != () => effect_options(opts).key else => tag
fn effect_owner(opts) = effect_options(opts).owner

// A dialog's options, checked: a key the platform does not read (`dir`
// for `directory`) raises here, where it was written, rather than the
// dialog opening in the working directory as if it had not been said.
let DIALOG_OPTION_KEYS = ["title", "directory", "name", "filters", "many", "text", "level", "buttons", "key", "owner"]
fn checked_dialog_options(opts) = {
    let options = effect_options(opts)
    let unknown_keys = filter(map_keys(options), (key) => !contains(DIALOG_OPTION_KEYS, show(key)))
    if len(unknown_keys) > 0 => raise("a dialog's options: " + join(map(unknown_keys, (key) => show(key)), ", ") + " is not one (" + join(DIALOG_OPTION_KEYS, ", ") + ")")
    options
}

/// Run `argv` (a list: the program, then its arguments). `options`:
/// `timeout_ms`, `cwd`, `env`, `stdin`, `stream`, `key`, `owner`.
share fn cmd(tag, argv, options = #{}) = { fx: "cmd", tag: tag, argv: argv, opts: effect_options(options), key: effect_key(tag, options), owner: effect_owner(options) }

/// Send `given_message` after `delay_ms` milliseconds. Keyed by the message's tag (or
/// `options.key`), so a newer `after` for the same tag replaces the older.
share fn after(delay_ms, given_message, options = #{}) = {
    let message = message_of(given_message)
    { fx: "after", ms: delay_ms, msg: message, tag: message.tag, key: "after:" + effect_key(show(message.tag), options), owner: effect_owner(options) }
}

/// Read the file at `path`: `tag` with its text in `result`, or `error`.
share fn read_file(tag, path, options = #{}) = { fx: "read_file", tag: tag, path: path, key: effect_key(tag, options), owner: effect_owner(options) }

/// Write `text` to `path`: `tag` with `result` `true`, or `error`.
/// Every write is written beside the file and renamed over it, so a
/// reader never sees it half written (lib/perform.ol's `write_file_safely`
/// keeps a file's mode and a link's target). `options.atomic` is still
/// accepted and carried on the effect; it changes nothing.
share fn write_file(tag, path, text_, options = #{}) = { fx: "write_file", tag: tag, path: path, text: text_, key: effect_key(tag, options), owner: effect_owner(options), atomic: options.atomic == true }

/// An HTTP request `#{ method, url, body, headers, timeout_ms }`. A
/// cancel stops it where it is (its body between chunks).
share fn http(tag, request, options = #{}) = { fx: "http", tag: tag, request: request, key: effect_key(tag, options), owner: effect_owner(options) }

/// Run `task_function()` off the UI thread: `tag` with its value, or `error` when it
/// raised. `task_function` must not read a cell: it runs on another thread.
/// `options.cancellable`: a cancel (`cancel(key)`, a newer task under its
/// key, its owner gone) stops `task_function` where it is, not only its answer — for
/// a read or a search, never for a write that must finish.
share fn task(tag, task_function, options = #{}) = { fx: "task", tag: tag, "fn": task_function, key: effect_key(tag, options), owner: effect_owner(options), cancellable: effect_options(options).cancellable == true }

/// The platform's open dialog: `tag` with the chosen path, or `()` when
/// cancelled. `options`: `title`, `directory`, `filters` (`[#{ name,
/// extensions }]`), `many` (answer a list of paths).
share fn open_file(tag, options = #{}) = { fx: "dialog", kind: if effect_options(options).many == true => "open_many" else => "open", tag: tag, opts: checked_dialog_options(options), key: effect_key(tag, options), owner: effect_owner(options) }

/// The platform's save dialog: `tag` with the chosen path, or `()`.
/// `options`: `title`, `directory`, `name`, `filters`.
share fn save_file(tag, options = #{}) = { fx: "dialog", kind: "save", tag: tag, opts: checked_dialog_options(options), key: effect_key(tag, options), owner: effect_owner(options) }

/// The platform's folder dialog: `tag` with the chosen folder, or `()`.
/// `options`: `title`, `directory`. A key a dialog does not read raises.
share fn pick_folder(tag, options = #{}) = { fx: "dialog", kind: "folder", tag: tag, opts: checked_dialog_options(options), key: effect_key(tag, options), owner: effect_owner(options) }

/// The platform's message box: `tag` with the button chosen. `options`:
/// `title`, `text`, `level` (`info`, `warning`, `error`), `buttons`
/// (`ok`, `ok_cancel`, `yes_no`, `yes_no_cancel`).
share fn alert(tag, options = #{}) = { fx: "dialog", kind: "message", tag: tag, opts: checked_dialog_options(options), key: effect_key(tag, options), owner: effect_owner(options) }

/// Put `text` on the clipboard.
share fn clipboard_write(text_) = { fx: "clipboard_write", text: text_ }

/// Read the clipboard: `tag` with its text, or `error` when it holds none.
share fn clipboard_read(tag) = { fx: "clipboard_read", tag: tag, key: tag, owner: () }

/// Read the clipboard's image (a screenshot copied, an image copied in
/// another program): `tag` with `#{ png, width, height }`, `png` PNG
/// Bytes, or `error` when it holds none (macOS only so far).
share fn clipboard_image(tag, options = #{}) = { fx: "clipboard_image", tag: tag, key: effect_key(tag, options), owner: effect_owner(options) }

/// A picture's size and format (`source` a path or Bytes), read off the UI
/// thread: `tag` with `#{ width, height, format }`, or `error`.
share fn image_info(tag, source, options = #{}) = { fx: "image_info", tag: tag, src: source, key: effect_key(tag, options), owner: effect_owner(options) }

/// Open the file at `path` with the program the system opens it with.
share fn open_path(path) = { fx: "open_path", path: path }

/// Open `url` in the default browser.
share fn open_url(url) = { fx: "open_url", url: url }

/// Show `path` in the file manager.
share fn reveal(path) = { fx: "reveal", path: path }

/// Move the focus to the node with `key`.
share fn focus(key) = { fx: "focus", key: key }

/// Ask where a window is on the screen: the message `tag` comes back
/// with `(x, y, w, h)`, its content's top left and size in points (`()`
/// before the platform has said). `window` is a window's key (the first
/// one's by default). A program opening another beside its own asks this.
share fn window_place(tag, window = ()) = { fx: "window_place", tag: tag, window: window }

/// Scroll the region `key` (a `scroll` that follows its end, or a `log`)
/// to its end and follow it again: what arrives after shows, until the
/// reader scrolls up once more. A program says it when the person asks
/// for something new to show there (a command entered).
share fn scroll_end(key) = { fx: "scroll_end", key: key }

/// Scroll the region `key` (a `scroll`) so that `y`, in its child's own
/// pixels, is at its top: the heading a link names, a place the program
/// kept. Applied the next time the region's window is laid out (the frame
/// that first shows it too).
share fn scroll_to(key, y) = { fx: "scroll_to", key: key, y: y }

/// Say `text` to assistive output: when the person pauses (a polite live
/// region); `options.urgent`: at once, interrupting (an assertive one — for
/// what wants the person now: a file changed on disk under their edits).
share fn announce(text_, options = #{}) = { fx: "announce", text: text_, urgent: options.urgent == true }

/// Open the action menu of the node with `key` (its `actions`, as
/// Shift-F10 or a right click opens it): a command can offer a node's
/// assistive actions to the keyboard.
share fn show_actions(key) = { fx: "show_actions", key: key }

/// Open the context menu of the node with `key` (its `context`, as
/// ⇧F10 or the Menu key opens it: under its selected row, or inside its
/// top left).
share fn show_context(key) = { fx: "show_context", key: key }

/// Do something to the window `key`: `raise`; `fullscreen` (in, or out
/// again). `minimize`, `maximize` and `center` do nothing yet.
share fn window_op(key, operation) = { fx: "window_op", key: key, op: operation }

/// The tab bar of window `key` (macOS window tabs): `"next"` or
/// `"previous"` tab chosen, `"merge"` every window into its tabs,
/// `"detach"` it into a window of its own, `"bar"` the bar shown or
/// hidden. The program hears `loom.tabs` as the tabs then stand.
share fn window_tab(key, tab_action) = { fx: "window_op", key: key, op: "tab", tab: tab_action }

/// End the program with exit `code`: every window closes.
share fn quit(code = 0) = { fx: "quit", code: code }

/// Cancel the effect in flight under `key`; its answer will not arrive. A
/// process ends with what it started, a watch stops, an HTTP request and
/// a `cancellable` task stop where they are.
share fn cancel(key) = { fx: "cancel", key: key }

/// The command table replaced while the program runs (shortcuts
/// remapped): its keys, its menus. Refused (the old one kept, the
/// problems printed) when the boot check would refuse it.
share fn commands_set(commands) = { fx: "commands", commands: commands }

/// Deliver `given_message` as the next message (after this update's effects).
share fn send(given_message) = { fx: "send", msg: message_of(given_message) }

// ── subscriptions ────────────────────────────────────────────────────

/// While listed, `given_message` every `interval_ms` milliseconds.
share fn every(interval_ms, given_message) = {
    let message = message_of(given_message)
    { sub: "every", ms: max(1, interval_ms), msg: message, id: "every:" + to_string(interval_ms) + ":" + show(message.tag) + ":" + show(message.arg) }
}

/// While listed, `given_message` (with the path as `arg`) when the file at `path`
/// changes, checked twice a second (`options`: `ms`, how often — a stat of
/// the file each time, off the window's thread).
share fn watch_file(path, given_message, options = #{}) = {
    let message = message_of(given_message)
    let interval_ms = options.ms
    { sub: "watch", path: path, msg: message, ms: if interval_ms == () => DEFAULT_WATCH_MS else => max(SHORTEST_WATCH_MS, interval_ms), id: "watch:" + path + ":" + show(message.tag) }
}

/// While listed, `given_message` when anything under the folder `path` changes: one
/// watch of the whole tree (olang's `fs.watch`: the system's notices,
/// FSEvents on macOS, nothing polled), a burst heard as one message.
/// Its `arg` is `#{ root, events, rescan }`: each event `#{ path, kind,
/// dir }` (`kind` `created`, `removed` or `modified`; a rename is the old
/// path removed and the new one created), `rescan` the folders to read
/// again (the system dropped notices, or the burst passed `max`). When
/// the watch cannot start (an older olang, another system, a folder
/// gone) it is heard once with `error` in `arg` and nothing more: the
/// program polls instead. Once it is up it is heard once with `ready`
/// (no events): from then on the program may stop polling what it covers. `options`: `ignore` (folder names never heard at
/// any depth: `.git`, `target`), `keep` (paths under them heard all the
/// same: `.git/HEAD`), `settle_ms` (a burst ends after this long with
/// nothing new, 100), `latency_ms` (how long the system gathers, 50),
/// `max` (paths a message, 5,000).
share fn watch_tree(path, given_message, options = #{}) = {
    let message = message_of(given_message)
    { sub: "watch", tree: true, path: path, msg: message, opts: options, id: "watch_tree:" + path + ":" + show(message.tag) }
}

/// Whether this olang can watch a folder's tree (`fs.watch`).
share fn watch_tree_ok() = map_has_key(fs, "watch")

/// While listed, a child process whose output lines arrive as `tag` with
/// the line in `arg` (and `tag + ".done"` when it exits). `given_options` as
/// `cmd`'s, and: `stdin: "open"` (the child's input stays open for
/// `write_stream`), `framing: "content-length"` (its output is messages
/// framed as the language server protocol frames them, one a line),
/// `epoch` (a new one starts the child again: a restart).
share fn stream(tag, argv, given_options = #{}) = {
    let options = effect_options(given_options)
    let epoch = options.epoch
    { sub: "stream", tag: tag, argv: argv, opts: options,
       id: "stream:" + tag + ":" + join(map(argv, (a) => show(a)), " ") + (if epoch == () => "" else => "#" + show(epoch)) }
}

/// Write `text` to the input of the stream `tag` (one listed with
/// `stdin: "open"`): framed as a message when the stream is framed.
share fn write_stream(tag, text_) = { fx: "write_stream", tag: tag, text: text_ }

/// While listed, a child on a pseudo-terminal of its own (a shell, `vim`):
/// a `stream` with `pty: true`. First `tag` with `arg` `#{ pty, pid }`
/// (its `pty` handle: `pty.foreground`, `pty.cwd`); its output arrives as
/// `tag` with `arg` `#{ data }` (the Bytes it wrote), or — given a `screen` (a `vt`
/// screen) — fed into the screen on the reader's own thread and said as
/// `#{ fed: n }` once until the program looks (`vt.info`), so a burst is
/// a frame, not a message a chunk; `tag + ".done"` when it ends (`code`,
/// `signal`). `options`: `cwd`, `env`, `rows`, `cols`, `screen`, `epoch`.
/// The keys a person types: `write_stream(tag, text)`; a size:
/// `resize_stream(tag, rows, columns)`. Ended by leaving the list: a hang-up
/// (SIGHUP to its groups), then SIGKILL. Needs an olang whose
/// `gui.platform()` says `terminal` (`pty_ok()`).
share fn pty_stream(tag, argv, options = #{}) = stream(tag, argv, map_set(options, "pty", true))

/// The pseudo-terminal of the stream `tag` resized (its program hears
/// SIGWINCH).
share fn resize_stream(tag, rows, columns) = { fx: "resize_stream", tag: tag, rows: rows, cols: columns }

/// Whether this olang can run a terminal (`pty`, `vt`, a canvas's raw
/// input): asked of the engine once.
share fn pty_ok() = gui.platform().terminal == true

/// The asynchronous effects: performed off the UI thread and answered.
share let ASYNC_EFFECTS = ["cmd", "read_file", "write_file", "http", "task", "dialog", "clipboard_read", "clipboard_image", "image_info"]

/// The effects performed at once by the runtime's loop, with no answer.
share let DIRECT_EFFECTS = ["clipboard_write", "open_url", "open_path", "reveal", "window_op", "write_stream", "resize_stream"]

/// Is `value` an effect value (a map with a known `fx`)?
share fn is_effect(value) = is_map_or_record(value) && value.fx != ()
