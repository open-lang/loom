//! The kit (lib/kit.ol), each control on its own: what it sends, what a
//! screen reader is told, that every frame holds the invariants (contrast,
//! targets, the focus ring), and its pixels in light, dark, and high
//! contrast (a snapshot each, under tests/__snapshots__/kit_*).
use lib.view { window, column, row, text, toggle, spacer, input, scroll }
use lib.message { msg }
use lib.kit { kit_palette_chord_column_width, KIT, KIT_EMPTY_LINE_MAX, kit_motion_ms, kit_label, kit_value, kit_meta, kit_chord_text, is_shortcut_chord, kit_keycap, kit_keycaps, kit_button, kit_icon_button, kit_switch, kit_checkbox, kit_stepper,
    kit_select, kit_segmented, kit_field, kit_search_field, kit_shortcut_recorder, kit_setting_row, kit_rule, kit_list_row, kit_section_rail, kit_sheet, kit_sheet_head, kit_disclosure, kit_empty, kit_meter,
    kit_tip, hint_state, hint_over, hint_focus, hint_rested, hint_now, kit_status_bar, kit_status_item, kit_glyph_count, kit_tabs, kit_tab_width, kit_tabs_first_shown, kit_panel_head, kit_keycap_text, kit_palette,
    kit_pick_row, kit_pick_list, kit_card, kit_group, kit_stat, kit_state_label, kit_tag, kit_search_option, kit_slider, kit_slider_value }
use lib.palette { palette_state, palette_update, palette_first_shown_row, palette_key_commands }
use lib.icons { icon_ops }
use lib.test { drive, click, press, type_text, model, focused, find, hover, snapshot, set_context, tree_text, advance, performed, settle, a11y, bounds, scroll_by, node, set_model, text_of, gui_window, click_at, drag_hold, release, assist, a11y_of, pointer_at, post }
use lib.invariants { invariants }

// The room a help tag keeps between itself and its window's edges.
let TIP_EDGE_MARGIN = 8.0
// Long enough with the pointer still for a help tag to have shown.
let TIP_REST_WAIT_MS = 800

// A program around a view of the kit: `update` keeps each message's
// argument under its tag (and `over` under `tag.over`), so a test reads
// what a control sent.
fn kit_program(content, width = 420, height = 200) = {
    init: (args) => (#{}, []),
    update: (state, message) => {
        let kept = map_set(state, show(message.tag), message.arg)
        let over = message.over
        (if over == () => kept else => map_set(kept, show(message.tag) + ".over", over), [])
    },
    view: (state) => window("w", { size: (width, height) }, column({ key: "page", pad: 16, gap: 12, width: "fill", height: "fill", style: { bg: "bg" } }, [content(state)]))
}

// Each set's pixels and invariants — light, dark, high contrast — each
// from a session of its own (`make_session(context)`: a branched session draws on the
// one headless window it shares).
let ON_A_MAC = os.os_type() == "macos"

fn snapshot_in_each_context(make_session, name) = {
    for (suffix, context) in [("light", { dark: false }), ("dark", { dark: true }), ("contrast", { dark: false, contrast: true })] {
        let session = make_session(context)
        let problems = filter(invariants(session, { full: true }), (p) => p.kind != "focus")
        assert_eq(map(problems, (p) => p.kind + ": " + p.detail), [])
        // drawn on a Mac: elsewhere a chord is written in words, and the
        // system's monospaced font is another
        if ON_A_MAC || !contains(["chord", "chord_recording", "fields"], name) => { let _s = snapshot(session, "kit_" + name + "_" + suffix) }
    }
    name
}

// A program driven in a context.
fn drive_in_context(program, context) = drive(program, { context: context })

test "the tokens: one type scale, a 4-pixel grid, motion that stops under Reduce Motion" {
    assert_eq([KIT.label, KIT.value, KIT.meta], [13, 12, 11])
    for token_name in ["s1", "s2", "s3", "s4", "s5", "s6", "row", "row_dense", "control", "header"] { assert_eq(map_get(KIT, token_name) % 4 == 0 || token_name == "row_dense", true) }
    assert_eq(kit_motion_ms({ reduce_motion: true }, 200), 0)
    assert_eq(kit_motion_ms(#{}, 200), 200)
}

test "chords as the Mac writes them, and which can be a shortcut" {
    if ON_A_MAC => {
        assert_eq(kit_chord_text("mod+shift+k"), "⇧⌘K")
        assert_eq(kit_chord_text("ctrl+alt+mod+p"), "⌃⌥⌘P")
        assert_eq(kit_chord_text("mod+enter"), "⌘↩")
    } else => {
        assert_eq(kit_chord_text("mod+shift+k"), "Ctrl+Shift+K")
    }
    assert_eq(kit_chord_text("f5"), "F5")
    assert(is_shortcut_chord("mod+p"))
    assert(is_shortcut_chord("f5"))
    assert(is_shortcut_chord("ctrl+alt+i"))
    assert(!is_shortcut_chord("p"))
    assert(!is_shortcut_chord("shift+p"))
    assert(!is_shortcut_chord("mod+shift"))
}

test "a switch: a press and Space send its new state; it says it is a switch and whether it is on" {
    let session = drive(kit_program((state) => kit_setting_row("r", "Wrap long lines", kit_switch("sw", state.sw == true, "sw", "Wrap long lines"))))
    let switched_on = click(session, "sw")
    assert_eq(model(switched_on).sw, true)
    let switched_off = press(switched_on, "space")
    assert_eq(model(switched_off).sw, false)
    assert(str.contains(tree_text(switched_on), "Switch"))
    assert(str.contains(tree_text(switched_on), "Wrap long lines"))
    // its track ends where the row's controls end (one right edge)
    let switch_box = node(session, "sw").bounds
    let track_box = node(session, "sw:track").bounds
    assert_eq(track_box[0] + track_box[2], switch_box[0] + switch_box[2])
    let _l = snapshot_in_each_context((context) => drive_in_context(kit_program((state) => kit_setting_row("r", "Wrap long lines", kit_switch("sw", true, "sw", "Wrap long lines"))), context), "switch_on")
    snapshot_in_each_context((context) => drive_in_context(kit_program((state) => column({ key: "c", gap: 0, width: "fill" }, [
        kit_setting_row("a", "Off", kit_switch("a:c", false, "a", "Off")), kit_setting_row("b", "Disabled", kit_switch("b:c", false, "b", "Disabled", { disabled: true }))])), context), "switch_off")
}

test "a check box with no label: a press and Space send its new state; it says what it chooses and whether it is ticked" {
    let session = drive(kit_program((state) => row({ key: "r", gap: 8, align: "center" }, [kit_checkbox("ck", state.ck == true, "ck", "Replace in main.ol"), text("r:t", "main.ol")])))
    let ticked = click(session, "ck")
    assert_eq(model(ticked).ck, true)
    let unticked = press(ticked, "space")
    assert_eq(model(unticked).ck, false)
    assert(str.contains(tree_text(ticked), "Replace in main.ol"))
    assert_eq(bounds(ticked, "ck")[2], 24.0)
    snapshot_in_each_context((context) => drive_in_context(kit_program((state) => column({ key: "c", gap: 4, width: "fill" }, [
        row({ key: "a", gap: 8, align: "center" }, [kit_checkbox("a:c", true, "a", "Replace in main.ol"), text("a:t", "main.ol")]),
        row({ key: "b", gap: 8, align: "center" }, [kit_checkbox("b:c", false, "b", "Replace in util.ol"), text("b:t", "util.ol")])])), context), "check")
}

test "a stepper: − and + send their messages, an end disabled; a button, primary, quiet; a glyph button" {
    let program = kit_program((state) => column({ key: "c", gap: 12, width: "fill" }, [
        kit_setting_row("size", "Size", kit_stepper("st", to_string(state.n ?? 13) + " pt", "dec", "inc", { name: "Size", at_max: state.n ?? 13 >= 14 })),
        row({ key: "bs", gap: 8 }, [kit_button("b1", "Open", "open"), kit_button("b2", "Copy All", "copy", { primary: true }), kit_button("b3", "Reveal", "rev", { quiet: true }),
                                         kit_button("b4", "Off", "off", { disabled: true }), kit_icon_button("x", "xmark", "close", "Close")])]))
    let session = drive(program)
    let stepped = click(session, "st:inc")
    assert_eq(model(stepped).inc, ())
    assert(map_has_key(model(stepped), "inc"))
    let copied = click(stepped, "b2")
    assert(map_has_key(model(copied), "copy"))
    let pressed_disabled = click(copied, "b4")
    assert(!map_has_key(model(pressed_disabled), "off"))
    assert(str.contains(tree_text(session), "Larger size"))
    snapshot_in_each_context((context) => drive_in_context(program, context), "stepper_buttons")
}

test "a select, a segmented control, a field and a search field send what they hold" {
    let program = kit_program((state) => column({ key: "c", gap: 4, width: "fill" }, [
        kit_setting_row("f", "Font", kit_select("sel", ["JetBrains Mono", "Menlo", "SF Mono"], state.font ?? 0, "font", { name: "Font" })),
        kit_setting_row("a", "Mode", kit_segmented("seg", ["Light", "Dark", "System"], state.mode ?? 2, "mode", { name: "Appearance" })),
        kit_setting_row("r", "Rulers", kit_field("fld", state.rulers ?? "", "rulers", { placeholder: "none", name: "Rulers", mono: true, width: 120 })),
        kit_search_field("q", state.q ?? "", "q", { placeholder: "Search settings and commands", on_clear: "clear", width: 280 })]), 420, 240)
    let session = drive(program)
    let segment_chosen = click(session, "seg:seg:0")
    assert_eq(model(segment_chosen).mode, 0)
    let searched = type_text(click(segment_chosen, "q"), "wrap")
    assert_eq(model(searched).q, "wrap")
    assert(find(searched, "q:clear") != ())
    let cleared = click(searched, "q:clear")
    assert(map_has_key(model(cleared), "clear"))
    let field_typed = type_text(click(cleared, "fld"), "80, 100")
    assert_eq(model(field_typed).rulers, "80, 100")
    snapshot_in_each_context((context) => type_text(click(drive_in_context(program, context), "q"), "wrap"), "fields")
}

test "a shortcut recorder: keycaps; a press records; every chord typed is its own, ⌘P too, and Escape" {
    let program = kit_program((state) => column({ key: "c", gap: 4, width: "fill" }, [
        kit_setting_row("go", "Go to File", kit_shortcut_recorder("rec", if state.chord == () => ["mod+p"] else => [state.chord], "start",
            { recording: map_has_key(state, "start") && state.chord == (), on_key: "chord", name: "Go to File" })),
        kit_setting_row("none", "Install Command", kit_shortcut_recorder("rec2", [], "start2", { name: "Install Command", hot: true }))]))
    let session = drive(program)
    assert(find(session, "rec:k:0") != ())
    let _n = snapshot_in_each_context((context) => drive_in_context(program, context), "chord")
    let recording = click(session, "rec")
    assert(find(recording, "rec:said") != ())
    assert(str.contains(tree_text(advance(recording, 50)), "Recording a shortcut for Go to File"))
    let _r = snapshot_in_each_context((context) => click(drive_in_context(program, context), "rec"), "chord_recording")
    let recorded = press(recording, "mod+p")
    assert_eq(model(recorded).chord, "mod+p")
    let escaped = press(click(drive(kit_program((state) => kit_shortcut_recorder("r", [], "go", { recording: true, on_key: "k", name: "X" }))), "r"), "escape")
    assert_eq(model(escaped).k, "escape")
}

test "a row says when the pointer comes and goes, once each; a list row and the rail send their ids" {
    let rows = kit_program((state) => column({ key: "c", gap: 0, width: "fill" }, [
        kit_setting_row("r1", "Sticky scroll", kit_switch("r1:c", true, "x", "Sticky scroll"), { hover: "hov" }),
        kit_rule("rule"),
        kit_setting_row("r2", "Tidy on save", kit_switch("r2:c", false, "y", "Tidy on save"), { hover: "hov", meta: "olang fmt" })]), 420, 220)
    let session = drive(rows)
    let over_first = hover(session, "r1:l")
    assert_eq(model(over_first).hov, "r1")
    assert_eq(map_get(model(over_first), "hov.over"), true)
    let over_second = hover(over_first, "r2:l")
    assert_eq(model(over_second).hov, "r2")
    assert_eq(map_get(model(over_second), "hov.over"), true)
    let off_rows = hover(over_second, (400, 210))
    assert_eq(map_get(model(off_rows), "hov.over"), false)
    let rail = kit_program((state) => row({ key: "c", width: "fill", height: "fill" }, [
        kit_section_rail("rail", [("editor", "Editor", ()), ("commands", "Commands", "116"), ("plugins", "Plugins", "2")], state.sec ?? "editor", "sec"),
        column({ key: "l", width: "fill" }, [
            kit_list_row("p1", "Tier map", { msg: "pick", selected: true, meta: "0.1.0" }),
            kit_list_row("p2", "Todos", { msg: "pick2", meta: "0.3.1", detail: "A mark beside every TODO" })])]), 520, 200)
    let rail_session = drive(rail)
    let section_chosen = click(rail_session, "rail:plugins")
    assert_eq(model(section_chosen).sec, "plugins")
    let row_picked = click(section_chosen, "p2")
    assert(map_has_key(model(row_picked), "pick2"))
    let _a = snapshot_in_each_context((context) => drive_in_context(rows, context), "rows")
    snapshot_in_each_context((context) => click(drive_in_context(rail, context), "rail:plugins"), "rail_list")
}

test "an empty state quoting a paste of thousands of characters says its start, never cut" {
    let quoted = str.repeat("long paste 中文 ", 700)
    // in a room of its own height, as a side panel's body is
    let session = drive(kit_program((state) => column({ key: "room", width: "fill", height: 400 }, [kit_empty("e", "No symbol has “" + quoted + "”", kit_button("e:b", "Clear the Filter", "clear"))]), 420, 600))
    assert(str.length(text_of(session, "e:t")) <= KIT_EMPTY_LINE_MAX + 1)
    assert_eq(len(filter(invariants(session), (p) => p.kind == "cut")), 0)
    assert(find(session, "e:b") != ())
}

test "a disclosure shows its child while open; an empty state; a meter says its amount" {
    let program = kit_program((state) => column({ key: "c", gap: 8, width: "fill" }, [
        kit_disclosure("d", "Palette", map_has_key(state, "open"), "open", kit_meta("d:body", "the tokens"), { meta: "32" }),
        row({ key: "ms", gap: 12, align: "center" }, [kit_meter("m1", 0.2, { name: "Share of the frame", value: "0.4 ms" }), kit_meter("m2", 0.8, #{}), kit_meter("m3", 1.4, #{})]),
        kit_empty("e", "No plugins on your shelf — otc lib add shelves one", kit_button("e:b", "Look Again", "look"), { fill: false })]), 420, 260)
    let session = drive(program)
    assert(find(session, "d:body") == ())
    let disclosed = click(session, "d:h")
    assert(find(disclosed, "d:body") != ())
    // its amount: in its name on an older engine, its value on one with `a11y_depth`
    let said = tree_text(session)
    assert(str.contains(said, "Share of the frame, 0.4 ms") || str.contains(said, "\"Share of the frame\" = 0.4 ms"), said)
    snapshot_in_each_context((context) => click(drive_in_context(program, context), "d:h"), "disclosure_meter_empty")
}

test "a sheet: its header and body, closed by Escape; a help tag over the window" {
    let program = {
        init: (args) => ({ open: true }, []),
        update: (state, message) => if message.tag == "close" => (map_set(state, "open", false), []) else => (state, []),
        view: (state) => window("w", { size: (640, 420) }, column({ key: "page", width: "fill", height: "fill", style: { bg: "surface" } }, [
            if state.open != true => () else => kit_sheet("sh", 520, 300,
                kit_sheet_head("sh:h", [kit_meta("sh:k", "⌘,", { font: "mono" }), kit_label("sh:t", "Control Center", { weight: 600 })],
                               [kit_search_field("sh:q", "", "q", { width: 200 }), kit_icon_button("sh:x", "xmark", "close", "Close")]),
                column({ key: "sh:b", pad: 16, width: "fill" }, [kit_setting_row("sh:r", "Font", kit_value("sh:v", "JetBrains Mono"))]),
                { on_close: "close", name: "Control Center" }),
            if state.open != true => () else => kit_tip("tip", "sh:r", "Any installed monospaced face can be named in settings.toml")]))
    }
    let session = drive(program)
    assert(find(session, "sh:sheet") != ())
    let _p = snapshot_in_each_context((context) => drive_in_context(program, context), "sheet")
    let closed = press(click(session, "sh:x"), "escape")
    assert(find(closed, "sh:sheet") == ())
}

test "a help tag's timing: armed on the pointer, shown once it rests, gone when it leaves; at once on the focus" {
    let (armed, armed_effects) = hint_over(hint_state(), "r1", "help one", true, "tip.rest")
    assert_eq(hint_now(armed), ())
    assert_eq(len(armed_effects), 1)
    assert_eq(armed_effects[0].ms, KIT.rest)
    let rested = hint_rested(armed, "r1")
    assert_eq(hint_now(rested), ("r1", "help one"))
    let (left, left_effects) = hint_over(rested, "r1", "help one", false, "tip.rest")
    assert_eq(hint_now(left), ())
    // the rest for a row the pointer left: nothing
    assert_eq(hint_now(hint_rested(left, "r1")), ())
    let focus_help = hint_focus(left, "r2", "help two")
    assert_eq(hint_now(focus_help), ("r2", "help two"))
    // a pointer leaving another row leaves the focus's help
    let (after_leave, _leave_effects) = hint_over(focus_help, "r1", "help one", false, "tip.rest")
    assert_eq(hint_now(after_leave), ("r2", "help two"))
    // under Reduce Motion the rest is a moment
    let (_reduced, reduced_effects) = hint_over(hint_state(), "r1", "x", true, "tip.rest", { reduce_motion: true })
    assert_eq(reduced_effects[0].ms, 1)
}

test "a status bar: items on 24-pixel targets in the quiet colour, a count, a value monospaced; a press sends; the pointer comes and goes" {
    let program = kit_program((state) => column({ key: "c", width: "fill", height: "fill" }, [
        spacer(),
        kit_status_bar("st", [
            kit_icon_button("st:nav", "sidebar", "nav", "Show the Navigator", { on: state.nav == (), size: 14, hover: "hov" }),
            kit_icon_button("st:cc", "", "cc", "Control Center", { ops: icon_ops("magnifier", 0, 0, 16, "fg") }),
            kit_status_item("st:proj", "studio", "proj", { lead: text("st:proj:k", "app", { size: 11, color: "muted" }), tone: "fg", name: "Project studio" }),
            kit_status_item("st:probs", (), "probs", { lead: row({ key: "st:probs:l", gap: 8 }, [kit_glyph_count("st:e", "xmark.circle", 2, "danger"), kit_glyph_count("st:warns", "warning", 0, "warn")]), name: "Problems: 2 errors" })],
            (),
            [kit_status_item("st:pos", "Ln 12, Col 4", "line", { value: true, name: "Go to line", hover: "hov" }),
             kit_status_item("st:note", "Saved", (), #{}),
             kit_status_item("st:lsp", "olang lsp", "lsp", { lead: text("st:lsp:dot", "●", { size: 8, color: "ok" }), name: "Language server: ready (restart)" })])]), 640, 120)
    let session = drive(program)
    let line_pressed = click(session, "st:pos")
    assert(map_has_key(model(line_pressed), "line"))
    let nav_pressed = click(line_pressed, "st:nav")
    assert(map_has_key(model(nav_pressed), "nav"))
    let hovered = hover(nav_pressed, "st:pos:l")
    assert_eq(model(hovered).hov, "st:pos")
    assert(str.contains(tree_text(session), "Problems: 2 errors"))
    snapshot_in_each_context((context) => drive_in_context(program, context), "status_bar")
}

test "document tabs: a press shows one, its close button closes it (a 24-pixel target), an edited one says so; too many and a chevron lists them" {
    let tab_list = [{ id: "a", label: "main.ol", icon: "doc.code" }, { id: "b", label: "util.ol", dirty: true, icon: "doc.code" },
                    { id: "c", label: "README.md", icon: "doc.text", detail: "docs" }]
    let program = kit_program((state) => column({ key: "c", width: "fill", height: "fill", gap: 0 }, [
        kit_tabs("tb", tab_list, state.sel ?? "a", "sel", "close", { width: 520 }), spacer()]), 520, 120)
    let session = drive(program)
    let shown = click(session, "tb:t:b")
    assert_eq(model(shown).sel, "b")
    let closed = click(shown, "tb:t:c:x")
    assert_eq(model(closed).close, "c")
    assert(str.contains(tree_text(session), "util.ol, edited"))
    // a close button on the tab shown; on the others only under the pointer
    // (the engine's group hover): their glyph hidden at rest, an edited
    // one's dot where it would be
    if gui.platform().group_hover == true => {
        assert_eq(find(session, "tb:t:a:x:iw").op.style.opacity ?? 1.0, 1.0)
        assert_eq(find(session, "tb:t:c:x:iw").op.style.opacity, 0.0)
        assert_eq(find(session, "tb:t:c:x:iw").op.style.group_hover, true)
        assert(find(session, "tb:t:b:x:dot") != ())
    }
    assert(find(session, "tb:more") == ())
    let _t = snapshot_in_each_context((context) => drive_in_context(program, context), "tabs")
    let many = map(range(0, 9), (i) => { id: to_string(i), label: "module_" + to_string(i) + ".ol", icon: "doc.code" })
    let crowd = kit_program((state) => column({ key: "c", width: "fill", height: "fill", gap: 0 }, [
        kit_tabs("tb", many, state.sel ?? "0", "sel", "close", { width: 520, on_more: "more", more: map_has_key(state, "more"), on_more_close: "less" }), spacer()]), 520, 200)
    let crowd_session = drive(crowd)
    assert(find(crowd_session, "tb:more") != ())
    // the chevron counts the tabs that gave way; only whole tabs show
    let shown_count = len(filter(range(0, 9), (i) => find(crowd_session, "tb:t:" + to_string(i)) != ()))
    assert_eq(text_of(crowd_session, "tb:more:n"), "+" + to_string(9 - shown_count))
    // a prefix leads the name (files of one name told apart), on every tab
    let twins = kit_program((state) => column({ key: "c", width: "fill", height: "fill", gap: 0 }, [
        kit_tabs("tb", [{ id: "a", label: "main.ol", prefix: "web/" }, { id: "b", label: "main.ol", prefix: "cli/" }], "a", "sel", "close", { width: 520 }), spacer()]), 520, 120)
    let twins_session = drive(twins)
    assert_eq(text_of(twins_session, "tb:t:a:l"), "web/main.ol")
    assert_eq(text_of(twins_session, "tb:t:b:l"), "cli/main.ol")
    let menu_open = click(crowd_session, "tb:more")
    assert(find(menu_open, "tb:more:menu") != ())
    // the one shown past the room stays in view: those before it give way
    let last_chosen = set_model(crowd_session, map_set(model(crowd_session), "sel", "8"))
    let last_tab = find(last_chosen, "tb:t:8")
    assert(last_tab != () && last_tab.abs[0] + last_tab.abs[2] <= 520.0, "the last tab, chosen, in view: " + show(last_tab.abs))
    assert_eq(find(last_chosen, "tb:t:0"), ())
    // a long name is cut at the kit's width (its whole name said)
    let long = kit_program((state) => column({ key: "c", width: "fill", height: "fill", gap: 0 }, [
        kit_tabs("tb", [{ id: "l", label: "a_file_with_a_very_long_name_indeed_for_the_tabs.ol" }], "l", "sel", "close", { width: 520 }), spacer()]), 520, 120)
    let long_session = drive(long)
    assert(find(long_session, "tb:t:l:l").abs[2] <= 221.0)
    assert(str.contains(tree_text(long_session), "a_file_with_a_very_long_name_indeed_for_the_tabs.ol"))
    snapshot_in_each_context((context) => drive_in_context(crowd, context), "tabs_overflow")
}

test "document tabs past the room keep their place: a tab in view pressed moves none, one out of view comes in by the least move, tabs closed leave no room at the end" {
    let many = map(range(0, 12), (i) => { id: to_string(i), label: "module_" + to_string(i) + ".ol", icon: "doc.code" })
    // the program keeps the row's first tab, as `kit_tabs_first_shown` says it
    let program = {
        init: (args) => ({ sel: "0", first: 0, tabs: many }, []),
        update: (state, message) => {
            let chosen = if message.tag == "sel" => map_set(state, "sel", message.arg) else => state
            (map_set(chosen, "first", kit_tabs_first_shown(chosen.tabs, chosen.sel, 520, chosen.first)), [])
        },
        view: (state) => window("w", { size: (520, 160) }, column({ key: "c", width: "fill", height: "fill", gap: 0 }, [
            kit_tabs("tb", state.tabs, state.sel, "sel", "close", { width: 520, first: state.first, on_more: "more", more: false }), spacer()])),
        handles: ["sel", "close", "more"] }
    let shown_ids = (session) => filter(map(range(0, 12), (i) => to_string(i)), (id) => find(session, "tb:t:" + id) != ())
    let session = drive(program)
    let at_start = shown_ids(session)
    assert_eq(first(at_start), "0")
    // the last file shown: the row moves so it is the last tab in view
    let at_end = post(session, { tag: "sel", arg: "11" })
    let end_ids = shown_ids(at_end)
    assert_eq(last(end_ids), "11")
    assert(len(end_ids) >= 3, show(end_ids))
    // a press on a tab in view: the same tabs, each where it was
    let middle = end_ids[1]
    let place_before = find(at_end, "tb:t:" + middle).abs[0]
    let pressed = click(at_end, "tb:t:" + middle)
    assert_eq(model(pressed).sel, middle)
    assert_eq(shown_ids(pressed), end_ids)
    assert_eq(find(pressed, "tb:t:" + middle).abs[0], place_before)
    assert_eq(find(pressed, "tb:t:" + middle).op.selected, true)
    // and on the first in view
    assert_eq(shown_ids(click(pressed, "tb:t:" + first(end_ids))), end_ids)
    // one before the row (the chevron's list): it becomes the row's first
    let earlier = post(pressed, { tag: "sel", arg: "2" })
    assert_eq(first(shown_ids(earlier)), "2")
    // one past the row: the row's last
    let later = post(earlier, { tag: "sel", arg: "9" })
    assert_eq(last(shown_ids(later)), "9")
    assert(first(shown_ids(later)) != "2")
    // tabs closed at the end: those before take the room
    let fewer = set_model(at_end, model(at_end) |> map_set("tabs", take(many, 8)) |> map_set("sel", "7"))
    assert_eq(kit_tabs_first_shown(take(many, 8), "7", 520, model(at_end).first), kit_tabs_first_shown(take(many, 8), "7", 520))
    assert_eq(last(shown_ids(fewer)), "7")
    // every tab fits: the row starts at its first, whatever it was told
    assert_eq(kit_tabs_first_shown(take(many, 2), "1", 520, 5), 0)
    // without `first` the row is as it was: the tab shown the last in view
    assert_eq(kit_tabs_first_shown(many, "0", 520), 0)
    assert(kit_tabs_first_shown(many, "11", 520) > 0)
}

test "document tabs move by their drag: a tab lands between two others (the index among the tabs), the row makes room where it would land, the tab dragged dimmed" {
    let tab_list = [{ id: "a", label: "main.ol", icon: "doc.code" }, { id: "b", label: "util.ol", icon: "doc.code" },
                    { id: "c", label: "README.md", icon: "doc.text" }]
    let program = {
        init: (args) => ({ drops: [], over: () }, []),
        update: (state, message) => match message.tag {
            "drop" => (map_set(state, "drops", state.drops + [message.arg]), []),
            "loom.drag" => (map_set(state, "over", if message.arg.phase == "over" => message.arg else => ()) |> map_set("lifted", if message.arg.phase == "start" || message.arg.phase == "over" => message.arg.data else => ()), []),
            _ => (state, [])
        },
        runtime_messages: true,
        view: (state) => window("w", { size: (560, 140) }, column({ key: "page", width: "fill", height: "fill", style: { bg: "bg" } }, [
            kit_tabs("tb", tab_list, "a", "sel", "close", { width: 560, drag: "tab", on_drop: "drop", dragging: state.lifted,
                     gaps: if state.over.zone != "tb:front" => [] else => [(state.over.index, kit_tab_width(tab_list[0]), true)] }), spacer()])),
        handles: ["drop", "sel", "close"] }
    let session = drive(program)
    let (readme_x, readme_y, readme_width, readme_height) = find(session, "tb:t:c").abs
    // held past the middle of README.md: after it, the room made at the end, the line in it
    let held = drag_hold(session, "tb:t:a", (readme_x + readme_width - 8.0, readme_y + 10.0))
    assert_eq(model(held).over.index, 3)
    assert(find(held, "tb:gap:3:bar") != ())
    assert_eq(find(held, "tb:t:a").op.style.opacity, 0.4)
    assert(find(held, "loom:drop:box") == (), "the row draws where it lands itself")
    let dropped = last(model(release(held)).drops)
    assert_eq((dropped.data, dropped.index, dropped.zone), ("a", 3, "tb:front"))
    // before util.ol: the room opens there, the tabs after it moved along
    let (util_x, util_y, util_width, util_height) = find(session, "tb:t:b").abs
    let held_before = drag_hold(session, "tb:t:c", (util_x + 6.0, util_y + 10.0))
    assert_eq(model(held_before).over.index, 1)
    assert(find(held_before, "tb:t:b").abs[0] > util_x + 40.0, "util.ol moved along to make room")
    let _t = snapshot_in_each_context((context) => drag_hold(drive_in_context(program, context), "tb:t:c", (util_x + 6.0, util_y + 10.0)), "tabs_drag")
}

test "a panel's head: the tabs, the tools taking the room left, the controls parted at the right edge" {
    let program = kit_program((state) => column({ key: "c", width: "fill", gap: 0 }, [
        kit_panel_head("ph", kit_segmented("ph:seg", ["Problems", "REPL", "Console"], state.tab ?? 1, "tab", { name: "Bottom panel" }),
            row({ key: "ph:t", gap: 4 }, [kit_button("ph:clear", "Clear", "clear", { quiet: true }), kit_button("ph:restart", "Restart", "restart", { quiet: true })]),
            [kit_icon_button("ph:min", "panel.minimize", "min", "Minimize the Panel", { size: 14 }), kit_icon_button("ph:max", "panel.maximize", "max", "Maximize the Panel", { size: 14 }),
             kit_icon_button("ph:x", "xmark", "close", "Close the Panel")])]), 640, 80)
    let session = drive(program)
    let tab_chosen = click(session, "ph:seg:seg:2")
    assert_eq(model(tab_chosen).tab, 2)
    let maximized = click(tab_chosen, "ph:max")
    assert(map_has_key(model(maximized), "max"))
    snapshot_in_each_context((context) => drive_in_context(program, context), "panel_head")
}

test "a row of words: the chosen one over a line in the accent, and with bar: false no line (the press and the arrow keys the same)" {
    let program = kit_program((state) => column({ key: "c", width: "fill", gap: 0 }, [
        kit_segmented("lined", ["Code", "Circuit", "Track"], state.a ?? 0, "a", { name: "Lined", underline: true }),
        kit_segmented("plain", ["Code", "Circuit", "Track"], state.b ?? 0, "b", { name: "Plain", underline: true, bar: false })]), 420, 90)
    let session = drive(program)
    assert(find(session, "lined:seg:0:bar") != ())
    assert_eq(find(session, "plain:seg:0:bar"), ())
    let pressed = click(session, "plain:seg:2")
    assert_eq(model(pressed).b, 2)
    assert_eq(find(pressed, "plain:seg:2:bar"), ())
    assert_eq(invariants(pressed), [])
}

test "the kit's palette: the query, rows with the matched characters and the chord as a keycap; the same messages as Loom's" {
    let palette_entries = [{ label: "Go to File", detail: "Go", hint: "⌘P", msg: "goto" }, { label: "Go to Line", detail: "Go", hint: "⌃G", msg: "line" },
                           { label: "Toggle Comment", detail: "Edit", hint: "⌘/", msg: "comment" }, { label: "Format Document", detail: "Edit", hint: "", msg: "fmt" }]
    let program = {
        init: (args) => ({ pal: palette_state(), ran: () }, []),
        update: (state, message) => {
            let (next_palette, chosen) = palette_update(state.pal, message, palette_entries)
            (#{ ...state, "pal": next_palette, "ran": (if chosen == () => state.ran else => chosen.msg) }, [])
        },
        view: (state) => window("w", { size: (720, 360) }, column({ key: "page", width: "fill", height: "fill", style: { bg: "surface" } }, [
            kit_palette("pal", state.pal, palette_entries, "pal", { placeholder: "Type a command" })]))
    }
    let session = drive(program)
    assert(find(session, "pal:r0:h") != ())
    let queried = type_text(click(session, "pal:q"), "gtl")
    assert(find(queried, "pal:r0") != ())
    let entered = press(queried, "enter")
    assert_eq(model(entered).ran, "line")
    let unmatched = type_text(click(drive(program), "pal:q"), "zzzz")
    assert(find(unmatched, "pal:none") != ())
    snapshot_in_each_context((context) => type_text(click(drive_in_context(program, context), "pal:q"), "go"), "palette")
}

test "the kit's palette keeps the chosen row in sight: ↓ past the rows shown moves them; a short window shows fewer, its query never scrolled away" {
    let palette_entries = map(range(0, 30), (i) => { label: "Command " + to_string(i), msg: "c" + to_string(i) })
    let program = {
        init: (args) => ({ pal: palette_state(), ran: () }, []),
        update: (state, message) => {
            let (next_palette, chosen) = palette_update(state.pal, message, palette_entries, true)
            (#{ ...state, "pal": next_palette, "ran": (if chosen == () => state.ran else => chosen.msg) }, [])
        },
        view: (state) => window("w", { size: (720, 300) }, column({ key: "page", width: "fill", height: "fill", style: { bg: "surface" } }, [
            kit_palette("pal", state.pal, palette_entries, "pal", { ranked: true, limit: 12, room: 300 })])),
        commands: palette_key_commands("pal", (state) => true)
    }
    let mut session = click(drive(program), "pal:q")
    // 300 high: five rows, not twelve
    assert(find(session, "pal:r4") != () && find(session, "pal:r5") == ())
    for i in 0..9 { session = press(session, "down") }
    assert(find(session, "pal:r9") != ())
    assert(find(session, "pal:r0") == ())
    let entered = press(session, "enter")
    assert_eq(model(entered).ran, "c9")
    assert_eq(palette_first_shown_row(30, 9, 5), 5)
    assert_eq(palette_first_shown_row(30, 29, 5), 25)
    assert_eq(palette_first_shown_row(4, 3, 5), 0)
}

test "what floats: a list to choose from under a field, a card with the help tag's rhythm" {
    let program = kit_program((state) => column({ key: "c", width: "fill", height: "fill", gap: 8 }, [
        input("f", "pri", "f", { name: "Code", width: 240, height: 24 }),
        kit_pick_list("comp", "f", [kit_pick_row("comp:0", "println", { on: true, glyph: "ƒ", detail: "println(x)", msg: "take0" }),
                                    kit_pick_row("comp:1", "print", { glyph: "ƒ", msg: "take1" }), kit_pick_row("comp:2", "printf", { glyph: "ƒ", msg: "take2" })],
                      { width: 300, name: "Completions" })]), 520, 220)
    let session = drive(program)
    let picked = click(session, "comp:1")
    assert(map_has_key(model(picked), "take1"))
    let _l = snapshot_in_each_context((context) => drive_in_context(program, context), "pick_list")
    let card = kit_program((state) => column({ key: "c", width: "fill", height: "fill" }, [
        input("f", "len(xs)", "f", { name: "Code", width: 240, height: 24 }),
        kit_card("hv", "f", [text("hv:0", "fn len(x) -> Int", { size: 12, font: "mono", wrap: true, width: "fill" }),
                             text("hv:1", "How many items a list, a map or a string holds.", { size: 12, color: "muted", wrap: true, width: "fill" })], { width: 320, name: "Hover" })]), 520, 200)
    let card_session = drive(card)
    assert(find(card_session, "hv:body") != ())
    snapshot_in_each_context((context) => drive_in_context(card, context), "card")
}

// A list of commands whose descriptions are longer than the room.
let LONG_DETAIL = "Help: the overview, a function, a module, a category; list, examples, syntax, tutorials, search <query>, contextual"
fn commands_program(flow) = kit_program((state) => column({ key: "c", width: "fill", height: "fill", gap: 8 }, [
    input("f", ":", "f", { name: "Code", width: 240, height: 24 }),
    kit_pick_list("comp", "f", map(enumerate([(":help", LONG_DETAIL), (":quit", "End the session"), (":env", "The core functions and the session's bindings, each with its type and value"),
                                              (":ovm", "The bytecode tier: what was compiled, what ran where, why a function was refused")]),
                                   (index_and_command) => kit_pick_row("comp:" + to_string(index_and_command[0]), index_and_command[1][0], { msg: "take" + to_string(index_and_command[0]), on: index_and_command[0] == 0, glyph: ":", detail: index_and_command[1][1], detail_width: 220, flow: flow })),
                  { width: 460, name: "Completions", foot: if flow => LONG_DETAIL else => () })]), 560, 300)

test "a list that floats keeps each row one line: a long detail cut with an ellipsis, never wrapped onto the rows under it; the chosen one's whole in the foot" {
    for flow in [false, true] {
        let session = drive(commands_program(flow))
        // every row 24 high, its texts inside it
        for i in range(0, 4) {
            let row_box = find(session, "comp:" + to_string(i)).abs
            assert_eq(row_box[3], 24.0)
            let detail_box = find(session, "comp:" + to_string(i) + ":d").abs
            assert(detail_box[1] >= row_box[1] && detail_box[1] + detail_box[3] <= row_box[1] + row_box[3] && detail_box[0] + detail_box[2] <= row_box[0] + row_box[2], show(detail_box) + " in " + show(row_box))
            assert_eq(find(session, "comp:" + to_string(i) + ":d").op.style.truncate, true)
        }
        // the frame's invariants: no text drawn past its box (the overflow check reads a popover's rows)
        assert_eq(map(filter(invariants(session, { full: true }), (p) => p.kind == "overflow" || p.kind == "cut"), (p) => p.kind + ": " + p.detail), [])
    }
    // flowing: the label at its width, the detail right after it
    let session = drive(commands_program(true))
    let label_box = find(session, "comp:2:l").abs
    let detail_box = find(session, "comp:2:d").abs
    assert(detail_box[0] - (label_box[0] + label_box[2]) <= 9.0, "the detail follows the label")
    // the foot: the chosen row's whole detail, wrapped under a hairline
    assert_eq(text_of(session, "comp:foot:t"), LONG_DETAIL)
    assert(find(session, "comp:foot:t").abs[1] > find(session, "comp:3").abs[1])
    snapshot_in_each_context((context) => drive_in_context(commands_program(true), context), "pick_list_long")
}

test "an instrument's page: groups under hairlines, readings on the page, a state said quietly, a search's options" {
    let program = kit_program((state) => column({ key: "c", width: "fill", gap: 8 }, [
        row({ key: "opts", gap: 4, align: "center" }, [kit_search_option("o:case", "Aa", state.case == true, "case", "Match case"), kit_search_option("o:re", ".*", true, "re", "Regular expression"),
                                                           kit_state_label("o:st", "Live", "ok"), kit_tag("o:tag", "no samples", "warn")]),
        kit_group("g", "Memory", [kit_tag("g:u", "MB")], row({ key: "g:r", gap: 8, width: "fill" }, [
            kit_stat(180.0, "t1", "Resident", "24", "MB", "+4.4 MB", [1.0, 3.0, 2.0, 5.0], "fg", "go"),
            kit_stat(180.0, "t2", "Deopts", "0", "", "none in the range", [0.0, 0.0], "fg")]))]), 460, 240)
    let session = drive(program)
    let case_pressed = click(session, "o:case")
    assert_eq(model(case_pressed).case, ())
    assert(map_has_key(model(case_pressed), "case"))
    assert(str.contains(tree_text(session), "Regular expression, on"))
    let stat_pressed = click(case_pressed, "t1")
    assert(map_has_key(model(stat_pressed), "go"))
    snapshot_in_each_context((context) => drive_in_context(program, context), "page")
}

test "a group's state reaches the accessibility tree (the rail's chosen section is selected), and a text's pad widens its box" {
    let rail = kit_program((state) => row({ key: "c", width: "fill", height: "fill" }, [
        kit_section_rail("rail", [("editor", "Editor", ()), ("commands", "Commands", "116")], "commands", "sec"),
        column({ key: "t", gap: 4, align: "start" }, [text("plain", "Words", { size: 13 }), text("padded", "Words", { size: 13, pad: (0, 10, 0, 10) })])]), 520, 200)
    let session = drive(rail)
    let tree = a11y(session)
    let chosen = filter(tree, (n) => str.ends_with(show(n.key), "rail:commands"))
    let other = filter(tree, (n) => str.ends_with(show(n.key), "rail:editor"))
    assert_eq(chosen[0].selected, true)
    assert_eq(other[0].selected, false)
    assert_eq(bounds(session, "padded")[2], bounds(session, "plain")[2] + 20.0)
}

test "a help tag under a row a scroll region has moved sits where the row shows, not where it was laid out" {
    let program = kit_program((state) => column({ key: "c", width: "fill", height: "fill" }, [
        scroll("sc", column({ key: "rows", width: "fill" }, map(range(0, 30), (i) => kit_setting_row("r" + to_string(i), "Row " + to_string(i), kit_switch("r" + to_string(i) + ":c", false, "x", "Row")))),
               { height: 160, width: "fill" }),
        kit_tip("tip", "r12:l", "The twelfth row's help")]), 420, 220)
    let session = scroll_by(drive(program), "sc", 300.0)
    let row_shown = node(session, "r12:l").visible
    let tag = bounds(session, "tip:box")
    // under the row as it shows: its top a few pixels below the row's foot
    assert(tag[1] >= row_shown[1] + row_shown[3] && tag[1] <= row_shown[1] + row_shown[3] + 16.0)
}

// A window whose foot is a status bar and whose editor area ends just above
// it: a control at the area's bottom right (an editor's markdown toggle),
// its help tag on.
fn foot_program(anchor_height = 24, width = 520, height = 260, help_text = "The markdown file as its text, beside its preview, or its preview alone") = {
    init: (args) => (#{}, []),
    update: (state, message) => (state, []),
    view: (state) => window("w", { size: (width, height) }, column({ key: "page", width: "fill", height: "fill", style: { bg: "bg" } }, [
        column({ key: "area", width: "fill", height: "fill", align: "end", justify: "end", pad: 4 }, [
            column({ key: "ctl", height: anchor_height, justify: "end" }, [kit_button("ctl:b", "Split", "x")])]),
        kit_status_bar("st", [kit_status_item("st:a", "Ln 1, Col 1", (), { value: true })], (), [kit_status_item("st:b", "olang", ())]),
        kit_tip("tip", "ctl", help_text)]))
}

fn boxes_overlap(first_box, second_box) = first_box[0] < second_box[0] + second_box[2] && second_box[0] < first_box[0] + first_box[2] && first_box[1] < second_box[1] + second_box[3] && second_box[1] < first_box[1] + first_box[3]

test "a help tag stays inside its window: never over the status bar, its anchor or the edges — above, else beside, its anchor" {
    let session = drive(foot_program())
    let tag = bounds(session, "tip:box")
    let bar = bounds(session, "st")
    let control_box = bounds(session, "ctl")
    // room below the control is the bar's: the tag flips above it
    assert(tag[1] + tag[3] <= control_box[1])
    assert(!boxes_overlap(tag, bar))
    assert(tag[0] >= TIP_EDGE_MARGIN && tag[0] + tag[2] <= 520.0 - TIP_EDGE_MARGIN && tag[1] >= TIP_EDGE_MARGIN)
    let _p = snapshot_in_each_context((context) => drive(foot_program(), { context: context }), "tip_foot")
    // a control as tall as the area: no room above or below, so beside it
    let tall_session = drive(foot_program(200, 720, 260, "Short help"))
    let tall_tag = bounds(tall_session, "tip:box")
    let tall_control = bounds(tall_session, "ctl")
    assert(!boxes_overlap(tall_tag, tall_control))
    assert(!boxes_overlap(tall_tag, bounds(tall_session, "st")))
    assert(tall_tag[0] + tall_tag[2] <= tall_control[0] && tall_tag[1] >= TIP_EDGE_MARGIN)
    // a tag on a status bar item: above the bar, inside the window
    let bar_session = drive({ init: (args) => (#{}, []), update: (state, message) => (state, []),
        view: (state) => window("w", { size: (420, 200) }, column({ key: "page", width: "fill", height: "fill", style: { bg: "bg" } }, [
            column({ key: "area", width: "fill", height: "fill" }, []),
            kit_status_bar("st", [], (), [kit_status_item("st:b", "olang", ())]),
            kit_tip("tip", "st:b", "The olang the children run: a long sentence to wrap across the tag")])) })
    let bar_tag = bounds(bar_session, "tip:box")
    assert(bar_tag[1] + bar_tag[3] <= bounds(bar_session, "st")[1])
    assert(bar_tag[0] + bar_tag[2] <= 420.0 - TIP_EDGE_MARGIN)
}

// A help tag's whole life with the engine: buttons whose `hover` arms
// `tip` (a program as a window's chrome), a toggle that takes `b2` away,
// and a scroll region holding `b3`.
fn tip_program() = {
    init: (args) => ({ tip: hint_state(), gone: false }, []),
    update: (state, message) => {
        let tag = show(message.tag)
        if tag == "hov" => {
            let (hint, effects) = hint_over(state.tip, message.arg, "Help for " + show(message.arg), message.over == true, "rest")
            (map_set(state, "tip", hint), effects)
        }
        else if tag == "rest" => (map_set(state, "tip", hint_rested(state.tip, message.arg)), [])
        else if tag == "drop" => (map_set(state, "gone", true), [])
        else => (state, [])
    },
    view: (state) => {
        let now = hint_now(state.tip)
        window("w", { size: (420, 260) }, column({ key: "page", pad: 16, gap: 12, width: "fill", height: "fill", style: { bg: "bg" } }, [
            row({ key: "top", gap: 8 }, [
                kit_icon_button("b1", "trash", "drop", "Drop the second", { hover: "hov" }),
                if state.gone => () else => kit_icon_button("b2", "eye", "none", "The second", { hover: "hov" })]),
            scroll("sc", column({ key: "rows", width: "fill", gap: 8 }, [kit_icon_button("b3", "eye", "none", "The third", { hover: "hov" })] +
                map(range(0, 20), (i) => text("t" + to_string(i), "Row " + to_string(i), #{}))), { height: 120, width: "fill" }),
            if now == () => () else => kit_tip("tip", now[0], now[1])]))
    }
}

fn is_tip_shown(session) = find(session, "tip:box") != ()

test "a help tag goes with its button: a node gone, the pointer gone, the region scrolled, the window left" {
    // the button taken away under the pointer (its cell drawn again without it)
    let over_second = advance(hover(drive(tip_program()), "b2"), TIP_REST_WAIT_MS)
    assert(is_tip_shown(over_second))
    let second_gone = advance(set_model(over_second, map_set(model(over_second), "gone", true)), 1)
    assert(!is_tip_shown(second_gone))
    assert_eq(model(second_gone).tip.key, ())
    // the pointer moved off it
    let over_again = advance(hover(drive(tip_program()), "b2"), TIP_REST_WAIT_MS)
    let moved_off = hover(over_again, "page")
    assert(!is_tip_shown(moved_off))
    // the region scrolled under the pointer
    let over_third = advance(hover(drive(tip_program()), "b3"), TIP_REST_WAIT_MS)
    assert(is_tip_shown(over_third))
    let region_scrolled = scroll_by(over_third, "sc", 200.0)
    assert(!is_tip_shown(region_scrolled))
    // the window no longer key
    let over_first = advance(hover(drive(tip_program()), "b1"), TIP_REST_WAIT_MS)
    assert(is_tip_shown(over_first))
    gui.input(gui_window(over_first), { kind: "window_focus", on: false })
    let unfocused = settle(over_first)
    assert(!is_tip_shown(unfocused))
}

test "a help tag whose anchor is not laid out, or scrolled out of its region, is not drawn (never at the window's middle)" {
    let session = drive(kit_program((state) => column({ key: "c" }, [text("x", "x", #{}), kit_tip("tip", "nowhere", "A help with no anchor")])))
    assert_eq(find(session, "tip:box"), ())
    let program = kit_program((state) => column({ key: "c", width: "fill", height: "fill" }, [
        scroll("sc", column({ key: "rows", width: "fill" }, map(range(0, 30), (i) => kit_setting_row("r" + to_string(i), "Row " + to_string(i), kit_switch("r" + to_string(i) + ":c", false, "x", "Row")))),
               { height: 160, width: "fill" }),
        kit_tip("tip", "r1:l", "The first row's help")]), 420, 220)
    assert(find(drive(program), "tip:box") != ())
    // scrolled past it
    assert_eq(find(scroll_by(drive(program), "sc", 400.0), "tip:box"), ())
    // a row laid out below the region's end
    let second_program = kit_program((state) => column({ key: "c", width: "fill", height: "fill" }, [
        scroll("sc", column({ key: "rows", width: "fill" }, map(range(0, 30), (i) => kit_setting_row("r" + to_string(i), "Row " + to_string(i), kit_switch("r" + to_string(i) + ":c", false, "x", "Row")))),
               { height: 160, width: "fill" }),
        kit_tip("tip", "r25:l", "The twenty-sixth row's help")]), 420, 220)
    assert_eq(find(drive(second_program), "tip:box"), ())
}

test "a group holds the pointer while it is over a group inside it: a cell's row keeps the controls it shows on hover" {
    // a cell (on_hover) showing a glyph button (on_hover too) only while hovered
    let program = {
        init: (args) => ({ cell: false, said: [] }, []),
        update: (state, message) => {
            let tag = show(message.tag)
            let logged = map_set(state, "said", state.said + [tag + (if message.over == true => "+" else => "-")])
            if tag == "cell" => (map_set(logged, "cell", message.over == true), [])
            else if tag == "go" => (map_set(logged, "went", true), [])
            else => (logged, [])
        },
        view: (state) => window("w", { size: (420, 200) }, column({ key: "page", pad: 16, width: "fill", height: "fill", style: { bg: "bg" } }, [
            row({ key: "cell", width: "fill", height: 60, on_hover: msg("cell", "c"), pad: 8 }, [
                text("cell:t", "A cell", #{}), spacer(),
                if state.cell => kit_icon_button("cell:b", "eye", "go", "Show", { hover: "btn" }) else => ()]),
            row({ key: "else", width: "fill", height: 60 }, [text("else:t", "Elsewhere", #{})])]))
    }
    let over_cell = hover(drive(program), "cell:t")
    assert(model(over_cell).cell)
    let over_button = hover(over_cell, "cell:b")
    // still over the cell: its button stays, and a press lands on it
    assert(model(over_button).cell)
    assert(find(over_button, "cell:b") != ())
    assert_eq(model(over_button).said, ["cell+", "btn+"])
    let pressed = click(over_button, "cell:b")
    assert_eq(model(pressed).went, true)
    // off both: the button's leave first, then the cell's
    let elsewhere = hover(pressed, "else:t")
    assert_eq(skip(model(elsewhere).said, 3), ["btn-", "cell-"])
    assert(!model(elsewhere).cell)
}

test "a help tag keyed by its help sits under the node that said it (`anchor`)" {
    let (hint, _effects) = hint_over(hint_state(), "help:net", "No network", true, "rest", #{}, "row:net")
    assert_eq(hint_now(hint_rested(hint, "help:net")), ("row:net", "No network"))
    let (plain_hint, _plain_effects) = hint_over(hint_state(), "r1", "help", true, "rest")
    assert_eq(hint_now(hint_rested(plain_hint, "r1")), ("r1", "help"))
}

test "what is under a still pointer is found again after a frame moved things: the row now under it says so" {
    let program = {
        init: (args) => ({ top: true, over: () }, []),
        update: (state, message) => if show(message.tag) == "hov" => (map_set(state, "over", if message.over == true => message.arg else if state.over == message.arg => () else => state.over), []) else => (state, []),
        view: (state) => window("w", { size: (420, 240) }, column({ key: "page", width: "fill", height: "fill", style: { bg: "bg" } }, filter([
            if state.top => row({ key: "r0", width: "fill", height: 60, on_hover: msg("hov", "r0") }, [text("r0:t", "Zero", #{})]) else => (),
            row({ key: "r1", width: "fill", height: 60, on_hover: msg("hov", "r1") }, [text("r1:t", "One", #{})]),
            row({ key: "r2", width: "fill", height: 60, on_hover: msg("hov", "r2") }, [text("r2:t", "Two", #{})])], (x) => x != ())))
    }
    let over_one = hover(drive(program), "r1:t")
    assert_eq(model(over_one).over, "r1")
    // the row above taken away: Two moves up under the pointer, which never moved
    let moved_up = advance(set_model(over_one, map_set(model(over_one), "top", false)), 1)
    assert_eq(model(moved_up).over, "r2")
}

test "a help tag is never under the pointer: a press where it shows reaches what it covers" {
    let program = kit_program((state) => column({ key: "c", gap: 0, width: "fill" }, [
        row({ key: "top", height: 24 }, [kit_icon_button("b1", "eye", "one", "One")]),
        row({ key: "under", height: 24 }, [kit_button("b2", "Two, under the tag", "two")]),
        kit_tip("tip", "b1", "A help tag long enough to lie over the button under it")]), 420, 200)
    let session = drive(program)
    let tag = bounds(session, "tip:box")
    let button_box = bounds(session, "b2")
    assert(boxes_overlap(tag, button_box))
    // a press inside both
    let x = max(tag[0], button_box[0]) + 4.0
    let y = max(tag[1], button_box[1]) + 4.0
    let pressed = click_at(session, x, y)
    assert_eq(model(pressed).two, ())
    assert(map_has_key(model(pressed), "two"))
}

// A slider and a disabled one, the value kept by `kit_slider_value`.
let VOLUME_SLIDER = { min: 0, max: 100, step: 5, name: "Volume", width: 200 }
let GAIN_SLIDER = { min: 0.0, max: 1.0, step: 0.25, name: "Gain", width: 120, disabled: true }

fn slider_program() = {
    init: (args) => ({ vol: 40 }, []),
    update: (state, message) => if show(message.tag) == "vol" => {
        let value = kit_slider_value(message, state.vol, VOLUME_SLIDER)
        (if value == () => state else => map_set(state, "vol", value), [])
    } else => (state, []),
    view: (state) => window("w", { size: (420, 120) }, column({ key: "page", pad: 16, gap: 12, width: "fill", height: "fill", style: { bg: "bg" } }, [
        kit_setting_row("rv", "Volume", row({ key: "rv:c", gap: 8, align: "center" }, [kit_slider("vol", state.vol, "vol", VOLUME_SLIDER), kit_value("rv:v", to_string(state.vol), { width: 28 })])),
        kit_setting_row("rg", "Gain", kit_slider("gain", 0.5, "gain", GAIN_SLIDER))]))
}

test "a slider: the keys step it, a page, to its ends; a press and a drag move it on its step; disabled it is still" {
    let session = drive(slider_program())
    let pressed = click(session, "vol:track")
    assert_eq(focused(pressed), "vol")
    // the press at the track's middle: 50, on its step
    assert_eq(model(pressed).vol, 50)
    let stepped_up = pressed |> press("right") |> press("right")
    assert_eq(model(stepped_up).vol, 60)
    let stepped_back = stepped_up |> press("left") |> press("down")
    assert_eq(model(stepped_back).vol, 50)
    assert_eq(model(stepped_back |> press("pageup")).vol, 60)
    assert_eq(model(stepped_back |> press("pagedown")).vol, 40)
    assert_eq(model(stepped_back |> press("end")).vol, 100)
    assert_eq(model(stepped_back |> press("end") |> press("right")).vol, 100)
    assert_eq(model(stepped_back |> press("home") |> press("left")).vol, 0)
    // a drag: the knob follows the pointer while held, not after
    let track_box = bounds(stepped_back, "vol:track")
    let track_y = track_box[1] + 12.0
    let dragging = stepped_back |> pointer_at("down", track_box[0] + 8.0, track_y) |> pointer_at("move", track_box[0] + 8.0 + 46.0, track_y)
    assert_eq(model(dragging).vol, 25)
    let dragged_past = dragging |> pointer_at("move", track_box[0] + track_box[2] + 40.0, track_y) |> pointer_at("up", track_box[0] + track_box[2] + 40.0, track_y)
    assert_eq(model(dragged_past).vol, 100)
    let released_moved = dragged_past |> pointer_at("move", track_box[0] + 8.0, track_y)
    assert_eq(model(released_moved).vol, 100)
    // disabled: no focus, no press
    let disabled_pressed = click(released_moved, "gain:track")
    assert(focused(disabled_pressed) != "gain")
    snapshot_in_each_context((context) => drive_in_context(slider_program(), context), "slider")
}

test "a slider says it is a slider: its name, its value and range; VoiceOver steps it and sets it" {
    let session = drive(slider_program())
    let volume = a11y_of(session, "vol")
    assert_eq([volume.role, volume.name, volume.value, volume.range], ["Slider", "Volume", "40", (40.0, 0.0, 100.0)])
    assert(contains(volume.actions, "increment") && contains(volume.actions, "decrement") && contains(volume.actions, "focus"), volume.actions)
    let incremented = assist(session, "vol", "increment")
    assert_eq(model(incremented).vol, 45)
    let decremented = assist(incremented, "vol", "decrement") |> assist("vol", "decrement")
    assert_eq(model(decremented).vol, 35)
    let gain = a11y_of(session, "gain")
    assert_eq([gain.role, gain.disabled, contains(gain.actions, "increment")], ["Slider", true, false])
    assert_eq(gain.value, "0.50")
    // a value set by assistive output: on the step, inside the range
    let window_handle = gui_window(decremented)
    gui.input(window_handle, { kind: "a11y", key: "vol", action: "set_value", value: "72" })
    let set_by_assist = settle(decremented)
    assert_eq(model(set_by_assist).vol, 70)
}

test "a slider's value: on its step, inside its range, whole or a fraction" {
    let options = { min: 0.0, max: 1.0, step: 0.1 }
    let message_with = (arg) => { tag: "x", arg: arg }
    assert_eq(kit_slider_value(message_with("right"), 0.2, options), 0.3)
    assert_eq(kit_slider_value(message_with("pageup"), 0.95, options), 1.0)
    assert_eq(kit_slider_value(message_with("home"), 0.5, options), 0.0)
    assert_eq(kit_slider_value(message_with("tab"), 0.5, options), ())
    assert_eq(kit_slider_value(message_with({ action: "move", x: 50.0, w: 116.0 }), 0.5, options), ())
    assert_eq(kit_slider_value(message_with({ action: "down", x: 58.0, w: 116.0 }), 0.0, options), 0.5)
    assert_eq(kit_slider_value(message_with("0.44"), 0.0, options), 0.4)
    assert_eq(kit_slider_value(message_with("right"), 3, { min: 0, max: 10 }), 4)
    // continuous: a hundredth of the range a key
    assert_eq(kit_slider_value(message_with("right"), 0.5, { min: 0.0, max: 1.0, step: 0 }), 0.51)
}

test "the palette's chord column is as wide as the widest chord shown: a Mac's glyphs fit its least, Linux's words widen it" {
    assert_eq(kit_palette_chord_column_width([{ label: "Go to File", hint: "⌘P" }, { label: "New Window", hint: "⇧⌘N" }, { label: "No key" }]), 72)
    assert_eq(kit_palette_chord_column_width([]), 72)
    // 14 monospaced characters at 12 and the keycap's padding and border
    assert_eq(kit_palette_chord_column_width([{ label: "Quick Capture", hint: "Ctrl+Alt+Space" }, { label: "Save", hint: "Ctrl+S" }]), 115)
    let wide_entries = [{ label: "Quick Capture", hint: "Ctrl+Alt+Space", msg: "a" }, { label: "Save", hint: "Ctrl+S", msg: "b" }]
    let program = {
        init: (args) => ({ pal: palette_state() }, []),
        update: (state, message) => (map_set(state, "pal", palette_update(state.pal, message, wide_entries)[0]), []),
        view: (state) => window("w", { size: (720, 360) }, column({ key: "page", width: "fill", height: "fill", style: { bg: "surface" } }, [
            kit_palette("pal", state.pal, wide_entries, "pal", { placeholder: "Type a command" })]))
    }
    let session = drive(program)
    assert_eq((bounds(session, "pal:r0:hw")[2], bounds(session, "pal:r1:hw")[2]), (115.0, 115.0), "one column for every row")
    assert(bounds(session, "pal:r0:h")[2] <= 115.0, "the keycap fits its column: " + show(bounds(session, "pal:r0:h")))
}
