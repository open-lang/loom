//! The form, driven headless: typing, validation, the list and the
//! checkbox by pointer and keys, and the About window's life.
use examples.form.app { PROGRAM }
use lib.test { drive, click, press, type_text, model, text_of, windows, focused, find }
use lib.fuzz { fuzz }
use lib.sweep { sweep }

test "saving validates, then saves" {
    let s = drive(PROGRAM, { size: (560, 600) })
    let s2 = s |> click("save")
    assert_eq(model(s2).errors, ["Name is required.", "Email is required."])
    let s3 = s2 |> click("name") |> type_text("Ada Lovelace") |> click("email") |> type_text("ada.example.com") |> press("mod+s")
    assert_eq(model(s3).errors, ["Email needs an @."])
    let s4 = s3 |> press("home") |> type_text("x@")
    assert_eq(model(s4).email, "x@ada.example.com")
    let s5 = s4 |> press("enter")
    assert_eq(model(s5).saved, "Ada Lovelace")
    assert_eq(text_of(s5, "status"), "Saved Ada Lovelace's profile.")
}

test "the list and the checkbox answer pointer and keys" {
    let s = drive(PROGRAM, { size: (560, 600) })
    let s2 = s |> click("role:2")
    assert_eq(model(s2).role, 2)
    assert_eq(focused(s2), "role")
    let s3 = s2 |> press("down") |> press("down")
    assert_eq(model(s3).role, 4)
    let s4 = s3 |> press("down") |> press("home")
    assert_eq(model(s4).role, 0)
    let s5 = s4 |> click("updates")
    assert_eq(model(s5).updates, false)
    let s6 = s5 |> press("space")
    assert_eq(model(s6).updates, true)
}

test "the About window opens and closes with the model" {
    let s = drive(PROGRAM, { size: (560, 600) })
    assert_eq(windows(s), ["main"])
    let s2 = s |> press("f1")
    assert_eq(windows(s2), ["main", "about"])
    let s3 = s2 |> click("close")
    assert_eq(windows(s3), ["main"])
}

test "the form holds up to the fuzzer and the sweep" {
    fuzz(PROGRAM, { rounds: 8, steps: 40, size: (520, 640) })
    let (m0, _fx) = map_get(PROGRAM, "init")([])
    let wrong = map_merge(m0, { email: "nobody", errors: ["Name is required.", "Email needs an @."] })
    let saved = map_merge(m0, { name: "Ada Lovelace", email: "ada@example.com", saved: "Ada Lovelace", notes: str.repeat("A long note. ", 40) })
    sweep(PROGRAM, [m0, wrong, saved, map_set(m0, "about", true)])
}
