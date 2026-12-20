//! A cancel stops the work, not only its answer: a task asked with
//! `cancellable: true` and an HTTP request run under a token of their
//! own, which `cancel_request` sets; a task not asked runs to its end
//! (a write cut half way would cost what was there).
use lib.perform { perform, cancel_request }
use lib.effects { task }

// How long a test waits for an answer that must come.
let ANSWER_WAIT_MS = 2000
// How long one look at the inbox waits.
let RECEIVE_POLL_MS = 5

fn new_request(id, effect) = { id: id, fx: effect }

// The `done` answer for `id`, or `()` after `wait_ms`.
fn wait_for_done_answer(inbox, id, wait_ms) = {
    let deadline = time.monotonic() + to_float(wait_ms)
    while time.monotonic() < deadline {
        match chan.recv_timeout(inbox, { timeout_ms: RECEIVE_POLL_MS }) {
            Ok(received) => if received.answer != () && received.answer.id == id && received.answer.kind == "done" => return received.answer,
            Err(timeout) => ()
        }
    }
    ()
}

fn spin_forever() = { let mut n = 0; while true { n = n + 1 }; n }

test "a cancellable task stops where it is within 100 ms; its answer says cancelled" {
    let inbox = chan.new()
    let effect = task("t", spin_forever, { cancellable: true })
    assert_eq(effect.cancellable, true)
    let handles = perform(new_request(1, effect), inbox, #{})
    assert(map_get(handles, "1").tok != (), "a token kept for the cancel")
    assert_eq(wait_for_done_answer(inbox, 1, 150), (), "still spinning")
    let cancelled_at = time.monotonic()
    let handles_after_cancel = cancel_request(1, handles)
    let answer = wait_for_done_answer(inbox, 1, ANSWER_WAIT_MS)
    let elapsed_ms = time.monotonic() - cancelled_at
    assert(answer != (), "it ended")
    assert(elapsed_ms < 100.0, "stopped in " + to_string(elapsed_ms) + " ms")
    assert_eq((answer.ok, answer.error, answer.cancelled), (false, "cancelled", true))
    assert_eq(map_get(handles_after_cancel, "1"), ())
}

test "a task not asked to be cancellable runs to its end; one that is answers its value when not cancelled" {
    let inbox = chan.new()
    let gate = chan.new()
    let plain = task("t", () => { let _g = chan.recv(gate); "finished" })
    assert_eq(plain.cancellable, false)
    let handles = perform(new_request(2, plain), inbox, #{})
    assert_eq(map_get(handles, "2"), (), "no handle: nothing to stop")
    let _h = cancel_request(2, handles)
    let _s = chan.send(gate, "go")
    assert_eq(wait_for_done_answer(inbox, 2, ANSWER_WAIT_MS).value, "finished")
    let handles_of_third = perform(new_request(3, task("t", () => 40 + 2, { cancellable: true })), inbox, #{})
    assert_eq(wait_for_done_answer(inbox, 3, ANSWER_WAIT_MS).value, 42)
}

test "a cancellable task's walk stops between its steps" {
    let root = fs.join(os.temp_dir(), "loom-cancel-walk-" + to_string(os.pid()))
    let _r = fs.remove_dir_all(root)
    let _m = os.exec(["/bin/bash", "-c", "mkdir -p " + root + " && cd " + root + " && mkdir -p d{0..99} && touch d{0..99}/f{0..299}"])
    let inbox = chan.new()
    // the walk again and again: longer than the test waits
    let handles = perform(new_request(4, task("t", () => { let mut n = 0; while true { n = n + len(unwrap(fs.walk(root))) }; n }, { cancellable: true })), inbox, #{})
    assert_eq(wait_for_done_answer(inbox, 4, 100), ())
    let cancelled_at = time.monotonic()
    let _c = cancel_request(4, handles)
    let answer = wait_for_done_answer(inbox, 4, ANSWER_WAIT_MS)
    let elapsed_ms = time.monotonic() - cancelled_at
    let _x = fs.remove_dir_all(root)
    assert(answer.cancelled == true, show(answer))
    assert(elapsed_ms < 100.0, "stopped in " + to_string(elapsed_ms) + " ms")
}

test "an HTTP request keeps a token: its cancel lets it go" {
    let inbox = chan.new()
    let handles = perform(new_request(5, { fx: "http", tag: "h", request: { method: "GET", url: "http://127.0.0.1:1/", timeout_ms: 500 } }), inbox, #{})
    assert(map_get(handles, "5").tok != ())
    let _a = wait_for_done_answer(inbox, 5, ANSWER_WAIT_MS)
    assert_eq(map_get(cancel_request(5, handles), "5"), ())
}
