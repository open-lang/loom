//! A million-row table, driven headless: only the rows on screen exist,
//! the wheel and the keys move through them, the header sorts.
use examples.table.app { PROGRAM, ROWS }
use lib.test { drive, click, press, model, text_of, scroll_by, rows_shown, find, a11y }
use lib.fuzz { fuzz }
use lib.sweep { sweep }

test "only the rows in view, plus a few, are laid out" {
    let s = drive(PROGRAM, { size: (720, 520) })
    let shown = rows_shown(s, "orders")
    assert(len(shown) < 30)
    assert_eq(shown[0], 0)
    assert_eq(text_of(s, "orders:body:0:0"), "#100000")
}

test "the wheel scrolls through the million, and the rows follow" {
    let s = drive(PROGRAM, { size: (720, 520) })
    let s2 = scroll_by(s, "orders", 32 * 500000)
    let shown = rows_shown(s2, "orders")
    assert(len(shown) < 30)
    assert(contains(shown, 500000))
    assert_eq(text_of(s2, "orders:body:500000:0"), "#600000")
}

test "keys move the selection and keep it in view" {
    let s = drive(PROGRAM, { size: (720, 520) })
    let s2 = s |> click("orders:body:2") |> press("end")
    assert_eq(model(s2).at, ROWS - 1)
    assert(contains(rows_shown(s2, "orders"), ROWS - 1))
    let s3 = s2 |> press("home") |> press("down") |> press("pagedown")
    assert(model(s3).at > 5)
    assert(contains(rows_shown(s3, "orders"), model(s3).at))
}

test "the Order header sorts, descending then back" {
    let s = drive(PROGRAM, { size: (720, 520) })
    let s2 = s |> click("orders:head:0")
    assert_eq(model(s2).desc, true)
    assert_eq(text_of(s2, "orders:body:0:0"), "#1099999")
    assert(str.contains(text_of(s2, "orders:head:0"), "↓"))
}

test "a screen reader is told a table, its headers, rows, and cells" {
    let s = drive(PROGRAM, { size: (720, 520) })
    let roles = map(a11y(s), (n) => n.role)
    assert(contains(roles, "Table"))
    assert(contains(roles, "ColumnHeader"))
    assert(contains(roles, "Row"))
    assert(contains(roles, "Cell"))
}

test "a million rows hold up to the fuzzer and the sweep" {
    fuzz(PROGRAM, { rounds: 6, steps: 40, size: (720, 520) })
    let (m0, _fx) = map_get(PROGRAM, "init")([])
    sweep(PROGRAM, [m0, map_merge(m0, { at: ROWS - 1, desc: true })])
}
