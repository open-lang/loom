//! panels — sliding panels around a main view: at the left, the bottom,
//! or the right; each slides in over the main view (`overlay`) or docks
//! beside it (`docked`), as the person last chose; Escape closes the
//! frontmost. The state is a value the program keeps (and saves: a
//! panel's side, size, mode and openness are what a window remembers).
//!
//!     let ps = panels_state(#{ "nav": #{ "side": "left", "size": 260 }, "problems": #{ "side": "bottom", "size": 200 } })
//!     panels_view("shell", ps, editor_node, #{ "nav": nav_node, "problems": problems_node })
//!     // while panels_moving(ps): every(16, "panels.tick") → panels_tick(ps, 16, reduce_motion)
//!
//! A panel slides over `PANEL_SLIDE_MS`; under Reduce Motion it is there at
//! once. Only an open (or closing) panel's content is laid out.

use lib.view { row, column, stack, separator, split, canvas }

/// How long a panel takes to slide in or out, ms.
share let PANEL_SLIDE_MS = 140

// The sides a panel can be at.
let SIDE_LEFT = "left"
let SIDE_BOTTOM = "bottom"
let SIDE_RIGHT = "right"
// A panel's modes: sliding over the main view, or beside it.
let MODE_OVERLAY = "overlay"
let MODE_DOCKED = "docked"
// A panel's size when its definition gives none, and the least and the
// most a resize leaves it.
let DEFAULT_PANEL_SIZE = 260
let LEAST_PANEL_SIZE = 120
let MOST_PANEL_SIZE = 900
// A panel's `at`: how far it has slid, from out of sight to all there.
let SLID_OUT = 0.0
let SLID_IN = 1.0
// What a docked panel's divider key holds before the panel's name
// (`shell:dock:nav`), and its length.
let DOCK_KEY_PART = ":dock:"
let DOCK_KEY_PART_LENGTH = 6
// An overlay's shadow is drawn this long, more than any window, and clipped.
let SHADOW_LENGTH = 4000

/// Panels from their definitions: name → `#{ side, size, mode, material }`
/// (`side` `"left"`, `"bottom"` or `"right"`; `mode` `"overlay"`, the
/// default, or `"docked"`; `material` `"window"`: a docked side panel
/// shows the desktop through it, as a Mac sidebar does — its content
/// should then leave its own background off). All start closed.
share fn panels_state(definitions) = {
    let mut panels = #{ "front": [] }
    for (name, definition) in entries(definitions) {
        let panel = { side: definition.side ?? SIDE_LEFT, size: definition.size ?? DEFAULT_PANEL_SIZE, mode: definition.mode ?? MODE_OVERLAY,
                       open: definition.open == true, at: if definition.open == true => SLID_IN else => SLID_OUT }
        panels = map_set(panels, name, if definition.material == () => panel else => map_set(panel, "material", definition.material))
    }
    panels
}

// The engine shows the desktop through a box (`material: "window"`).
let ENGINE_HAS_WINDOW_MATERIAL = gui.platform().window_material == true

fn panel_named(panels, name) = map_get(panels, name)

fn panels_with_panel(panels, name, panel) = map_set(panels, name, panel)

/// Whether panel `name` is open (sliding in counts).
share fn panel_is_open(panels, name) = {
    let panel = panel_named(panels, name)
    panel.open == true
}

/// Panel `name` opened and brought to the front; `instant` (Reduce
/// Motion) skips the slide.
share fn panel_open(panels, name, instant = false) = {
    let panel = panel_named(panels, name)
    if panel == () => panels else => {
        let front = filter(panels.front, (n) => n != name) + [name]
        panels_with_panel(panels, name, panel |> map_set("open", true) |> map_set("at", if instant => SLID_IN else => panel.at)) |> map_set("front", front)
    }
}

/// Panel `name` closed.
share fn panel_close(panels, name, instant = false) = {
    let panel = panel_named(panels, name)
    if panel == () => panels else => panels_with_panel(panels, name, panel |> map_set("open", false) |> map_set("at", if instant => SLID_OUT else => panel.at))
        |> map_set("front", filter(panels.front, (n) => n != name))
}

/// Panel `name` opened if closed, closed if open.
share fn panel_toggle(panels, name, instant = false) = if panel_is_open(panels, name) => panel_close(panels, name, instant) else => panel_open(panels, name, instant)

/// The frontmost open panel closed (Escape): `(state, its name)`, or the
/// state unchanged and `()` when none is open.
share fn panel_close_front(panels, instant = false) = {
    let open = filter(panels.front, (n) => panel_is_open(panels, n))
    if len(open) == 0 => (panels, ()) else => {
        let name = last(open)
        (panel_close(panels, name, instant), name)
    }
}

/// Panel `name` docked beside the main view, or sliding over it.
share fn panel_set_mode(panels, name, mode) = {
    let panel = panel_named(panels, name)
    if panel == () => panels else => panels_with_panel(panels, name, map_set(panel, "mode", if mode == MODE_DOCKED => MODE_DOCKED else => MODE_OVERLAY))
}

/// The panel's mode: `"overlay"` or `"docked"`.
share fn panel_mode(panels, name) = {
    let panel = panel_named(panels, name)
    panel.mode
}

/// Panel `name`'s size (its width, or its height at the bottom).
share fn panel_resize(panels, name, size) = {
    let panel = panel_named(panels, name)
    if panel == () => panels else => panels_with_panel(panels, name, map_set(panel, "size", clamp(size, LEAST_PANEL_SIZE, MOST_PANEL_SIZE)))
}

/// Whether a panel is still sliding (the program ticks while it is).
share fn panels_moving(panels) = {
    let mut moving = false
    for (name, panel) in entries(panels) {
        if name != "front" && panel.at != (if panel.open == true => SLID_IN else => SLID_OUT) => { moving = true }
    }
    moving
}

/// `milliseconds` of sliding done; `instant` (Reduce Motion) ends every slide.
share fn panels_tick(panels, milliseconds, instant = false) = {
    let step = to_float(milliseconds) / to_float(PANEL_SLIDE_MS)
    let mut ticked = panels
    for (name, panel) in entries(panels) {
        if name != "front" => {
            let target = if panel.open == true => SLID_IN else => SLID_OUT
            let at = panel.at
            let next = if instant => target else if at < target => min(target, at + step) else => max(target, at - step)
            if next != at => { ticked = map_set(ticked, name, map_set(panel, "at", next)) }
        }
    }
    ticked
}

/// What a window remembers of its panels: each one's side, size, mode,
/// and whether it is open (no slide in progress).
share fn panels_saved(panels) = {
    let mut remembered = #{}
    for (name, panel) in entries(panels) {
        if name != "front" => { remembered = map_set(remembered, name, { side: panel.side, size: panel.size, mode: panel.mode, open: panel.open }) }
    }
    remembered
}

/// Panels restored from what was saved, over their definitions (a panel
/// the program no longer has is dropped; one it added starts closed).
share fn panels_restored(definitions, saved) = {
    let base = panels_state(definitions)
    if saved == () => return base
    let mut panels = base
    for (name, definition) in entries(definitions) {
        let saved_panel = map_get(saved, name)
        if saved_panel != () => {
            let panel = map_get(base, name) |> map_set("size", saved_panel.size ?? (definition.size ?? DEFAULT_PANEL_SIZE)) |> map_set("mode", saved_panel.mode ?? MODE_OVERLAY)
                                            |> map_set("open", saved_panel.open == true) |> map_set("at", if saved_panel.open == true => SLID_IN else => SLID_OUT)
            panels = map_set(panels, name, panel)
            if saved_panel.open == true => { panels = map_set(panels, "front", panels.front + [name]) }
        }
    }
    panels
}

// The eased amount shown at `at` (0 .. 1).
fn eased_slide_amount(at) = 1.0 - (1.0 - at) * (1.0 - at)

// A panel's box: its content at the panel's size, sliding. A side
// panel is a sidebar (its own surface); one at the bottom the surface.
// `edge`: whether it draws its own dividing line (a resizable docked
// panel's line is its split's).
fn panel_box_node(key, name, panel, content, edge = true) = {
    let side = panel.side
    let size = to_float(panel.size) * eased_slide_amount(panel.at)
    let across = side == SIDE_BOTTOM
    // a docked side panel with the window material: the desktop through
    // it (the sidebar's token its opaque fallback: software, headless,
    // Reduce Transparency); sliding over the main view it is the token
    let see = ENGINE_HAS_WINDOW_MATERIAL && !across && panel.material == "window" && panel.mode == MODE_DOCKED
    let look = if see => { bg: "sidebar", clip: true, material: "window" } else => { bg: if across => "surface" else => "sidebar", clip: true }
    let body = column({ key: key + ":" + name, width: if across => "fill" else => size, height: if across => size else => "fill",
                         style: look, a11y_role: "region", name: panel.title ?? name }, [content])
    let line = separator({ key: key + ":" + name + ":edge" })
    if !edge => body
    else if side == SIDE_LEFT => row({ key: key + ":" + name + ":w", height: "fill" }, [body, line])
    else if side == SIDE_RIGHT => row({ key: key + ":" + name + ":w", height: "fill" }, [line, body])
    else => column({ key: key + ":" + name + ":w", width: "fill" }, [line, body])
}

// An overlay's shadow: a soft edge on the side it opens toward, so it
// reads as lying over the main view, not beside it.
fn panel_overlay_shadow(key, name, side) = {
    let shadow_width = 14
    let across = side == SIDE_BOTTOM
    let stops = if side == SIDE_LEFT => ["shadow", "transparent"] else => ["transparent", "shadow"]
    let rect = { op: "rect", x: 0, y: 0, w: if across => SHADOW_LENGTH else => shadow_width, h: if across => shadow_width else => SHADOW_LENGTH,
                  gradient: if side == SIDE_BOTTOM => ["transparent", "shadow"] else => stops }
    canvas(key + ":" + name + ":shadow", [if across => map_set(rect, "dir", "y") else => rect],
           { width: if across => "fill" else => shadow_width, height: if across => shadow_width else => "fill", decorative: true })
}

/// The main view with its panels: docked ones beside it, overlays over
/// it (with a shadow). `contents`: panel name → its content node (only
/// the open ones' are read). `options`: `on_resize`, a tag: a docked side
/// panel's edge can then be dragged (or moved by the keys) to resize it,
/// and the message is read by `panels_resized`; `main_min`, the least
/// height a docked bottom panel and the main view each keep (120; 0 lets
/// the panel fill the main view's place, as a maximized one does; a
/// header's height lets it fold to its header, as a minimized one does).
share fn panels_view(key, panels, main, contents, options = #{}) = {
    let shown = filter(sort(filter(map_keys(panels), (name) => name != "front")), (name) => map_get(panels, name).at > SLID_OUT || panel_is_open(panels, name))
    let docked = (side) => filter(shown, (name) => map_get(panels, name).mode == MODE_DOCKED && map_get(panels, name).side == side)
    let overlays = filter(shown, (name) => map_get(panels, name).mode != MODE_DOCKED)
    let on_resize = options.on_resize
    let boxed = (name) => panel_box_node(key, name, map_get(panels, name), map_get_or(contents, name, ()))
    let main_column = column({ key: key + ":main", width: "fill", height: "fill" }, [main])
    // a docked bottom panel: under a hairline that can be dragged (or moved
    // by the keys), its height the panel's size, when the program hears it
    // (while it slides it is a plain box: a split keeps a least size)
    let settled = len(filter(docked(SIDE_BOTTOM), (name) => map_get(panels, name).at < SLID_IN)) == 0
    let center = if on_resize == () || len(docked(SIDE_BOTTOM)) == 0 || !settled => column({ key: key + ":center", width: "fill", height: "fill" }, [main_column] + map(docked(SIDE_BOTTOM), boxed))
        else => fold(docked(SIDE_BOTTOM), main_column, (inner, name) => {
            let panel = map_get(panels, name)
            split(key + DOCK_KEY_PART + name, 0.5, on_resize, inner, panel_box_node(key, name, panel, map_get_or(contents, name, ()), false),
                  { dir: "column", size: to_float(panel.size) * eased_slide_amount(panel.at), fixed: "second", bar: 1, min: options.main_min ?? 120, min_second: 0,
                     width: "fill", height: "fill", name: "Resize the " + name + " panel" })
        })
    let base = if on_resize == () => row({ key: key + ":docked", width: "fill", height: "fill" }, map(docked(SIDE_LEFT), boxed) + [center] + map(docked(SIDE_RIGHT), boxed))
        else => {
            // each docked side panel a split with a hairline that can be dragged
            let rights = fold(reverse(docked(SIDE_RIGHT)), center, (inner, name) => {
                let panel = map_get(panels, name)
                split(key + DOCK_KEY_PART + name, 0.5, on_resize, inner, panel_box_node(key, name, panel, map_get_or(contents, name, ()), false),
                      { size: to_float(panel.size) * eased_slide_amount(panel.at), fixed: "second", bar: 1, min: 120, min_second: 0, width: "fill", height: "fill" })
            })
            fold(reverse(docked(SIDE_LEFT)), rights, (inner, name) => {
                let panel = map_get(panels, name)
                split(key + DOCK_KEY_PART + name, 0.5, on_resize, panel_box_node(key, name, panel, map_get_or(contents, name, ()), false), inner,
                      { size: to_float(panel.size) * eased_slide_amount(panel.at), bar: 1, min: 0, min_second: 240, width: "fill", height: "fill" })
            })
        }
    // each overlay a layer over the rest, at its own edge, frontmost last
    let order = filter(panels.front, (name) => contains(overlays, name)) + filter(overlays, (name) => !contains(panels.front, name))
    fold(order, base, (under, name) => {
        let side = map_get(panels, name).side
        let layer = if side == SIDE_LEFT => row({ key: key + ":lay:" + name, height: "fill" }, [boxed(name), panel_overlay_shadow(key, name, side)])
            else if side == SIDE_RIGHT => row({ key: key + ":lay:" + name, height: "fill" }, [panel_overlay_shadow(key, name, side), boxed(name)])
            else => column({ key: key + ":lay:" + name, width: "fill" }, [panel_overlay_shadow(key, name, side), boxed(name)])
        stack({ key: key + ":over:" + name, width: "fill", height: "fill", align: if side == SIDE_LEFT => "start" else => "end" }, [under, layer])
    })
}

/// The panels after a resize message from `panels_view`'s `on_resize`:
/// the panel its divider belongs to takes the size it was dragged to
/// (between 120 and 900 pixels); a double click on the divider (the
/// message's `arg` "reset") puts back the size `definitions` gives it (the
/// definitions `panels_state` took). A message for no panel changes
/// nothing.
share fn panels_resized(panels, message, definitions = #{}) = {
    let divider_key = show(message.key)
    let at = str.last_index_of(divider_key, DOCK_KEY_PART)
    if at == () || message.arg == () => panels else => {
        let name = str.substring(divider_key, at + DOCK_KEY_PART_LENGTH, str.length(divider_key))
        if message.arg == "reset" => {
            let definition = map_get(definitions, name)
            if definition.size == () => panels else => panel_resize(panels, name, definition.size)
        }
        else => panel_resize(panels, name, to_int(to_float(message.arg) + 0.5))
    }
}

/// The panel a resize message is for (its divider's), or `()`.
share fn panel_resized_name(message) = {
    let divider_key = show(message.key)
    let at = str.last_index_of(divider_key, DOCK_KEY_PART)
    if at == () => () else => str.substring(divider_key, at + DOCK_KEY_PART_LENGTH, str.length(divider_key))
}

test "panels open, come to the front, close by Escape frontmost first, and slide" {
    let ps = panels_state({ nav: { side: "left", size: 240 }, out: { side: "bottom", size: 180 } })
    let p1 = panel_open(panel_open(ps, "nav"), "out")
    assert(panel_is_open(p1, "nav") && panel_is_open(p1, "out"))
    assert(panels_moving(p1))
    let p2 = panels_tick(panels_tick(p1, 100), 100)
    assert(!panels_moving(p2))
    let (p3, closed) = panel_close_front(p2)
    assert_eq(closed, "out")
    let (p4, closed2) = panel_close_front(p3, true)
    assert_eq(closed2, "nav")
    assert(!panels_moving(panels_tick(p4, 0, true)))
    let saved = panels_saved(panel_set_mode(p2, "nav", "docked"))
    let back = panels_restored({ nav: { side: "left", size: 200 }, out: { side: "bottom" } }, saved)
    assert_eq(panel_mode(back, "nav"), "docked")
    assert(panel_is_open(back, "nav"))
    assert_eq(back.nav.size, 240)
}

test "a docked side panel is resized by its divider's message" {
    let ps = panel_set_mode(panel_open(panels_state({ nav: { side: "left", size: 240 } }), "nav", true), "nav", "docked")
    let v = panels_view("shell", ps, column({ key: "main" }, []), { nav: column({ key: "navc" }, []) }, { on_resize: "panels.resize" })
    assert_eq(v.role, "split")
    assert_eq(v.props.size, 240.0)
    let x = { tag: "panels.resize", arg: 301.6, result: (), error: (), key: "shell:dock:nav", source: "pointer" }
    assert_eq(panels_resized(ps, x).nav.size, 302)
    // too small a size keeps the least
    assert_eq(panels_resized(ps, map_set(x, "arg", 20.0)).nav.size, 120)
    // a double click puts the definition's size back
    let wide = panels_resized(ps, map_set(x, "arg", 400.0))
    assert_eq(panels_resized(wide, map_set(x, "arg", "reset"), { nav: { size: 240 } }).nav.size, 240)
}

test "a docked bottom panel is a column split whose divider resizes it" {
    let ps = panel_set_mode(panel_open(panels_state({ out: { side: "bottom", size: 200 } }), "out", true), "out", "docked")
    let v = panels_view("shell", ps, column({ key: "main" }, []), { out: column({ key: "outc" }, []) }, { on_resize: "panels.resize" })
    let sp = v
    assert_eq(sp.role, "split")
    assert_eq(sp.props.dir, "column")
    assert_eq(sp.props.size, 200.0)
    let x = { tag: "panels.resize", arg: 260.4, result: (), error: (), key: "shell:dock:out", source: "pointer" }
    assert_eq(panels_resized(ps, x).out.size, 260)
    assert_eq(panel_resized_name(x), "out")
}
