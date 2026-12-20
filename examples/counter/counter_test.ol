//! The counter, driven headless: clicks, keys, focus, and what a screen
//! reader is told.
use examples.counter.app { PROGRAM }
use lib.test { drive, click, press, model, text_of, windows, focused, a11y }
use lib.fuzz { fuzz }
use lib.sweep { sweep }

test "clicks and keys move the count" {
    let s = drive(PROGRAM, { size: (360, 220) })
    assert_eq(windows(s), ["main"])
    let s2 = s |> click("inc") |> click("inc") |> click("dec")
    assert_eq(model(s2), 1)
    assert_eq(text_of(s2, "count"), "The count is 1.")
    let s3 = s2 |> press("mod+r")
    assert_eq(model(s3), 0)
    let s4 = s3 |> press("=") |> press("=")
    assert_eq(model(s4), 2)
}

test "the first control has focus, and space activates it" {
    let s = drive(PROGRAM, { size: (360, 220) })
    assert_eq(focused(s), "dec")
    let s2 = s |> press("space")
    assert_eq(model(s2), -1)
}

test "a disabled button does nothing and is named so" {
    let s = drive(PROGRAM, { size: (360, 220) })
    let s2 = s |> click("reset")
    assert_eq(model(s2), 0)
    let reset = filter(a11y(s2), (n) => n.key == "reset")[0]
    assert_eq(reset.disabled, true)
}

test "the counter holds up to the fuzzer and the sweep" {
    fuzz(PROGRAM, { rounds: 8, steps: 40, size: (360, 220) })
    sweep(PROGRAM, [0, -12, 1000000])
}
