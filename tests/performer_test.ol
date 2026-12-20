//! An app's performer (lib/perform.ol's `performer`, SPEC.md §8.1): it
//! takes the kinds it claims — Loom's own, and kinds of its own the
//! engine then keys, owns and cancels as Loom's — and Loom's performer
//! is never handed them. Each test drives a program against a fake
//! performer that answers on the inbox at once and writes down what it
//! was asked: requests, cancels, writes and resizes, in order.
use lib.view { window, column, text }
use lib.effects { task, read_file, stream, write_stream, resize_stream, cancel, after, quit }
use lib.run { run }
use lib.perform { perform, performer, routed_performer }
use lib.test { drive, model, post, settle }

// What the fake was asked, in order: (what, id, detail).
let FAKE_LOG = cell([])
// The positions in one entry of the log.
let LOG_WHAT = 0
let LOG_ID = 1
let LOG_DETAIL = 2
// Waiting for Loom's own performer to read a file: the turns tried, and the wait between two.
let READ_TURNS_MAX = 200
let READ_TURN_WAIT_MS = 5

fn log_fake_call(entry) = { cell.set(FAKE_LOG, cell.get(FAKE_LOG) + [entry]); () }
fn fake_log() = cell.get(FAKE_LOG)
fn clear_fake_log() = { cell.set(FAKE_LOG, []); () }

fn send_answer(inbox, answer) = { let _ = chan.send(inbox, { src: "fx", answer: answer }); () }

// The fake's perform: a task answers "fake:" + its tag, an ask its
// structured refusal, a stream nothing (it runs until let go); each
// request's handle a drop guard the test can hear.
fn fake_perform(guards) = (request, inbox, handles) => {
    let effect = request.fx
    log_fake_call(("perform", request.id, effect.fx))
    let id = request.id
    if effect.fx == "ws_ask" => send_answer(inbox, { id: id, kind: "done", ok: false, error: { kind: "deadline", detail: "2 ms late" } })
    else if effect.fx == "cmd" && (effect.opts ?? #{}).stream == true => ()
    else if effect.fx == "task" && effect.tag == "slow" => ()
    else => send_answer(inbox, { id: id, kind: "done", ok: true, value: "fake:" + show(effect.tag) })
    map_set(handles, to_string(id), { guard: chan.on_drop(guards, id) })
}

fn fake_performer(kinds, guards) = performer({
    perform: fake_perform(guards),
    kinds: kinds,
    cancel: (id, handles) => { log_fake_call(("cancel", id, ())); handles },
    write_stream: (handles, effect) => { log_fake_call(("write", effect.id, effect.text)); () },
    resize_stream: (handles, effect) => { log_fake_call(("resize", effect.id, (effect.rows, effect.cols))); () }
})

fn dropped_guard_ids(guards) = {
    let mut dropped_ids = []
    let mut has_more = true
    while has_more { match chan.try_recv(guards) { Ok(()) => { has_more = false }, Ok(id) => { dropped_ids = dropped_ids + [id] }, Err(error) => { has_more = false } } }
    dropped_ids
}

// A program that does what it is posted and writes down every answer.
let PERFORMED_PROGRAM = {
    name: "Performed",
    init: (args) => ({ heard: [], ep: (), lines: false }, []),
    update: (state, message) => match message.tag {
        "ask" => (state, [{ fx: "ws_ask", tag: "asked", owner: () }]),
        "task" => (state, [task("job", () => "loom's")]),
        "slow" => (state, [task("slow", () => "never")]),
        "drop_slow" => (state, [cancel("slow")]),
        "read" => (state, [read_file("file", "/etc/hosts")]),
        "open" => (map_set(state, "ep", message.arg), []),
        "close" => (map_set(state, "ep", ()), []),
        "say" => (state, [write_stream("lsp", "one"), write_stream("lsp", "two"), resize_stream("lsp", 30, 100)]),
        _ => (map_set(state, "heard", state.heard + [{ tag: message.tag, result: message.result, error: message.error }]), [])
    },
    view: (state) => window("w", { title: "P", size: (200, 100) }, column(#{}, [text("n", to_string(len(state.heard)))])),
    subscriptions: (state) => if state.ep == () => [] else => [stream("lsp", ["lsp-server"], { stdin: "open", epoch: state.ep })]
}

// A message posted, then a turn (as a `send` would be followed): the
// subscriptions it changed are started and stopped.
fn post_then_turn(session, message) = {
    let posted = post(session, message)
    let _t = chan.send(posted.inbox, { src: "tick", now: posted.now })
    settle(posted)
}

fn heard_with_tag(session, tag) = filter(model(session).heard, (h) => h.tag == tag)

test "a kind of the app's own is refused without a performer that adds it, and performed with one: its error as the performer said it" {
    clear_fake_log()
    let bare_session = drive(PERFORMED_PROGRAM, { unanswered: "pending" })
    match attempt(() => post(bare_session, "ask")) {
        Ok(value) => assert(false, "an unknown kind is refused"),
        Err(error) => assert(str.contains(show(error), "unknown effect \"ws_ask\""), show(error))
    }
    let guards = chan.new()
    let session = post(drive(PERFORMED_PROGRAM, { perform: fake_performer(["ws_ask"], guards) }), "ask")
    let answer = first(heard_with_tag(session, "asked"))
    assert(answer != (), "answered")
    // a record, not its show: a kind of the app's own keeps its error's shape
    assert_eq(answer.error.kind, "deadline")
    assert_eq(answer.error.detail, "2 ms late")
    assert_eq(map(fake_log(), (entry) => entry[LOG_DETAIL]), ["ws_ask"])
    // its last answer came: the handle let go, its guard heard
    assert_eq(len(dropped_guard_ids(guards)), 1)
}

test "a performer that claims every built-in kind takes tasks, reads and streams; Loom's performer is handed none" {
    clear_fake_log()
    let guards = chan.new()
    let answered = post(post(drive(PERFORMED_PROGRAM, { perform: fake_performer(["builtin"], guards) }), "task"), "read")
    // the fake's answers, not the task's own function's or the file's text
    assert_eq(first(heard_with_tag(answered, "job")).result, "fake:job")
    assert_eq(first(heard_with_tag(answered, "file")).result, "fake:file")
    let said = post(post_then_turn(answered, { tag: "open", arg: 1 }), "say")
    let log = fake_log()
    let stream_id = first(filter(log, (entry) => entry[LOG_WHAT] == "perform" && entry[LOG_DETAIL] == "cmd"))[LOG_ID]
    // writes in the order the program asked, then the resize, each by the stream's id
    assert_eq(filter(log, (entry) => entry[LOG_WHAT] != "perform"), [("write", stream_id, "one"), ("write", stream_id, "two"), ("resize", stream_id, (30, 100))])
    assert_eq(map(filter(log, (entry) => entry[LOG_WHAT] == "perform"), (entry) => entry[LOG_DETAIL]), ["task", "read_file", "cmd"])
}

test "a stream's new epoch: the old one let go before the new one starts; writes go to the new one" {
    clear_fake_log()
    let guards = chan.new()
    // one binding, rebound: an older session kept would hold the handles
    let mut session = post_then_turn(drive(PERFORMED_PROGRAM, { perform: fake_performer(["builtin"], guards) }), { tag: "open", arg: 1 })
    let old_id = first(filter(fake_log(), (entry) => entry[LOG_WHAT] == "perform"))[LOG_ID]
    clear_fake_log()
    session = post(post_then_turn(session, { tag: "open", arg: 2 }), "say")
    let log = fake_log()
    assert_eq(log[0], ("cancel", old_id, ()))
    assert_eq((log[1][LOG_WHAT], log[1][LOG_DETAIL]), ("perform", "cmd"))
    let new_id = log[1][LOG_ID]
    assert(new_id != old_id)
    assert_eq(map(filter(log, (entry) => entry[LOG_WHAT] == "write"), (entry) => entry[LOG_ID]), [new_id, new_id])
    // the old stream's handle was removed after its cancel: its guard heard
    assert_eq(dropped_guard_ids(guards), [old_id])
    // and leaving the list lets the new one go
    clear_fake_log()
    session = post_then_turn(session, "close")
    assert_eq(fake_log(), [("cancel", new_id, ())])
    assert_eq(dropped_guard_ids(guards), [new_id])
}

test "a cancel by key reaches the performer that took the request, and its late answer is dropped" {
    clear_fake_log()
    let guards = chan.new()
    let mut session = post(drive(PERFORMED_PROGRAM, { perform: fake_performer(["task"], guards) }), "slow")
    let id = first(fake_log())[LOG_ID]
    let dropped = session.rt.dropped
    session = post(session, "drop_slow")
    assert_eq(last(fake_log()), ("cancel", id, ()))
    assert_eq(dropped_guard_ids(guards), [id])
    assert_eq(map_get(session.io.fx, to_string(id)), ())
    // an answer after the cancel: dropped, counted, never the program's
    let _a = chan.send(session.inbox, { src: "fx", answer: { id: id, kind: "done", ok: true, value: "late" } })
    session = settle(session)
    assert_eq(heard_with_tag(session, "slow"), [])
    assert_eq(session.rt.dropped, dropped + 1)
}

test "a performer that claims only tasks: a read stays with Loom's performer, a task is the app's" {
    clear_fake_log()
    let guards = chan.new()
    let read_session = post(drive(PERFORMED_PROGRAM, { perform: fake_performer(["task"], guards) }), "read")
    // Loom's own performer read the file on its worker: the answer comes from there
    let mut session = read_session
    let mut turns = 0
    while len(heard_with_tag(session, "file")) == 0 && turns < READ_TURNS_MAX { session = settle(session); turns = turns + 1; let _w = chan.recv_timeout(chan.new(), { timeout_ms: READ_TURN_WAIT_MS }) }
    let file_answer = first(heard_with_tag(session, "file"))
    assert(file_answer != () && typeof(file_answer.result) == "String" && file_answer.result != "fake:file", "read by Loom")
    assert_eq(fake_log(), [])
    let tasked = post(session, "task")
    assert_eq(first(heard_with_tag(tasked, "job")).result, "fake:job")
}

test "a plain function is a performer of every built-in kind with Loom's cancel; a record without perform is refused" {
    let plain = routed_performer((request, inbox, handles) => handles)
    assert_eq((plain.all, plain.adds), (true, []))
    let routed = routed_performer(performer({ perform: perform, kinds: ["task", "ws_send", "ws_ask"] }))
    assert_eq((routed.all, routed.kinds, routed.adds), (false, ["task"], ["ws_send", "ws_ask"]))
    assert_eq(routed_performer(()).all, true)
    match attempt(() => performer({ kinds: ["task"] })) {
        Ok(value) => assert(false, "refused"),
        Err(error) => assert(str.contains(show(error), "needs `perform`"), show(error))
    }
}

test "the real loop: the program's end lets every request of the app's go, a stream with no handle too" {
    clear_fake_log()
    let guards = chan.new()
    let fake = performer({ perform: (request, inbox, handles) => { log_fake_call(("perform", request.id, request.fx.fx)); handles },
                            cancel: (id, handles) => { log_fake_call(("cancel", id, ())); handles } })
    let program = { name: "Ends", init: (args) => (0, [after(20, "q")]), update: (state, message) => (state, [quit(0)]),
                     view: (state) => window("w", { title: "E", size: (100, 60) }, text("t", "x")),
                     subscriptions: (state) => [stream("tail", ["sleep", "5"])] }
    let exit_code = run(program, { headless: (100, 60), exit: false, max_ms: 3000, perform: fake })
    assert_eq(exit_code, 0)
    let stream_id = first(fake_log())[LOG_ID]
    assert_eq(fake_log(), [("perform", stream_id, "cmd"), ("cancel", stream_id, ())])
}
