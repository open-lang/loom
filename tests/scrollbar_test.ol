//! The engine's overlay scroll bars (olang's gui/bars.rs), in a window: a
//! scroll region's and a code field's. Hidden at rest, shown as the
//! wheel moves the view and faded after, shown wide under the pointer;
//! the thumb dragged, a press on the track a page; a code field's marks
//! on the track whether or not the thumb shows; a code field scrolls
//! past its last line by the share it asks; a selection over lines is
//! one shape; a field the program focuses inside a region scrolled to,
//! and kept in view as the region is made shorter. Light and dark.
use lib.view { window, column, row, text, scroll, button }
use lib.effects { after }
use lib.code { code_editor, code_mode }
use lib.editor { editor_state, editor_select, editor_update }
use lib.invariants { invariants }
use lib.test { drive, model, settle, advance, scroll_by, scroll_at, pointer_at, bounds, set_context, gui_window, click, snapshot, set_model, press, type_text, caret_at, resize, focused, move_caret_to_text_end }

// Ink (see `ink_of`) above which a pixel is the bar's thumb, and under which nothing is drawn.
let THUMB_INK_MIN = 40
let BLANK_INK_MAX = 10
// Long enough after the view stops for the bar to have faded.
let BAR_FADE_MS = 2000

let LINES = join(map(range(0, 200), (i) => "let v" + to_string(i) + " = " + to_string(i)), "\n")

fn scrollbar_program(track_marks) = {
    init: (args) => ({ ed: editor_state(LINES, code_mode("olang")), scrolled: [] }, []),
    update: (state, message) => match message.tag {
        "ed" => (state, []),
        _ => (state, [])
    },
    view: (state) => window("w", { size: (640, 360) }, row({ key: "root", width: "fill", height: "fill", style: { bg: "bg" } }, [
        scroll("list", column({ key: "rows", width: "fill" }, map(range(0, 60), (i) => text("r" + to_string(i), "Row " + to_string(i), { height: 24 }))),
               { width: 240, height: "fill", name: "Rows" }),
        code_editor("ed", state.ed, "ed", { width: "fill", height: "fill", track: track_marks, past_end: 0.5 })])),
    handles: ["ed"]
}

// A pixel of the window's frame, `[r, g, b]`, at logical `(x, y)` (scale 1).
fn pixel_at(session, x, y) = {
    let image = gui.read(gui_window(session), "rgba")
    let offset = (to_int(y) * image.width + to_int(x)) * 4
    let data = image.data
    [data[offset], data[offset + 1], data[offset + 2]]
}

// How dark a pixel is against white (0 white, 765 black).
fn ink_of(pixel) = 765 - pixel[0] - pixel[1] - pixel[2]

fn scroll_offset(session, key) = fold(entries(session.rt.scrolls), 0.0, (found, entry) => if entry[0] == key || str.ends_with(entry[0], "/" + key) => to_float(entry[1]) else => found)

test "a region's bar is hidden at rest, shows as the wheel moves it, and fades after" {
    let session = drive(scrollbar_program([]), { size: (640, 360) })
    let (x, y, width, height) = bounds(session, "list")
    // where the thin thumb sits: 2 in from the right edge, 3 wide
    let bar_x = x + width - 5.0
    assert(ink_of(pixel_at(session, bar_x, y + 20.0)) < BLANK_INK_MAX, "nothing drawn over the edge at rest")
    let scrolled = scroll_by(session, "list", 120)
    assert(scroll_offset(scrolled, "list") > 0.0)
    // the thumb: its share of the track, moved down with the view
    let found = filter(range(0, to_int(height)), (k) => ink_of(pixel_at(scrolled, bar_x, y + to_float(k))) > THUMB_INK_MIN)
    assert(len(found) > 24, "the thumb shows while the view moves")
    assert(first(found) > 2, "and has moved off the top")
    let rested = advance(scrolled, BAR_FADE_MS)
    assert(len(filter(range(0, to_int(height)), (k) => ink_of(pixel_at(rested, bar_x, y + to_float(k))) > THUMB_INK_MIN)) == 0, "faded once the view stops")
    assert_eq(invariants(rested), [])
}

test "under the pointer the bar shows wide; its thumb drags the view, the track pages it" {
    let session = drive(scrollbar_program([]), { size: (640, 360) })
    let (x, y, width, height) = bounds(session, "list")
    let edge = x + width - 6.0
    // a region's bar lies over its rows: the pointer finds it only while
    // it shows (the wheel moved it), as the Mac's overlay scrollers
    let hovering = pointer_at(session, "move", edge, y + 10.0)
    assert(ink_of(pixel_at(hovering, x + width - 10.0, y + 10.0)) < BLANK_INK_MAX, "at rest the edge is the rows'")
    let shown = scroll_by(hovering, "list", 1) |> pointer_at("move", edge, y + 10.0)
    // wide: 10 across, so 9 in from the edge is the thumb too
    assert(ink_of(pixel_at(shown, x + width - 10.0, y + 10.0)) > THUMB_INK_MIN, "the thumb shows, wide, under the pointer")
    // the thumb taken at its top and moved down 60: the view follows
    let dragged = pointer_at(shown, "down", edge, y + 10.0) |> pointer_at("move", edge, y + 70.0) |> pointer_at("up", edge, y + 70.0)
    let dragged_offset = scroll_offset(dragged, "list")
    assert(dragged_offset > 100.0, "dragged: " + to_string(dragged_offset))
    // a press on the track below the thumb: a page further
    let paged = pointer_at(dragged, "down", edge, y + height - 6.0) |> pointer_at("up", edge, y + height - 6.0)
    assert(scroll_offset(paged, "list") > dragged_offset + 100.0, "paged")
    // the pointer gone, the bar goes after its moment
    let left = advance(pointer_at(paged, "move", x + 20.0, y + 20.0), BAR_FADE_MS)
    assert(ink_of(pixel_at(left, x + width - 10.0, y + 10.0)) < BLANK_INK_MAX)
}

test "a code field's bar: its marks show at rest, the thumb as it scrolls, and it scrolls past its last line" {
    let session = drive(scrollbar_program([(100, "danger")]), { size: (640, 360) }) |> click("ed")
    let (x, y, width, height) = bounds(session, "ed")
    let bar_x = x + width - 5.0
    // line 100 of 200: half way down the track, in the danger tone
    let mark_y = y + 2.0 + (height - 4.0) * 100.0 / 200.0
    let near = filter(range(-3, 4), (k) => { let pixel = pixel_at(session, bar_x, mark_y + to_float(k)); pixel[0] > pixel[2] + 60 })
    assert(len(near) > 0, "the problem's mark is on the track at rest")
    // wheeled far down: the thumb at the end, the last line half a view up
    let wheeled = scroll_by(session, "ed", 100000)
    let found = filter(range(0, to_int(height)), (k) => { let pixel = pixel_at(wheeled, bar_x, y + to_float(k)); ink_of(pixel) > THUMB_INK_MIN && abs(pixel[0] - pixel[2]) < 20 })
    assert(len(found) > 10 && last(found) > to_int(height) - 10, "the thumb at the end of the track")
    // in the dark the thumb is light
    let dark_session = drive(scrollbar_program([]), { size: (640, 360), context: { dark: true } }) |> click("ed") |> (clicked) => scroll_by(clicked, "ed", 600)
    let light_rows = filter(range(0, to_int(height)), (k) => { let pixel = pixel_at(dark_session, bar_x, y + to_float(k)); pixel[0] > 60 && abs(pixel[0] - pixel[2]) < 20 })
    assert(len(light_rows) > 10, "a light thumb on the dark background")
}

test "a selection over lines is one shape: each row whole, out to the right edge, no gap between rows" {
    let clicked = drive(scrollbar_program([]), { size: (640, 360) }) |> click("ed")
    let state = model(clicked)
    let selected = settle(set_model(clicked, map_set(state, "ed", editor_select(state.ed, (0, 40)))))
    snapshot(selected, "scrollbar_selection")
}

// A column of fields in a region: the focus sent to one below the view
// scrolls the region to it; a region made shorter keeps the field typed in
// in view.
fn fields_program() = {
    init: (args) => ({ st: editor_state("let a = 1", code_mode("olang")), h: 360 }, []),
    update: (state, message) => match message.tag {
        "go" => (state, [{ fx: "focus", key: "f" + to_string(message.arg) }] + (if message.arg == 6 => [after(50, "short")] else => [])),
        "short" => (map_set(state, "h", 160), []),
        _ => (state, [])
    },
    view: (state) => window("w", { size: (640, 400) }, column({ key: "root", width: "fill", height: "fill", style: { bg: "bg" } }, [
        row({ key: "bar", gap: 4 }, [button("b12", "12", "go:12"), button("b4", "4", "go:4"), button("b6", "6", "go:6")]),
        scroll("cells", column({ key: "col", width: "fill", gap: 12 }, map(range(0, 20), (i) =>
            code_editor("f" + to_string(i), state.st, "ed", { width: "fill", height: 40, name: "Field " + to_string(i) }))),
            { width: "fill", height: state.h, name: "Cells" })])),
    handles: ["ed", "go", "short"]
}

test "a field focused below its region's view is scrolled to; a region made shorter keeps the field with the focus in view" {
    let session = drive(fields_program(), { size: (640, 400) })
    assert_eq(scroll_offset(session, "cells"), 0.0)
    let at_twelve = click(session, "b12")
    let offset = scroll_offset(at_twelve, "cells")
    // field 12 (its top at 624, 40 high) shown at the region's foot, 24 under it
    assert_eq(offset, 12.0 * 52.0 + 40.0 - 360.0 + 24.0)
    let at_four = click(at_twelve, "b4")
    assert_eq(scroll_offset(at_four, "cells"), 4.0 * 52.0 - 24.0)
    // the region made shorter: field 4 (focused) stays in view
    // (field 6 focused, then the region made shorter a moment later)
    let at_six = click(at_four, "b6")
    assert_eq(scroll_offset(at_six, "cells"), 184.0)
    let shortened = advance(at_six, 100)
    assert_eq(model(shortened).h, 160)
    assert_eq(scroll_offset(shortened, "cells"), 6.0 * 52.0 + 40.0 - 160.0 + 24.0)
}

// One field taller than the region around it, its caret at its end, and
// the region made shorter (a notebook's cell grown by a paste, a
// panel coming in under it a frame later).
fn tall_field_program() = {
    let lines = join(map(range(0, 60), (i) => "let a" + to_string(i) + " = " + to_string(i)), "\n")
    {
        init: (args) => ({ st: editor_state(lines, code_mode("olang")), h: 300 }, []),
        update: (state, message) => match message.tag {
            "ed" => { let (next_editor, effects) = editor_update(state.st, message); (map_set(state, "st", next_editor), effects) },
            "go" => (state, [{ fx: "focus", key: "tall" }]),
            "short" => (map_set(state, "h", 200), []),
            _ => (state, [])
        },
        view: (state) => window("w", { size: (640, 400) }, column({ key: "root", width: "fill", height: "fill", style: { bg: "bg" } }, [
            row({ key: "bar", gap: 4 }, [button("go", "Go", "go"), button("short", "Short", "short")]),
            scroll("cells", column({ key: "col", width: "fill" }, [code_editor("tall", state.st, "ed", { width: "fill", height: 1400, name: "Tall" })]),
                { width: "fill", height: state.h, name: "Cells" })])),
        handles: ["ed", "go", "short"]
    }
}

test "a focused field taller than its region is kept in view by its caret, not its top, when the region is made shorter" {
    let session = drive(tall_field_program(), { size: (640, 400) }) |> click("go")
    assert_eq(focused(session), "tall")
    let at_end = move_caret_to_text_end(session)
    // the caret at the text's end, the region scrolled down to it
    assert(scroll_offset(at_end, "cells") > 500.0)
    assert(caret_at(at_end) != ())
    // the region made shorter: the caret is what shows (shown by its top,
    // the region went back to the field's first line, the caret out of sight)
    let shortened = settle(set_model(at_end, map_set(model(at_end), "h", 200)))
    assert_eq(focused(shortened), "tall")
    assert(caret_at(shortened) != ())
    assert(scroll_offset(shortened, "cells") > 500.0)
}

test "a group that asks its size hears it; a region that asks where it is scrolled hears its offset, its height and its content's" {
    let program = { init: (args) => ([], []), update: (state, message) => (state + [(message.tag, message.arg)], []),
                     view: (state) => window("w", { size: (400, 300) }, column({ key: "root", width: "fill", height: "fill" }, [
                         scroll("reg", column({ key: "rows", width: "fill" }, map(range(0, 40), (i) =>
                             column({ key: "g" + to_string(i), width: "fill", on_size: if i == 3 => "size" else => () }, [text("t" + to_string(i), "Row " + to_string(i), { height: 25 })]))),
                             { width: "fill", height: "fill", name: "Rows", on_scroll: "scrolled" })])) }
    let session = drive(program)
    let said = model(session)
    assert(contains(said, ("size", { w: 400.0, h: 25.0 })))
    assert(contains(said, ("scrolled", { y: 0.0, h: 300.0, total: 1000.0 })))
    // the wheel moves it: said once it moved, nothing more for a frame that did not
    let region_box = bounds(session, "reg")
    let scrolled = scroll_by(session, "reg", 120.0)
    let last_said = last(model(scrolled))
    assert_eq(last_said[0], "scrolled")
    assert(last_said[1].y > 0.0)
    let said_count = len(model(scrolled))
    let settled = settle(scrolled)
    assert_eq(len(model(settled)), said_count)
}

// A column of fields in a region, the third as tall as its lines (a
// notebook's cell): typed in, it grows past the region's end.
fn growing_field_program() = {
    init: (args) => ({ st: editor_state("let a = 1", code_mode("olang")) }, []),
    update: (state, message) => if show(message.tag) == "ed" && show(message.key) == "f3" => {
        let (next_editor, effects) = editor_update(state.st, message)
        (map_set(state, "st", next_editor), effects)
    } else => (state, []),
    view: (state) => window("w", { size: (640, 400) }, column({ key: "root", width: "fill", height: "fill", style: { bg: "bg" } }, [
        scroll("cells", column({ key: "col", width: "fill", gap: 12 }, map(range(0, 6), (i) =>
            if i == 3 => code_editor("f3", state.st, "ed", { width: "fill", height: len(state.st.lines) * 20 + 8, name: "Field 3" })
            else => code_editor("f" + to_string(i), editor_state("let b = 2", code_mode("olang")), "x", { width: "fill", height: 60, name: "Field " + to_string(i) }))),
            { width: "fill", height: "fill", name: "Cells" })])),
    handles: ["ed", "x"]
}

test "a field that grows as it is typed in keeps its caret in sight: the region around it follows the caret" {
    let clicked = click(drive(growing_field_program(), { size: (640, 400) }), "f3")
    let mut session = clicked
    for i in 0..30 { session = press(session, "enter") }
    let typed = type_text(session, "x")
    let caret = caret_at(typed)
    let region = bounds(typed, "cells")
    assert(caret != ())
    assert(scroll_offset(typed, "cells") > 0.0)
    assert(caret[1] >= region[1] && caret[1] + caret[3] <= region[1] + region[3])
    assert_eq(len(filter(invariants(typed), (p) => p.kind == "caret")), 0)
}

test "a field of lines scrolled away from its own caret shows no caret, and the invariants agree: its focus is still seen, its caret still placed" {
    let program = {
        init: (args) => ({}, []),
        update: (state, message) => (state, []),
        view: (state) => window("w", { size: (640, 300) }, column({ key: "root", width: "fill", height: "fill", style: { bg: "bg" } }, [
            code_editor("ed", editor_state(LINES, code_mode("olang")), "x", { width: "fill", height: "fill", name: "Code" })])),
        handles: ["x"]
    }
    let clicked = click(drive(program, { size: (640, 300) }), "ed")
    assert(caret_at(clicked) != ())
    let field_box = bounds(clicked, "ed")
    let scrolled = scroll_at(clicked, field_box[0] + 200.0, field_box[1] + 100.0, 3000.0)
    assert_eq(caret_at(scrolled), ())
    let found = filter(invariants(scrolled, { full: true }), (p) => contains(["focus_ring", "caret"], p.kind) || str.contains(p.detail, "caret"))
    assert_eq(map(found, (p) => p.detail), [])
}

test "a field the program focuses as its region comes back keeps its caret in sight: the region's offset remembered had scrolled past it" {
    let program = {
        init: (args) => ({ page: "b" }, []),
        update: (state, message) => match message.tag {
            "away" => (map_set(state, "page", "a"), []),
            "back" => (map_set(state, "page", "b"), [{ fx: "focus", key: "f3" }]),
            _ => (state, [])
        },
        view: (state) => window("w", { size: (640, 300) }, column({ key: "root", width: "fill", height: "fill", style: { bg: "bg" } }, [
            row({ key: "bar" }, [button("away", "Away", "away"), button("back", "Back", "back")]),
            if state.page == "a" => text("a", "Another page") else => scroll("cells", column({ key: "col", width: "fill", gap: 12 }, map(range(0, 6), (i) =>
                code_editor("f" + to_string(i), editor_state(LINES, code_mode("olang")), "x", { width: "fill", height: if i == 3 => 600 else => 60, name: "Field " + to_string(i) }))),
                { width: "fill", height: "fill", name: "Cells" })])),
        handles: ["away", "back", "x"]
    }
    // scrolled past the third field's first lines, then away and back
    let session = drive(program, { size: (640, 300) })
    let top = bounds(session, "f3")[1] - bounds(session, "cells")[1]
    let returned = scroll_by(session, "cells", top + 200.0) |> click("away") |> click("back")
    assert_eq(len(filter(invariants(returned), (p) => p.kind == "caret")), 0)
    let caret = caret_at(returned)
    let region = bounds(returned, "cells")
    assert(caret != () && caret[1] >= region[1] && caret[1] + caret[3] <= region[1] + region[3])
}

test "a region made shorter keeps a focused control in view, not only a field; a window made shorter keeps a grown field's caret in sight" {
    let program = {
        init: (args) => ({ h: 360 }, []),
        update: (state, message) => match message.tag {
            "go" => (state, [{ fx: "focus", key: "b12" }, after(50, "short")]),
            "short" => (map_set(state, "h", 120), []),
            _ => (state, [])
        },
        view: (state) => window("w", { size: (640, 400) }, column({ key: "root", width: "fill", height: "fill", style: { bg: "bg" } }, [
            button("go", "Go", "go"),
            scroll("rows", column({ key: "col", width: "fill", gap: 4 }, map(range(0, 16), (i) => button("b" + to_string(i), "Row " + to_string(i), "x"))),
                   { width: "fill", height: state.h, name: "Rows" })])),
        handles: ["go", "short", "x"]
    }
    let shortened = advance(click(drive(program, { size: (640, 400) }), "go"), 100)
    assert_eq(model(shortened).h, 120)
    assert_eq(len(filter(invariants(shortened), (p) => p.kind == "focus")), 0)
    // a grown field, then the window made shorter
    let mut session = click(drive(growing_field_program(), { size: (640, 400) }), "f3")
    for i in 0..12 { session = press(session, "enter") }
    let resized = resize(session, 640, 220)
    let caret = caret_at(resized)
    let region = bounds(resized, "cells")
    assert(caret != () && caret[1] >= region[1] && caret[1] + caret[3] <= region[1] + region[3])
}
