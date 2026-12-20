//! The layered components, driven headless.
use examples.gallery.app { PROGRAM }
use lib.test { drive, click, click_at, press, model, focused, find, advance, text_of, a11y, assist }
use lib.fuzz { fuzz }
use lib.sweep { sweep }

test "a select opens its options, and choosing one changes it and closes" {
    let s = drive(PROGRAM, { size: (560, 380) })
    let s2 = s |> click("theme")
    assert(find(s2, "theme:options") != ())
    assert_eq(focused(s2), "theme:options:0")
    let s3 = s2 |> press("down") |> press("enter")
    assert_eq(model(s3).theme, 1)
    assert_eq(find(s3, "theme:options"), ())
    assert_eq(focused(s3), "theme")
}

test "escape and a press outside close a select" {
    let s = drive(PROGRAM, { size: (560, 380) })
    let s2 = s |> click("theme") |> press("escape")
    assert_eq(find(s2, "theme:options"), ())
    let s3 = click_at(s2 |> click("theme"), 540, 370)
    assert_eq(find(s3, "theme:options"), ())
    assert_eq(model(s3).theme, 0)
}

test "a menu's item sends its message and closes the menu" {
    let s = drive(PROGRAM, { size: (560, 380) })
    let s2 = s |> click("actions")
    assert_eq(model(s2).menu, true)
    let s3 = s2 |> click("actions_menu:0")
    assert_eq(model(s3).renamed, 1)
    assert_eq(model(s3).menu, false)
    assert_eq(model(s3).toast, "Renamed.")
    let s4 = advance(s3, 3100)
    assert_eq(model(s4).toast, ())
}

test "a dialog keeps the focus, ignores a press outside, and answers to escape" {
    let s = drive(PROGRAM, { size: (560, 380) })
    let s2 = s |> click("actions") |> click("actions_menu:3")
    assert_eq(model(s2).confirm, true)
    assert_eq(focused(s2), "cancel")
    let s3 = s2 |> press("tab") |> press("tab")
    assert_eq(focused(s3), "cancel")
    let s4 = s3 |> click("state")
    assert_eq(model(s4).confirm, true)
    let s5 = s4 |> press("escape")
    assert_eq(model(s5).confirm, false)
    let s6 = s5 |> click("actions") |> click("actions_menu:3") |> click("do_delete")
    assert_eq(model(s6).deleted, true)
}

test "a popover sits under its anchor and closes on a press outside" {
    let s = drive(PROGRAM, { size: (560, 380) })
    let s2 = s |> click("info_button")
    let a = find(s2, "info_button").abs
    let p = find(s2, "info").abs
    assert(p[1] >= a[1] + a[3])
    let s3 = click_at(s2, 540, 370)
    assert_eq(model(s3).info, false)
}

test "a screen reader is told the dialog, the menu, and the toast" {
    let s = drive(PROGRAM, { size: (560, 380) }) |> click("actions")
    let roles = map(a11y(s), (n) => n.role)
    assert(contains(roles, "Menu"))
    assert(contains(roles, "MenuItem"))
    let s2 = s |> click("actions_menu:0")
    assert(contains(map(a11y(s2), (n) => n.role), "Status"))
}

test "the slider: its keys, a press on its track, and VoiceOver's steps move the volume" {
    let s = drive(PROGRAM, { size: (560, 380) })
    let s1 = s |> click("volume:track")
    assert_eq(focused(s1), "volume")
    assert_eq(model(s1).volume, 50)
    let s2 = s1 |> press("right") |> press("pageup")
    assert_eq(model(s2).volume, 65)
    let n = first(filter(a11y(s2), (x) => x.key == "volume"))
    assert_eq([n.role, n.name, n.value], ["Slider", "Volume", "65"])
    let s3 = assist(s2, "volume", "decrement")
    assert_eq(model(s3).volume, 60)
}

test "the gallery holds up to the fuzzer and the sweep, every layer open" {
    fuzz(PROGRAM, { rounds: 8, steps: 40, size: (560, 380) })
    let (m0, _fx) = map_get(PROGRAM, "init")([])
    sweep(PROGRAM, [m0, map_set(m0, "menu", true), map_set(m0, "confirm", true), map_set(m0, "info", true), map_set(m0, "toast", "Renamed.")])
}
