//! A frame's own work, kept cheap: the pass over every placement (the
//! regions that follow their end and those that ask where they are
//! scrolled, found in one pass, two of each in a window), the view's
//! memo, whose hits cost the same each however many there are, and the
//! wheel: one frame a turn of it, the region's offset said before it, a
//! group still under the pointer held.
use lib.view { window, column, row, text, scroll, button, memo, start_memo_frame, memo_size }
use lib.message { msg }
use lib.test { drive, model, click, scroll_by, scroll_at, node, hover, bounds, advance, pointer_at }
use lib.effects { every }

fn regions_program() = {
    init: (arguments) => ({ n: 20, said: [] }, []),
    update: (state, message) => match message.tag {
        "add" => (map_set(state, "n", state.n + 5), []),
        _ => (map_set(state, "said", state.said + [(message.tag, message.arg)]), [])
    },
    view: (state) => window("w", { size: (600, 300) }, row({ key: "root", width: "fill", height: "fill" }, [
        scroll("fa", column({ key: "fa:items" }, map(range(0, state.n), (i) => text("fa" + to_string(i), "a " + to_string(i), { height: 20 }))), { height: "fill", width: 120, follow: true }),
        scroll("sa", column({ key: "sa:items" }, map(range(0, 30), (i) => text("sa" + to_string(i), "b " + to_string(i), { height: 20 }))), { height: "fill", width: 120, on_scroll: "sa" }),
        scroll("fb", column({ key: "fb:items" }, map(range(0, state.n * 2), (i) => text("fb" + to_string(i), "c " + to_string(i), { height: 20 }))), { height: "fill", width: 120, follow: true }),
        scroll("sb", column({ key: "sb:items" }, map(range(0, 40), (i) => text("sb" + to_string(i), "d " + to_string(i), { height: 20 }))), { height: "fill", width: 120, on_scroll: "sb" }),
        button("add", "Add", "add")])),
    handles: ["add"]
}

test "every region that follows its end, and every one that asks where it is scrolled, is heard in one frame" {
    let session = drive(regions_program())
    let said = model(session).said
    assert(contains(said, ("sa", { y: 0.0, h: 300.0, total: 600.0 })))
    assert(contains(said, ("sb", { y: 0.0, h: 300.0, total: 800.0 })))
    let added = click(session, "add")
    // both followers at their ends as they grow
    assert(node(added, "fa24").visible != ())
    assert(node(added, "fb49").visible != ())
    assert_eq(node(added, "fa0").visible, ())
    // the second asker heard as it moves, the first not
    let said_before = len(model(added).said)
    let scrolled = scroll_by(added, "sb", 100.0)
    let more = skip(model(scrolled).said, said_before)
    assert_eq(map(more, (x) => x[0]), ["sb"])
}

fn memo_nodes(generation, count, memo_keys) = map(range(0, count), (i) => memo(memo_keys[i], (generation, i), () => text("t" + to_string(i), "v " + to_string(generation))))

// The median time of a frame of `count` memos, every one found unchanged.
fn median_memo_hits_ms(count) = {
    let memo_keys = map(range(0, count), (i) => "m" + to_string(i))
    start_memo_frame()
    let _first_frame = memo_nodes(0, count, memo_keys)
    let mut times = []
    for r in 0..7 {
        start_memo_frame()
        let started = time.monotonic()
        let _nodes = memo_nodes(0, count, memo_keys)
        times = times + [time.monotonic() - started]
    }
    sort(times)[3]
}

test "a memo found unchanged answers the node built before, and is kept for the next frame" {
    let memo_keys = ["a", "b"]
    start_memo_frame()
    let built = memo_nodes(1, 2, memo_keys)
    start_memo_frame()
    let again = memo_nodes(1, 2, memo_keys)
    assert_eq(memo_size(), 2)
    assert_eq(again, built)
    start_memo_frame()
    let changed = memo_nodes(2, 2, memo_keys)
    assert_eq(changed[0].props.text, "v 2")
}

test "a frame's memo hits cost the same each, however many there are" {
    // each hit carried from last frame's table into this frame's: a table
    // still held while one was kept was copied, every hit (1,600 hits were
    // 25 ms; linear, they are under 2)
    let small = median_memo_hits_ms(400)
    let large = median_memo_hits_ms(3200)
    // eight times the hits: about eight times the time, not sixty-four
    assert(large < small * 20.0 + 1.0, "3,200 hits took " + str.fixed(large, 2) + " ms, 400 took " + str.fixed(small, 2))
}

// Cells 100 high in a region that asks where it is scrolled; each cell
// hears the pointer come and go. Every message is kept, and every frame
// counted by the views made.
fn cells_program() = {
    init: (arguments) => ({ said: [], y: 0.0 }, []),
    update: (state, message) => {
        let tag = show(message.tag)
        if tag == "at" => (state |> map_set("y", message.arg.y) |> map_set("said", state.said + ["at " + to_string(to_int(message.arg.y))]), [])
        else => (map_set(state, "said", state.said + [tag + ":" + show(message.arg) + (if message.over == true => "+" else => "-")]), [])
    },
    view: (state) => window("w", { size: (300, 300) }, column({ key: "root", width: "fill", height: "fill" }, [
        scroll("reg", column({ key: "cells", width: "fill" }, map(range(0, 20), (i) =>
            row({ key: "c" + to_string(i), width: "fill", height: 100, on_hover: msg("cell", i) }, [text("c" + to_string(i) + ":t", "Cell " + to_string(i), #{})]))),
            { width: "fill", height: "fill", on_scroll: "at" })]))
}

test "a wheel's turn is one frame: the region's offset said before it, a cell still under the pointer held, one scrolled from under it left" {
    let hovering = hover(drive(cells_program()), (150.0, 50.0))
    assert_eq(last(model(hovering).said), "cell:0+")
    let said_before = len(model(hovering).said)
    let frames_before = hovering.rt.frames
    // 30 pixels: the pointer is still over cell 0
    let scrolled = scroll_at(hovering, 150.0, 50.0, 30.0)
    assert_eq(skip(model(scrolled).said, said_before), ["at 30"])
    assert_eq(scrolled.rt.frames - frames_before, 1)
    // 50 more: cell 0 leaves from under the pointer (then the offset is
    // said, as before), and the next move finds cell 1 under it
    let scrolled_past = scroll_at(scrolled, 150.0, 50.0, 50.0)
    assert_eq(take(skip(model(scrolled_past).said, said_before + 1), 2), ["cell:0-", "at 80"])
    let moved = hover(scrolled_past, (150.0, 52.0))
    assert_eq(skip(model(moved).said, said_before + 3), ["cell:1+"])
}

// A program whose subscriptions count how often they are asked.
let SUBSCRIPTIONS_ASKED = cell.new(0)
fn counting_program() = {
    init: (arguments) => ({ n: 0, ticks: 0 }, []),
    update: (state, message) => match message.tag { "tick" => (map_set(state, "ticks", state.ticks + 1), []), "add" => (map_set(state, "n", state.n + 1), []), _ => (state, []) },
    subscriptions: (state) => {
        cell.set(SUBSCRIPTIONS_ASKED, cell.get(SUBSCRIPTIONS_ASKED) + 1)
        if state.n > 0 => [every(100, "tick")] else => []
    },
    view: (state) => {
        cell.set(VIEWS_MADE, cell.get(VIEWS_MADE) + 1)
        window("w", { size: (200, 100) }, column(#{}, [button("add", "Add", "add"), text("t", to_string(state.ticks))]))
    }
}
let VIEWS_MADE = cell.new(0)

test "a pointer's moves and a press held run no update or view and make no frame; a changed model's subscriptions start" {
    let session = drive(counting_program())
    let asked_before = cell.get(SUBSCRIPTIONS_ASKED)
    let views_before = cell.get(VIEWS_MADE)
    // the pointer over a button (its hover the engine's to draw) and off it:
    // no program code runs, no frame is made
    let frames_before = session.rt.frames
    let hovered = hover(hover(hover(session, "t"), "add"), "t")
    assert_eq(cell.get(VIEWS_MADE), views_before)
    assert_eq(hovered.rt.frames, frames_before)
    // pressed and held (the pressed look the engine's): nothing yet; let go: the press
    let (button_x, button_y, button_width, button_height) = bounds(hovered, "add")
    let pressed = pointer_at(hovered, "down", button_x + button_width / 2.0, button_y + button_height / 2.0)
    assert_eq(cell.get(VIEWS_MADE), views_before)
    assert_eq(model(pressed).n, 0)
    let released = pointer_at(pressed, "up", button_x + button_width / 2.0, button_y + button_height / 2.0)
    assert_eq(model(released).n, 1)
    // a changed model: asked, and the interval it now wants starts and ticks
    let ticked = advance(released, 350)
    assert(cell.get(SUBSCRIPTIONS_ASKED) > asked_before)
    assert_eq(model(ticked).ticks, 3)
}
