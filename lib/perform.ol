//! perform — the real effects: processes, files, HTTP, tasks, watches,
//! the platform's dialogs, and the clipboard. Heddle's performer
//! (heddle/lib/perform.ol) with the terminal's pieces (`$EDITOR`, OSC 52)
//! left out and the desktop's added.
//!
//! The engine hands out requests `#{ id, fx }`; `perform` starts each on
//! a task of its own and answers on the inbox channel as
//! `#{ "src": "fx", "answer": #{ id, kind, … } }`. It answers `handles`,
//! a map of id → what `cancel` needs (a process, a stop channel, a
//! token).
//!
//! An app may hand this performer's kinds to its own (`performer` at the
//! end of this file, SPEC.md §8.1): `run` then calls `perform` only with
//! what the app does not take, so its workers start only when it does.
//!
//! Tasks here never read a cell: they get plain values and a channel.
//!
//! A child process runs in a process group of its own
//! (`proc.spawn(…, #{ group: true })`); a cancel ends the whole group
//! (`proc.kill(p, #{ tree: true })`), so nothing it started outlives it.
//!
//! An HTTP request, and a task asked with `cancellable: true`, run under
//! a `cancel` token of their own (`runtime.call_cancellable`): a cancel
//! sets it and the work stops where it is (the interpreter at its next
//! statement, compiled code at its next loop or call, `fs.walk`,
//! `fs.scan`, `fs.search` between their steps, `os.exec` with its child
//! killed, an HTTP body between its chunks). A task that is not asked to
//! be cancellable runs to its end as before (a write cut half way would
//! cost what was there); only its answer is dropped.

use lib.effects { ASYNC_EFFECTS }

// The exit code said of a child that never started, or whose exit cannot be read.
let NO_EXIT_CODE = -1
// A terminal's read: how long it waits for output, how long a burst may
// settle into one read, and the most bytes one read takes.
let TERMINAL_READ_TIMEOUT_MS = 250
let TERMINAL_READ_SETTLE_MS = 2
let TERMINAL_READ_MAX_BYTES = 262144
// How long a terminal that closed is waited for to say how it ended.
let TERMINAL_EXIT_WAIT_MS = 2000
// A terminal's size when the effect names none.
let DEFAULT_TERMINAL_ROWS = 24
let DEFAULT_TERMINAL_COLUMNS = 80
// How often a watched file's modified time is read.
let FILE_WATCH_POLL_MS = 500
// A tree's watch when its options name none: the latency asked of
// `fs.watch`, how long a burst settles, the most events in one batch.
let TREE_WATCH_LATENCY_MS = 50
let TREE_WATCH_SETTLE_MS = 100
let TREE_WATCH_MAX_EVENTS = 5000
// A stream whose messages are framed by a Content-Length header.
let CONTENT_LENGTH_FRAMING = "content-length"
// In a performer's `kinds`: every one of Loom's asynchronous kinds.
let BUILTIN_KINDS_NAME = "builtin"

fn send_effect_answer(inbox, answer) = { let _ = chan.send(inbox, { src: "fx", answer: answer }); () }

fn run_command_effect(process, id, inbox, stream, stdin_text, keep_stdin) = {
    // the child's wall time, spawn to exit: a run's length, said with its end
    let started_at = time.monotonic()
    if stdin_text != () => {
        let _w = proc.write(process, show(stdin_text))
    }
    if !keep_stdin => { let _c = proc.close_stdin(process) }
    if stream => {
        let mut going = true
        let mut output = ""
        while going {
            match proc.read_line(process) {
                Ok(line) => { send_effect_answer(inbox, { id: id, kind: "line", line: line }) },
                Err(error) => { going = false }
            }
        }
        let code = match proc.wait(process) { Ok(exited) => exited.code, Err(error) => NO_EXIT_CODE }
        let stderr_result = proc.stderr(process)
        let stderr_text = unwrap_or(stderr_result, "")
        send_effect_answer(inbox, { id: id, kind: "done", ok: code == 0, code: code, stdout: "", stderr: stderr_text, value: "", ms: time.monotonic() - started_at,
                          error: if code == 0 => () else => (if stderr_text == "" => "exit " + to_string(code) else => stderr_text) })
    } else => {
        let output = unwrap_or(proc.read_all(process), "")
        let code = match proc.wait(process) { Ok(exited) => exited.code, Err(error) => NO_EXIT_CODE }
        let stderr_text = unwrap_or(proc.stderr(process), "")
        send_effect_answer(inbox, { id: id, kind: "done", ok: code == 0, code: code, stdout: output, stderr: stderr_text, value: output, ms: time.monotonic() - started_at,
                          error: if code == 0 => () else => (if stderr_text == "" => "exit " + to_string(code) else => str.trim(stderr_text)) })
    }
    ()
}

// A child on a pseudo-terminal: first its handle (`#{ pty, pid }`: the
// program may ask what runs in it), then its output read on this task (a
// burst as one read), into the screen when there is one — said once
// until the program looks, so the window draws at its own pace — else as
// Bytes; a screen's answers (a cursor report) written back to the child.
// At the end, what it ended with.
fn run_terminal_effect(terminal, id, inbox, screen) = {
    let started_at = time.monotonic()
    // the terminal itself, first: the program asks it what runs in it
    send_effect_answer(inbox, { id: id, kind: "line", line: { pty: terminal, pid: pty.pid(terminal) } })
    let mut going = true
    while going {
        match pty.read(terminal, { timeout_ms: TERMINAL_READ_TIMEOUT_MS, settle_ms: TERMINAL_READ_SETTLE_MS, max: TERMINAL_READ_MAX_BYTES }) {
            Ok(output_bytes) => if output_bytes != () => {
                if screen == () => send_effect_answer(inbox, { id: id, kind: "line", line: { data: output_bytes } })
                else => {
                    let reply = vt.feed(screen, output_bytes)
                    if reply != "" => { let _w = pty.write(terminal, reply) }
                    if vt.claim(screen) => send_effect_answer(inbox, { id: id, kind: "line", line: { fed: len(output_bytes) } })
                }
            },
            Err(error) => { going = false }
        }
    }
    let exit_status = match pty.wait(terminal, { timeout_ms: TERMINAL_EXIT_WAIT_MS }) { Ok(exited) => exited, Err(error) => () }
    let code = if exit_status == () => NO_EXIT_CODE else => exit_status.code ?? NO_EXIT_CODE
    let exit_signal = exit_status.signal
    let _c = pty.close(terminal)
    send_effect_answer(inbox, { id: id, kind: "done", ok: code == 0, code: code, signal: exit_signal, stdout: "", stderr: "", value: "", ms: time.monotonic() - started_at,
                      error: if code == 0 => () else => "exit " + to_string(code) })
}

// Spawn in a process group of its own; `grouped` stays in the handle's
// shape for the callers.
fn spawn_process_in_group(program, args, opts) = result_map(proc.spawn([program] + args, map_set(opts, "group", true)), (process) => (process, true))

/// End `process` and everything it started: its process group.
share fn kill_process_tree(process, grouped) = {
    let _k = proc.kill(process, { tree: true })
    ()
}

fn watch_file_effect(path, id, inbox, stop, poll_ms = FILE_WATCH_POLL_MS) = {
    fn stamp() = match fs.file_info(path) { Ok(info) => info.modified_ms, Err(error) => -1 }
    let mut last_stamp = stamp()
    let mut going = true
    while going {
        match chan.recv_timeout(stop, { timeout_ms: poll_ms }) {
            Ok(stop_value) => { going = false },
            Err(error) => if error != "timed out" => { going = false } else => {
                let stamp_now = stamp()
                if stamp_now != last_stamp => {
                    last_stamp = stamp_now
                    send_effect_answer(inbox, { id: id, kind: "line", line: path })
                }
            }
        }
    }
    ()
}

// How long a tree's watch waits for a change before it looks at its stop.
let TREE_WATCH_WAIT_MS = 2000

// A folder's tree watched (`fs.watch`): each batch said as it comes, a
// burst as one; the stop channel looked at between waits. A watch that
// cannot start says why once, then waits for its end.
fn watch_tree_effect(path, id, inbox, stop, options) = {
    let said = (batch) => send_effect_answer(inbox, { id: id, kind: "line", line: batch })
    let watch_options = { ignore: options.ignore ?? [], keep: options.keep ?? [], latency_ms: options.latency_ms ?? TREE_WATCH_LATENCY_MS }
    let started = if !map_has_key(fs, "watch") => Err("this olang has no fs.watch") else => match attempt(() => fs.watch(path, watch_options)) { Ok(watch_result) => watch_result, Err(error) => Err(show(error)) }
    match started {
        Err(error) => {
            said({ root: path, events: [], rescan: [], error: show(error) })
            let _w = chan.recv(stop)
        },
        Ok(watcher) => {
            // the watch is up: the program may stop polling what it covers
            said({ root: path, events: [], rescan: [], ready: true })
            // the stop is looked at between waits and before a batch is
            // said, so a wait need not be short: an idle watch wakes every
            // 2 s (it woke four times a second)
            let next_options = { timeout_ms: TREE_WATCH_WAIT_MS, settle_ms: options.settle_ms ?? TREE_WATCH_SETTLE_MS, max: options.max ?? TREE_WATCH_MAX_EVENTS }
            let stopped = () => match chan.try_recv(stop) {
                Ok(stop_value) => stop_value != (),
                Err(error) => true
            }
            let mut going = true
            while going {
                if stopped() => { going = false }
                if going => match fs.watch_next(watcher, next_options) {
                    Ok(batch) => if batch != () => { if stopped() => { going = false } else => said(batch) },
                    Err(error) => {
                        said({ root: path, events: [], rescan: [], error: show(error) })
                        going = false
                    }
                }
            }
            let _c = fs.watch_close(watcher)
        }
    }
    ()
}

fn run_http_effect(request, id, inbox, cancel_token) = {
    let method = str.to_upper(show(request.method ?? "GET"))
    let mut options = #{}
    if request.headers != () => { options = map_set(options, "headers", request.headers) }
    if request.timeout_ms != () => { options = map_set(options, "timeout_ms", request.timeout_ms) }
    let body = request.body ?? ""
    let body_text = if typeof(body) == "String" => body else => unwrap_or(json.stringify(body), "")
    let call = () => http.request(method, show(request.url), body_text, options)
    let result = if cancel_token == () => call() else => {
        let call_result = runtime.call_cancellable(call, [], cancel_token)
        if call_result.ok => call_result.value else => Err(call_result.error)
    }
    match result {
        Ok(response) => send_effect_answer(inbox, { id: id, kind: "done", ok: true, value: { status: response.status, body: response.body, headers: response.headers } }),
        Err(error) => send_effect_answer(inbox, { id: id, kind: "done", ok: false, error: show(error) })
    }
}

fn run_task_effect(task_function, id, inbox, cancel_token) = {
    if cancel_token != () => {
        // stopped where it is once the token is set: said `cancelled`
        let call_result = runtime.call_cancellable(task_function, [], cancel_token)
        return if call_result.ok => send_effect_answer(inbox, { id: id, kind: "done", ok: true, value: call_result.value })
            else => send_effect_answer(inbox, { id: id, kind: "done", ok: false, error: call_result.error, cancelled: call_result.cancelled == true })
    }
    match attempt(() => task_function()) {
        Ok(value) => send_effect_answer(inbox, { id: id, kind: "done", ok: true, value: value }),
        Err(error) => send_effect_answer(inbox, { id: id, kind: "done", ok: false, error: error })
    }
}

// A token for a request a cancel can stop, `()` on an olang without them.
fn new_request_cancel_token() = if map_has_key(runtime, "call_cancellable") => cancel.token() else => ()

fn handles_with_cancel_token(handles, id, cancel_token) = if cancel_token == () => handles else => map_set(handles, to_string(id), { tok: cancel_token })

fn read_file_effect(path, id, inbox) = match fs.read_file(path) {
    Ok(contents) => send_effect_answer(inbox, { id: id, kind: "done", ok: true, value: contents }),
    Err(error) => send_effect_answer(inbox, { id: id, kind: "done", ok: false, error: show(error) })
}

// A file written so a failure never costs what was there: the new text is
// written beside it first (a disk full, a crash mid-write leave the old
// file whole; a write in place truncated it first), then renamed over it,
// so a reader (a watch of the file, the program's own read when the watch
// fires) never sees it half written either. A file that is there is
// copied beside it first and the copy written, so its mode goes with it;
// a symbolic link's target is the file written (the link stays). Only a
// read-only file, or a folder that takes no new file, is written in place
// (as it was: its error, or the only way). Every write is made this way,
// so the effect's `atomic` option is not read here.
fn write_file_effect(path, contents, id, inbox) = {
    let written = write_file_safely(path, contents, id)
    match written {
        Ok(done) => send_effect_answer(inbox, { id: id, kind: "done", ok: true, value: true }),
        Err(error) => send_effect_answer(inbox, { id: id, kind: "done", ok: false, error: show(error) })
    }
}

// A write in place (a read-only file, a folder that takes no new file),
// synced before it is said done.
fn write_file_in_place(path, contents) = match fs.write_file(path, contents) {
    Ok(written) => { let _s = fs.sync(path); Ok(written) },
    Err(error) => Err(error)
}

share fn write_file_safely(path, contents, id = 0) = {
    let there = fs.exists(path) && !fs.is_dir(path)
    let real_path = if there => match fs.real_path(path) { Ok(resolved) => resolved, Err(error) => path } else => path
    let temporary_path = fs.join(fs.dirname(real_path), "." + fs.basename(real_path) + ".loom-" + to_string(os.pid()) + "-" + to_string(id) + ".tmp")
    let info = if there => match fs.file_info(real_path) { Ok(found) => found, Err(error) => () } else => ()
    if info.readonly == true => return write_file_in_place(real_path, contents)
    // the copy carries the file's mode; a new file's is the folder's default
    let made = if there => fs.copy_file(real_path, temporary_path) else => Ok(())
    // synced before the rename: a power cut after it never finds the new
    // name holding nothing (the rename reaching the disk before the bytes)
    let wrote = match made { Ok(done) => match fs.write_file(temporary_path, contents) { Ok(written) => fs.sync(temporary_path), Err(error) => Err(error) }, Err(error) => Err(error) }
    match wrote {
        Ok(done) => match fs.move_file(temporary_path, real_path) {
            // and the folder, so the rename itself is kept (a file system
            // that cannot sync a folder: the write stands all the same)
            Ok(moved) => { let _d = fs.sync(fs.dirname(real_path)); Ok(moved) },
            Err(error) => { let _x = fs.remove_file(temporary_path); Err(error) }
        },
        Err(error) => {
            let _x = fs.remove_file(temporary_path)
            // a folder that takes no new file (its own permissions): only
            // in place; any other failure (a full disk) leaves the file whole
            let error_text = str.to_lower(show(error))
            if str.contains(error_text, "permission denied") && !fs.exists(temporary_path) => write_file_in_place(real_path, contents) else => Err(error)
        }
    }
}

fn show_dialog_effect(kind, opts, id, inbox) = match attempt(() => gui.dialog(kind, opts)) {
    Ok(choice) => send_effect_answer(inbox, { id: id, kind: "done", ok: true, value: choice }),
    Err(error) => send_effect_answer(inbox, { id: id, kind: "done", ok: false, error: error })
}

fn read_clipboard_effect(id, inbox) = match gui.clipboard_read() {
    Ok(contents) => send_effect_answer(inbox, { id: id, kind: "done", ok: true, value: contents }),
    Err(error) => send_effect_answer(inbox, { id: id, kind: "done", ok: false, error: show(error) })
}

fn read_clipboard_image_effect(id, inbox) = match attempt(() => gui.clipboard_image()) {
    Ok(result) => match result {
        Ok(image) => send_effect_answer(inbox, { id: id, kind: "done", ok: true, value: image }),
        Err(error) => send_effect_answer(inbox, { id: id, kind: "done", ok: false, error: show(error) })
    },
    Err(error) => send_effect_answer(inbox, { id: id, kind: "done", ok: false, error: show(error) })
}

fn read_image_info_effect(source, id, inbox) = match attempt(() => gui.image_info(source)) {
    Ok(result) => match result {
        Ok(info) => send_effect_answer(inbox, { id: id, kind: "done", ok: true, value: info }),
        Err(error) => send_effect_answer(inbox, { id: id, kind: "done", ok: false, error: show(error) })
    },
    Err(error) => send_effect_answer(inbox, { id: id, kind: "done", ok: false, error: show(error) })
}

/// Start `request` (`#{ id, fx }`), answering on `inbox`; answers
/// `handles` with what a later `cancel` needs for this id.
// The performer's work started on a task of its own: `perform` itself
// holds no `spawn`, so it runs compiled (a function with one stays on
// the tree-walker), and the task's body is one dispatch to the compiled
// workers.
fn start_effect_job(job) = if contains(LONG_LIVED_JOB_KINDS, job.k) => { let _t = spawn run_effect_job(job); () } else => run_job_on_pooled_worker(job)

// The jobs that hold their thread for a child's or a watch's life: a
// thread each, as before.
let LONG_LIVED_JOB_KINDS = ["cmd", "pty", "watch", "tree"]

// A short job (a task, a read, a write, a request, a dialog) handed to a
// worker that finished one and waits for the next, else to a new worker:
// a spawn in a large program costs milliseconds (1.5 to 4 ms measured in
// a large application), a hand-over a few hundredths of one. A worker that is busy is
// never waited for; the pool is as large as the jobs running at once.
//
// A job goes to the worker that went idle last. Each thread compiles its
// own copy of the code it runs (olang 1.0.3), so a worker costs what it
// has run: handed to the worker idle longest, a repeating job went round
// every worker of the pool, and each ended holding all of the program's
// repeating work (seven workers of 12 to 14 MB each, measured two minutes
// into a folder being written in). The latest idle first
// keeps that code on the one or two workers a quiet program needs.
//
// The others are ended as a job is handed out: a worker idle for
// `IDLE_WORKER_ENDS_AFTER_MS`, and any past the `IDLE_WORKERS_KEPT_MOST`
// that went idle last. A burst (a launch, a folder opened) starts as many
// workers as it has jobs at once; what they compiled goes with them when
// the burst is over. Only the performer ends a worker, by its channel,
// and only one it holds as idle: a worker never leaves on its own, so no
// job is ever handed to one that has gone.
//
// A worker says it is idle on `IDLE_WORKER_CHANNEL` (the performer's
// thread's cell) as `(its channel, when)`; the performer keeps those it
// has heard in `IDLE_WORKERS`, the latest last.
let IDLE_WORKER_CHANNEL = cell(())
let IDLE_WORKERS = cell([])

/// The most idle workers kept, and how long one may wait for a job (ms).
/// Three: a program's repeating jobs overlap by two or three at most
/// (a large application left alone: a check of its instance, Git's
/// status, a sample of its health), and a fourth idle worker was never handed a job
/// before its time ran out. Twenty seconds: longer than any repeating
/// job's period seen, so the workers a quiet program uses are not
/// started again each time.
share let IDLE_WORKERS_KEPT_MOST = 3
share let IDLE_WORKER_ENDS_AFTER_MS = 20000

// What a worker's channel says to end it.
let WORKER_END = "loom.worker.end"

fn idle_worker_channel() = {
    let channel = cell.get(IDLE_WORKER_CHANNEL)
    if channel != () => return channel
    let new_channel = chan.new()
    cell.set(IDLE_WORKER_CHANNEL, new_channel)
    new_channel
}

// The idle workers the performer holds with those that said so since,
// in the order they went idle (the latest last).
fn idle_workers_heard(announced) = {
    let mut idle = cell.take(IDLE_WORKERS)
    let mut more = true
    while more {
        match chan.try_recv(announced) {
            Ok(()) => { more = false },
            Ok(worker) => { idle = idle + [worker] },
            Err(error) => { more = false }
        }
    }
    idle
}

/// Of the idle workers `idle` (`[(channel, idle since)]`, the latest
/// last) at `now`: `(kept, ended)`, the ones to keep (the latest
/// `IDLE_WORKERS_KEPT_MOST` that have not waited
/// `IDLE_WORKER_ENDS_AFTER_MS`) and the ones to end.
share fn idle_workers_kept_and_ended(idle, now) = {
    let first_kept = max(0, len(idle) - IDLE_WORKERS_KEPT_MOST)
    let mut kept = []
    let mut ended = []
    for (place, worker) in enumerate(idle) {
        if place >= first_kept && now - worker[1] < IDLE_WORKER_ENDS_AFTER_MS => { kept = kept + [worker] } else => { ended = ended + [worker] }
    }
    (kept, ended)
}

// The channel of the worker to hand a job to (the one that went idle
// last), or `()` when none waits; the idle workers no longer wanted are
// ended here. No `spawn` in it, so it runs compiled.
fn take_idle_worker(announced) = {
    let idle = idle_workers_heard(announced)
    if len(idle) == 0 => { cell.set(IDLE_WORKERS, []); return () }
    let latest = idle[len(idle) - 1]
    let (kept, ended) = idle_workers_kept_and_ended(take(idle, len(idle) - 1), time.monotonic_ms())
    for worker in ended { let _told = chan.send(worker[0], WORKER_END) }
    cell.set(IDLE_WORKERS, kept)
    latest[0]
}

/// How many idle workers the performer holds now (those that said so
/// since the last job are counted in): what its tests read.
share fn idle_pool_worker_count() = {
    let idle = idle_workers_heard(idle_worker_channel())
    cell.set(IDLE_WORKERS, idle)
    len(idle)
}

fn run_job_on_pooled_worker(job) = {
    let announced = idle_worker_channel()
    let worker = take_idle_worker(announced)
    if worker == () => { let _t = spawn run_effect_worker(job, announced); return () }
    match chan.send(worker, job) { Ok(_s) => (), Err(error) => { let _t = spawn run_effect_worker(job, announced); () } }
}

// A worker: its first job, then each one handed to it while it waits,
// until the performer ends it.
fn run_effect_worker(job, idle) = {
    let own_channel = chan.new()
    let mut current_job = job
    let mut going = true
    while going {
        // the job, and what it answered, are let go before the wait: held in this loop they stayed with the worker
        // for as long as it was idle (a worker that scanned a folder kept 12 MB of its answer)
        run_effect_job_contained(current_job)
        current_job = ()
        let _s = chan.send(idle, (own_channel, time.monotonic_ms()))
        match chan.recv(own_channel) { Ok(next_job) => { if typeof(next_job) == "String" => { going = false } else => { current_job = next_job } }, Err(error) => { going = false } }
    }
    ()
}

// A job run with a raise contained, nothing of it kept.
fn run_effect_job_contained(job) = {
    let _ran = attempt(() => run_effect_job(job))
    ()
}

fn run_effect_job(job) = match job.k {
    "task" => run_task_effect(map_get(job, "fn"), job.id, job.inbox, job.tok),
    "cmd" => run_command_effect(job.p, job.id, job.inbox, job.stream, job.stdin, job.keep),
    "read" => read_file_effect(job.path, job.id, job.inbox),
    "write" => write_file_effect(job.path, job.text, job.id, job.inbox),
    "http" => run_http_effect(job.request, job.id, job.inbox, job.tok),
    "pty" => run_terminal_effect(job.p, job.id, job.inbox, job.screen),
    "watch" => watch_file_effect(job.watch, job.id, job.inbox, job.stop, job.ms),
    "tree" => watch_tree_effect(job.watch, job.id, job.inbox, job.stop, job.opts),
    "dialog" => show_dialog_effect(job.kind, job.opts, job.id, job.inbox),
    "clip" => read_clipboard_effect(job.id, job.inbox),
    "clip_image" => read_clipboard_image_effect(job.id, job.inbox),
    "image" => read_image_info_effect(job.src, job.id, job.inbox),
    _ => ()
}

share fn perform(request, inbox, handles) = {
    let id = request.id
    let effect = request.fx
    let kind = effect.fx
    if kind == "cmd" && effect.watch != () => {
        let stop = chan.new()
        start_effect_job(if effect.tree == true => { k: "tree", watch: effect.watch, id: id, inbox: inbox, stop: stop, opts: effect.wopts ?? #{} } else => { k: "watch", watch: effect.watch, id: id, inbox: inbox, stop: stop, ms: effect.ms ?? FILE_WATCH_POLL_MS })
        return map_set(handles, to_string(id), { stop: stop })
    }
    if kind == "cmd" => {
        let argv = map(effect.argv ?? [], (argument) => show(argument))
        if len(argv) == 0 => { send_effect_answer(inbox, { id: id, kind: "done", ok: false, error: "cmd: an empty argv", code: NO_EXIT_CODE }); return handles }
        let options = effect.opts ?? #{}
        let mut spawn_options = #{}
        if options.cwd != () => { spawn_options = map_set(spawn_options, "cwd", options.cwd) }
        if options.env != () => { spawn_options = map_set(spawn_options, "env", options.env) }
        if options.pty == true => {
            let mut terminal_options = #{ "rows": options.rows ?? DEFAULT_TERMINAL_ROWS, "cols": options.cols ?? DEFAULT_TERMINAL_COLUMNS }
            if options.cwd != () => { terminal_options = map_set(terminal_options, "cwd", options.cwd) }
            if options.env != () => { terminal_options = map_set(terminal_options, "env", options.env) }
            match pty.spawn(argv, terminal_options) {
                Err(error) => {
                    send_effect_answer(inbox, { id: id, kind: "done", ok: false, error: show(error), code: NO_EXIT_CODE, stdout: "", stderr: show(error) })
                    return handles
                },
                Ok(child) => {
                    start_effect_job({ k: "pty", p: child, id: id, inbox: inbox, screen: options.screen })
                    return map_set(handles, to_string(id), { pty: child })
                }
            }
        }
        let framed = options.framing == CONTENT_LENGTH_FRAMING
        if framed => { spawn_options = map_set(spawn_options, "framing", CONTENT_LENGTH_FRAMING) }
        let keep_stdin_open = options.stdin == "open"
        match spawn_process_in_group(argv[0], skip(argv, 1), spawn_options) {
            Err(error) => {
                send_effect_answer(inbox, { id: id, kind: "done", ok: false, error: show(error), code: NO_EXIT_CODE, stdout: "", stderr: show(error) })
                return handles
            },
            Ok(pair) => {
                let (child, grouped) = pair
                start_effect_job({ k: "cmd", p: child, id: id, inbox: inbox, stream: options.stream == true, stdin: if keep_stdin_open => () else => options.stdin, keep: keep_stdin_open })
                return map_set(handles, to_string(id), { proc: child, grouped: grouped, framed: framed })
            }
        }
    }
    if kind == "read_file" => { start_effect_job({ k: "read", path: show(effect.path), id: id, inbox: inbox }); return handles }
    if kind == "write_file" => { start_effect_job({ k: "write", path: show(effect.path), text: show(effect.text), id: id, inbox: inbox }); return handles }
    if kind == "http" => {
        let cancel_token = new_request_cancel_token()
        start_effect_job({ k: "http", request: effect.request, id: id, inbox: inbox, tok: cancel_token })
        return handles_with_cancel_token(handles, id, cancel_token)
    }
    if kind == "task" => {
        let cancel_token = if effect.cancellable == true => new_request_cancel_token() else => ()
        start_effect_job({ k: "task", "fn": map_get(effect, "fn"), id: id, inbox: inbox, tok: cancel_token })
        return handles_with_cancel_token(handles, id, cancel_token)
    }
    if kind == "dialog" => { start_effect_job({ k: "dialog", kind: effect.kind, opts: effect.opts ?? #{}, id: id, inbox: inbox }); return handles }
    if kind == "clipboard_read" => { start_effect_job({ k: "clip", id: id, inbox: inbox }); return handles }
    if kind == "clipboard_image" => { start_effect_job({ k: "clip_image", id: id, inbox: inbox }); return handles }
    if kind == "image_info" => { start_effect_job({ k: "image", src: effect.src, id: id, inbox: inbox }); return handles }
    handles
}

/// Cancel the request `id`: end its process tree, stop its watch, or
/// set its token (a cancellable task, an HTTP request: stopped where it
/// is). Answers `handles` without it.
share fn cancel_request(id, handles) = {
    let handle = map_get(handles, to_string(id))
    if handle == () => return handles
    if handle.proc != () => { kill_process_tree(handle.proc, handle.grouped) }
    if handle.pty != () => { let _c = pty.close(handle.pty) }
    if handle.stop != () => { let _ = chan.send(handle.stop, true) }
    if handle.tok != () => { cancel.set(handle.tok) }
    map_remove(handles, to_string(id))
}

/// Write a `write_stream` effect's text to its stream's child (the
/// request `effect.id`): one framed message, or the text as it is. A stream
/// that ended (or a test's, with no child) takes nothing.
share fn write_stream_to(handles, effect) = {
    let handle = map_get(handles, to_string(effect.id))
    if handle.pty != () => {
        let _w = pty.write(handle.pty, if typeof(effect.text) == "String" => effect.text else => show(effect.text))
    }
    if handle.proc != () => {
        let stream_text = show(effect.text)
        let _w = if handle.framed == true => proc.write_frame(handle.proc, stream_text) else => proc.write(handle.proc, stream_text)
    }
    ()
}

/// The effects done at once, with no answer: the clipboard, a URL, a
/// file opened in its program, a path shown in the file manager.
share fn perform_direct(effect) = {
    let kind = effect.fx
    if kind == "clipboard_write" => { let _c = gui.clipboard_write(show(effect.text)) }
    else if kind == "open_url" || kind == "reveal" || kind == "open_path" => {
        let target = show(if kind == "open_url" => effect.url else => effect.path)
        let os_name = os.os_type()
        let argv = if os_name == "macos" => (if kind == "reveal" => ["open", "-R", target] else => ["open", target])
            else if os_name == "windows" => (if kind == "reveal" => ["explorer", "/select," + target] else => ["cmd", "/c", "start", "", target])
            else => ["xdg-open", if kind == "reveal" => fs.dirname(target) else => target]
        let _p = proc.spawn(argv, #{})
    }
    ()
}

/// Resize a `resize_stream` effect's pseudo-terminal (the request
/// `effect.id`); a stream that ended, or is not a terminal's, takes nothing.
share fn resize_stream_to(handles, effect) = {
    let handle = map_get(handles, to_string(effect.id))
    if handle.pty != () => { let _r = pty.resize(handle.pty, effect.rows, effect.cols) }
    ()
}

// ── an app's performer ───────────────────────────────────────────────

/// An app's performer for `run(program, #{ perform })` and `drive`, as a
/// record. `spec`:
///
/// - `perform(req, inbox, handles) -> handles` (needed): starts the
///   request `#{ id, fx }`, as Loom's own `perform` does;
/// - `kinds`: the effect kinds it takes. A name of Loom's asynchronous
///   kinds (`ASYNC_EFFECTS`: `cmd` — with streams, terminals and watches
///   —, `read_file`, `write_file`, `http`, `task`, `dialog`,
///   `clipboard_read`, `clipboard_image`, `image_info`) takes that kind
///   from Loom's performer; `"builtin"` takes them all; any other name is
///   a kind of the app's own, which the engine then keys, owns, times out
///   and cancels as one of Loom's (its key `fx.key`, else its tag) instead
///   of refusing. Default `["builtin"]`. A kind not taken stays with
///   Loom's `perform`, whose workers start only when it is handed one;
/// - `cancel(id, handles) -> handles`: a request of the app's let go
///   (superseded, its owner gone, `cancel(key)`, its timeout, the
///   program's end). Default Loom's `cancel_request` (it reads `proc`,
///   `pty`, `stop`, `tok` in the request's handle). Loom removes the
///   handle after it either way;
/// - `write_stream(handles, fx)`, `resize_stream(handles, fx)`: a write to
///   (a resize of) a stream of the app's, the request `fx.id`. Default
///   Loom's `write_stream_to` / `resize_stream_to`.
///
/// A plain function is `#{ perform: f }`: every built-in kind, Loom's
/// cancel, write and resize, as before. The contract is SPEC.md §8.1.
share fn performer(spec) = routed_performer(spec)

// What Loom's own performer is, as a record.
fn loom_own_performer() = { perform: perform, kinds: ASYNC_EFFECTS, adds: [], all: true, own: true, pf_routed: true,
                  cancel: cancel_request, write_stream: write_stream_to, resize_stream: resize_stream_to }

/// The performer `spec` as Loom routes by it: `()` (Loom's own), a function
/// (every built-in kind), or a record (`performer`). Answers `#{ perform,
/// kinds, adds, all, cancel, write_stream, resize_stream }`: `kinds` the
/// built-in kinds it takes, `adds` its own new kinds, `all` whether it
/// takes every built-in kind (Loom's performer is then never called).
share fn routed_performer(spec) = {
    if spec == () => return loom_own_performer()
    if typeof(spec) != "Function" && spec.pf_routed == true => return spec
    if typeof(spec) == "Function" => return { perform: spec, kinds: ASYNC_EFFECTS, adds: [], all: true, own: false, pf_routed: true,
                                            cancel: cancel_request, write_stream: write_stream_to, resize_stream: resize_stream_to }
    if spec.perform == () => raise("loom: a performer record needs `perform`: (req, inbox, handles) => handles")
    let named = map((spec.kinds ?? [BUILTIN_KINDS_NAME]), (kind) => show(kind))
    let kinds = if contains(named, BUILTIN_KINDS_NAME) => ASYNC_EFFECTS else => filter(ASYNC_EFFECTS, (kind) => contains(named, kind))
    let adds = filter(named, (kind) => kind != BUILTIN_KINDS_NAME && !contains(ASYNC_EFFECTS, kind))
    { perform: spec.perform, kinds: kinds, adds: adds, all: len(kinds) == len(ASYNC_EFFECTS), own: false, pf_routed: true,
       cancel: spec.cancel ?? cancel_request, write_stream: spec.write_stream ?? write_stream_to, resize_stream: spec.resize_stream ?? resize_stream_to }
}

/// The kinds of its own a performer adds (`performer`'s `kinds` that are
/// not Loom's): what the engine takes as asynchronous besides
/// `ASYNC_EFFECTS` (`new_runtime`'s `kinds`).
share fn performer_added_kinds(spec) = if spec == () || typeof(spec) == "Function" => [] else => routed_performer(spec).adds

// Whether the request `effect` goes to the app's performer `routed`.
share fn performer_takes_effect(routed, effect) = routed.all || contains(routed.kinds, effect.fx) || contains(routed.adds, effect.fx)
