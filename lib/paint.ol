//! paint — a view laid out and drawn without a program or a loop: its
//! placements (`view_boxes`) and its picture (`paint_view`), in a theme
//! and at a size of the caller's choosing. A host showing another
//! program (an editor's live preview) reads where each of its nodes is
//! and draws it in any look, at any size, beside its own windows: no
//! session is driven, no event read (`gui.events()` is the host loop's),
//! so it is safe inside a running program — lib/test.ol's `render_view`
//! drives a headless session and is a test's.

use lib.layout { layout, layout_ctx, ring_frame }
use lib.diff { frame_patch_of }
use lib.theme { theme }
use lib.fonts { theme_fonts }
use lib.view { role_of, key_of }
use lib.debug { is_map_or_record }

// The page a window's content is laid out in (lib/engine.ol's `render_runtime_frame`
// makes the same): the window's background under it.
fn paint_root_node(node, bg) = { role: "group", key: "loom:root", props: { dir: "stack", style: { bg: bg } },
    children: [{ role: "region", key: "loom:page", props: { a11y_role: "group" },
                   children: [{ role: "group", key: "loom:body", props: { dir: "stack" }, children: [node] }] }] }

// The theme `options` asks for: `theme` (a whole token set) as it is, else
// `over` (a program's tokens: a signature theme) in the set `dark` and
// `contrast` ask for.
fn paint_theme_from_options(options) = options.theme ?? theme(options.over ?? #{}, { dark: options.dark == true, contrast: options.contrast == true })

// `node` laid out in `options.width × options.height` (logical pixels), as a
// window's content is: the frame (placements, problems).
fn paint_layout_frame(node, options) = {
    let tokens = paint_theme_from_options(options)
    let width = to_float(options.width ?? 640)
    let height = to_float(options.height ?? 480)
    let over = options.over
    if is_map_or_record(over) => { theme_fonts({ font_files: over.font_files, font_body: over.font_body, font_mono: over.font_mono }) }
    let frame = layout(paint_root_node(node, options.bg ?? tokens.bg), width, height, layout_ctx(tokens, #{}, #{}, options.scrolls ?? #{}))
    (ring_frame(frame, tokens.accent), tokens, width, height)
}

/// `node` (a window's content, not a window) drawn headless at
/// `options.width × options.height` logical pixels and `options.scale` (2.0), in
/// `options.theme` (a whole token set) or `options.over` (a program's tokens)
/// in the set `options.dark`/`options.contrast` ask for. Answers `#{ png,
/// width, height, problems }`, or `#{ error }` when the engine refused.
share fn paint_view(node, options = #{}) = {
    let (frame, tokens, width, height) = paint_layout_frame(node, options)
    let scale = to_float(options.scale ?? 2.0)
    let (patch, _ops) = frame_patch_of(#{}, frame)
    let window = gui.headless({ title: "", size: (to_int(width), to_int(height)), scale: scale })
    let applied = gui.apply(window, patch)
    let png = match applied { Ok(value) => gui.read(window, "pixels"), Err(error) => () }
    gui.close(window)
    match applied {
        Ok(value) => { png: png, width: width, height: height, problems: frame.problems ?? [] },
        Err(error) => { error: show(error) }
    }
}

/// Where each node of `node` is when laid out as `paint_view` lays it
/// out (the same options): `[#{ key, role, box: (x, y, w, h), text, name,
/// style, depth, parent }]`, in drawing order (a node after the one it is
/// in). `key` is the view's key (`()` for an unkeyed node), `gkey` the
/// layout's.
share fn view_boxes(node, options = #{}) = {
    let (frame, _tokens, _width, _height) = paint_layout_frame(node, options)
    let mut depth_by_key = #{}
    let mut boxes = []
    for placement in frame.nodes {
        let layout_key = placement.gkey
        if layout_key != "loom:root" && layout_key != "loom:page" && layout_key != "loom:body" => {
            let node_depth = (map_get(depth_by_key, show(placement.parent)) ?? -1) + 1
            depth_by_key = map_set(depth_by_key, layout_key, node_depth)
            let draw_op = placement.op ?? #{}
            boxes = boxes + [{ gkey: layout_key, key: key_of(placement.node), role: draw_op.role ?? role_of(placement.node), box: placement.abs, text: draw_op.text, name: draw_op.name,
                                style: draw_op.style, depth: node_depth, parent: placement.parent, path: placement.path }]
        }
    }
    boxes
}

/// `view_boxes` as text, a line a node indented by its depth: its role,
/// its key, its box (rounded), its text — what an agent reads of a view.
share fn boxes_text(boxes) = join(map(boxes, (placed) => {
    let (x, y, width, height) = placed.box
    let rounded = (v) => to_string(math.round(v))
    let said = placed.text ?? placed.name
    str.repeat("  ", placed.depth) + show(placed.role) + (if placed.key == () => "" else => " \"" + show(placed.key) + "\"") + " @" + rounded(x) + "," + rounded(y) + " " + rounded(width) + "×" + rounded(height)
        + (if said == () || show(said) == "" => "" else => " " + meta.lit(show(said)))
}), "\n")
