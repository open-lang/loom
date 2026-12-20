//! Files and pictures: files dropped from another program on a node
//! that takes them (`on_files`), an image pasted from the clipboard
//! (`clipboard_image`), the open panel (`open_file`), a picture's size
//! (`image_info`), and an image shown at its own size and as a
//! thumbnail — the pixels pinned.
use lib.view { window, column, row, text, button, image, scroll }
use lib.effects { open_file, save_file, pick_folder, clipboard_image, image_info }
use lib.commands { command }
use lib.invariants { invariants }
use lib.test { drive, click, press, invoke, model, find, settle, scale, snapshot, problems, a11y, performed,
               paste_image, hover_files, drop_files, cancel_files, gui_window, advance, animation_of, set_context, click_at, scroll_by, pixels }

// the fixtures beside this file, whatever folder the test runs in
let FIXTURES_FOLDER = fs.join(fs.dirname(testing.snapshot_dir()), "fixtures")
let QUARTERS_PNG_PATH = fs.join(FIXTURES_FOLDER, "quarters.png")
let QUARTERS_SVG_PATH = fs.join(FIXTURES_FOLDER, "quarters.svg")
// four frames of 100 ms (red, blue, green, yellow), for ever
let SPIN_GIF_PATH = fs.join(FIXTURES_FOLDER, "spin.gif")

fn model_list(state, key) = map_get_or(state, key, [])

let FILES_PROGRAM = {
    name: "Files",
    init: (arguments) => ({ got: [], pasted: (), opened: (), info: (), natural: false, scale: 1.0, error: () }, []),
    update: (state, message) => match message.tag {
        "dropped" => (map_set(state, "got", model_list(state, "got") + [(message.arg.zone, message.arg.paths)]), []),
        "attach" => (state, [open_file("picked", { many: true, title: "Attach" })]),
        "picked" => (map_set(state, "opened", message.result), []),
        "paste" => (state, [clipboard_image("clip")]),
        "clip" => if message.error != () => (map_set(state, "error", message.error), []) else => (map_set(state, "pasted", (message.result.width, message.result.height)), []),
        "measure" => (state, [image_info("measured", QUARTERS_PNG_PATH)]),
        "measured" => (map_set(state, "info", message.result), []),
        "natural" => (map_set(state, "natural", !state.natural), []),
        "loom.resize" => (map_set(state, "scale", message.scale ?? 1.0), []),
        _ => (state, [])
    },
    view: (state) => window("w", { title: "Files", size: (520, 300) },
        row({ key: "panes", gap: 12, pad: 12, height: "fill" }, [
            column({ key: "left", width: 200, height: "fill", gap: 8, on_files: "dropped", name: "Inbox" }, [
                text("left:t", "Inbox"),
                button("attach", "Attach…", "attach"),
                image("thumb", QUARTERS_PNG_PATH, { alt: "quarters.png", width: 96, height: 64 })]),
            column({ key: "right", width: "fill", height: "fill", gap: 8, on_files: "dropped", name: "Issue" }, [
                text("right:t", "Issue"),
                button("natural", if state.natural => "Fit" else => "Actual size", "natural"),
                scroll("view", column({ key: "view:c" }, [
                    if state.natural =>
                        // its own size: 32 pixels over the display's scale
                        image("big", QUARTERS_PNG_PATH, { alt: "quarters.png", fit: "none", width: 32.0 / state.scale, height: 32.0 / state.scale })
                    else => image("big", QUARTERS_SVG_PATH, { alt: "quarters.svg", width: 200, height: 120 })]), { height: "fill", name: "Preview" })])])),
    commands: [
        command("attach", "Attach File…", "attach", { keys: ["mod+o"], menu: "File" }),
        // ⌘V where no field takes it (a field's paste is the engine's):
        // not in the menu, whose key would take it from fields too
        command("paste", "Paste Image", "paste", { keys: ["mod+v"], override: true, hidden: true }),
        command("measure", "Measure", "measure", { menu: "View" })],
    handles: ["dropped", "attach", "picked", "paste", "clip", "measure", "measured", "natural", "loom.resize"],
    runtime_messages: true
}

test "files dropped on a node that takes them reach it, with their paths" {
    let session = drive(FILES_PROGRAM, { size: (520, 300) })
    let dropped_right = drop_files(session, "right", ["/tmp/shot.png", "/tmp/notes.txt"])
    assert_eq(model(dropped_right).got, [("right", ["/tmp/shot.png", "/tmp/notes.txt"])])
    // on a node inside a zone: the zone above it
    let dropped_on_thumb = drop_files(dropped_right, "thumb", ["/tmp/a.pdf"])
    assert_eq(model(dropped_on_thumb).got[1], ("left", ["/tmp/a.pdf"]))
}

test "while files hover every zone in the window is outlined, until they leave or land" {
    let hovering = drive(FILES_PROGRAM, { size: (520, 300) }) |> hover_files("right", ["/tmp/shot.png"])
    assert(find(hovering, "loom:files:left") != ())
    assert(find(hovering, "loom:files:right") != ())
    // the outline is drawn over the page, never under the pointer
    let cancelled = cancel_files(hovering)
    assert_eq(find(cancelled, "loom:files:right"), ())
    assert_eq(model(cancelled).got, [])
    let dropped = drop_files(cancelled, "left:t", ["/tmp/x.txt"])
    assert_eq(find(dropped, "loom:files:left"), ())
    assert_eq(len(invariants(dropped)), 0)
}

test "the open panel is an effect a test answers; a pasted image arrives as PNG" {
    let session = drive(FILES_PROGRAM, { size: (520, 300), effects: { picked: Ok(["/tmp/a.png", "/tmp/b.txt"]) } })
    let attached = invoke(session, "attach")
    assert_eq(model(attached).opened, ["/tmp/a.png", "/tmp/b.txt"])
    let opened = filter(performed(attached), (fx) => fx.fx == "dialog")
    assert_eq(opened[0].kind, "open_many")
    // nothing on the clipboard: the program hears so
    let pasted_nothing = attached |> click("right") |> press("mod+v")
    assert(model(pasted_nothing).error != ())
    let png = unwrap(fs.read_bytes(QUARTERS_PNG_PATH))
    let pasted_image = paste_image(pasted_nothing |> click("right"), png)
    assert_eq(model(pasted_image).pasted, (32, 32))
}

test "a dialog's options are the platform's: a key it does not read raises where it is written" {
    let save_effect = save_file("saved", { title: "Save", directory: "/tmp", name: "a.csv", filters: [{ name: "CSV", extensions: ["csv"] }] })
    assert_eq(save_effect.opts.directory, "/tmp")
    // `dir` is not `directory`: the sheet would open in the working directory
    assert(match attempt(() => save_file("saved", { dir: "/tmp", name: "a.csv" })) { Ok(value) => false, Err(error) => str.contains(show(error), "dir") })
    assert(match attempt(() => pick_folder("picked", { folder: "/tmp" })) { Ok(value) => false, Err(error) => true })
    assert(match attempt(() => open_file("picked", { many: true, directory: "/tmp" })) { Ok(value) => true, Err(error) => false })
}

test "a picture's size is read off the UI thread; the window's scale reaches the program" {
    let session = drive(FILES_PROGRAM, { size: (520, 300) }) |> invoke("measure")
    assert_eq(model(session).info, { width: 32, height: 32, format: "png" })
    let scaled = scale(session, 2.0)
    assert_eq(model(scaled).scale, 2.0)
}

test "an image says its name; shown at its own size and as an SVG, its pixels are pinned" {
    let session = drive(FILES_PROGRAM, { size: (520, 300) })
    assert_eq(problems(session), [])
    let names = map(filter(a11y(session), (n) => n.role == "Image"), (n) => n.name)
    assert(contains(names, "quarters.png"))
    assert(contains(names, "quarters.svg"))
    snapshot(session, "files_svg_preview")
    let natural_at_2x = scale(click(session, "natural"), 2.0)
    assert_eq(find(natural_at_2x, "big").rel[2], 16.0)
    snapshot(natural_at_2x, "files_natural_2x")
}


let PAN_PROGRAM = {
    name: "Pan",
    init: (arguments) => (#{}, []),
    update: (state, message) => (state, []),
    view: (state) => window("w", { title: "Pan", size: (300, 200) },
        scroll("pan", column({ key: "pan:c" }, [image("wide", QUARTERS_PNG_PATH, { alt: "quarters.png", fit: "none", width: 640, height: 480 })]),
            { axis: "both", focusable: true, height: "fill", name: "Picture" })),
    handles: []
}

test "a region that scrolls both ways takes the keys when it has the focus" {
    let session = drive(PAN_PROGRAM, { size: (300, 200) }) |> click("pan")
    assert_eq(find(session, "wide").rel[2], 640.0)
    let window_handle = gui_window(session)
    assert_eq(gui.read(window_handle, "focus"), "pan")
    let after_arrows = session |> press("right") |> press("right") |> press("down")
    assert_eq(gui.read(window_handle, "node", "pan").offset, (80.0, 40.0))
    let at_end = after_arrows |> press("end")
    let offset = gui.read(window_handle, "node", "pan").offset
    assert_eq(offset[1], 280.0)
    let at_home = at_end |> press("home")
    assert_eq(gui.read(window_handle, "node", "pan").offset, (0.0, 0.0))
}

let SPIN_PROGRAM = {
    name: "Spin",
    init: (arguments) => (#{}, []),
    update: (state, message) => (state, []),
    view: (state) => window("w", { title: "Spin", size: (240, 200) },
        scroll("page", column({ key: "page:c", pad: 12, gap: 12 }, [
            text("t", "Uploading"),
            image("spin", SPIN_GIF_PATH, { alt: "spinner", width: 120, height: 90, fit: "fill" }),
            column({ key: "gap", height: 600 }, [])]), { height: "fill", name: "Page" })),
    handles: []
}

test "an animated picture plays by the test's clock, and a frame mid-way is pinned" {
    let session = drive(SPIN_PROGRAM, { size: (240, 200) })
    assert_eq(animation_of(session, "spin").frames, 4)
    assert_eq(animation_of(session, "spin").frame, 0)
    let mid = advance(session, 250)
    assert_eq(animation_of(mid, "spin").frame, 2)
    snapshot(mid, "files_gif_mid")
    assert_eq(animation_of(advance(mid, 100), "spin").frame, 3)
    assert(gui.read(gui_window(mid), "next_frame") != ())
    // nothing animates for a picture scrolled away (once the scroll
    // bar the wheel showed has faded: its fade is frames too)
    let away = scroll_by(mid, "page", 400)
    assert(gui.read(gui_window(away), "next_frame") != ())
    assert_eq(gui.read(gui_window(advance(away, 1500)), "next_frame"), ())
}

test "under reduced motion an animated picture stands still, with a button that plays it" {
    let session = drive(SPIN_PROGRAM, { size: (240, 200), context: { reduce_motion: true } })
    let animation = animation_of(advance(session, 250), "spin")
    assert_eq((animation.frame, animation.paused), (0, true))
    snapshot(session, "files_gif_still")
    let (button_x, button_y, button_width, button_height) = animation.button
    // the person turns Reduce Motion off: it plays at once
    let motion_on = set_context(session, { reduce_motion: false })
    assert_eq(animation_of(motion_on, "spin").paused, false)
    // and on again, then presses its button: it plays from where it stood
    let still = advance(set_context(motion_on, { reduce_motion: true }), 50)
    let played = advance(click_at(still, button_x + button_width / 2.0, button_y + button_height / 2.0), 150)
    let played_animation = animation_of(played, "spin")
    assert_eq((played_animation.paused, played_animation.frame), (false, 1))
    // VoiceOver's press pauses it again
    let names = filter(a11y(played), (n) => n.name == "spinner")
    assert_eq(names[0].actions, ["click"])
    gui.input(gui_window(played), { kind: "a11y", key: "spin", action: "click" })
    assert_eq(animation_of(advance(played, 10), "spin").paused, true)
}
