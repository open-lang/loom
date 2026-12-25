//! Both faces (SPEC §12): every example declares the window and the
//! terminal. The same test, with the semantic readers, holds in each; in
//! the terminal each example passes Heddle's sweep and fuzzer (the pty
//! check is tools/pty_check.py: a real pseudo-terminal).
use examples.counter.app as counter_app { PROGRAM as COUNTER }
use examples.form.app as form_app { PROGRAM as FORM }
use examples.gallery.app as gallery_app { PROGRAM as GALLERY }
use examples.workspace.app as workspace_app { PROGRAM as WORKSPACE }
use examples.table.app as table_app { PROGRAM as TABLE }
use lib.test { drive, drive_each, press, type_text, click, model, text_of, focused, windows, face_of, screen }
use lib.terminal { terminal_program }
use heddle.test as heddle_test { drive as h_drive, sweep as h_sweep, fuzz as h_fuzz }

test "one test, both faces: the counter" {
    let faces = drive_each(COUNTER, { size: (360, 220) }, (session) => {
        let counted = session |> click("inc") |> press("=") |> press("mod+down")
        assert_eq(model(counted), 1)
        assert_eq(text_of(counted, "count"), "The count is 1.")
        assert_eq(windows(counted), ["main"])
    })
    assert_eq(faces, ["window", "terminal"])
}

test "one test, both faces: typing into a field reaches the model" {
    drive_each(FORM, { size: (520, 640) }, (session) => {
        let typed = session |> click("name") |> type_text("Ada")
        assert_eq(model(typed).name, "Ada")
        assert_eq(text_of(typed, "name"), "Ada")
    })
}

test "the terminal face shows one window, the newest" {
    let session = drive(FORM, { face: "terminal" }) |> press("f1")
    assert_eq(face_of(session), "terminal")
    assert_eq(windows(session), ["main", "about"])
    assert(str.contains(screen(session), "About"))
    // escape closes a window that is not the first, with its on_close
    let closed = session |> press("escape")
    assert_eq(windows(closed), ["main"])
}

test "every example passes Heddle's sweep in the terminal, every state" {
    let (gallery_model, _gallery_effects) = map_get(GALLERY, "init")([])
    let (workspace_model, _workspace_effects) = map_get(WORKSPACE, "init")([])
    let (form_model, _form_effects) = map_get(FORM, "init")([])
    let cases = [
        (COUNTER, [0, 1000000]),
        (FORM, [form_model, map_merge(form_model, { errors: ["Name is required.", "Email needs an @."] }), map_set(form_model, "about", true)]),
        (GALLERY, [gallery_model, map_set(gallery_model, "menu", true), map_set(gallery_model, "confirm", true), map_set(gallery_model, "info", true), map_set(gallery_model, "toast", "Renamed.")]),
        (WORKSPACE, [workspace_model, map_merge(workspace_model, { tab: 1, building: true, log: map(range(0, 300), (i) => "compiled file " + to_string(i)) })]),
        (TABLE, [map_get(TABLE, "init")([])[0]])
    ]
    for (program, models) in cases {
        let terminal_face = terminal_program(program)
        let (wrapper_model, _effects) = map_get(terminal_face, "init")([])
        h_sweep(terminal_face, map(models, (app_model) => map_set(wrapper_model, "app", app_model)))
    }
}

test "every example holds up to Heddle's fuzzer in the terminal" {
    for program in [COUNTER, FORM, GALLERY, WORKSPACE, TABLE] {
        h_fuzz(terminal_program(program), { rounds: 4, steps: 30 })
    }
}
