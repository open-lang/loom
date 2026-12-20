//! A popover anchored inside a scroll region: placed where the region
//! shows its anchor and held inside the window — when it opens, and after
//! the window shrinks under it (its anchor left below the window); one too
//! tall for its room scrolls, its box ending where a row ends.
use lib.view { window, column, row, text, popover, scroll }
use lib.test { drive, model, set_model, node, advance, resize, scroll_by }

// The room a popover leaves between itself and the window's edge.
let WINDOW_EDGE_MARGIN = 8.0
// How far a measured edge may be from where it is expected.
let EDGE_TOLERANCE = 0.5

fn region_rows() = map(range(0, 40), (i) => row({ key: "r" + to_string(i), height: 30 }, [text("r" + to_string(i) + ":t", "Row " + to_string(i))]))

fn menu_body(item_count) = column({ key: "m:body", gap: 0, pad: (5, 0, 5, 0) }, map(range(0, item_count), (i) => row({ key: "m:" + to_string(i), height: 26 }, [text("m:" + to_string(i) + ":t", "Item " + to_string(i))])))

fn popover_program(item_count) = {
    init: (args) => (#{}, []),
    update: (state, message) => (state, []),
    view: (state) => window("w", { size: (600, 600) }, column({ pad: 0 }, [
        scroll("sc", column({ key: "sc:c" }, region_rows()), { height: "fill", width: "fill" }),
        if state.open == true => popover("pm", "r20", menu_body(item_count), { on_close: "closed", width: 200 }) else => ()]))
}

// The region scrolled by `scroll_distance`, then the popover opened under row 20.
fn open_popover_after_scroll(item_count, scroll_distance) = {
    let scrolled = advance(scroll_by(drive(popover_program(item_count), { size: (600, 600) }), "sc", scroll_distance), 50)
    advance(set_model(scrolled, map_set(model(scrolled), "open", true)), 50)
}

test "opened under its anchor scrolled into view; after the window shrinks past the anchor, still inside the window" {
    let opened = open_popover_after_scroll(6, 250.0)
    let anchor_box = node(opened, "r20").visible
    let popover_box = node(opened, "pm").bounds
    assert(popover_box[1] >= anchor_box[1] + anchor_box[3] && popover_box[1] + popover_box[3] <= 600.0, "opened under its anchor: " + show((anchor_box, popover_box)))
    // 300 high: row 20 (at 350 in the window) is below it now
    let shrunk = advance(resize(opened, 600, 300), 50)
    let shrunk_box = node(shrunk, "pm").bounds
    assert(shrunk_box[1] >= WINDOW_EDGE_MARGIN - EDGE_TOLERANCE && shrunk_box[1] + shrunk_box[3] <= 300.0 - WINDOW_EDGE_MARGIN + EDGE_TOLERANCE, "inside the window after the resize: " + show(shrunk_box))
    // and a short window that leaves no room either side: no taller than it
    let short = advance(resize(opened, 600, 120), 50)
    let short_box = node(short, "pm").bounds
    assert(short_box[1] >= 0.0 && short_box[1] + short_box[3] <= 120.0, "inside a short window: " + show(short_box))
}

test "a popover taller than its room scrolls, its box ending where a row of it ends" {
    let session = open_popover_after_scroll(30, 250.0)
    let popover_box = node(session, "pm").bounds
    assert(popover_box[1] + popover_box[3] <= 600.0 - WINDOW_EDGE_MARGIN + EDGE_TOLERANCE, "inside the window: " + show(popover_box))
    assert(popover_box[3] < 30.0 * 26.0, "it scrolls: " + show(popover_box))
    let row_boxes = map(range(0, 30), (i) => node(session, "m:" + to_string(i)).bounds)
    let ends = map(row_boxes, (b) => b[1] + b[3])
    assert(len(filter(ends, (e) => math.abs(e - (popover_box[1] + popover_box[3])) < EDGE_TOLERANCE)) == 1, "its end a row's: " + show((popover_box, ends)))
}
