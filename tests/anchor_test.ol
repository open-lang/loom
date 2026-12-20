//! A region that keeps what is read in place (`anchor`): a child above
//! the view growing or shrinking moves the region by as much in the same
//! frame, so what the reader looks at stays where it was; below the view,
//! or a region without anchors, nothing is corrected; a scroll asked for
//! goes first.
use lib.view { window, column, text, scroll }
use lib.message { msg }
use lib.effects { scroll_to }
use lib.test { drive, model, scroll_by, node, advance, post }

fn rows_program(anchored) = {
    init: (arguments) => ({ tall: #{}, gone: #{} }, []),
    update: (state, message) => match message.tag {
        "grow" => (map_set(state, "tall", map_set(state.tall, show(message.arg[0]), message.arg[1])), []),
        "drop" => (map_set(state, "gone", map_set(state.gone, show(message.arg), true)), []),
        "jump" => (state, [scroll_to("list", to_float(message.arg))]),
        _ => (state, [])
    },
    view: (state) => {
        let shown = filter(range(0, 60), (i) => map_get(state.gone, to_string(i)) == ())
        let keys = map(shown, (i) => "r" + to_string(i))
        let rows = map(shown, (i) => text("r" + to_string(i), "row " + to_string(i), { height: map_get(state.tall, to_string(i)) ?? 20 }))
        window("w", { size: (300, 200) }, scroll("list", column({ key: "list:rows" }, rows), if anchored => { height: "fill", width: "fill", anchor: keys } else => { height: "fill", width: "fill" }))
    },
    handles: ["grow", "drop", "jump"]
}

// Where row `key` shows in the window (its top, the region's scroll taken).
fn shown_top(session, key) = node(session, key).bounds[1]

test "a row above the view grown keeps the row at the top where it was, in the same frame" {
    let session = scroll_by(drive(rows_program(true)), "list", 400.0)
    let top_before = shown_top(session, "r20")
    let grown = post(session, msg("grow", (5, 80)))
    assert_eq(shown_top(grown, "r20"), top_before)
    assert_eq(node(grown, "list").offset[1], 460.0)
    // shrunk back: back again
    let shrunk = post(grown, msg("grow", (5, 20)))
    assert_eq(shown_top(shrunk, "r20"), top_before)
    assert_eq(node(shrunk, "list").offset[1], 400.0)
}

test "a row above the view taken away keeps the rows in view where they were" {
    let session = scroll_by(drive(rows_program(true)), "list", 400.0)
    let top_before = shown_top(session, "r22")
    let dropped = post(session, msg("drop", 3))
    assert_eq(shown_top(dropped, "r22"), top_before)
    assert_eq(node(dropped, "list").offset[1], 380.0)
}

test "a row below the view grown moves nothing; a region without anchors moves as it always has" {
    let session = scroll_by(drive(rows_program(true)), "list", 400.0)
    let top_before = shown_top(session, "r20")
    let below = post(session, msg("grow", (50, 90)))
    assert_eq(shown_top(below, "r20"), top_before)
    assert_eq(node(below, "list").offset[1], 400.0)
    let plain = scroll_by(drive(rows_program(false)), "list", 400.0)
    let plain_top = shown_top(plain, "r20")
    let plain_grown = post(plain, msg("grow", (5, 80)))
    assert_eq(shown_top(plain_grown, "r20"), plain_top + 60.0)
}

test "a scroll the program asks for goes first, then the anchor holds from there" {
    let session = scroll_by(drive(rows_program(true)), "list", 400.0)
    let jumped = advance(post(session, msg("jump", 100)), 16)
    assert_eq(node(jumped, "list").offset[1], 100.0)
    let top_before = shown_top(jumped, "r8")
    let grown = post(jumped, msg("grow", (1, 60)))
    assert_eq(shown_top(grown, "r8"), top_before)
}
