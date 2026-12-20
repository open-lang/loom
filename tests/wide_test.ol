//! Wide colour and the window material: the theme's P3 tokens (each set's
//! `wide`, keyed by its sRGB tokens, which stay the colours everywhere
//! else) and a docked side panel showing the desktop through it.
use lib.view { window, column, text }
use lib.panels { panels_state, panels_view }
use lib.test { drive, find }
use lib.theme { theme, token_color, TOKEN_SETS }
use lib.invariants { contrast, rgba }

// How a P3 colour starts as CSS text.
let P3_PREFIX = "color(display-p3 "

// The least contrast WCAG AA asks of text.
let AA_CONTRAST = 4.5

// `color(display-p3 r g b)` as its three numbers.
fn p3_components(color_text) = {
    let inner = str.substring(color_text, str.length(P3_PREFIX), str.length(color_text) - 1)
    map(str.split(inner, " "), (w) => to_float(w))
}

fn linear_channel(value) = if value <= 0.04045 => value / 12.92 else => math.pow((value + 0.055) / 1.055, 2.4)

// A P3 colour's relative luminance (P3's primaries, sRGB's curve).
fn p3_luminance(color_text) = {
    let channels = map(p3_components(color_text), (v) => linear_channel(v))
    0.2289746 * channels[0] + 0.6917385 * channels[1] + 0.0792869 * channels[2]
}

fn hex_luminance(hex) = {
    let channels = rgba(hex)
    let linear = (v) => linear_channel(to_float(v) / 255.0)
    0.2126 * linear(channels[0]) + 0.7152 * linear(channels[1]) + 0.0722 * linear(channels[2])
}

fn contrast_ratio(luminance_a, luminance_b) = (max(luminance_a, luminance_b) + 0.05) / (min(luminance_a, luminance_b) + 0.05)

test "each set's wide colours stand for its own sRGB tokens, as P3 colours of their lightness" {
    for (name, token_set) in entries(TOKEN_SETS) {
        let wide = token_set.wide
        assert(map_len(wide) > 0)
        let values = map(filter(entries(token_set), (kv) => typeof(kv[1]) == "String"), (kv) => kv[1])
        for (from, to) in entries(wide) {
            // the key is one of the set's tokens, plain sRGB hex (a token at
            // an opacity, "accent/14", is still its hex and so still wide)
            assert(str.starts_with(from, "#") && str.length(from) == 7)
            assert(contains(values, from))
            assert(str.starts_with(to, P3_PREFIX))
            let channels = p3_components(to)
            assert_eq(len(channels), 3)
            for v in channels { assert(v >= 0.0 && v <= 1.0) }
            // as light as its fallback, within a few hundredths of a stop
            assert(contrast_ratio(p3_luminance(to), hex_luminance(from)) < 1.08)
        }
    }
}

// The contrast of `foreground` on a wide colour holds AA and what its sRGB token
// had (within 2%).
fn holds_contrast(foreground, hex, wide_color) = {
    let ratio_before = contrast_ratio(hex_luminance(foreground), hex_luminance(hex))
    let ratio_wide = contrast_ratio(hex_luminance(foreground), p3_luminance(wide_color))
    ratio_wide >= AA_CONTRAST && ratio_wide >= ratio_before * 0.98
}

test "the text on a wide accent and the status colours keep the contrast their sRGB tokens promise" {
    for name in ["light", "dark", "contrast_light", "contrast_dark"] {
        let token_set = map_get(TOKEN_SETS, name)
        let wide_accent = map_get(token_set.wide, token_set.accent)
        if wide_accent != () => { assert(holds_contrast(token_set.on_accent, token_set.accent, wide_accent)) }
        for status in ["ok", "warn", "danger"] {
            let wide_status = map_get(token_set.wide, map_get(token_set, status))
            if wide_status != () => { assert(holds_contrast(token_set.bg, map_get(token_set, status), wide_status)) }
        }
    }
}

test "the theme carries its set's wide colours; a token the program overrides is drawn as given" {
    let light = theme(#{}, #{})
    assert_eq(light.wide, map_get(TOKEN_SETS, "light").wide)
    assert_eq(theme(#{}, { dark: true }).wide, map_get(TOKEN_SETS, "dark").wide)
    // the fallbacks stay hex: a token at an opacity is made from them
    assert_eq(token_color(light, "accent/14"), "#2563eb24")
    assert(map_get(light.wide, "#2563eb") != ())
    let own = theme({ accent: "#7c3aed" }, #{})
    assert_eq(own.accent, "#7c3aed")
    assert_eq(map_get(own.wide, own.accent), ())
}

fn side_panel_program(mode, material) = {
    init: (arguments) => ({ ps: panels_state({ nav: { side: "left", size: 200, mode: mode, open: true, material: material } }) }, []),
    update: (model, message) => (model, []),
    view: (model) => window("w", { size: (600, 320) },
        panels_view("shell", model.ps, column({ key: "main", width: "fill", height: "fill" }, [text("mt", "main")]),
                    { nav: column({ key: "navc", width: "fill", height: "fill" }, [text("nt", "Files")]) }))
}

fn side_panel_style(session) = find(session, "shell:nav").gop.style

test "a docked side panel with the window material shows the desktop where the engine can, its token the fallback" {
    let docked = side_panel_style(drive(side_panel_program("docked", "window")))
    assert_eq(docked.bg, map_get(TOKEN_SETS, "light").sidebar)
    assert_eq(docked.material, if gui.platform().window_material == true => "window" else => ())
    // sliding over the main view, or without the material: the token alone
    assert_eq(side_panel_style(drive(side_panel_program("overlay", "window"))).material, ())
    assert_eq(side_panel_style(drive(side_panel_program("docked", ()))).material, ())
}
