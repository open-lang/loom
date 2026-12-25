//! The performer's short jobs run on workers kept between jobs (a
//! spawn in a large program costs milliseconds): every job answers, a
//! job never waits behind one that is still running, and a worker that
//! finished takes the next: the one that went idle last, so a program's
//! repeating jobs stay on the workers that have run them. Idle workers
//! past the few kept are ended as a job is handed out, and no job is
//! lost to one that was.
use lib.perform { perform, idle_pool_worker_count, idle_workers_kept_and_ended, IDLE_WORKERS_KEPT_MOST, IDLE_WORKER_ENDS_AFTER_MS }

// One wait for an answer, and how many waits before giving up (10 s in all).
let ANSWER_WAIT_MS = 50
let ANSWER_WAITS_MAX = 200

fn task_request(id, job) = { id: id, fx: { fx: "task", tag: "t", "fn": job } }

// The answers that came, by id, until `ids` have each come (or 10 s).
fn answers_by_id(inbox, ids) = {
    let mut answers = #{}
    let mut polls = 0
    while len(filter(ids, (i) => map_get(answers, to_string(i)) == ())) > 0 && polls < ANSWER_WAITS_MAX {
        match chan.recv_timeout(inbox, { timeout_ms: ANSWER_WAIT_MS }) {
            Ok(received) => { if received.answer != () => { answers = map_set(answers, to_string(received.answer.id), received.answer) } },
            Err(error) => ()
        }
        polls = polls + 1
    }
    answers
}

fn answer_for(inbox, id) = map_get(answers_by_id(inbox, [id]), to_string(id))

test "a task answers; one still running does not hold the next; a finished worker takes another" {
    let inbox = chan.new()
    let gate = chan.new()
    // a job that waits until the test lets it go
    let _h = perform(task_request(1, () => chan.recv(gate)), inbox, #{})
    let _h2 = perform(task_request(2, () => 40 + 2), inbox, #{})
    let second_answer = answer_for(inbox, 2)
    assert_eq(second_answer.value, 42)
    let _g = chan.send(gate, "go")
    let first_answer = answer_for(inbox, 1)
    assert_eq(first_answer.ok, true)
    // many in a row, each answered with its own value
    for i in range(3, 40) { let _h3 = perform(task_request(i, () => i * 2), inbox, #{}) }
    let answers = answers_by_id(inbox, range(3, 40))
    assert_eq(map(range(3, 40), (i) => map_get(answers, to_string(i)).value), map(range(3, 40), (i) => i * 2))
    // a raise is the job's answer, and the worker goes on
    let _h4 = perform(task_request(50, () => raise("no")), inbox, #{})
    assert_eq(answer_for(inbox, 50).ok, false)
    let _h5 = perform(task_request(51, () => "after"), inbox, #{})
    assert_eq(answer_for(inbox, 51).value, "after")
}

// The spawned threads waiting now: a thread's name → what it waits on.
fn waiting_threads() = fold(task.parked(), #{}, (waiting, parked) => map_set(waiting, show(parked.thread), show(parked.on)))

// The thread whose wait is not what `before` says (it began to wait, or waits on something else): polled, since a
// worker takes a job a moment after it is handed over.
fn thread_that_moved(before) = {
    let mut moved = ()
    let mut polls = 0
    while moved == () && polls < ANSWER_WAITS_MAX {
        let now = waiting_threads()
        moved = first(filter(map_keys(now), (thread) => map_get(before, thread) != map_get(now, thread)))
        if moved == () => { let _waited = chan.recv_timeout(chan.new(), { timeout_ms: 10 }) }
        polls = polls + 1
    }
    moved
}

// Waits until no thread has begun or changed a wait for `SETTLED_POLLS` polls. A worker from the test before that goes
// idle late would be taken for the one that got this test's job.
let SETTLED_POLLS = 30
fn wait_for_settled_workers() = {
    let mut waiting = waiting_threads()
    let mut same = 0
    let mut polls = 0
    while same < SETTLED_POLLS && polls < ANSWER_WAITS_MAX * 5 {
        let _waited = chan.recv_timeout(chan.new(), { timeout_ms: 10 })
        let now = waiting_threads()
        same = if now == waiting => same + 1 else => 0
        waiting = now
        polls = polls + 1
    }
}

// Waits until the performer holds `count` idle workers (a worker says it is idle a moment after its answer).
fn idle_workers_reach(count) = {
    let mut polls = 0
    while idle_pool_worker_count() != count && polls < ANSWER_WAITS_MAX { let _waited = chan.recv_timeout(chan.new(), { timeout_ms: 10 }); polls = polls + 1 }
    idle_pool_worker_count()
}

test "the worker that went idle last takes the next job; the idle workers past the few kept are ended, and every job after is still answered" {
    let inbox = chan.new()
    // more jobs at once than idle workers are kept, each waiting on a gate of its own: a worker each
    let together = IDLE_WORKERS_KEPT_MOST + 3
    let gates = map(range(0, together), (number) => chan.new())
    let mut workers = []
    wait_for_settled_workers()
    for number in range(0, together) {
        let before = waiting_threads()
        let gate = gates[number]
        let _started = perform(task_request(100 + number, () => chan.recv(gate)), inbox, #{})
        workers = workers + [thread_that_moved(before)]
    }
    assert_eq((len(col.unique(workers)), len(filter(workers, (worker) => worker == ()))), (together, 0), "a worker a job running at once: " + show(workers))
    // let go one after another: they go idle in that order
    for number in range(0, together) {
        let _go = chan.send(gates[number], "go")
        assert_eq(answer_for(inbox, 100 + number).ok, true)
        assert_eq(idle_workers_reach(number + 1), number + 1)
    }
    // the next job: the worker that went idle last takes it, and the idle workers past the few kept are ended
    let before_next = waiting_threads()
    let next_gate = chan.new()
    let _next = perform(task_request(200, () => chan.recv(next_gate)), inbox, #{})
    assert_eq(thread_that_moved(before_next), last(workers))
    assert_eq(idle_pool_worker_count(), IDLE_WORKERS_KEPT_MOST)
    let _waited = chan.recv_timeout(chan.new(), { timeout_ms: 200 })
    let still_waiting = waiting_threads()
    let ended = take(workers, together - 1 - IDLE_WORKERS_KEPT_MOST)
    assert_eq(filter(ended, (worker) => map_get(still_waiting, worker) != ()), [], "the workers idle longest have ended")
    assert_eq(len(filter(col.slice(workers, together - 1 - IDLE_WORKERS_KEPT_MOST, together - 1), (worker) => map_get(still_waiting, worker) != ())), IDLE_WORKERS_KEPT_MOST, "the latest idle are kept, waiting")
    // jobs go on being answered: the kept workers, then new ones when more run at once than are idle
    let _go = chan.send(next_gate, "go")
    assert_eq(answer_for(inbox, 200).ok, true)
    for number in range(300, 330) { let _started = perform(task_request(number, () => number + 1), inbox, #{}) }
    let answers = answers_by_id(inbox, range(300, 330))
    assert_eq(map(range(300, 330), (number) => map_get(answers, to_string(number)).value), map(range(300, 330), (number) => number + 1))
}

test "which idle workers are kept: the few that went idle last, and of those only the ones that have not waited too long" {
    // (a worker here is its name and when it went idle)
    let idle = map(range(0, IDLE_WORKERS_KEPT_MOST + 2), (number) => ("w" + to_string(number), number * 1000))
    let names = (workers) => map(workers, (worker) => worker[0])
    let latest = names(skip(idle, 2))
    // soon after the last went idle: the latest few are kept, the two before them ended
    let (kept, ended) = idle_workers_kept_and_ended(idle, (IDLE_WORKERS_KEPT_MOST + 2) * 1000)
    assert_eq((names(kept), names(ended)), (latest, ["w0", "w1"]))
    // once the oldest of the kept has waited its time, it is ended too; later, all of them
    let (kept_later, ended_later) = idle_workers_kept_and_ended(idle, 2000 + IDLE_WORKER_ENDS_AFTER_MS)
    assert_eq((names(kept_later), names(ended_later)), (skip(latest, 1), ["w0", "w1", "w2"]))
    assert_eq(names(idle_workers_kept_and_ended(idle, 1000000 + IDLE_WORKER_ENDS_AFTER_MS)[0]), [])
    assert_eq(idle_workers_kept_and_ended([], 5), ([], []))
}
