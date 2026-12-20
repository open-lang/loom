//! Lists of 100,000 rows made of nodes: only the rows in view are built
//! and laid out, a row built in a memo is not built again, the selection
//! is kept in view, rows not held ask for themselves, and an arm that
//! changes nothing costs no frame.
use lib.view { window, column, row, text, list_view, table_view, memo, spacer }
use lib.invariants { invariants }
use lib.commands { command }
use lib.test { drive, click, click_at, press, model, find, rows_shown, scroll_by, settle, drag, bounds, text_of }
use lib.inspect { columns_resized }
use lib.message { msg }

let ROW_COUNT = 100000

// How many rows were built: a test's own count, beside the view.
let ROWS_BUILT = cell(0)

// A row: built in a memo, rebuilt only when it is selected or not.
fn numbered_row(state, row_index) = {
    let is_selected = row_index == state.at
    memo("r:" + to_string(row_index), (row_index, is_selected), () => {
        cell.set(ROWS_BUILT, cell.get(ROWS_BUILT) + 1)
        row({ key: "r:" + to_string(row_index), pad: (0, 8, 0, 8), align: "center", style: { bg: if is_selected => "selection" else => "bg" } }, [
            text("r:" + to_string(row_index) + ":t", "Row " + to_string(row_index), { color: if is_selected => "on_selection" else => "fg" }),
            // keyless: its engine key is its path, which is the row's own
            spacer()])
    })
}

// Rows at or past `held` are not held yet.
fn is_row_held(state, row_index) = row_index < state.held

fn list_program(props_for) = {
    init: (arguments) => ({ at: 0, why: 0, held: ROW_COUNT, asked: [], noop: 0 }, []),
    update: (state, message) => match message.tag {
        "pick" => (map_set(state, "at", message.arg), []),
        "jump" => (state |> map_set("at", message.arg) |> map_set("why", state.why + 1), []),
        "shift" => (map_set(state, "at", message.arg), []),
        "range" => (map_set(state, "asked", state.asked + [(message.arg.first, message.arg.last)]), []),
        "hold" => (map_set(state, "held", message.arg), []),
        "nothing" => (state, []),
        _ => (state, [])
    },
    view: (state) => window("w", { size: (480, 400) }, column({ pad: 8 }, [
        list_view("l", { count: ROW_COUNT, node_in: numbered_row, loaded_in: is_row_held }, state.at, "pick",
                  map_merge({ name: "Rows", row_height: 30, on_range: "range" }, props_for(state)))])),
    commands: [command("jump", "Jump", msg("jump", 5000), { keys: ["g"] }), command("shift", "Shift", msg("shift", 7000), { keys: ["s"] }),
                 command("nothing", "Nothing", "nothing", { keys: ["n"] })],
    handles: ["pick", "jump", "shift", "range", "hold", "nothing"]
}

fn no_extra_props(state) = #{}
fn props_with_reveal(state) = { reveal: state.why }

test "a list of 100,000 rows of nodes lays out the rows in view; a click selects one" {
    let session = drive(list_program(no_extra_props))
    let shown = rows_shown(session, "l")
    assert(len(shown) > 5 && len(shown) < 30, "rows laid out: " + show(len(shown)))
    assert_eq(shown[0], 0)
    let clicked = click(session, "r:3")
    assert_eq(model(clicked).at, 3)
    // a wheel far down lays out the rows there, and only those
    let scrolled = scroll_by(clicked, "l", 30000)
    let shown_after_scroll = rows_shown(scrolled, "l")
    assert(contains(shown_after_scroll, 1000) && len(shown_after_scroll) < 30, show(shown_after_scroll))
    // every row's nodes have keys of their own, and the engine took them all
    assert_eq(invariants(scrolled), [])
}

test "a row built in a memo is built again only when what it shows changed" {
    let session = drive(list_program(no_extra_props))
    let before = cell.get(ROWS_BUILT)
    let clicked = click(session, "r:2")
    // the row that was selected and the one now selected; no other
    assert_eq(cell.get(ROWS_BUILT) - before, 2)
    let built_after_click = cell.get(ROWS_BUILT)
    let after_nothing = press(clicked, "n")
    assert_eq(cell.get(ROWS_BUILT), built_after_click)
}

test "a selection the program moves is kept in view" {
    let jumped = press(drive(list_program(no_extra_props)), "g")
    assert_eq(model(jumped).at, 5000)
    assert(contains(rows_shown(jumped, "l"), 5000))
    // with `reveal`, only a change of it scrolls: rows moving under the
    // selection (`s`) leave the view where the reader left it
    let shifted = press(drive(list_program(props_with_reveal)), "s")
    assert_eq(model(shifted).at, 7000)
    assert(!contains(rows_shown(shifted, "l"), 7000))
    let shifted_then_jumped = press(shifted, "g")
    assert(contains(rows_shown(shifted_then_jumped, "l"), 5000))
}

fn list_program_holding(held) = map_set(list_program(no_extra_props), "init", (arguments) => ({ at: 0, why: 0, held: held, asked: [], noop: 0 }, []))

test "rows not held ask for themselves, once for the same rows" {
    assert_eq(model(drive(list_program_holding(ROW_COUNT))).asked, [])
    // rows 10 on are in view and not held: asked for once
    let session = drive(list_program_holding(10))
    let asked = model(session).asked
    assert_eq(len(asked), 1)
    assert_eq(asked[0][0], 0)
    // another frame over the same rows does not ask again
    let clicked = click(session, "r:1")
    assert_eq(model(clicked).at, 1)
    assert_eq(len(model(clicked).asked), 1)
    // other rows: asked for
    let scrolled = scroll_by(clicked, "l", 3000)
    let asked_after_scroll = model(scrolled).asked
    assert_eq(len(asked_after_scroll), 2)
    assert(asked_after_scroll[1][0] > 50, show(asked_after_scroll))
}

test "an arm that changes nothing makes no frame" {
    let session = drive(list_program(no_extra_props))
    let frames_before = session.rt.frames
    let after_nothing = press(session, "n")
    assert_eq(after_nothing.rt.frames, frames_before)
    let after_jump = press(after_nothing, "g")
    assert(after_jump.rt.frames > frames_before)
}

fn held_cell_text(state, row_index, column_index) = if column_index == 0 => "#" + to_string(row_index) else => (if row_index < state.held => "held" else => "")

fn table_program(held) = {
    init: (arguments) => ({ at: 0, held: held, asked: [] }, []),
    update: (state, message) => match message.tag {
        "pick" => (map_set(state, "at", message.arg), []),
        "jump" => (map_set(state, "at", message.arg), []),
        "range" => (map_set(state, "asked", state.asked + [(message.arg.first, message.arg.last)]), []),
        _ => (state, [])
    },
    view: (state) => window("w", { size: (480, 400) }, column({ pad: 8 }, [
        table_view("t", [{ title: "No" }, { title: "State" }], { count: ROW_COUNT, cell_in: held_cell_text, loaded_in: is_row_held }, state.at, "pick",
                   { name: "Rows", on_range: "range" })])),
    commands: [command("jump", "Jump", msg("jump", 4000), { keys: ["g"] })],
    handles: ["pick", "jump", "range"]
}

test "a table over a source reads cells through the model, keeps the selection in view, and asks for rows not held" {
    let session = drive(table_program(ROW_COUNT))
    assert_eq(model(session).asked, [])
    assert(contains(rows_shown(session, "t"), 0))
    let jumped = press(session, "g")
    assert(contains(rows_shown(jumped, "t"), 4000))
    let partly_held = drive(table_program(5))
    assert_eq(len(model(partly_held).asked), 1)
}

fn numbered_cell_text(state, row_index, column_index) = "#" + to_string(row_index * 10 + column_index)

// A table whose columns are dragged wider at their header's edge.
fn resizable_table_program() = {
    init: (arguments) => ({ cols: [{ title: "No", width: 120 }, { title: "State" }] }, []),
    update: (state, message) => match message.tag {
        "resize" => (map_set(state, "cols", columns_resized(state.cols, message.arg)), []),
        "pick" => (state, []),
        _ => (state, [])
    },
    view: (state) => window("w", { size: (480, 300) }, column({ pad: 8 }, [
        table_view("t", state.cols, { count: ROW_COUNT, cell_in: numbered_cell_text }, 0, "pick", { name: "Rows", on_resize: "resize" })])),
    handles: ["resize", "pick"]
}

test "a column is resized by a drag at its header's edge, the rows following" {
    let session = drive(resizable_table_program())
    let (grip_x, grip_y, grip_width, grip_height) = bounds(session, "t:head:0:colgrip")
    let widened = drag(session, (grip_x + grip_width / 2.0, grip_y + grip_height / 2.0), (grip_x + grip_width / 2.0 + 60.0, grip_y + grip_height / 2.0))
    assert_eq(model(widened).cols[0].width, 180.0)
    let (cell_x, cell_y, cell_width, cell_height) = bounds(widened, "t:body:0:1")
    assert_eq(cell_x, 8.0 + 1.0 + 180.0)
    // past the least a column keeps
    let (moved_grip_x, moved_grip_y, moved_grip_width, moved_grip_height) = bounds(widened, "t:head:0:colgrip")
    let narrowed = drag(widened, (moved_grip_x + moved_grip_width / 2.0, moved_grip_y + 5.0), (moved_grip_x - 400.0, moved_grip_y + 5.0))
    assert_eq(model(narrowed).cols[0].width, 48.0)
}

// A table whose columns say their type under their title, numbers in the
// mono face at the right, a null quiet.
fn typed_table_program() = {
    init: (arguments) => (#{}, []),
    update: (state, message) => (state, []),
    view: (state) => window("w", { size: (480, 300) }, column({ pad: 8 }, [
        table_view("t", [{ title: "name", note: "String" }, { title: "qty", note: "Int", align: "end", font: "mono", quiet: "null" }],
                   [["a", "3"], ["b", "null"]], (), "pick", { name: "Rows" })])),
    handles: ["pick"]
}

test "a column's note sits under its title, and its quiet text is muted" {
    let session = drive(typed_table_program())
    assert_eq(text_of(session, "t:head:1"), "qty\nInt")
    let head = find(session, "t:head:1")
    let null_cell = find(session, "t:body:1:1")
    let plain_cell = find(session, "t:body:0:1")
    assert(null_cell.op.style.color != plain_cell.op.style.color)
    assert_eq(plain_cell.op.style.font, "mono")
    // the header is taller than a row by the note's line
    assert(head.abs[3] > find(session, "t:body:0").abs[3])
}

fn summed_table_program() = {
    init: (arguments) => ([], []),
    update: (state, message) => (state + [(message.tag, message.arg)], []),
    view: (state) => window("w", { size: (480, 300) }, column({ pad: 8 }, [
        table_view("t", [{ title: "name", note: "String", summary: [{ op: "text", x: 12, y: 4, text: "2 distinct", size: 11, color: "muted" }] },
                         { title: "qty", note: "Int", align: "end", summary: [{ op: "rect", x: 12, y: 4, w: 20, h: 10, fill: "accent" }] }],
                   [["a", "3"], ["b", "4"]], (), "pick", { name: "Rows", head_extra: 30, on_head: "head", on_sort: "sort" })])),
    handles: ["pick", "head", "sort"]
}

test "a column's summary is drawn under its title in the room the header grows by; a press on a header is the program's (on_head)" {
    let session = drive(summed_table_program())
    let head = find(session, "t:head:1")
    let summary = find(session, "t:head:1:sum")
    let typed_session = drive(typed_table_program())
    // the title as it was, its summary in the room the header grew by
    assert_eq(head.abs[3], find(typed_session, "t:head:1").abs[3])
    assert_eq(summary.abs[3], 30.0)
    assert_eq(summary.abs[1], head.abs[1] + head.abs[3])
    assert_eq(len(summary.op.draw), 1)
    // the first row starts under the summaries
    assert(find(session, "t:body:0").abs[1] >= summary.abs[1] + 30.0)
    // a press on the title or its summary says the column, not a sort
    let (summary_x, summary_y, summary_width, summary_height) = summary.abs
    let summary_pressed = click_at(session, summary_x + 20.0, summary_y + summary_height - 8.0)
    assert_eq(model(summary_pressed), [("head", 1)])
    let title_pressed = click(summary_pressed, "t:head:0")
    assert_eq(model(title_pressed), [("head", 1), ("head", 0)])
}
