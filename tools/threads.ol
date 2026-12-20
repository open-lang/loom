// tools/threads.ol — the threads a small Loom app holds while 24 tasks
// run at once and a stream is open: with Loom's own performer,
// and with an app's performer that claims every kind (lib/perform.ol's
// `performer`), here a pool of its own with two workers, as an app's
// scheduler would be. Each mode in a process of its own (Loom's workers
// stay for the process's life):
//
//   olang tools/threads.ol loom
//   olang tools/threads.ol claim
use lib.view { window, column, text }
use lib.effects { task, after, stream, quit }
use lib.perform { performer, cancel_request }
use lib.run { run }

let MODE = if len(os.args()) > 1 => os.args()[1] else => "loom"
let TASK_COUNT = 24
let POOL_WORKERS = 2

fn process_thread_count() = match os.exec(["ps", "-M", to_string(os.pid())]) {
    Ok(listing) => len(filter(str.split(listing.stdout, "\n"), (l) => str.trim(l) != "")) - 1,
    Err(e) => -1
}

// The app's pool: POOL_WORKERS workers taking jobs from one channel, answering
// on the inbox as Loom's performer does; started before the loop, so
// they count in the baseline.
let JOB_QUEUE = chan.new()

fn run_pool_worker(jobs) = {
    let mut going = true
    while going {
        match chan.recv(jobs) {
            Ok(job) => {
                let job_function = job.f
                let answer = match attempt(() => job_function()) {
                    Ok(v) => { id: job.id, kind: "done", ok: true, value: v },
                    Err(e) => { id: job.id, kind: "done", ok: false, error: e }
                }
                let _s = chan.send(job.inbox, { src: "fx", answer: answer })
            },
            Err(e) => { going = false }
        }
    }
    ()
}

fn start_worker_pool() = { for i in range(0, POOL_WORKERS) { let _t = spawn run_pool_worker(JOB_QUEUE) }; () }

// Every kind claimed: a task to the pool; a stream stands open (its
// child's reads would be the app's I/O loop's); the rest answered at once.
fn perform_with_worker_pool(request, inbox, handles) = {
    let effect = request.fx
    if effect.fx == "task" => { let _s = chan.send(JOB_QUEUE, { id: request.id, f: map_get(effect, "fn"), inbox: inbox }) }
    else if effect.fx == "cmd" && (effect.opts ?? #{}).stream == true => ()
    else => { let _s = chan.send(inbox, { src: "fx", answer: { id: request.id, kind: "done", ok: true, value: () } }) }
    handles
}

let THREADS_PROGRAM = {
    name: "Threads",
    init: (arguments) => ({ done: 0, base: process_thread_count(), peak: 0 },
                    map(range(0, TASK_COUNT), (i) => task("t" + to_string(i), () => { time.sleep(300); i })) + [after(150, "count")]),
    update: (model, message) => match message.tag {
        "count" => (map_set(model, "peak", max(model.peak, process_thread_count())), if model.done < TASK_COUNT => [after(50, "count")] else => []),
        _ => {
            let counted = map_set(model, "done", model.done + 1)
            if counted.done == TASK_COUNT => {
                println(MODE + ": threads before the loop " + to_string(model.base) + ", at the most while " + to_string(TASK_COUNT) + " tasks ran and a stream was open " + to_string(max(model.peak, process_thread_count())))
                (counted, [quit(0)])
            } else => (counted, [])
        }
    },
    view: (model) => window("w", { title: "Threads", size: (200, 100) }, column(#{}, [text("n", to_string(model.done))])),
    subscriptions: (model) => [stream("tail", ["sleep", "5"])]
}

if MODE == "claim" => { start_worker_pool() }
let exit_code = run(THREADS_PROGRAM, { headless: (200, 100), exit: false, max_ms: 10000,
                        perform: if MODE == "claim" => performer({ perform: perform_with_worker_pool, kinds: ["builtin"] }) else => () })
os.exit(exit_code ?? 0)
