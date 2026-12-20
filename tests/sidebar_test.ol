//! The pieces of an application's sidebar and document chrome: a tree
//! with icons (its selection muted when the focus is elsewhere), a
//! segmented control, a tab bar, a split sized in pixels with a hairline
//! divider, and a window's title and edited mark.
use lib.view { window, column, row, text, tree_view, segmented, tab_bar, split, find_key }
use lib.icons { icon }
use lib.test { drive, click, press, model, find, find_role, text_of, bounds, drag, snapshot, set_context, gui_window, set_model, tree_text }

let ROOTS = [
    { id: "lib", label: "lib", branch: true, icon: "folder", icon_color: "accent", children: [
        { id: "lib/app.ol", label: "app.ol", icon: "doc.code" }, { id: "lib/view.ol", label: "view.ol", icon: "doc.code" }] },
    { id: "empty", label: "empty", branch: true, icon: "folder", icon_color: "accent" },
    { id: "README.md", label: "README.md", icon: "doc.text" }
]

fn sidebar_program() = {
    init: (args) => ({ open: { lib: true }, sel: "lib/app.ol", seg: 0, tab: "a", w: 220.0, focused: true, dirty: false }, []),
    update: (state, message) => match message.tag {
        "sel" => (map_set(state, "sel", message.arg), []),
        "toggle" => (map_set(state, "open", if map_get(state.open, message.arg) == true => map_remove(state.open, message.arg) else => map_set(state.open, message.arg, true)), []),
        "go" => (map_set(state, "went", message.arg), []),
        "seg" => (map_set(state, "seg", message.arg), []),
        "tab" => (map_set(state, "tab", message.arg), []),
        "close" => (map_set(state, "closed", message.arg), []),
        "size" => (map_set(state, "w", message.arg), []),
        _ => (state, [])
    },
    view: (state) => window("w", { size: (640, 360), title: state.tab + " — demo", edited: state.dirty },
        split("sp", 0.5, "size", column({ key: "side", gap: 6, pad: (8, 0, 0, 0), style: { bg: "sidebar" } }, [
                row({ key: "seg:w", pad: (0, 8, 0, 8) }, [segmented("seg", ["Files", "Symbols"], state.seg, "seg", { name: "Navigator", fill: true })]),
                tree_view("t", ROOTS, state.open, state.sel, "sel", "toggle",
                          { name: "Files", row_height: 24, on_activate: "go", focused: state.focused, style: { border_width: 0, bg: "sidebar" } })]),
            column({ key: "doc", width: "fill", height: "fill" }, [
                tab_bar("tabs", [{ id: "a", label: "app.ol", icon: "doc.code" }, { id: "b", label: "view.ol", dirty: true, icon: "doc.code" }],
                        state.tab, "tab", "close"),
                row({ key: "body", pad: 12, gap: 8, align: "center" }, [icon("ic", "warning", { color: "warn", label: "Warning" }), text("bt", "body")])]),
            { size: state.w, bar: 1, min: 0, width: "fill", height: "fill" }))
}

test "a tree's rows carry their icons; a folder with nothing in it is still a folder; Enter on a file activates it" {
    let session = drive(sidebar_program(), { size: (640, 360) })
    assert_eq(text_of(session, "t:1"), "app.ol")
    assert(find(session, "t:1:icon") != (), "icon")
    // `branch` without children: a disclosure, and it opens to nothing
    assert(find(session, "t:3:disc") != (), "disc")
    let activated = click(session, "t:1") |> press("enter")
    assert_eq(model(activated).went, "lib/app.ol")
    let folded = press(activated, "up") |> press("enter")
    assert(model(folded).open.lib != true, "closed")
    assert(str.contains(tree_text(folded), "TreeItem \"lib\" [selected]"))
}

// A workspace's sidebar: a header a project, its kind at the row's end
// and its status as badges before it.
let HEADERS = [
    { id: "@app", label: "app", strong: true, icon: "package", icon_color: "accent", detail: "app",
       badges: [{ icon: "xmark.circle", text: "2", color: "danger" }, { icon: "checkmark.circle", text: "14", color: "ok" }],
       children: [{ id: "main.ol", label: "main.ol", icon: "doc.code" }] },
    { id: "@lib", label: "a library with a long name that is cut", strong: true, icon: "package", detail: "library", branch: true }
]

fn headers_program() = {
    init: (args) => ({ open: #{ "@app": true } }, []),
    update: (state, message) => (state, []),
    view: (state) => window("w", { size: (300, 240), title: "headers" }, column({ key: "side", width: "fill", height: "fill", style: { bg: "sidebar" } }, [
        tree_view("h", HEADERS, state.open, (), "sel", "toggle", { name: "Projects", row_height: 24, style: { border_width: 0, bg: "sidebar" } })]))
}

test "a tree row may carry a quiet detail and badges at its end; its label is cut before them" {
    let session = drive(headers_program(), { size: (300, 240) })
    assert_eq(text_of(session, "h:0"), "app")
    // the detail at the end, the badges before it, right to left
    assert_eq(text_of(session, "h:0:end0"), "app")
    assert_eq(text_of(session, "h:0:end1"), "14")
    assert_eq(text_of(session, "h:0:end2"), "2")
    assert(find(session, "h:0:end2:i") != (), "a badge's mark")
    assert(bounds(session, "h:0:end2")[0] < bounds(session, "h:0:end1")[0] && bounds(session, "h:0:end1")[0] < bounds(session, "h:0:end0")[0])
    // the detail ends at the row's end whatever its length
    let first_detail = bounds(session, "h:0:end0")
    let second_detail = bounds(session, "h:2:end0")
    assert_eq(first_detail[0] + first_detail[2], second_detail[0] + second_detail[2])
    snapshot(session, "sidebar_headers")
    snapshot(set_context(session, { dark: true }), "sidebar_headers_dark")
}

test "a segmented control is a tab list; choosing a segment sends its index" {
    let session = drive(sidebar_program(), { size: (640, 360) })
    assert(find_role(session, "tablist", "Navigator") != ())
    let chosen = click(session, "seg:seg:1")
    assert_eq(model(chosen).seg, 1)
    let moved_left = press(chosen, "left")
    assert_eq(model(moved_left).seg, 0)
}

test "a tab bar chooses a document, closes one by its button, and shows a dot for edits" {
    let session = drive(sidebar_program(), { size: (640, 360) })
    let switched = click(session, "tabs:t:b")
    assert_eq(model(switched).tab, "b")
    assert_eq(text_of(switched, "tabs:t:b:x"), "●")
    assert_eq(text_of(switched, "tabs:t:a:x"), "×")
    let closed = click(switched, "tabs:t:a:x")
    assert_eq(model(closed).closed, "a")
    // the window's title follows the document
    assert_eq(gui.read(gui_window(switched), "title"), "b — demo")
}

test "a split sized in pixels: a hairline, dragged to a width, the keys move it" {
    let session = drive(sidebar_program(), { size: (640, 360) })
    assert_eq(bounds(session, "side")[2], 220.0)
    assert_eq(bounds(session, "sp:line")[2], 1.0)
    let dragged = drag(session, "sp:divider", (300.0, 200.0))
    let side_width = model(dragged).w
    assert(side_width > 295.0 && side_width < 305.0)
    assert(bounds(dragged, "doc")[0] > 295.0)
}

test "the sidebar, light and dark, its selection quiet when the focus is elsewhere" {
    let session = drive(sidebar_program(), { size: (640, 360) })
    snapshot(session, "sidebar")
    snapshot(set_context(session, { dark: true }), "sidebar_dark")
    // (a fresh window: a headless one keeps what the dark frame drew)
    let unfocused_session = drive(sidebar_program(), { size: (640, 360) })
    snapshot(set_model(unfocused_session, map_set(model(unfocused_session), "focused", false)), "sidebar_unfocused")
}
