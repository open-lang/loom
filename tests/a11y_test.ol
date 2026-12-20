// What a screen reader is given in depth (an engine that says
// `a11y_depth`; an older one is given less, and these say so and pass):
// a virtualized list's, table's and tree's rows say their place in the
// whole set; a stepper steps and a tree's row opens by assistive action;
// a meter says its value and range; an urgent announcement is assertive.
use lib.view { window, column, text, list_view, table_view, tree_view }
use lib.kit { kit_stepper, kit_meter }
use lib.effects { announce }
use lib.test { drive, model, assist, a11y_of, rows_shown, press, announced, find, a11y }
use lib.commands { command }

let ENGINE_SAYS_A11Y_DEPTH = gui.platform().a11y_depth == true

fn new_a11y_program(view, update = (state, message) => (state, [])) = { name: "A11y", init: (args) => (#{}, []), update: update, view: view }

test "a virtualized list's and table's rows say their place in all of them" {
    let rows = map(range(0, 1000), (i) => "row " + to_string(i))
    let program = new_a11y_program((state) => window("w", { size: (420, 300) }, column({ key: "c" }, [
        list_view("l", rows, 40, "pick", { height: 120, name: "Rows" }),
        table_view("t", [{ title: "Name", width: "fill" }, { title: "Size", width: 80 }],
                   map(range(0, 500), (i) => ["file " + to_string(i), to_string(i)]), 7, "pick", { height: 140, name: "Files" })])))
    let session = drive(program)
    assert(a11y_of(session, "l") != ())
    if ENGINE_SAYS_A11Y_DEPTH => { check_list_and_table_depth(session) }
}

fn check_list_and_table_depth(session) = {
    // only the rows on screen are laid out; each says its place in all
    let shown = rows_shown(session, "l")
    assert(len(shown) < 20, show(shown))
    assert_eq(a11y_of(session, "l:5").in_set, (5, 1000))
    assert_eq(a11y_of(session, "l").size, 1000)
    let table = a11y_of(session, "t")
    assert_eq((table.rows, table.columns), (500, 2))
    let seventh_row = a11y_of(session, "t:body:7")
    assert_eq((seventh_row.row, seventh_row.in_set), (7, (7, 500)))
    assert_eq(a11y_of(session, "t:body:7:1").column, 1)
    // the header row is not one of the rows
    assert_eq(a11y_of(session, "t:head").in_set, ())
    assert_eq(a11y_of(session, "t:head:1").column, 1)
}

test "a tree's rows say their place among their siblings and open by assistive action" {
    let roots = [{ id: "src", children: [{ id: "a.ol" }, { id: "b.ol" }, { id: "c.ol" }] }, { id: "README" }]
    let program = new_a11y_program((state) => window("w", { size: (300, 300) }, tree_view("tr", roots, if state.open == true => ["src"] else => [], (), "sel", "toggle", { name: "Files" })),
                 (state, message) => if message.tag == "toggle" => (map_set(state, "open", state.open != true), []) else => (state, []))
    let session = drive(program)
    if ENGINE_SAYS_A11Y_DEPTH => { check_tree_depth(session) }
}

fn check_tree_depth(session) = {
    let source_folder_row = a11y_of(session, "tr:0")
    assert_eq((source_folder_row.in_set, source_folder_row.level, source_folder_row.expanded), ((0, 2), 1, false))
    assert(contains(source_folder_row.actions, "expand"), show(source_folder_row.actions))
    let expanded_session = assist(session, "tr:0", "expand")
    assert_eq(model(expanded_session).open, true)
    let second_file_row = a11y_of(expanded_session, "tr:2")
    assert_eq((second_file_row.name, second_file_row.in_set, second_file_row.level), ("b.ol", (1, 3), 2))
    assert_eq(a11y_of(expanded_session, "tr:4").in_set, (1, 2))
    let collapsed_session = assist(expanded_session, "tr:0", "collapse")
    assert_eq(model(collapsed_session).open, false)
}

test "a stepper is a spin button its assistive steps move; a meter says its value and range" {
    let program = new_a11y_program((state) => window("w", { size: (320, 120) }, column({ key: "c", pad: 12, gap: 8 }, [
        kit_stepper("size", to_string(state.n ?? 13) + " pt", "dec", "inc", { name: "Font size" }),
        kit_meter("mem", 0.25, { name: "Memory" })])),
        (state, message) => if message.tag == "inc" => (map_set(state, "n", (state.n ?? 13) + 1), []) else if message.tag == "dec" => (map_set(state, "n", (state.n ?? 13) - 1), []) else => (state, []))
    let session = drive(program)
    if ENGINE_SAYS_A11Y_DEPTH => { check_stepper_and_meter_depth(session) }
}

fn check_stepper_and_meter_depth(session) = {
    let stepper = a11y_of(session, "size")
    assert_eq((stepper.role, stepper.name, stepper.value), ("SpinButton", "Font size", "13 pt"))
    assert(contains(stepper.actions, "increment") && contains(stepper.actions, "decrement"), show(stepper.actions))
    let stepped_up_twice = assist(assist(session, "size", "increment"), "size", "increment")
    assert_eq(model(stepped_up_twice).n, 15)
    assert_eq(a11y_of(stepped_up_twice, "size").value, "15 pt")
    let stepped_down = assist(stepped_up_twice, "size", "decrement")
    assert_eq(model(stepped_down).n, 14)
    let meter = a11y_of(session, "mem")
    assert_eq((meter.role, meter.name, meter.value, meter.range), ("ProgressIndicator", "Memory", "25%", (0.25, 0.0, 1.0)))
    // a measure is not stepped
    assert(!contains(meter.actions, "increment"), show(meter.actions))
}

test "an urgent announcement is said at once (an alert, assertive); a plain one politely" {
    let program = new_a11y_program((state) => window("w", { size: (300, 120) }, text("t", "hi")),
                 (state, message) => if message.tag == "say" => (state, [announce("Saved")]) else if message.tag == "warn" => (state, [announce("Changed on disk", { urgent: true })]) else => (state, []))
    let program_with_commands = #{ ...program, "commands": [command("say", "Say", "say", { keys: ["mod+1"] }), command("warn", "Warn", "warn", { keys: ["mod+2"] })], "handles": ["say", "warn"] }
    let session = drive(program_with_commands) |> press("mod+1")
    let polite = first(filter(a11y(session), (n) => n.name == "Saved"))
    assert(polite != ())
    assert_eq(polite.role, "Status")
    let after_warning = press(session, "mod+2")
    let urgent = first(filter(a11y(after_warning), (n) => n.name == "Changed on disk"))
    assert_eq(urgent.role, "Alert")
    if ENGINE_SAYS_A11Y_DEPTH => { assert_eq((polite.live, urgent.live), ("polite", "assertive")) }
    assert_eq(announced(after_warning), ["Saved", "Changed on disk"])
}
