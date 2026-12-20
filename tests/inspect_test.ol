//! Showing values (lib/inspect.ol) in a window: a value's tree opened by
//! a click and asking for what it holds, a region that follows its end
//! as it grows (until the reader scrolls up), and a view drawn headless
//! to a picture at its natural size (`render_view`, what an editor's
//! REPL shows a view value with).
use lib.view { window, column, row, text, button, scroll, image }
use lib.inspect { value_tree }
use lib.effects { scroll_end, scroll_to }
use lib.test { drive, click, model, bounds, snapshot, scroll_by, settle, set_model, render_view, find, node, advance }

fn value_tree_program() = {
    init: (arguments) => ({ open: #{}, asked: [] }, []),
    update: (state, message) => match message.tag {
        "toggle" => {
            let open_ids = state.open
            (state |> map_set("open", if map_get(open_ids, message.arg) == true => map_remove(open_ids, message.arg) else => map_set(open_ids, message.arg, true)) |> map_set("asked", state.asked + [message.arg]), [])
        },
        "more" => (state, []),
        _ => (state, [])
    },
    view: (state) => window("w", { size: (420, 220) }, column({ pad: 8 }, [
        value_tree("v", [{ id: "a", key: "name", text: "\"studio\"", type: "String", color: "syn_string" },
                         { id: "b", key: "limits", text: "#{rows: 1000000, ms: 15}", type: "Map · 2", children: [
                             { id: "c", key: "rows", text: "1000000", type: "Int", color: "syn_number" },
                             { id: "d", key: "ms", text: "15", type: "Int", color: "syn_number" }], more: 3 },
                         { id: "e", key: "tags", text: "[\"repl\", \"lens\"]", type: "List · 2", branch: true }],
                   state.open, "toggle", { on_more: "more" })])),
    handles: ["toggle", "more"]
}

test "a value's tree opens a level at a click, and asks for what a branch holds" {
    let session = drive(value_tree_program())
    assert_eq(find(session, "v:c"), ())
    let opened = click(session, "v:b")
    assert_eq(model(opened).asked, ["b"])
    assert(find(opened, "v:c") != ())
    assert(find(opened, "v:b:more") != ())
    // a branch whose children are not loaded asks too
    let asked = click(opened, "v:e")
    assert_eq(model(asked).asked, ["b", "e"])
    snapshot(asked, "inspect_tree")
}

fn growing_log_program(line_count) = {
    init: (arguments) => (line_count, []),
    update: (state, message) => match message.tag { "add" => (state + 5, []), "ask" => (state + 5, [scroll_end("r")]), _ => (state, []) },
    view: (state) => window("w", { size: (300, 200) }, column({ height: "fill" }, [
        scroll("r", column({ key: "items", gap: 0 }, map(range(0, state), (i) => text("t" + to_string(i), "line " + to_string(i), { height: 20 }))), { height: "fill", follow: true }),
        button("add", "Add", "add"), button("ask", "Ask", "ask")])),
    handles: ["add", "ask"]
}

test "a region that follows keeps its end in view as it grows, until the reader scrolls up" {
    let session = drive(growing_log_program(20))
    let grown = click(session, "add")
    assert_eq(model(grown), 25)
    // the last line shows; the first does not
    assert(node(grown, "t24").visible != ())
    assert_eq(node(grown, "t0").visible, ())
    // scrolled up, it stays where the reader put it
    let scrolled_up = click(scroll_by(grown, "r", -300), "add")
    assert(node(scrolled_up, "t5").visible != ())
    assert_eq(node(scrolled_up, "t29").visible, ())
    // scrolled back down to its end, it follows again
    let back_at_end = click(scroll_by(scrolled_up, "r", 2000), "add")
    assert(node(back_at_end, "t34").visible != ())
    // scrolled up, then asked to show its end (`scroll_end`): there, and following
    let asked_to_end = click(scroll_by(back_at_end, "r", -300), "ask")
    assert(node(asked_to_end, "t39").visible != ())
    let following = click(asked_to_end, "add")
    assert(node(following, "t44").visible != ())
    assert_eq(node(following, "t5").visible, ())
}

fn scroll_to_program() = {
    init: (arguments) => ("a", []),
    update: (state, message) => match message.tag { "go" => ("b", [scroll_to("p:b", 600.0)]), "same" => (state, [scroll_to("p:a", 300.0)]), _ => (state, []) },
    view: (state) => window("w", { size: (300, 200) }, column({ height: "fill" }, [
        scroll("p:" + state, column({ key: "items", gap: 0 }, map(range(0, 60), (i) => text("t" + to_string(i), "line " + to_string(i), { height: 20 }))), { height: "fill" }),
        button("go", "Go", "go"), button("same", "Same", "same")])),
    handles: ["go", "same"]
}

test "a region is scrolled to a place it is asked to (`scroll_to`), the frame that first shows it too" {
    let session = drive(scroll_to_program())
    let scrolled_same = click(session, "same")
    assert(node(scrolled_same, "t15").visible != ())
    assert_eq(node(scrolled_same, "t0").visible, ())
    // the region another of its key now: where it was asked to be as it first shows
    let moved = click(scrolled_same, "go")
    assert_eq(model(moved), "b")
    assert(node(moved, "t30").visible != ())
    assert_eq(node(moved, "t10").visible, ())
}

test "an image's own style takes the theme's tokens: its frame drawn, and what comes after it too" {
    let png_path = unwrap(fs.abs_path("tests/fixtures/quarters.png"))
    // a node's props are a map: the view adds to them (map_set)
    let program = { init: (arguments) => (0, []), update: (state, message) => (state, []), // allow: rule_record_as_map
                view: (state) => window("w", { size: (300, 200) }, column(#{}, [image("i", png_path, { width: 40, height: 40, alt: "a dot", style: { border: "hairline", border_width: 1, radius: 4, bg: "surface/50" } }), text("after", "after")])) }
    let session = advance(drive(program), 30)
    assert(node(session, "i") != ())
    assert(node(session, "after") != ())
}

test "a view is drawn headless to a picture at its natural size" {
    let card = column({ key: "card", pad: 12, gap: 8 }, [text("t", "Hello", { size: 15, weight: 600 }), button("ok", "OK", "ok", { primary: true })])
    let rendered = render_view(card, { dark: true, scale: 2.0 })
    let info = unwrap(gui.image_info(rendered.png))
    assert_eq(info.width, to_int(rendered.width * 2.0))
    assert(rendered.width < 200.0)
    assert(rendered.height < 120.0)
}
