//! The boot check: a program with a conflict in its command table or its
//! arms does not start, and says every problem.
use lib.view { window, text, column, row, button, input }
use lib.commands { command, chord_of }
use lib.engine { arms }
use lib.kit { KIT_ALERT }
use lib.effects { send }
use lib.test { drive, refused, windows, problems, text_of, press, invoke, model, menus, find }

fn program_with_commands(commands, handles) = { init: (args) => (0, []), update: (state, message) => (state, []),
    view: (state) => window("w", #{}, text("t", "hi")), commands: commands, handles: handles }

test "chords are spelled one way" {
    assert_eq(chord_of("Shift+Mod+P"), "mod+shift+p")
    assert_eq(chord_of("cmd+option+x"), "alt+super+x")
    assert_eq(chord_of("F5"), "f5")
}

test "a chord bound twice in one context is refused, naming both" {
    let session = drive(program_with_commands([command("a", "A", "a", { keys: ["mod+k"] }), command("b", "B", "b", { keys: ["Mod+K"] })], ["a", "b"]))
    assert_eq(refused(session), ["\"mod+k\" is bound twice in the global context: by \"a\" and \"b\""])
    assert_eq(windows(session), [])
}

test "commands that take turns at a chord, each saying when, start; the one that applies runs by the key, and a menu item runs only its own command" {
    // `a` (in a menu) applies while the model is 0, `b` (hidden) after
    let commands = [command("a", "A", "a", { keys: ["mod+1"], menu: "View", when: (state) => state.n == 0 }),
                command("b", "B", "b", { keys: ["mod+1"], hidden: true, when: (state) => state.n != 0 })]
    let program = { init: (args) => ({ n: 0, ran: [] }, []), update: (state, message) => (state |> map_set("ran", state.ran + [message.tag]) |> map_set("n", state.n + 1), []),
        view: (state) => window("w", #{}, text("t", "hi")), commands: commands, handles: ["a", "b"] }
    let session = drive(program)
    assert_eq(refused(session), ())
    let after_first_press = press(session, "mod+1")
    assert_eq(model(after_first_press).ran, ["a"])
    let after_second_press = press(after_first_press, "mod+1")
    assert_eq(model(after_second_press).ran, ["a", "b"])
    // the menu bar's item is a's: while b applies it is greyed and keyless
    // (the key reaches the window, b's), and chosen it runs nothing — never b
    let view_items = (session) => first(filter(menus(session), (menu) => menu.title == "View")).items
    assert_eq(first(view_items(after_second_press)), { id: "a", label: "A", enabled: false })
    let after_invoke_while_b_applies = invoke(after_second_press, "a")
    assert_eq(model(after_invoke_while_b_applies).ran, ["a", "b"])
    // while a applies its item has its key and is chosen as itself
    assert_eq(first(view_items(session)), { id: "a", label: "A", keys: "mod+1" })
    let after_invoke_while_a_applies = invoke(session, "a")
    assert_eq(model(after_invoke_while_a_applies).ran, ["a"])
    // one of them saying nothing of when: refused
    let refusals = refused(drive(program_with_commands([command("a", "A", "a", { keys: ["mod+1"], when: (state) => true }), command("b", "B", "b", { keys: ["mod+1"] })], ["a", "b"])))
    assert_eq(refusals, ["\"mod+1\" is bound twice in the global context: by \"a\" and \"b\""])
}

test "the same chord in two contexts is fine" {
    let session = drive(program_with_commands([command("a", "A", "a", { keys: ["enter"], context: "list" }), command("b", "B", "b", { keys: ["enter"] })], ["a", "b"]))
    assert_eq(refused(session), ())
    assert_eq(windows(session), ["w"])
}

test "editing's chords need override, and get it" {
    let session = drive(program_with_commands([command("copy", "Copy row", "copy", { keys: ["mod+c"] })], ["copy"]))
    assert_eq(len(refused(session)), 1)
    assert(str.contains(refused(session)[0], "\"mod+c\", which text editing and focus need"))
    let with_override = drive(program_with_commands([command("copy", "Copy row", "copy", { keys: ["mod+c"], override: true })], ["copy"]))
    assert_eq(refused(with_override), ())
}

test "a command whose message no arm handles is refused" {
    let session = drive(program_with_commands([command("x", "X", "exprot", { keys: ["mod+e"] })], ["export"]))
    assert_eq(refused(session), ["command \"x\" sends \"exprot\", which no arm handles"])
}

test "two commands with one id, and two arms claiming a tag" {
    let update_arms = arms({ a: (state, message) => (state, []) }, { a: (state, message) => (state, []) })
    let program = map_set(program_with_commands([command("a", "A", "a"), command("a", "A again", "a")], ()), "update", update_arms)
    let session = drive(program)
    assert(contains(refused(session), "two commands have the id \"a\""))
    assert(len(filter(refused(session), (r) => str.contains(r, "claimed by two tables of arms"))) == 1)
}

test "a key sequence is refused until L2" {
    let session = drive(program_with_commands([command("g", "Top", "a", { keys: ["g g"] })], ["a"]))
    assert(str.contains(refused(session)[0], "key sequence"))
}


test "a message spelled with a colon that names a whole tag refuses to start, and says how to spell it" {
    let program = { init: (args) => ({ tags: "" }, []), update: (state, message) => (state, []),
        view: (state) => window("w", #{}, input("tags", state.tags, "draft:tags")), handles: ["draft:tags"] }
    let refusals = refused(drive(program))
    assert_eq(len(refusals), 1)
    assert(str.contains(refusals[0], "draft:tags") && str.contains(refusals[0], "reads as the tag \"draft\"") && str.contains(refusals[0], "draft.tags"), refusals[0])
    // the shorthand still works where the head is a tag: no problem
    let sound_program = { init: (args) => (0, []), update: (state, message) => (state, []),
        view: (state) => window("w", #{}, button("b", "Go", "open:3")), handles: ["open"] }
    assert_eq(refused(drive(sound_program)), ())
}

test "an unknown a11y_role is the node's default role and a problem naming it; the frame still draws" {
    let program = { init: (args) => (0, []), update: (state, message) => (state, []),
        view: (state) => window("w", #{}, column(#{}, [
            row({ key: "opt", a11y_role: "option" }, [text("t", "a row the engine would refuse")]),
            text("after", "drawn too")])), handles: [] }
    let session = drive(program)
    let found_problems = problems(session)
    assert_eq(len(found_problems), 1)
    assert(str.contains(found_problems[0], "\"opt\"") && str.contains(found_problems[0], "\"option\"") && str.contains(found_problems[0], "presented as \"group\""), found_problems[0])
    // the engine took the patch: the text after the bad node is there
    assert_eq(text_of(session, "after"), "drawn too")
    assert_eq(session.io.errors, [])
}

test "a window that contains (a real one: run's contain) drops a message whose arm raises and keeps the frame a raising view made last, each raise said once" {
    let program = { init: (args) => ({ n: 0 }, []),
        update: (state, message) => if message.tag == "boom" => raise("the arm broke") else => (map_set(state, "n", state.n + 1), []),
        view: (state) => if state.n == 2 => raise("the view broke") else => window("w", #{}, text("t", "n " + to_string(state.n))),
        commands: [command("boom", "Boom", "boom", { keys: ["mod+b"] }), command("up", "Up", "up", { keys: ["mod+u"] })], handles: ["boom", "up"] }
    let session = drive(program, { contain: true })
    let after_two_booms = press(press(session, "mod+b"), "mod+b")
    assert_eq(model(after_two_booms).n, 0)
    let said = (session) => filter(map_keys(session.rt.reported), (line) => str.contains(line, "raised"))
    assert_eq(after_two_booms.rt.raised, 2)
    assert_eq(len(filter(said(after_two_booms), (line) => str.contains(line, "the arm broke") && str.contains(line, "\"boom\""))), 1)
    let after_first_up = press(after_two_booms, "mod+u")
    assert_eq(text_of(after_first_up, "t"), "n 1")
    let after_second_up = press(after_first_up, "mod+u")
    assert_eq(model(after_second_up).n, 2)
    assert_eq(text_of(after_second_up, "t"), "n 1")
    assert_eq(len(filter(said(after_second_up), (line) => str.contains(line, "the view broke"))), 1)
    assert_eq(text_of(press(after_second_up, "mod+u"), "t"), "n 3")
    // a test's driver does not contain: the raise is the test's failure
    assert(match attempt(() => press(drive(program), "mod+b")) { Ok(_) => false, Err(reason) => str.contains(reason, "the arm broke") })
}

test "a program that claims loom.raised is told of a raise it made, once a raise, and a raise in that arm is only said" {
    let program = { init: (args) => ({ told: [] }, []),
        update: (state, message) => if message.tag == "boom" => raise("the arm broke") else if message.tag == "loom.raised" => {
            if len(state.told) > 0 => raise("told twice")
            (map_set(state, "told", state.told + [message.arg.tag + ": " + message.arg.error]), [])
        } else => (state, []),
        view: (state) => window("w", #{}, text("t", "hi")),
        commands: [command("boom", "Boom", "boom", { keys: ["mod+b"] })], handles: ["boom", "loom.raised"], runtime_messages: true }
    let session = press(press(drive(program, { contain: true }), "mod+b"), "mod+b")
    assert_eq(len(model(session).told), 1)
    assert(str.contains(model(session).told[0], "boom: ") && str.contains(model(session).told[0], "the arm broke"))
    assert_eq(session.rt.raised, 3)
}

test "a message that sends itself forever ends its turn when contained, the session kept; a test's driver refuses it" {
    let program = { init: (args) => ({ n: 0 }, []),
        update: (state, message) => if message.tag == "loop" => (map_set(state, "n", state.n + 1), [send("loop")]) else => (state, []),
        view: (state) => window("w", #{}, text("t", "hi")),
        commands: [command("loop", "Loop", "loop", { keys: ["mod+l"] })], handles: ["loop"] }
    let session = press(drive(program, { contain: true }), "mod+l")
    assert(session.rt.raised >= 1)
    assert_eq(len(session.rt.queue), 0)
    assert(match attempt(() => press(drive(program), "mod+l")) { Ok(_) => false, Err(reason) => str.contains(reason, "10000 messages") })
}

// An alert (a file changed on disk under edits) is a role of its own on an
// engine that has it, said at once; on an older engine the kit's
// KIT_ALERT is a status (polite), never an unknown role.
test "an alert is a role: presented as one, or as a status on an older engine; no problem either way" {
    let program = { init: (args) => (0, []), update: (state, message) => (state, []),
        view: (state) => window("w", #{}, column(#{}, [
            row({ key: "al", a11y_role: KIT_ALERT, name: "Changed on disk" }, [text("t", "main.ol changed on disk")])])), handles: [] }
    let session = drive(program)
    assert_eq(problems(session), [])
    let expected_role = if contains(gui.roles(), "alert") => "alert" else => "status"
    assert_eq(find(session, "al").op.role, expected_role)
}
