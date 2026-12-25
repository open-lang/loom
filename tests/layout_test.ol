//! The flat layout (lib/flex.ol's passes over arrays): it places what the
//! recursive layout placed, and a frame laid out from last frame's memo
//! is the frame laid out afresh.
use lib.view { window, column, row, text, heading, button, input, select, split, scroll, spacer, menu, memo, windows_of, children_of }
use lib.layout { layout, layout_ctx, place, ENGINE_KEEPS_KEYED_PLACEMENTS }
use lib.theme { theme }
use examples.counter.app as counter_app { PROGRAM as COUNTER }
use examples.form.app as form_app { PROGRAM as FORM }
use examples.gallery.app as gallery_app { PROGRAM as GALLERY }
use examples.table.app as table_app { PROGRAM as TABLE }
use examples.workspace.app as workspace_app { PROGRAM as WORKSPACE }

fn content_of(program) = {
    let (state, _effects) = (program.init)([])
    children_of(windows_of((program.view)(state))[0])[0]
}

fn boxes(frame) = map(frame.nodes, (placement) => (placement.gkey, placement.parent, placement.index, placement.abs))

test "the flat layout places what the recursive layout placed" {
    let active_theme = theme()
    for program in [COUNTER, FORM, GALLERY, TABLE, WORKSPACE] {
        let content = content_of(program)
        for (width, height) in [(760.0, 480.0), (320.0, 240.0)] {
            let recursive_frame = place(content, 0.0, 0.0, width, height, (), 0.0, 0.0, 0, "0", layout_ctx(active_theme))
            let flat_frame = layout(content, width, height, layout_ctx(active_theme))
            assert_eq(boxes(flat_frame), boxes(recursive_frame))
            // every field of every placement, the engine's operation too
            for (flat_node, recursive_node) in zip(flat_frame.nodes, recursive_frame.nodes) { assert_eq(map_remove(flat_node, "node"), map_remove(recursive_node, "node")) }
            assert_eq(flat_frame.problems, recursive_frame.problems)
        }
    }
}

fn labelled_rows(row_count, changed_index, is_wide) = column({ pad: 16, gap: 4 }, map(range(0, row_count), (i) =>
    row({ key: "r" + to_string(i), gap: 8, align: "center" }, [
        text("a" + to_string(i), "Row " + to_string(i), { width: if i == changed_index && is_wide => 200 else => 120 }),
        text("b" + to_string(i), if i == changed_index => "changed" else => "value", { width: "fill" }),
        button("c" + to_string(i), "Open", "open")])))

// `next_view` laid out with `previous_view`'s memo, and afresh: the same frame.
fn assert_same_either_way(previous_view, next_view, width, height, next_width, next_height, open_keys) = {
    let active_theme = theme()
    let previous_frame = layout(previous_view, width, height, layout_ctx(active_theme))
    let from_memo = layout(next_view, next_width, next_height, layout_ctx(active_theme, #{}, previous_frame.memo, #{}, open_keys))
    let afresh = layout(next_view, next_width, next_height, layout_ctx(active_theme, #{}, #{}, #{}, open_keys))
    assert_eq(len(from_memo.nodes), len(afresh.nodes))
    for (memo_node, fresh_node) in zip(from_memo.nodes, afresh.nodes) { assert_eq(map_remove(memo_node, "node"), map_remove(fresh_node, "node")) }
    assert_eq(from_memo.problems, afresh.problems)
    assert_eq(map(from_memo.layers, (layer) => layer.gkey), map(afresh.layers, (layer) => layer.gkey))
}

test "a frame laid out from last frame's is the frame laid out afresh" {
    // a text changed; a width changed, moving its row's other children
    assert_same_either_way(labelled_rows(20, -1, false), labelled_rows(20, 7, false), 600.0, 800.0, 600.0, 800.0, #{})
    assert_same_either_way(labelled_rows(20, -1, false), labelled_rows(20, 7, true), 600.0, 800.0, 600.0, 800.0, #{})
    // the window resized; a row added (the shape changed)
    assert_same_either_way(labelled_rows(20, -1, false), labelled_rows(20, -1, false), 600.0, 800.0, 420.0, 300.0, #{})
    assert_same_either_way(labelled_rows(20, -1, false), labelled_rows(21, -1, false), 600.0, 800.0, 600.0, 800.0, #{})
    // a parent's key changed: its children name it anew
    assert_same_either_way(column({ key: "a" }, [text("t", "x")]), column({ key: "b" }, [text("t", "x")]), 300.0, 200.0, 300.0, 200.0, #{})
    // a split's ratio moved its panes
    let split_at = (ratio) => split("sp", ratio, "ratio", column(#{}, [text("l", "left")]), column(#{}, [text("r", "right")]))
    assert_same_either_way(split_at(0.3), split_at(0.6), 600.0, 400.0, 600.0, 400.0, #{})
    // a select opened: the view did not change, the context did
    let form = column({ gap: 8 }, [input("name", "", "set"), select("size", ["S", "M", "L"], 1, "size", { name: "Size" })])
    assert_same_either_way(form, form, 400.0, 300.0, 400.0, 300.0, { size: true })
    // a layer opened in a group that otherwise did not change
    let action_bar = (is_open) => column({ gap: 8 }, [button("act", "Actions", "open"),
        if is_open => menu("mn", "act", [{ label: "One", msg: "one" }], "close") else => ()])
    assert_same_either_way(action_bar(false), action_bar(true), 400.0, 300.0, 400.0, 300.0, #{})
    assert_same_either_way(action_bar(true), action_bar(false), 400.0, 300.0, 400.0, 300.0, #{})
}

test "a view with memo nodes, wrapping text, and every leaf the engine places" {
    let active_theme = theme()
    let view = column({ pad: 12, gap: 6 }, [
        heading(2, "Title"),
        memo("m", 3, () => row({ gap: 4 }, [text("x", "built"), button("b", "Go", "go", { primary: true })])),
        text("w", "A long line of text that wraps at the width it is given, again and again.", { wrap: true }),
        button("d", "Off", "off", { disabled: true, style: { bg: "accent" } }),
        row({ key: "act", msg: "go", gap: 4, style: { hover: { bg: "hover" } } }, [text("a1", "a row that is a control")]),
        text("m2", "muted", { muted: true, color: "accent", size: 18, align: "center" })])
    for width in [240.0, 600.0] {
        let recursive_frame = place(view, 0.0, 0.0, width, 400.0, (), 0.0, 0.0, 0, "0", layout_ctx(active_theme))
        let flat_frame = layout(view, width, 400.0, layout_ctx(active_theme))
        assert_eq(len(flat_frame.nodes), len(recursive_frame.nodes))
        for (flat_node, recursive_node) in zip(flat_frame.nodes, recursive_frame.nodes) { assert_eq(map_remove(flat_node, "node"), map_remove(recursive_node, "node")) }
        assert_eq(flat_frame.problems, recursive_frame.problems)
    }
}

test "a scroll region that fills its room scrolls inside the window instead of growing the page" {
    let active_theme = theme()
    let tall = column({ key: "content", gap: 4 }, map(range(0, 60), (i) => text("t" + to_string(i), "Line " + to_string(i))))
    let view = column({ key: "root", height: "fill" }, [
        row({ key: "head", height: 40 }, [text("title", "Title")]),
        column({ key: "body", height: "fill" }, [scroll("sc", tall, { height: "fill" })])])
    let box_of = (frame, key) => filter(frame.nodes, (placement) => placement.gkey == key)[0].abs
    let page = { role: "region", key: "page", props: #{}, children: [view] }
    for frame in [layout(page, 400.0, 300.0, layout_ctx(active_theme)), place(page, 0.0, 0.0, 400.0, 300.0, (), 0.0, 0.0, 0, "0", layout_ctx(active_theme))] {
        assert_eq(box_of(frame, "root")[3], 300.0)
        assert_eq(box_of(frame, "sc")[3], 260.0)
        assert(box_of(frame, "content")[3] > 600.0)
    }
}

test "a row too narrow shrinks what gives, never a group of controls alone: its buttons keep their size" {
    let active_theme = theme()
    let bar = row({ key: "bar", gap: 8, width: "fill" }, [
        row({ key: "words" }, [text("w", "A long title that can give its room to the buttons", { truncate: true })]),
        row({ key: "ctl" }, [button("b1", "One", "one"), button("b2", "Two", "two"), button("b3", "Three", "three")])])
    for frame in [layout(bar, 220.0, 40.0, layout_ctx(active_theme)), place(bar, 0.0, 0.0, 220.0, 40.0, (), 0.0, 0.0, 0, "0", layout_ctx(active_theme))] {
        let box_by_key = fold(frame.nodes, #{}, (found, placement) => map_set(found, placement.gkey, placement.abs))
        let third_button = box_by_key.b3
        // the last button whole, inside the row; the words gave way
        assert(third_button[0] + third_button[2] <= 220.5)
        assert(box_by_key.b1[2] > 24.0 && third_button[2] > 24.0)
        assert(box_by_key.words[2] < 120.0)
    }
}

test "a fill held to its most leaves room that justify places: a column of at most 400 stands in the middle" {
    let active_theme = theme()
    let page = row({ key: "wrap", width: "fill", justify: "center" }, [column({ key: "col", width: "fill", max_width: 400 }, [text("t", "Cells")])])
    for frame in [layout(page, 1000.0, 200.0, layout_ctx(active_theme)), place(page, 0.0, 0.0, 1000.0, 200.0, (), 0.0, 0.0, 0, "0", layout_ctx(active_theme))] {
        let box_by_key = fold(frame.nodes, #{}, (found, placement) => map_set(found, placement.gkey, placement.abs))
        assert_eq(box_by_key.col[2], 400.0)
        assert_eq(box_by_key.col[0], 300.0)
    }
    // narrower than its most: it fills, from the start
    let narrow_frame = layout(page, 300.0, 200.0, layout_ctx(active_theme))
    let column_box = first(filter(narrow_frame.nodes, (placement) => placement.gkey == "col")).abs
    assert_eq((column_box[0], column_box[2]), (0.0, 300.0))
}

// Cards in a column, each a keyed group of a heading, wrapping prose and a
// button, between spacers whose heights stand for the cards not shown (a
// notebook's cells laid out only near the view).
fn cards(card_keys, top_gap_height, prose) = column({ key: "cards", gap: 0, pad: (20, 0, 20, 0) },
    [column({ key: "gap:top", height: top_gap_height }, [])] + map(card_keys, (card_key) => column({ key: "card:" + card_key, gap: 6, pad: 8 }, [
        heading(2, "Card " + card_key),
        text("p:" + card_key, prose + " " + card_key, { wrap: true }),
        button("b:" + card_key, "Run " + card_key, "run")])))

test "a frame of last frame's shape lays out again only what changed reaches, as a frame laid out afresh" {
    let card_keys = map(range(0, 12), (i) => to_string(i))
    let prose = "Some words about the cell that wrap over more than one line in a narrow window."
    // a wrapping text changed (its height, and every card under it, moved)
    assert_same_either_way(cards(card_keys, 40, prose), cards(card_keys, 40, prose + " More words."), 360.0, 900.0, 360.0, 900.0, #{})
    // only the top spacer's height (everything under it moves down)
    assert_same_either_way(cards(card_keys, 40, prose), cards(card_keys, 300, prose), 360.0, 900.0, 360.0, 900.0, #{})
    // the window narrower: every wrapping text measured again
    assert_same_either_way(cards(card_keys, 40, prose), cards(card_keys, 40, prose), 360.0, 900.0, 300.0, 900.0, #{})
    // nothing changed at all
    assert_same_either_way(cards(card_keys, 40, prose), cards(card_keys, 40, prose), 360.0, 900.0, 360.0, 900.0, #{})
}

test "a frame of another shape keeps what has its key and its box, as a frame laid out afresh" {
    let card_keys = map(range(0, 12), (i) => to_string(i))
    let prose = "Some words about the cell."
    // a card scrolled out at the top into the spacer: the cards after it
    // keep their boxes, a place earlier in the column
    assert_same_either_way(cards(card_keys, 40, prose), cards(skip(card_keys, 1), 140, prose), 360.0, 900.0, 360.0, 900.0, #{})
    // and back in
    assert_same_either_way(cards(skip(card_keys, 1), 140, prose), cards(card_keys, 40, prose), 360.0, 900.0, 360.0, 900.0, #{})
    // one came at the end, one went from the middle (the cards after it move)
    assert_same_either_way(cards(card_keys, 40, prose), cards(card_keys + ["new"], 40, prose), 360.0, 900.0, 360.0, 900.0, #{})
    assert_same_either_way(cards(card_keys, 40, prose), cards(take(card_keys, 5) + skip(card_keys, 6), 40, prose), 360.0, 900.0, 360.0, 900.0, #{})
    // two cards traded places; a card's own text changed as one came
    assert_same_either_way(cards(card_keys, 40, prose), cards(["1", "0"] + skip(card_keys, 2), 40, prose), 360.0, 900.0, 360.0, 900.0, #{})
    assert_same_either_way(cards(card_keys, 40, prose), cards(["x"] + card_keys, 40, prose + "!"), 360.0, 900.0, 360.0, 900.0, #{})
    // a field among them is placed afresh every frame
    let with_field = (shown_keys) => column({ key: "f" }, [input("name", "", "set")] + [cards(shown_keys, 40, prose)])
    assert_same_either_way(with_field(card_keys), with_field(skip(card_keys, 1)), 360.0, 900.0, 360.0, 900.0, #{})
}

// A frame of another shape laid out from last frame's, what it keeps
// worked out by the engine (`gui.flat_emit`'s keyed keep) and by Loom's
// own keep_keyed_placements: the same placements, node for node.
fn assert_keyed_alike(previous_view, next_view, width, height) = {
    let active_theme = theme()
    let previous_frame = layout(previous_view, width, height, layout_ctx(active_theme))
    let engine_kept = layout(next_view, width, height, layout_ctx(active_theme, #{}, previous_frame.memo))
    let loom_kept = layout(next_view, width, height, map_set(layout_ctx(active_theme, #{}, previous_frame.memo), "olang_keep", true))
    assert_eq(engine_kept.nodes, loom_kept.nodes)
    assert_eq(engine_kept.problems, loom_kept.problems)
    assert_eq(map(engine_kept.layers, (layer) => layer.gkey), map(loom_kept.layers, (layer) => layer.gkey))
}

test "the engine keeps by key what Loom's keyed keep keeps" {
    if ENGINE_KEEPS_KEYED_PLACEMENTS => {
        let card_keys = map(range(0, 12), (i) => to_string(i))
        let prose = "Some words about the cell."
        assert_keyed_alike(cards(card_keys, 40, prose), cards(skip(card_keys, 1), 140, prose), 360.0, 900.0)
        assert_keyed_alike(cards(skip(card_keys, 1), 140, prose), cards(card_keys, 40, prose), 360.0, 900.0)
        assert_keyed_alike(cards(card_keys, 40, prose), cards(card_keys + ["new"], 40, prose), 360.0, 900.0)
        assert_keyed_alike(cards(card_keys, 40, prose), cards(take(card_keys, 5) + skip(card_keys, 6), 40, prose), 360.0, 900.0)
        assert_keyed_alike(cards(card_keys, 40, prose), cards(["1", "0"] + skip(card_keys, 2), 40, prose), 360.0, 900.0)
        assert_keyed_alike(cards(card_keys, 40, prose), cards(["x"] + card_keys, 40, prose + "!"), 360.0, 900.0)
        assert_keyed_alike(labelled_rows(20, -1, false), labelled_rows(21, -1, false), 600.0, 800.0)
        let with_field = (shown_keys) => column({ key: "f" }, [input("name", "", "set")] + [cards(shown_keys, 40, prose)])
        assert_keyed_alike(with_field(card_keys), with_field(skip(card_keys, 1)), 360.0, 900.0)
    }
}
