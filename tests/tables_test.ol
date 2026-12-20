//! The runtime's tables are bounded: what it keeps by a node's key (a
//! scroller's offset, a field's revision, a select open, a size said) is
//! kept while the node shows and for a while after, and of the keys gone
//! only the latest ABSENT_KEYS_MAX; LOOM_DEBUG=tables says a table that only
//! grows.
use lib.view { window, column, text, scroll, button }
use lib.run { flush_drained_turn }
use lib.engine { new_runtime, drain_runtime_outputs, table_without_oldest_absent, sweep_runtime_tables, check_runtime_table_growth, runtime_table_sizes, ABSENT_KEYS_MAX, TABLE_GROWTH_LOOKS }
use lib.test { drive, model, click, scroll_by }

test "of the keys no longer shown, the oldest are let go past the bound; the shown are kept" {
    let table = #{} |> map_set("a", 1) |> map_set("b", 2) |> map_set("c", 3) |> map_set("d", 4)
    let present = { c: true }
    assert_eq(table_without_oldest_absent(table, present, 3), ())
    let kept = table_without_oldest_absent(table, present, 1)
    assert_eq(map_keys(kept), ["c", "d"])
}

// A region whose key changes at each press (a cell per evaluation): each
// one scrolled before the next replaces it.
fn changing_keys_program() = {
    init: (args) => (0, []),
    update: (state, message) => (state + 1, []),
    view: (state) => window("w", { size: (300, 200) }, column({ key: "root", width: "fill", height: "fill" }, [
        button("next", "Next", "next"),
        scroll("r" + to_string(state), column({ key: "c" + to_string(state) }, map(range(0, 30), (i) => text("t" + to_string(state) + ":" + to_string(i), "line", { height: 20 }))),
               { height: "fill", width: "fill" })])),
    handles: ["next"]
}

test "a view whose keys change as it runs leaves a bounded table of offsets behind" {
    let mut session = drive(changing_keys_program())
    for i in 0..(ABSENT_KEYS_MAX + 80) {
        session = click(scroll_by(session, "r" + to_string(model(session)), 40.0), "next")
    }
    let offsets_kept = len(entries(session.rt.scrolls))
    assert(offsets_kept <= ABSENT_KEYS_MAX + 64 + 1, "the offsets kept: " + to_string(offsets_kept))
    // the region shown keeps its own, and one just gone is still kept (a tab shown again)
    let scrolled = scroll_by(session, "r" + to_string(model(session)), 40.0)
    assert(map_get(scrolled.rt.scrolls, "r" + to_string(model(scrolled))) != ())
    assert(map_get(scrolled.rt.scrolls, "r" + to_string(model(scrolled) - 1)) != ())
}

test "the sweep keeps every table's shown keys, and the problems said once at most their bound" {
    let runtime = new_runtime({ init: (args) => (0, []), update: (state, message) => (state, []), view: (state) => window("w", #{}, text("t", "x")) })
    let mut revs = #{}
    for i in 0..(ABSENT_KEYS_MAX + 10) { revs = map_set(revs, "f" + to_string(i), i) }
    let swept = sweep_runtime_tables(map_set(runtime, "revs", revs), { f0: true })
    assert_eq(len(entries(swept.revs)), ABSENT_KEYS_MAX + 1)
    assert_eq(map_get(swept.revs, "f0"), 0)
    assert_eq(map_get(swept.revs, "f1"), ())
}

test "a table that only grows is said once (LOOM_DEBUG=tables' look)" {
    let mut runtime = new_runtime({ init: (args) => (0, []), update: (state, message) => (state, []), view: (state) => window("w", #{}, text("t", "x")) })
    for i in 0..(TABLE_GROWTH_LOOKS + 3) {
        runtime = check_runtime_table_growth(map_set(runtime, "leaky", range(0, 100 + i * 10)))
    }
    let said = filter(runtime.problems, (p) => str.contains(p, "\"leaky\" only grows"))
    assert_eq(len(said), 1)
    // a table that grows and shrinks is not said
    assert_eq(len(filter(runtime.problems, (p) => str.contains(p, "\"revs\""))), 0)
    assert(map_get(runtime_table_sizes(runtime), "leaky") > 100)
}

test "a request whose last answer came is let go by the performer's table; one still running is kept" {
    let runtime = new_runtime({ init: (args) => (0, []), update: (state, message) => (state, []), view: (state) => window("w", #{}, text("t", "x")) })
    let drained = drain_runtime_outputs(map_set(runtime, "ended", [5]))
    let performer_tables = { handles: #{}, keys: #{}, fx: #{ "5": #{}, "6": #{} }, errors: [], log: () }
    let flushed = flush_drained_turn(performer_tables, drained, chan.new(), (320, 200), (request, inbox, handles) => handles)
    assert_eq(map_keys(flushed.fx), ["6"])
}
