//! A folder's tree watched (`watch_tree`): the subscription as the
//! engine starts it, a batch heard as the program's message, a watch
//! that cannot start heard once, and the performer's real watch
//! (olang's `fs.watch`) over a temporary folder.
use lib.view { window, column, text }
use lib.effects { watch_tree, watch_tree_ok, watch_file }
use lib.perform { perform, cancel_request }
use lib.test { drive, model, tree_changed, tree_ready, tree_watch_failed, file_changed, settle }

let WATCHED_ROOT = "/tmp/loom-watch-root"

let WATCH_PROGRAM = {
    name: "Watch",
    init: (arguments) => ({ heard: [], on: true }, []),
    update: (state, message) => match message.tag {
        "tree" => (map_set(state, "heard", state.heard + [message.arg]), []),
        "file" => (map_set(state, "heard", state.heard + ["file " + message.arg]), []),
        "off" => (map_set(state, "on", false), []),
        _ => (state, [])
    },
    view: (state) => window("w", { title: "Watch", size: (200, 100) }, column(#{}, [text("n", to_string(len(state.heard)))])),
    subscriptions: (state) => if state.on => [watch_tree(WATCHED_ROOT, "tree", { ignore: [".git", "target"], keep: [".git/HEAD"], settle_ms: 80 }), watch_file(WATCHED_ROOT, "file")] else => [],
    handles: ["tree", "file", "off"]
}

test "a tree watched is one effect in flight, its options with it; a file watch of the same path is another" {
    let session = drive(WATCH_PROGRAM, { unanswered: "pending" })
    let effects_in_flight = map(filter(map_values(session.rt.inflight), (r) => r.fx.watch == WATCHED_ROOT), (r) => r.fx)
    assert_eq(len(effects_in_flight), 2)
    let tree = first(filter(effects_in_flight, (fx) => fx.tree == true))
    assert_eq(tree.wopts.ignore, [".git", "target"])
    assert_eq(tree.wopts.keep, [".git/HEAD"])
    assert_eq(tree.wopts.settle_ms, 80)
}

test "a batch is the program's message: its events and rescans as they came; the file watch hears only its own" {
    let session = drive(WATCH_PROGRAM, { unanswered: "pending" })
    let after_batch = tree_changed(session, WATCHED_ROOT, [(WATCHED_ROOT + "/a.ol", "created"), { path: WATCHED_ROOT + "/src", kind: "removed", dir: true }], [WATCHED_ROOT + "/lib"])
    let heard = model(after_batch).heard
    assert_eq(len(heard), 1)
    assert_eq(heard[0].root, WATCHED_ROOT)
    assert_eq(map(heard[0].events, (e) => (e.path, e.kind, e.dir)), [(WATCHED_ROOT + "/a.ol", "created", false), (WATCHED_ROOT + "/src", "removed", true)])
    assert_eq(heard[0].rescan, [WATCHED_ROOT + "/lib"])
    let after_file_change = file_changed(after_batch, WATCHED_ROOT)
    assert_eq(last(model(after_file_change).heard), "file " + WATCHED_ROOT)
    // another folder's change: nobody watches it
    let after_other_folder = tree_changed(after_file_change, "/elsewhere", [("/elsewhere/x", "created")])
    assert_eq(len(model(after_other_folder).heard), 2)
}

test "a watch that is up says so once: ready, no events" {
    let session = tree_ready(drive(WATCH_PROGRAM, { unanswered: "pending" }), WATCHED_ROOT)
    assert_eq(model(session).heard[0].ready, true)
    assert_eq(model(session).heard[0].events, [])
}

test "a watch that cannot start is heard once with its error" {
    let session = drive(WATCH_PROGRAM, { unanswered: "pending" })
    let failed = tree_watch_failed(session, WATCHED_ROOT, "this olang has no fs.watch")
    assert_eq(model(failed).heard[0].error, "this olang has no fs.watch")
}

// The performer's own answers for request `request_id`, waited for up to
// `timeout_ms` until `is_done(lines)` holds.
fn wait_for_answer_lines(inbox, request_id, timeout_ms, is_done) = {
    let started_at = time.monotonic()
    let mut lines = []
    while time.monotonic() - started_at < timeout_ms && !is_done(lines) {
        match chan.recv_timeout(inbox, { timeout_ms: 100 }) {
            Ok(reply) => if reply.answer.id == request_id => { lines = lines + [reply.answer.line] },
            Err(e) => ()
        }
    }
    lines
}

fn check_the_real_tree() = {
    if !watch_tree_ok() || os.os_type() != "macos" => return ()
    let dir = fs.join(os.temp_dir(), "loom-watch-" + to_string(os.pid()))
    let _r = fs.remove_dir_all(dir)
    let _d = fs.create_dir_all(fs.join(dir, "target"))
    let _g = fs.write_file(fs.join(dir, "gone.ol"), "x")
    let inbox = chan.new()
    let effect = { fx: "cmd", tag: "loom.watch", argv: [], watch: dir, tree: true, wopts: { ignore: ["target"], settle_ms: 80 } }
    let handles = perform({ id: 7, fx: effect }, inbox, #{})
    time.sleep(300)
    let _a = fs.write_file(fs.join(dir, "a.ol"), "1")
    let _s = fs.create_dir_all(fs.join(dir, "src"))
    let _b = fs.write_file(fs.join(dir, "src/b.ol"), "2")
    let _t = fs.write_file(fs.join(dir, "target/out"), "3")
    let _x = fs.remove_file(fs.join(dir, "gone.ol"))
    let said = (lines) => join(map(lines, (l) => join(map(l.events ?? [], (e) => e.kind + " " + str.substring(e.path, str.length(dir) + 1, str.length(e.path))), "\n")), "\n")
    let lines = wait_for_answer_lines(inbox, 7, 3000, (ls) => str.contains(said(ls), "removed gone.ol") && str.contains(said(ls), "src/b.ol"))
    assert_eq(first(lines).ready, true)
    let said_text = said(lines)
    assert(str.contains(said_text, "created a.ol"), said_text)
    assert(str.contains(said_text, "created src/b.ol"), said_text)
    assert(str.contains(said_text, "removed gone.ol"), said_text)
    assert(!str.contains(said_text, "target"), said_text)
    let remaining_handles = cancel_request(7, handles)
    time.sleep(400)
    let _c = fs.write_file(fs.join(dir, "after.ol"), "4")
    let more = wait_for_answer_lines(inbox, 7, 600, (ls) => false)
    assert_eq(len(more), 0)
    let _r2 = fs.remove_dir_all(dir)
}

test "the performer watches the real tree: files made, a folder with a file, one removed, the ignored left out; cancelled, it stops" {
    check_the_real_tree()
}

test "a folder that is not there is said once as an error" {
    if !watch_tree_ok() => return ()
    let inbox = chan.new()
    let effect = { fx: "cmd", tag: "loom.watch", argv: [], watch: "/no/such/folder/loom", tree: true, wopts: #{} }
    let handles = perform({ id: 9, fx: effect }, inbox, #{})
    let lines = wait_for_answer_lines(inbox, 9, 2000, (ls) => len(ls) > 0)
    assert_eq(len(lines), 1)
    assert(lines[0].error != ())
    let _h = cancel_request(9, handles)
}
