//! Every context of SPEC §11: the program never branches on them; the
//! runtime, the theme, and the engine answer them.
use lib.view { window, column, row, text, button, tabs, split, dialog }
use lib.test { drive, press, click, model, find, bounds, set_context, context_of, gui_window, drag, drag_hold, find_role }
use lib.theme { theme, token_set_name, accent_tokens_from_color, TOKEN_SETS }
use lib.invariants { contrast, rgba, invariants }

fn root_background(session) = find(session, "loom:root").gop.style.bg
fn style_of(session, key) = find(session, key).gop.style

let CONTEXTS_PROGRAM = {
    name: "Contexts",
    init: (args) => ({ n: 0, tab: 0, ratio: 0.5 }, []),
    update: (state, message) => match message.tag {
        "inc" => (map_set(state, "n", state.n + 1), []),
        "tab" => (map_set(state, "tab", message.arg), []),
        "ratio" => (map_set(state, "ratio", message.arg), []),
        _ => (state, [])
    },
    view: (state) => window("w", { size: (480, 320) }, column({ pad: 16, gap: 12 }, [
        text("title", "A long enough line of text to wrap when the room is narrow", { wrap: true }),
        row({ gap: 8 }, [button("first", "First", "inc"), button("go", "Go", "inc", { primary: true })])
    ])),
    handles: ["inc", "tab", "ratio"]
}

fn right_to_left(program) = map_set(program, "view", (state) => {
    let window_node = map_get(program, "view")(state)
    map_set(window_node, "props", map_set(window_node.props, "dir", "rtl"))
})

test "the system's appearance picks the token set, live" {
    let session = drive(CONTEXTS_PROGRAM, { size: (480, 320) })
    assert_eq(root_background(session), "#ffffff")
    let dark = set_context(session, { dark: true })
    assert_eq(root_background(dark), "#111113")
    assert_eq(context_of(dark).dark, true)
    let high_contrast = set_context(dark, { contrast: true })
    assert_eq(root_background(high_contrast), "#000000")
    // high contrast: a border on every control, the filled ones too
    assert_eq(style_of(high_contrast, "go").border_width, 1)
    assert_eq(style_of(set_context(high_contrast, { dark: false, contrast: false }), "go").border_width, ())
}

test "a program's tokens override every set, or one by name" {
    let own = map_set(CONTEXTS_PROGRAM, "theme", { accent: "#7c3aed", dark: { accent: "#a78bfa" } })
    let session = drive(own, { size: (480, 320) })
    assert_eq(style_of(session, "go").bg, "#7c3aed")
    assert_eq(style_of(set_context(session, { dark: true }), "go").bg, "#a78bfa")
    assert_eq(token_set_name({ dark: true, contrast: true }), "contrast_dark")
    assert_eq(theme(#{}, { contrast: true }).fg, "#000000")
}

test "the text size: the keys step it, the window lays out in larger units" {
    let session = drive(CONTEXTS_PROGRAM, { size: (480, 320) })
    let (_x, _y, starting_width, starting_height) = bounds(session, "title")
    let big = session |> press("mod+=") |> press("mod+=")
    assert_eq(context_of(big).text, 1.3)
    let (window_width, window_height, window_scale) = gui.read(gui_window(big), "size")
    assert(window_width < 480.0 * 0.78)
    let (_x2, _y2, big_width, _h1) = bounds(big, "title")
    assert(big_width < starting_width)
    // at 200% the same text has half the room, and wraps onto more lines
    let largest = big |> press("mod+=") |> press("mod+=") |> press("mod+=") |> press("mod+=")
    assert_eq(context_of(largest).text, 2.0)
    let (_x3, _y3, largest_width, largest_height) = bounds(largest, "title")
    assert(largest_width < starting_width / 2.0 + 1.0)
    assert(largest_height > starting_height)
    let back = big |> press("mod+0")
    assert_eq(context_of(back).text, 1.0)
    assert(math.abs(gui.read(gui_window(back), "size")[0] - 480.0) < 0.01)
    let small = back |> press("mod+-") |> press("mod+-") |> press("mod+-")
    assert_eq(context_of(small).text, 0.85)
}

test "right to left: the layout is mirrored, text starts at the right, the pointer follows" {
    let session = drive(right_to_left(CONTEXTS_PROGRAM), { size: (480, 320) })
    let (first_x, _fy, first_width, _fh) = bounds(session, "first")
    let (go_x, _gy, go_width, _gh) = bounds(session, "go")
    // the first of a row is at the right
    assert(first_x > go_x)
    assert(first_x + first_width <= 480.0 - 15.0)
    assert_eq(style_of(session, "title").align, "right")
    let after_click = session |> click("first")
    assert_eq(model(after_click).n, 1)
}

test "right to left: arrows between tabs and on a divider go the other way" {
    let program = map_set(CONTEXTS_PROGRAM, "view", (state) => window("w", { size: (480, 320), dir: "rtl" },
        split("sp", state.ratio, "ratio",
            tabs("t", ["One", "Two", "Three"], state.tab, "tab", text("panel", "Panel")),
            text("other", "Other"))))
    let session = drive(program, { size: (480, 320) }) |> click("t:tab:1")
    assert_eq(model(session).tab, 1)
    // the next tab is to the left
    let on_next_tab = session |> press("left")
    assert_eq(model(on_next_tab).tab, 2)
    // the first pane is on the right: dragging the divider left gives it more
    let divider = find_role(on_next_tab, "separator", "Resize")
    let (left, top, width, height) = divider.abs
    let after_drag = on_next_tab |> drag((left + width / 2.0, top + height / 2.0), (120.0, top + height / 2.0))
    assert(model(after_drag).ratio > 0.6)
}

// A program that keeps what `loom.settings` told it.
let HEARS_SETTINGS_PROGRAM = map_merge(CONTEXTS_PROGRAM, {
    init: (args) => ({ n: 0, heard: [] }, []),
    update: (state, message) => match message.tag {
        "loom.settings" => (map_set(state, "heard", state.heard + [message.arg]), []),
        "inc" => (map_set(state, "n", state.n + 1), []),
        _ => (state, [])
    },
    runtime_messages: true
})

test "the program hears loom.settings at boot and the moment a setting changes" {
    let session = drive(HEARS_SETTINGS_PROGRAM, { size: (480, 320), context: { reduce_motion: true } })
    let heard_at_boot = model(session).heard
    assert_eq(len(heard_at_boot), 1)
    assert_eq(heard_at_boot[0].reduce_motion, true)
    let after_change = set_context(session, { contrast: true, reduce_transparency: true, accent: "#ff2d55" })
    let heard = model(after_change).heard
    assert_eq(len(heard), 2)
    let latest = heard[1]
    assert_eq((latest.contrast, latest.reduce_transparency, latest.accent, latest.reduce_motion), (true, true, "#ff2d55", true))
    assert_eq(root_background(after_change), "#ffffff")
    // the same settings again: nothing new to hear
    assert_eq(len(model(set_context(after_change, { contrast: true })).heard), 2)
}

test "the theme follows the system's appearance unless the program chooses one" {
    let light = map_set(CONTEXTS_PROGRAM, "appearance", "light")
    let session = set_context(drive(light, { size: (480, 320) }), { dark: true })
    assert_eq(root_background(session), "#ffffff")
    // high contrast still holds in the appearance it chose
    assert_eq(root_background(set_context(session, { contrast: true })), "#ffffff")
    assert_eq(style_of(set_context(session, { contrast: true }), "go").border_width, 1)
    // chosen by the model: the program's own setting, switched live
    let by_model = map_merge(CONTEXTS_PROGRAM, { appearance: (state) => if state.n > 0 => "dark" else => "system",
                                  update: (state, message) => (map_set(state, "n", state.n + 1), []) })
    let by_model_session = drive(by_model, { size: (480, 320) })
    assert_eq(root_background(by_model_session), "#ffffff")
    assert_eq(root_background(click(by_model_session, "first")), "#111113")
}

test "the system's accent, derived so each set keeps its contrast" {
    let white = rgba("#ffffff")
    for color in ["#007aff", "#ffc600", "#8c8c8c", "#ff2d55", "#62ba46", "#a550a7", "#f7821b"] {
        for name in ["light", "dark", "contrast_light", "contrast_dark"] {
            let tokens = map_merge(theme(#{}, { dark: name == "dark" || name == "contrast_dark", contrast: name == "contrast_light" || name == "contrast_dark" }), accent_tokens_from_color(rgba(color), name))
            let need = if name == "light" || name == "dark" => 4.5 else => 7.0
            let text_contrast = contrast(rgba(tokens.accent), rgba(tokens.on_accent))
            assert(text_contrast >= need, color + " in " + name + ": the text on the accent at " + str.fixed(text_contrast, 2))
            let ring_contrast = contrast(rgba(tokens.accent), rgba(tokens.bg))
            assert(ring_contrast >= 3.0, color + " in " + name + ": the accent on the background at " + str.fixed(ring_contrast, 2))
            let selection_contrast = contrast(rgba(tokens.selection), rgba(tokens.on_selection))
            assert(selection_contrast >= need, color + " in " + name + ": the selection's text at " + str.fixed(selection_contrast, 2))
        }
    }
    // a program that follows the system's accent draws in it; one that
    // does not keeps its own
    let follows = map_set(CONTEXTS_PROGRAM, "theme", { accent: "system" })
    let session = drive(follows, { size: (480, 320), context: { accent: "#ff2d55" } })
    let pink = style_of(session, "go").bg
    assert(pink != "#2563eb")
    assert_eq(len(invariants(session, { full: true })), 0)
    assert_eq(style_of(set_context(session, { accent: "#62ba46" }), "go").bg != pink, true)
    assert_eq(style_of(drive(CONTEXTS_PROGRAM, { size: (480, 320), context: { accent: "#ff2d55" } }), "go").bg, "#2563eb")
    // no accent from the system: the set's own
    assert_eq(style_of(drive(follows, { size: (480, 320) }), "go").bg, "#2563eb")
}

let DRAGS_PROGRAM = {
    name: "Drags",
    init: (args) => ({ open: false }, []),
    update: (state, message) => match message.tag { "open" => (map_set(state, "open", true), []), _ => (state, []) },
    view: (state) => window("w", { size: (480, 320) }, column({ pad: 16, gap: 12 }, [
        row({ key: "card", name: "A card", pad: 8, drag: { kind: "x", data: 1, label: "A card" } }, [text("card:t", "A card")]),
        button("open", "Open", "open")] + (if state.open => [dialog("dlg", "A dialog", text("dt", "Hello"), [], { on_close: "open" })] else => []))),
    handles: ["open"]
}

test "reduced transparency: a dragged item's picture and a dialog's backdrop are drawn solid" {
    let session = drive(DRAGS_PROGRAM, { size: (480, 320) })
    let held = drag_hold(session, "card", (300.0, 200.0))
    assert_eq(style_of(held, "loom:drag:frame").opacity, 0.94)
    let solid = drag_hold(set_context(session, { reduce_transparency: true }), "card", (300.0, 200.0))
    assert_eq(style_of(solid, "loom:drag:frame").opacity, 1.0)
    let with_dialog = click(session, "open")
    let with_solid_backdrop = set_context(with_dialog, { reduce_transparency: true })
    assert(str.ends_with(style_of(with_solid_backdrop, "dlg:backdrop").bg, "99"))
}

test "code on a find match and a matching bracket keeps its contrast: the current match's tint is not where the dark theme's text gave way (1.75:1)" {
    for name in ["dark", "contrast_light", "contrast_dark"] {
        let tokens = map_get(TOKEN_SETS, name)
        for tint in ["code_find", "code_find_current", "code_bracket"] {
            for (token_name, token_color) in entries(tokens) {
                if str.starts_with(token_name, "syn_") && token_name != "syn_comment" => {
                    let ratio = contrast(rgba(token_color), rgba(map_get(tokens, tint)))
                    assert(ratio >= 4.4)
                }
            }
        }
    }
}
