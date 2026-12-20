//! Each component on its own: what it does, and what a screen reader is
//! told (a snapshot each, under tests/__snapshots__/).
use lib.view { window, column, row, text, heading, button, input, textarea, checkbox, list_view, table_view, tree_view, select, dialog, popover, menu, toast, tabs, split, log_view, scroll, canvas, image }
use lib.commands { command }
use lib.test { drive, click, click_at, press, type_text, model, focused, find, find_role, rows_shown, tree_snapshot, tree_text, scroll_by, problems , hover, drag }

// the fixture beside this file, whatever folder the test runs in
let QUARTERS_PICTURE = fs.join(fs.dirname(testing.snapshot_dir()), "fixtures", "quarters.png")

// A program around one view: `update` keeps the last message's argument
// under its tag, so a test reads what the component sent.
fn program_around(content, init = #{}) = {
    init: (args) => (init, []),
    update: (state, message) => (map_set(state, show(message.tag), message.arg), []),
    view: (state) => window("w", { size: (480, 360) }, column({ pad: 16, gap: 12 }, [content(state)]))
}

let TREE = [
    { id: "src", label: "src", children: [
        { id: "main", label: "main.ol" },
        { id: "lib", label: "lib", children: [{ id: "app", label: "app.ol" }, { id: "view", label: "view.ol" }] }
    ] },
    { id: "readme", label: "README.md" }
]

fn new_tree_program() = {
    init: (args) => ({ open: ["src"], sel: "src" }, []),
    update: (state, message) => match message.tag {
        "sel" => (map_set(state, "sel", message.arg), []),
        "toggle" => (map_set(state, "open", if contains(state.open, message.arg) => filter(state.open, (open_id) => open_id != message.arg) else => state.open + [message.arg]), []),
        _ => (state, [])
    },
    view: (state) => window("w", { size: (480, 360) }, column({ pad: 16 }, [tree_view("t", TREE, state.open, state.sel, "sel", "toggle", { name: "Files" })]))
}

test "a tree shows what is open, and keys walk it" {
    let session = drive(new_tree_program())
    assert_eq(rows_shown(session, "t"), [0, 1, 2, 3])
    let on_lib = session |> click("t") |> press("down") |> press("down")
    assert_eq(model(on_lib).sel, "lib")
    let lib_opened = on_lib |> press("right")
    assert(contains(model(lib_opened).open, "lib"))
    tree_snapshot(lib_opened, "tree")
    let on_app = lib_opened |> press("right")
    assert_eq(model(on_app).sel, "app")
    let back_on_lib = on_app |> press("left")
    assert_eq(model(back_on_lib).sel, "lib")
    let lib_closed = back_on_lib |> press("left")
    assert(!contains(model(lib_closed).open, "lib"))
    let src_closed = lib_closed |> click("t:0:disc")
    assert(!contains(model(src_closed).open, "src"))
    assert_eq(rows_shown(src_closed, "t"), [0, 1])
}

test "a list: a click selects, keys move" {
    let session = drive(program_around((state) => list_view("l", ["a", "b", "c"], state.pick ?? 0, "pick", { name: "Letters" })))
    let picked = session |> click("l:2")
    assert_eq(model(picked).pick, 2)
    tree_snapshot(picked, "list")
}

test "a table: rows, headers, sorting" {
    let session = drive(program_around((state) => table_view("tb", [{ title: "Name" }, { title: "Size", width: 80, align: "end" }],
        [["a.ol", "12"], ["b.ol", "3"]], state.row ?? 0, "row", { name: "Files", on_sort: "sort" })))
    let sorted = session |> click("tb:head:1")
    assert_eq(model(sorted).sort, 1)
    tree_snapshot(sorted, "table")
}

test "a field, a textarea, a checkbox, a button" {
    let session = drive(program_around((state) => column({ gap: 8 }, [
        input("name", state.name ?? "", "name", { name: "Name", placeholder: "Name" }),
        textarea("notes", state.notes ?? "", "notes", { name: "Notes", height: 60 }),
        checkbox("ok", "I agree", state.ok ?? false, "ok"),
        button("go", "Go", "go", { primary: true })])))
    let filled = session |> click("name") |> type_text("Ada") |> click("notes") |> type_text("line") |> press("enter") |> type_text("two") |> click("ok") |> click("go")
    assert_eq(model(filled).name, "Ada")
    assert_eq(model(filled).notes, "line\ntwo")
    assert_eq(model(filled).ok, true)
    assert(map_has_key(model(filled), "go"))
    tree_snapshot(filled, "fields")
}

test "a select" {
    let session = drive(program_around((state) => select("size", ["Small", "Medium", "Large"], state.size ?? 1, "size", { name: "Size", width: 160 })))
    let chosen = session |> click("size") |> press("down") |> press("enter")
    assert_eq(model(chosen).size, 2)
    tree_snapshot(chosen |> click("size"), "select_open")
}

test "a select in a dialog opens over the dialog" {
    let session = drive(program_around((state) => dialog("dlg", "Settings", select("look", ["System", "Light", "Dark"], state.size ?? 0, "size", { name: "Appearance", width: 160 }), [])))
    let open = click(session, "look")
    assert(str.contains(tree_text(open), "MenuItem \"Light\""))
    assert_eq(model(open |> press("down") |> press("enter")).size, 1)
}

test "tabs, a split, a log, a scroll region" {
    let session = drive(program_around((state) => split("sp", 0.4, "ratio",
        log_view("lg", map(range(0, 50), (i) => "line " + to_string(i)), { name: "Output" }),
        tabs("tb", ["One", "Two"], state.tab ?? 0, "tab",
            scroll("sc", column({ gap: 4 }, map(range(0, 30), (i) => text("t" + to_string(i), "item " + to_string(i)))), { name: "Items" })))))
    assert(contains(rows_shown(session, "lg"), 49))
    tree_snapshot(session, "panes")
    let on_second_tab = session |> click("tb:tab:1")
    assert_eq(model(on_second_tab).tab, 1)
}

test "a dialog, a popover, a menu, a toast" {
    let session = drive(program_around((state) => column({ gap: 8 }, [
        button("anchor", "Anchor", "x"),
        menu("mn", "anchor", [{ label: "One", msg: "one" }], "close_menu"),
        toast("tt", "Saved.")])))
    tree_snapshot(session, "menu_toast")
    let after_menu_choice = session |> click("mn:0")
    assert(map_has_key(model(after_menu_choice), "one"))
    assert(map_has_key(model(after_menu_choice), "close_menu"))
    let dialog_session = drive(program_around((state) => column(#{}, [dialog("dl", "Sure?", text("dt", "Really."), [button("yes", "Yes", "yes")], { on_close: "no" })])))
    assert_eq(focused(dialog_session), "yes")
    tree_snapshot(dialog_session, "dialog")
    let popover_session = drive(program_around((state) => column(#{}, [button("pa", "Open", "x"), popover("pp", "pa", text("ptext", "Inside."), { on_close: "closed", name: "Note" })])))
    tree_snapshot(popover_session, "popover")
    let after_outside_press = click_at(popover_session, 470, 350)
    assert(map_has_key(model(after_outside_press), "closed"))
}

test "a sheet: a dialog a press beside dismisses, with a soft shadow and its own corners; an ordinary dialog stays" {
    let sheet_session = drive(program_around((state) => column(#{}, [dialog("sh", "", column({ key: "sh:c", width: 300, height: 200 }, [button("in", "Inside", "in")]), [],
                                                  { on_close: "dismissed", dismiss: true, shadow: true, radius: 14, pad: 0, width: 300, name: "Sheet" })])))
    let frame = sheet_session.rt.windows.w
    let nodes = frame.frame.nodes
    let shadows = filter(nodes, (n) => str.contains(show(n.gkey), ":shadow"))
    let box = filter(nodes, (n) => n.op.role == "dialog")[0]
    assert_eq(box.op.style.radius, 14.0)
    // the engine's own shadow under the sheet where it draws one, else rings
    if gui.platform().shadow == true => {
        assert_eq(len(shadows), 0)
        assert(box.op.style.shadow.blur > 0)
    } else => { assert_eq(len(shadows), 6) }
    // a press inside does not dismiss; beside it does
    let after_inside_press = click(sheet_session, "in")
    assert(map_has_key(model(after_inside_press), "in"))
    assert(!map_has_key(model(after_inside_press), "dismissed"))
    let after_beside_press = click_at(after_inside_press, 6, 6)
    assert(map_has_key(model(after_beside_press), "dismissed"))
    // an ordinary dialog: a press beside it changes nothing
    let plain_dialog_session = drive(program_around((state) => column(#{}, [dialog("dl", "Sure?", text("dt", "Really."), [button("yes", "Yes", "yes")], { on_close: "no" })])))
    let after_press_beside_plain = click_at(plain_dialog_session, 6, 6)
    assert(!map_has_key(model(after_press_beside_plain), "no"))
}

let BARS = [("Q1", 40), ("Q2", 72), ("Q3", 56)]

fn bar_operations(data) = map(enumerate(data), (index_and_bar) => { op: "rect", x: 20 + index_and_bar[0] * 60, y: 110 - index_and_bar[1][1], w: 40, h: index_and_bar[1][1], radius: 3, fill: "accent" }) +
    map(enumerate(data), (index_and_bar) => { op: "text", x: 40 + index_and_bar[0] * 60, y: 116, text: index_and_bar[1][0], align: "center", size: 12, color: "muted" }) +
    [{ op: "line", x1: 10, y1: 110, x2: 200, y2: 110, color: "border" }]

test "a canvas draws what it is given, and says what it shows" {
    let session = drive(program_around((state) => column({ gap: 8 }, [
        canvas("chart", bar_operations(BARS), { label: "Sales by quarter: Q2 highest", width: 210, height: 132 }),
        image("logo", QUARTERS_PICTURE, { alt: "Four squares", width: 64, height: 64 }),
        image("rule", QUARTERS_PICTURE, { decorative: true, fit: "cover", width: 200, height: 8 })
    ])))
    assert_eq(problems(session), [])
    let chart_operation = find(session, "chart").gop
    assert_eq(chart_operation.role, "figure")
    // Theme tokens are colours by the time the engine sees them.
    assert_eq(chart_operation.draw[0].fill, "#2563eb")
    assert_eq(len(chart_operation.draw), 7)
    let relative_box = find(session, "chart").rel
    assert_eq((relative_box[2], relative_box[3]), (210.0, 132.0))
    assert_eq(find(session, "rule").gop.fit, "cover")
    tree_snapshot(session, "pictures")
}

test "a picture that says nothing is a problem" {
    let session = drive(program_around((state) => column(#{}, [canvas("c", [], #{}), image("i", QUARTERS_PICTURE)])))
    assert_eq(problems(session), [
        "canvas \"c\" has no label (or say it is decorative)",
        "image \"i\" has no alt text (or say it is decorative)"
    ])
}

test "a canvas hears the pointer in its own pixels, held past its edge" {
    let program = {
        init: (args) => ({ seen: [] }, []),
        update: (state, message) => (map_set(state, "seen", state.seen + [message.arg]), []),
        view: (state) => window("w", { size: (480, 360) }, column({ pad: 16, gap: 12 }, [
            text("t", "above"),
            canvas("cv", [{ op: "rect", x: 0, y: 0, w: 200, h: 100, fill: "accent" }],
                   { width: 200, height: 100, label: "a chart", on_pointer: "pt" })]))
    }
    let session = drive(program) |> hover("cv")
    let seen = model(session).seen
    let latest = seen[len(seen) - 1]
    assert_eq(latest.action, "move")
    // the middle of a 200 × 100 canvas, in its own pixels
    assert_eq((latest.x, latest.y, latest.w, latest.h), (100.0, 50.0, 200.0, 100.0))
    // a press holds the canvas: a drag to the text above still reports, outside it
    let after_drag = session |> drag("cv", "t")
    let seen_in_drag = skip(model(after_drag).seen, len(seen))
    let actions = map(seen_in_drag, (e) => e.action)
    assert(contains(actions, "down"))
    assert(contains(actions, "up"))
    let outside = filter(seen_in_drag, (e) => e.action == "move" && e.y < 0.0)
    assert(len(outside) > 0)
    // the release outside lets go: it hears leave, and the text's moves reach it no more
    assert_eq(actions[len(actions) - 1], "leave")
    let after_hover_text = after_drag |> hover("t")
    assert_eq(len(model(after_hover_text).seen), len(model(after_drag).seen))
}

test "a row with a message is one control: a click, Enter, the focus" {
    let program = {
        init: (args) => ({ n: 0 }, []),
        update: (state, message) => (map_set(state, "n", state.n + 1), []),
        view: (state) => window("w", { size: (480, 360) }, column({ pad: 16, gap: 8 }, [
            row({ key: "r1", msg: "open", gap: 8, pad: 8, name: "OT-12 Fix the login" }, [text("k", "OT-12"), text("s", "Fix the login")]),
            row({ key: "r2", msg: "open", disabled: true, gap: 8 }, [text("k2", "OT-13")])]))
    }
    let session = drive(program) |> click("r1")
    assert_eq(model(session).n, 1)
    let after_enter = session |> press("enter")
    assert_eq(model(after_enter).n, 2)
    assert_eq(focused(after_enter), "r1")
    // a disabled one does not answer
    let after_disabled_click = after_enter |> click("r2")
    assert_eq(model(after_disabled_click).n, 2)
}

test "a field hands the keys it passes to the commands; a row's presented role is a context" {
    let program = {
        init: (args) => ({ n: 0, q: "" }, []),
        update: (state, message) => if message.tag == "down" => (map_set(state, "n", state.n + 1), []) else if message.tag == "q" => (map_set(state, "q", message.arg), []) else => (state, []),
        commands: [command("down", "Down", "down", { keys: ["down"], context: "input" }), command("j", "Next", "down", { keys: ["j"], context: "row" })],
        view: (state) => window("w", { size: (480, 360) }, column({ pad: 16, gap: 8 }, [
            input("a", state.q, "q", { pass_keys: ["down"] }),
            input("b", "", "q"),
            row({ key: "r", msg: "open", a11y_role: "row" }, [text("rt", "a row")])]))
    }
    let session = drive(program) |> click("a") |> press("down")
    assert_eq(model(session).n, 1)
    // a field that passes nothing keeps its keys
    let after_plain_field = session |> click("b") |> press("down")
    assert_eq(model(after_plain_field).n, 1)
    // "j" on the focused row: the row's presented role is a context
    let after_row_key = after_plain_field |> click("r") |> press("j")
    assert_eq(model(after_row_key).n, 2)
}

test "a dialog with no title draws no heading and still has a name; a click lands where a scrolled node shows" {
    let program = {
        init: (args) => ({ hits: 0 }, []),
        update: (state, message) => (map_set(state, "hits", state.hits + 1), []),
        view: (state) => window("w", { size: (400, 300) }, column({ height: "fill" }, [
            scroll("sc", column({ gap: 8, pad: 8 }, map(range(0, 40), (i) => button("b" + to_string(i), "Button " + to_string(i), "hit"))), { height: "fill" }),
            dialog("pal", "", text("pt", "a palette"), [], { placement: "top", name: "Palette", pad: 8 })]))
    }
    let session = drive(program)
    assert_eq(find_role(session, "heading", ""), ())
    // a region of its own height inside the page (a region straight in the page grows the page)
    let with_region = drive(map_set(program, "view", (state) => window("w", { size: (400, 300) }, column({ pad: 10 }, [
        scroll("sc", column({ gap: 8, pad: 8 }, map(range(0, 40), (i) => button("b" + to_string(i), "Button " + to_string(i), "hit"))), { height: 260 })]))))
    let after_scrolled_click = scroll_by(with_region, "sc", 900) |> click("b25")
    assert_eq(model(after_scrolled_click).hits, 1)
    assert_eq(focused(after_scrolled_click), "b25")
}

test "Escape closes a menu and hands the focus back to what opened it" {
    let program = {
        init: (args) => ({ open: false }, []),
        update: (state, message) => match message.tag { "open" => (map_set(state, "open", true), []), "close" => (map_set(state, "open", false), []), _ => (state, []) },
        view: (state) => window("w", { size: (480, 360) }, column({ pad: 16, gap: 12 }, [button("more", "More", "open"), button("other", "Other", "x"),
            if state.open => menu("mn", "more", [{ label: "One", msg: "one" }, { label: "Two", msg: "two" }], "close") else => text("none", "")]))
    }
    let session = drive(program) |> click("more")
    assert(model(session).open)
    assert(str.starts_with(show(focused(session)), "mn"))
    let after_escape = press(session, "escape")
    assert(!model(after_escape).open)
    assert_eq(focused(after_escape), "more")
}
