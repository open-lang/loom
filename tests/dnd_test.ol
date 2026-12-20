//! Drag and drop: a press that moves drags, the picture follows, zones
//! take what they accept (a list between its rows), Escape cancels, a
//! drag goes into another window, a model that changes under a drag
//! does not end it; assistive actions and their menu; announcements.
use lib.view { window, column, row, text, list_view, button, scroll, tree_view }
use lib.effects { after, announce, show_actions, focus }
use lib.commands { command }
use lib.message { msg }
use lib.invariants { invariants }
use lib.test { drive, click, press, model, find, settle, advance, drag, drag_hold, drag_more, release, place_window, act, actions_of, announced, a11y, windows, gui_window, wheel_at, focused }

// The keys of what the runtime draws over a window during a drag, and of the menu of assistive actions.
let DROP_OUTLINE_KEY = "loom:drop:box"
let DROP_LINE_KEY = "loom:drop:bar"
let ACTION_MENU_KEY = "loom:actions"

// A card in list `list_key`: drags as a "card" of its id.
fn board_card(board, list_key, index) = {
    let id = map_get(board, list_key)[index]
    row({ key: "c:" + id, pad: (0, 10, 0, 10), align: "center", drag: { kind: "card", data: id, label: "Card " + id } }, [
        text("c:" + id + ":t", "Card " + id)])
}

fn todo_card(board, index) = board_card(board, "todo", index)
fn doing_card(board, index) = board_card(board, "doing", index)

fn board_lists(board) = row({ key: "board", gap: 12, height: 240 }, [
    list_view("todo", { count: len(board.todo), node_in: todo_card }, board.at, "pick",
              { name: "To do", row_height: 36, width: 200, on_drop: "dropped", accepts: ["card"],
                 actions: [{ label: "Move right", msg: "right" }, { label: "Move left", msg: "left" }] }),
    list_view("doing", { count: len(board.doing), node_in: doing_card }, -1, "pick",
              { name: "Doing", row_height: 36, width: 200, on_drop: "dropped", accepts: ["card"] })])

fn board_view(board) = [
    window("main", { size: (640, 420) }, column({ pad: 12, gap: 12 }, [
        board_lists(board),
        row({ key: "bin", height: 60, on_drop: "binned", accepts: ["card"], name: "Bin", style: { bg: "surface" } }, [text("bin:t", "Bin")]),
        row({ key: "files", height: 40, on_drop: "filed", accepts: ["file"], name: "Files" }, [text("files:t", "Files only")]),
        button("say", "Say", "say")]))
] + (if board.other => [window("other", { size: (300, 200) }, column({ pad: 12 }, [
        row({ key: "far", height: 120, on_drop: "far", name: "Far" }, [text("far:t", "Over here")])]))] else => [])

fn init_board(arguments) = ({ todo: ["1", "2", "3"], doing: ["4"], at: 0, drops: [], clicks: 0, other: true, ticks: 0, said: [] }, [])

fn update_board(board, message) = match message.tag {
    "dropped" => (map_set(board, "drops", board.drops + [message.arg]), []),
    "binned" => (map_set(board, "drops", board.drops + [map_set(message.arg, "bin", true)]), []),
    "filed" => (map_set(board, "drops", board.drops + [message.arg]), []),
    "far" => (map_set(board, "drops", board.drops + [message.arg]), []),
    "pick" => (board |> map_set("at", message.arg) |> map_set("clicks", board.clicks + 1), []),
    // the model moves under a drag: a live update
    "tick" => (board |> map_set("ticks", board.ticks + 1) |> map_set("todo", ["0"] + board.todo), []),
    "right" => (map_set(board, "said", board.said + ["right:" + show(message.key)]), [announce("Card moved to Doing, 1 of 2")]),
    "left" => (map_set(board, "said", board.said + ["left"]), []),
    "say" => (board, [announce("Hello")]),
    "menu" => (board, [show_actions("todo")]),
    _ => (board, [])
}

let BOARD_PROGRAM = { init: init_board, update: update_board, view: board_view,
            commands: [command("menu", "Card Actions", "menu", { keys: ["mod+."] }), command("tick", "Tick", "tick", { keys: ["mod+t"] })],
            handles: ["dropped", "binned", "filed", "far", "pick", "tick", "right", "left", "say", "menu"] }

fn board_drops(session) = model(session).drops

test "a card dragged onto another list lands between its rows" {
    let session = drive(BOARD_PROGRAM)
    let after_drag = drag(session, "c:2", "c:4")
    let drops = board_drops(after_drag)
    assert_eq(len(drops), 1)
    assert_eq(drops[0].kind, "card")
    assert_eq(drops[0].data, "2")
    assert_eq(drops[0].zone, "doing")
    assert_eq(drops[0].from, "c:2")
    assert_eq(drops[0].window, "main")
    // the middle of row 0: before it is above its middle, after below
    assert(drops[0].index == 0 || drops[0].index == 1, show(drops[0].index))
    // the release that ends a drag is not a click
    assert_eq(model(after_drag).clicks, 0)
}

test "the index is where the line shows: before the first row whose middle is below" {
    let session = drive(BOARD_PROGRAM)
    let (card_x, card_y, card_width, card_height) = find(session, "c:3").abs
    let after_first_drag = drag(session, "c:1", (card_x + 20.0, card_y + card_height - 4.0))
    assert_eq(board_drops(after_first_drag)[0].index, 3)
    let after_second_drag = drag(after_first_drag, "c:3", (card_x + 20.0, card_y + 3.0))
    assert_eq(board_drops(after_second_drag)[1].index, 2)
}

test "while a drag is held its picture follows, the zone is outlined, a line shows where; Escape cancels" {
    let session = drive(BOARD_PROGRAM)
    let held = drag_hold(session, "c:1", "c:4")
    let ghost = find(held, "loom:drag:c:1")
    assert(ghost != (), "the picture of the card follows the pointer")
    assert(find(held, DROP_OUTLINE_KEY) != (), "the zone is outlined")
    assert(find(held, DROP_LINE_KEY) != (), "a line shows where it lands")
    let (ghost_x, ghost_y, ghost_width, ghost_height) = ghost.abs
    let (card_x, card_y, card_width, card_height) = find(held, "c:4").abs
    assert(ghost_x > card_x - card_width && ghost_x < card_x + card_width, "the picture is by the pointer")
    // nothing of it is said or under the pointer
    assert_eq(len(filter(a11y(held), (n) => str.starts_with(n.key, "loom:drag"))), 0)
    assert_eq(invariants(held), [])
    let cancelled = press(held, "escape")
    assert_eq(find(cancelled, DROP_OUTLINE_KEY), ())
    let released = release(cancelled)
    assert_eq(board_drops(released), [])
    assert_eq(find(released, "loom:drag:c:1"), ())
}

test "a zone takes only the kinds it accepts; a drop on nothing is no drop" {
    let session = drive(BOARD_PROGRAM)
    let on_files = drag(session, "c:1", "files")
    assert_eq(board_drops(on_files), [])
    let in_bin = drag(on_files, "c:1", "bin")
    assert_eq(board_drops(in_bin)[0].bin, true)
    assert_eq(board_drops(in_bin)[0].index, ())
    let on_nothing = drag(in_bin, "c:1", (630.0, 410.0))
    assert_eq(len(board_drops(on_nothing)), 1)
}

test "a press that does not move is a click" {
    let session = drive(BOARD_PROGRAM)
    let clicked = click(session, "c:2")
    assert_eq(model(clicked).at, 1)
    assert_eq(model(clicked).clicks, 1)
    assert_eq(board_drops(clicked), [])
}

test "a drag goes into another window, by where the windows are" {
    let session = drive(BOARD_PROGRAM)
    assert_eq(windows(session), ["main", "other"])
    let placed = place_window(place_window(session, "main", 100.0, 100.0), "other", 800.0, 150.0)
    let held = drag_hold(placed, "c:2", "far")
    assert(find(held, "loom:drag:c:2") != (), "the picture is drawn in the window under the pointer")
    let released = release(held)
    let drops = board_drops(released)
    assert_eq(len(drops), 1)
    assert_eq(drops[0].zone, "far")
    assert_eq(drops[0].window, "other")
    assert_eq(drops[0].from_window, "main")
    assert_eq(drops[0].data, "2")
}

test "the model changing under a drag does not end it" {
    let session = drive(BOARD_PROGRAM)
    let held = drag_hold(session, "c:2", "c:4")
    let ticked = press(held, "mod+t")
    assert_eq(model(ticked).ticks, 1)
    assert(find(ticked, "loom:drag:c:2") != (), "the picture stays")
    let over_bin = drag_more(ticked, "bin")
    let released = release(over_bin)
    let drops = board_drops(released)
    assert_eq(len(drops), 1)
    assert_eq(drops[0].data, "2")
    assert_eq(drops[0].bin, true)
}

test "assistive actions: listed, chosen, and offered as a menu" {
    let session = drive(BOARD_PROGRAM)
    assert_eq(actions_of(session, "todo"), ["Move right", "Move left"])
    let acted = act(session, "todo", "Move right")
    assert_eq(model(acted).said, ["right:todo"])
    assert_eq(announced(acted), ["Card moved to Doing, 1 of 2"])
    // the announcement is a status assistive output says
    assert(len(filter(a11y(acted), (n) => n.role == "Status" && n.name == "Card moved to Doing, 1 of 2")) == 1)
    // Shift-F10 on the focused list, or a command, opens them as a menu
    let menu_open = press(click(acted, "c:1"), "shift+f10")
    assert(find(menu_open, ACTION_MENU_KEY) != (), "the action menu opens")
    let chosen = press(press(menu_open, "down"), "enter")
    assert_eq(model(chosen).said, ["right:todo", "left"])
    assert_eq(find(chosen, ACTION_MENU_KEY), ())
    let reopened = press(chosen, "mod+.")
    assert(find(reopened, ACTION_MENU_KEY) != ())
    let dismissed = press(reopened, "escape")
    assert_eq(find(dismissed, ACTION_MENU_KEY), ())
}

test "the selected row is its list's active descendant and offers the list's actions" {
    let session = drive(BOARD_PROGRAM)
    let todo = filter(a11y(session), (n) => n.key == "todo")[0]
    assert_eq(todo.active, "c:1")
    // a screen reader's cursor is on the row: it offers the list's actions
    assert_eq(actions_of(session, "c:1"), ["Move right", "Move left"])
    assert_eq(actions_of(session, "c:2"), [])
    // and choosing one there is the list's
    let acted = act(session, "c:1", "Move right")
    assert_eq(model(acted).said, ["right:todo"])
    // a list with nothing selected has no active row
    let doing = filter(a11y(session), (n) => n.key == "doing")[0]
    assert_eq(doing.active, ())
}

// A board wider than its window: six columns of 220 px, each a list of 40
// cards that scrolls down, in a region that scrolls across.
let WIDE_BOARD_COLUMNS = ["a", "b", "c", "d", "e", "f"]

fn wide_board_card(board, column_name, index) = row({ key: "k:" + column_name + to_string(index), pad: (0, 10, 0, 10), align: "center",
    drag: { kind: "card", data: column_name + to_string(index), label: "Card " + column_name + to_string(index) } }, [text("k:" + column_name + to_string(index) + ":t", "Card " + column_name + to_string(index))])

fn wide_board_column(board, column_name) = list_view("l:" + column_name, { count: 40, node_in: (current_board, i) => wide_board_card(current_board, column_name, i) }, -1, "pick",
    { name: "Column " + column_name, row_height: 32, width: 220, height: "fill", on_drop: "dropped", accepts: ["card"] })

let WIDE_BOARD_PROGRAM = {
    init: (arguments) => ({ drops: [], go: () }, []),
    update: (board, message) => match message.tag {
        "dropped" => (map_set(board, "drops", board.drops + [message.arg]), []),
        "go" => (board, [focus("l:" + message.arg)]),
        _ => (board, [])
    },
    view: (m) => window("main", { size: (600, 400) }, column({ pad: 0 }, [
        scroll("sw", row({ key: "sw:row", gap: 12, pad: 12, height: "fill" }, map(WIDE_BOARD_COLUMNS, (c) => wide_board_column(m, c))), { axis: "x", height: "fill", name: "Board" })])),
    commands: [command("go.f", "Go to f", msg("go", "f"), { keys: ["mod+6"] }), command("go.a", "Go to a", msg("go", "a"), { keys: ["mod+1"] })],
    handles: ["dropped", "go", "pick"]
}

fn board_scroll_x(session) = gui.read(gui_window(session), "node", "sw").offset[0]
fn column_scroll_y(session, column_name) = gui.read(gui_window(session), "node", "l:" + column_name).offset[1]

test "a board wider than its window scrolls across: two fingers over a column, shift with the wheel" {
    let session = drive(WIDE_BOARD_PROGRAM, { size: (600, 400) })
    // the columns keep their width; the row is as wide as all six
    assert_eq(find(session, "l:f").abs[2], 220.0)
    assert_eq(board_scroll_x(session), 0.0)
    // two fingers sideways over a column (which scrolls down): the board moves across
    let scrolled_across = wheel_at(session, 100.0, 200.0, -150.0, 0.0)
    assert_eq(board_scroll_x(scrolled_across), 150.0)
    assert_eq(column_scroll_y(scrolled_across, "a"), 0.0)
    // a diagonal: the column takes the down, the board the across
    let scrolled_diagonally = wheel_at(scrolled_across, 400.0, 200.0, -50.0, -64.0)
    assert_eq(board_scroll_x(scrolled_diagonally), 200.0)
    assert(column_scroll_y(scrolled_diagonally, "c") > 0.0)
    // shift with a mouse wheel: across
    let shift_scrolled = wheel_at(scrolled_diagonally, 300.0, 200.0, 0.0, -100.0, { shift: true })
    assert_eq(board_scroll_x(shift_scrolled), 300.0)
    // the program's view of where things are follows: a drop lands where it shows
    let dropped = drag(shift_scrolled, "k:d2", "k:d6")
    let drops = model(dropped).drops
    assert_eq((len(drops), drops[0].zone, drops[0].index), (1, "l:d", 7))
}

test "the focus moving to a column out of view scrolls the board to it" {
    let session = drive(WIDE_BOARD_PROGRAM, { size: (600, 400) })
    let at_last_column = press(session, "mod+6")
    assert_eq(focused(at_last_column), "l:f")
    // its whole width shows, at the right edge
    assert_eq(board_scroll_x(at_last_column), 12.0 + 6.0 * 220.0 + 5.0 * 12.0 - 600.0)
    // and back: the first column's edge at the window's
    let back = press(at_last_column, "mod+1")
    assert_eq(board_scroll_x(back), 12.0)
}

test "a drag held near the edge scrolls the board across, and a column down" {
    let session = drive(WIDE_BOARD_PROGRAM, { size: (600, 400) })
    // held at the right edge: the board moves on its own, the drop lands in the column now under it
    let held = drag_hold(session, "k:a1", (590.0, 200.0))
    let at_edge = advance(held, 400)
    let board_x = board_scroll_x(at_edge)
    assert(board_x > 100.0, "the board moved across: " + show(board_x))
    // back from the edge: it stops
    let rest = advance(drag_more(at_edge, (300.0, 200.0)), 300)
    assert_eq(board_scroll_x(rest), board_scroll_x(at_edge))
    // near a column's bottom edge: it scrolls down
    let down = advance(drag_more(rest, (300.0, 392.0)), 300)
    let col_under = find(down, DROP_OUTLINE_KEY).abs
    assert(column_scroll_y(down, "c") > 0.0 || column_scroll_y(down, "b") > 0.0 || column_scroll_y(down, "d") > 0.0, "a column scrolled down")
    let done = release(down)
    let zone = model(done).drops[0].zone
    assert(zone != "l:a", "it landed where the board had moved to: " + show(zone))
    // and nothing scrolls once it is dropped
    assert_eq(board_scroll_x(advance(done, 200)), board_scroll_x(done))
}

fn absolute_value(value) = if value < 0.0 => 0.0 - value else => value

// A row of tabs that lands between its tabs (`drop_slot`, across), and a
// pane under it whose sides take a tab (`drop_sides`); the program hears
// where a drag would land as that changes (`loom.drag` `over`).
let TAB_IDS = ["a", "b", "c", "d"]

fn draggable_tab(id, index) = row({ key: "t:" + id, width: 90, height: 30, pad: (0, 8, 0, 8), align: "center", drop_slot: index,
    drag: { kind: "tab", data: id, label: id } }, [text("t:" + id + ":l", "Tab " + id)])

let TABS_PROGRAM = {
    init: (arguments) => ({ drops: [], heard: [] }, []),
    update: (state, message) => match message.tag {
        "dropped" => (map_set(state, "drops", state.drops + [message.arg]), []),
        "loom.drag" => (map_set(state, "heard", state.heard + [message.arg]), []),
        _ => (state, [])
    },
    view: (m) => window("main", { size: (600, 400) }, column({ pad: 0, gap: 0, height: "fill", width: "fill" }, [
        row({ key: "bar", height: 30, width: "fill", gap: 0, on_drop: "dropped", accepts: ["tab"], drop_axis: "x", name: "Tabs" },
            map(enumerate(TAB_IDS), (index_and_id) => draggable_tab(index_and_id[1], index_and_id[0]))),
        column({ key: "pane", width: "fill", height: "fill", on_drop: "dropped", accepts: ["tab"], drop_sides: ["left", "right", "center"], name: "Editor" },
               [text("pane:t", "Editor")]),
        row({ key: "quiet", height: 40, width: "fill", on_drop: "dropped", accepts: ["tab"], drop_outline: false, name: "Quiet" }, [])])),
    runtime_messages: true,
    handles: ["dropped"]
}

test "a row of tabs lands between its tabs across; a pane's sides take a tab, its half outlined; the program hears where it would land" {
    let session = drive(TABS_PROGRAM)
    // past the middle of c: before d, the line upright between them
    let (tab_x, tab_y, tab_width, tab_height) = find(session, "t:c").abs
    let held = drag_hold(session, "t:a", (tab_x + tab_width - 10.0, tab_y + 15.0))
    let bar = find(held, DROP_LINE_KEY)
    assert(bar != ())
    let (line_x, line_y, line_width, line_height) = bar.abs
    assert(line_width <= 4.0 && line_height > 10.0, "an upright line: " + show(bar.abs))
    assert(absolute_value(line_x - (tab_x + tab_width)) <= 3.0, "between c and d: " + show(bar.abs))
    let over = filter(model(held).heard, (h) => h.phase == "over")
    assert_eq((last(over).zone, last(over).index), ("bar", 3))
    assert_eq(model(held).heard[0].phase, "start")
    let after_bar_drop = release(held)
    assert_eq((last(model(after_bar_drop).drops).zone, last(model(after_bar_drop).drops).index), ("bar", 3))
    // the pane's right third: the right half outlined, the drop says its side
    let (pane_x, pane_y, pane_width, pane_height) = find(after_bar_drop, "pane").abs
    let held_right = drag_hold(after_bar_drop, "t:b", (pane_x + pane_width - 30.0, pane_y + pane_height / 2.0))
    let box = find(held_right, DROP_OUTLINE_KEY)
    assert(box != ())
    let outline = find(held_right, "loom:drop").abs
    assert(absolute_value(outline[0] - (pane_x + pane_width / 2.0)) <= 1.0 && absolute_value(outline[2] - pane_width / 2.0) <= 1.0, "the right half: " + show(outline))
    assert_eq(last(filter(model(held_right).heard, (h) => h.phase == "over")).side, "right")
    // its middle: all of it
    let held_center = drag_more(held_right, (pane_x + pane_width / 2.0, pane_y + pane_height / 2.0))
    assert_eq(find(held_center, "loom:drop").abs[2], pane_width)
    let after_pane_drop = release(held_center)
    let drop = last(model(after_pane_drop).drops)
    assert_eq((drop.zone, drop.side, drop.index, drop.data), ("pane", "center", (), "b"))
    // a zone that draws nothing over itself
    let (quiet_x, quiet_y, quiet_width, quiet_height) = find(after_pane_drop, "quiet").abs
    let held_quiet = drag_hold(after_pane_drop, "t:c", (quiet_x + 40.0, quiet_y + 20.0))
    assert_eq(find(held_quiet, DROP_OUTLINE_KEY), ())
    assert_eq(last(filter(model(held_quiet).heard, (h) => h.phase == "over")).zone, "quiet")
    // off every zone: over nothing; Escape cancels
    let held_off_zones = drag_more(held_quiet, (300.0, 395.0))
    let cancelled = press(drag_more(held_off_zones, (300.0, 2.0)), "escape")
    assert_eq(last(model(cancelled).heard).phase, "cancel")
    assert_eq(len(model(release(cancelled)).drops), 2)
}

// A tree whose rows drag as "path"s and take them into a folder: `a`
// open (holding `a/x`), `b` closed, `c` a file at the top.
fn file_tree_view(state) = [window("main", { size: (360, 300) }, column({ pad: 8 }, [
    tree_view("files", [{ id: "a", label: "a", icon: "folder", children: [{ id: "a/x", label: "x.ol", icon: "doc" }] },
                        { id: "b", label: "b", icon: "folder", children: [{ id: "b/y", label: "y.ol" }] },
                        { id: "c", label: "c.ol", icon: "doc" }], ["a"], state.at, "pick", "toggle",
              { name: "Files", row_height: 24, height: 200, drag_rows: "path", on_drop: "dropped", accepts: ["path"] })]))]

fn update_file_tree(state, message) = match message.tag {
    "dropped" => (map_set(state, "drops", state.drops + [message.arg]), []),
    "pick" => (map_set(state, "at", message.arg), []),
    "loom.drag" => (map_set(state, "heard", state.heard + [message.arg]), []),
    _ => (state, [])
}

let FILE_TREE_PROGRAM = { init: (arguments) => ({ at: (), drops: [], heard: [] }, []), update: update_file_tree, view: file_tree_view,
            runtime_messages: true, handles: ["dropped", "pick", "toggle"] }

test "a tree's row drags as its id into a folder: a branch itself, a leaf's parent, the top below the rows; its picture is its label" {
    let session = drive(FILE_TREE_PROGRAM)
    // rows: 0 a, 1 a/x, 2 b, 3 c
    let held_on_folder = drag_hold(session, "files:3", "files:2")
    assert(find(held_on_folder, "loom:drag:files:3") != (), "the row's picture follows the pointer")
    assert(find(held_on_folder, "loom:drag:files:3:t") != (), "with its label")
    let box = find(held_on_folder, DROP_OUTLINE_KEY)
    assert(box != (), "the folder is outlined")
    let after_folder_drop = release(held_on_folder)
    let drop = last(model(after_folder_drop).drops)
    assert_eq((drop.kind, drop.data, drop.row, drop.into, drop.alt), ("path", "c", "b", "b", false))
    // onto a leaf inside `a`: into `a`, outlined from `a`'s row through `a/x`'s
    let held_on_leaf = drag_hold(after_folder_drop, "files:3", "files:1")
    let (outline_x, outline_y, outline_width, outline_height) = find(held_on_leaf, DROP_OUTLINE_KEY).abs
    let (folder_x, folder_y, folder_width, folder_height) = find(held_on_leaf, "files:0").abs
    assert(outline_height > folder_height * 1.5 && outline_y <= folder_y + 1.0, "the folder and what shows of it outlined")
    let leaf_drop = last(model(release(held_on_leaf)).drops)
    assert_eq((leaf_drop.row, leaf_drop.into), ("a/x", "a"))
    // below the rows: the top
    let held_below_rows = drag_hold(session, "files:1", (100.0, 180.0))
    let top_drop = last(model(release(held_below_rows)).drops)
    assert_eq((top_drop.data, top_drop.row, top_drop.into), ("a/x", (), ()))
    // the program hears where it would land as it changes
    assert(len(filter(model(held_below_rows).heard, (h) => h.phase == "over" && h.into == ())) > 0)
}

test "⌥ held through a tree drag is said as it moves and as it drops; Escape cancels it" {
    let session = drive(FILE_TREE_PROGRAM)
    let held = drag_hold(session, "files:3", "files:0")
    gui.input(gui_window(held, "main"), { kind: "modifiers", alt: true })
    let moved = drag_more(held, "files:2")
    assert(len(filter(model(moved).heard, (h) => h.phase == "over" && h.alt == true)) > 0, "the ⌥ said with over")
    let drop = last(model(release(moved)).drops)
    assert_eq((drop.into, drop.alt), ("b", true))
    let held_again = drag_hold(drive(FILE_TREE_PROGRAM), "files:3", "files:0")
    let cancelled = release(press(held_again, "escape"))
    assert_eq(model(cancelled).drops, [])
    // a press that does not move is a click: the row chosen
    assert_eq(model(click(drive(FILE_TREE_PROGRAM), "files:2")).at, "b")
}

fn long_file_tree_view(state) = [window("main", { size: (360, 300) }, column({ pad: 8 }, [
    tree_view("files", map(range(0, 40), (i) => { id: "f" + to_string(i), label: "f" + to_string(i) + ".ol" }), [], (), "pick", "toggle",
              { name: "Files", row_height: 24, height: 200, drag_rows: "path", on_drop: "dropped", accepts: ["path"] })]))]

test "a tree drag held near its bottom scrolls it" {
    let session = drive(map_set(FILE_TREE_PROGRAM, "view", long_file_tree_view))
    let (tree_x, tree_y, tree_width, tree_height) = find(session, "files").abs
    let scrolled = advance(drag_hold(session, "files:1", (tree_x + 40.0, tree_y + tree_height - 6.0)), 300)
    assert(to_float(map_get_or(scrolled.rt.scrolls, "files", 0.0)) > 0.0, "the tree scrolled toward the drag")
    let _released = release(press(scrolled, "escape"))
}

// `b` takes nothing: the tree's `drop_into` says so.
fn folder_takes_drop(state, data, into) = into != "b"

fn refusing_file_tree_view(state) = [window("main", { size: (360, 300) }, column({ pad: 8 }, [
    tree_view("files", [{ id: "a", label: "a", children: [{ id: "a/x", label: "x.ol" }] }, { id: "b", label: "b", children: [] , branch: true },
                        { id: "c", label: "c.ol" }], ["a"], (), "pick", "toggle",
              { name: "Files", row_height: 24, height: 200, drag_rows: "path", on_drop: "dropped", accepts: ["path"], drop_into: folder_takes_drop })]))]

test "a folder the tree's drop_into refuses is not outlined; the drop is still said" {
    let session = drive(map_set(FILE_TREE_PROGRAM, "view", refusing_file_tree_view))
    let held_on_b = drag_hold(session, "files:3", "files:2")
    assert_eq(find(held_on_b, DROP_OUTLINE_KEY), (), "nothing outlined over b")
    let held_on_a = drag_more(held_on_b, "files:0")
    assert(find(held_on_a, DROP_OUTLINE_KEY) != (), "a is outlined")
    let back_on_b = drag_more(held_on_a, "files:2")
    let drop = last(model(release(back_on_b)).drops)
    assert_eq(drop.into, "b")
}
