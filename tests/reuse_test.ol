//! A window shown again with the same tree keeps last frame's layout:
//! a change of the model the view does not draw costs no
//! layout and no diff; a change it draws, a list whose rows are read from
//! the model, a lambda in the tree, and an overlay that came and went are
//! each laid out again.
use lib.view { window, column, text, button, list_view }
use lib.test { drive, model, click, node, post, text_of }

fn row_label(state, index) = "row " + to_string(index) + " of " + to_string(state.n)

fn reuse_program(with_list, with_lambda) = {
    init: (args) => ({ n: 3, quiet: 0, shown: "a" }, []),
    update: (state, message) => match message.tag {
        "quiet" => (map_set(state, "quiet", state.quiet + 1), []),
        "shown" => (map_set(state, "shown", state.shown + "a"), []),
        "more" => (map_set(state, "n", state.n + 1), []),
        _ => (state, [])
    },
    view: (state) => window("w", { size: (400, 300) }, column({ key: "col", width: "fill", height: "fill" },
        [text("t", state.shown), button("b", "Go", "shown")] +
        (if with_list => [list_view("l", { count: 3, row_in: row_label }, 0, "pick", { height: 120 })] else => []) +
        (if with_lambda => [button("lam", "Lam", "shown", { on_size: (sz) => sz })] else => []))),
    handles: ["quiet", "shown", "more"]
}

fn reused_frames(session) = session.rt.reused_n ?? 0

test "a change the view does not draw reuses the frame; one it draws lays it out again" {
    let session = drive(reuse_program(false, false))
    let reused_at_start = reused_frames(session)
    let after_quiet = post(session, "quiet")
    assert_eq(model(after_quiet).quiet, 1)
    assert_eq(reused_frames(after_quiet), reused_at_start + 1)
    let after_shown = post(after_quiet, "shown")
    assert_eq(reused_frames(after_shown), reused_at_start + 1)
    assert_eq(text_of(after_shown, "t"), "aa")
}

test "a list whose rows are read from the model is laid out again when the model moves" {
    let session = drive(reuse_program(true, false))
    let reused_at_start = reused_frames(session)
    let after_message = post(session, "more")
    assert_eq(reused_frames(after_message), reused_at_start)
}

test "a tree holding a lambda is never taken as the same" {
    let session = drive(reuse_program(false, true))
    let reused_at_start = reused_frames(session)
    let after_message = post(session, "quiet")
    assert_eq(reused_frames(after_message), reused_at_start)
}
