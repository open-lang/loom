//! What a host needs to run another party's code inside it (an
//! application's plugins): a guest's view made fit to show in the host's
//! (`scope_view`), a theme chosen while the program runs (a function of
//! the model), and where a crash happened said with olang's frames.
use lib.view { window, column, row, text, button, canvas, image, dialog, list_view, scope_view, unscope }
use lib.message { msg }
use lib.test { drive, click, model, find, bounds }
use lib.run { last_error_trace_text }

fn node_style(session, key) = find(session, key).gop.style

test "a guest's view: its keys and messages its own, what would escape dropped" {
    let guest = column({ key: "body", gap: 4 }, [
        text("t", "Hello"),
        button("go", "Go", "run"),
        button("arg", "With", msg("pick", 3)),
        row({ key: "card", msg: "open", actions: [{ label: "Pin", msg: "pin" }] }, [canvas("c", [], { width: 4, height: 4 })]),
        list_view("l", { count: 3, row: (i) => to_string(i) }, 0, "sel"),
        image("pic", "/etc/hosts"),
        dialog("d", "Hi", text("dt", "x"), [], #{})])
    let scoped = scope_view(guest, "plug.hello.")
    let scoped_node = scoped.node
    assert_eq(scoped_node.key, "plug.hello.body")
    let children = scoped_node.children
    assert_eq(len(children), 5)
    assert_eq(children[0].key, "plug.hello.t")
    assert_eq(children[1].props.msg, "plug.hello.run")
    let tagged = children[2].props.msg
    assert_eq(tagged.tag, "plug.hello.pick")
    assert_eq(tagged.arg, 3)
    assert_eq(children[3].props.msg, "plug.hello.open")
    assert_eq(children[3].props.actions[0].msg, "plug.hello.pin")
    assert_eq(children[4].props.on_select, "plug.hello.sel")
    // the list's source (its row function), the picture read from a path, the dialog
    assert_eq(children[4].props.items, ())
    assert_eq(scoped.dropped, 3)
    assert_eq(unscope("plug.hello.run", "plug.hello."), "run")
    assert_eq(unscope("other", "plug.hello."), ())
}

test "a guest's pane shown in a host: its button is heard as the guest's" {
    let program = { name: "Host",
        init: (arguments) => ({ heard: () }, []),
        update: (state, message) => (if unscope(message.tag, "g.") == () => state else => map_set(state, "heard", unscope(message.tag, "g.")), []),
        view: (state) => window("w", { size: (300, 200) }, column({ pad: 12 }, [scope_view(button("go", "Go", "run"), "g.").node])) }
    let session = drive(program, { size: (300, 200) }) |> click("g.go")
    assert_eq(model(session).heard, "run")
}

test "a theme chosen while the program runs: a function of the model, laid out again when it changes" {
    let program = { name: "Themed",
        init: (arguments) => ({ accent: "#7c3aed" }, []),
        update: (state, message) => (map_set(state, "accent", message.arg), []),
        handles: ["set"],
        theme: (state) => { accent: state.accent, dark: { bg: "#101010" } },
        view: (state) => window("w", { size: (300, 200) }, column({ pad: 12 }, [
            button("go", "Go", msg("set", "#0f766e"), { primary: true })])) }
    let session = drive(program, { size: (300, 200) })
    assert_eq(node_style(session, "go").bg, "#7c3aed")
    let retinted = click(session, "go")
    assert_eq(node_style(retinted, "go").bg, "#0f766e")
}

fn ck_inner(value) = str.trim(value)
fn ck_outer() = {
    let trimmed = ck_inner(())
    trimmed
}

test "a crash says where: olang's frames, each file and line" {
    let attempt_result = attempt(() => ck_outer())
    assert(is_err(attempt_result))
    let trace = last_error_trace_text()
    // said from the working folder (a test runs in its own)
    assert(str.contains(trace, "guest_test.ol:66 in ck_outer"))
    assert(str.contains(trace, "in ck_outer"))
    assert(str.contains(trace, "in ck_inner"))
}
