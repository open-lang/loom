//! theme — tokens, and each role's look as the engine's styles.
//!
//! Views name tokens (`"accent"`, `"muted"`), never raw colours, unless a
//! program says otherwise in a node's `style`. The default theme aims at
//! a carefully made commercial application: flat surfaces, hairline
//! borders, one accent, restrained radii, no decorative stripes.
//!
//! Each token is defined for four sets (SPEC §11, §13): light, dark, and
//! high contrast in each. The system's settings pick the set; a program
//! never branches on them. A program's `theme` overrides tokens in every
//! set, or in one when keyed by its name: `#{ "accent": "#7c3aed", "dark":
//! #{ "accent": "#a78bfa" } }`.
//!
//! Tokens are sRGB (`#rrggbb`: what every computation over them reads).
//! A set's `wide` says which of its colours are drawn past sRGB on a wide
//! screen (Display P3): the accent and its pressed looks, the ring, the
//! link and the status colours, each a P3 colour of the same hue and
//! lightness, more saturated, keyed by its sRGB token — which stays the
//! colour everywhere else (software, snapshots, a screen that is not wide,
//! the engine without `wide_color`). A token the program overrides is no
//! longer its set's colour, so it is drawn as given; a program can give a
//! `wide` of its own.

use lib.debug { is_map_or_record }

/// The light theme's tokens.
share let LIGHT = {
    bg: "#ffffff", surface: "#fafafa", raised: "#ffffff",
    fg: "#18181b", muted: "#71717a", subtle: "#a1a1aa",
    border: "#d4d4d8", hairline: "#e4e4e7",
    accent: "#2563eb", accent_hover: "#1d4ed8", accent_pressed: "#1e40af", on_accent: "#ffffff", link: "#2563eb",
    hover: "#f4f4f5", pressed: "#e4e4e7", selection: "#eff6ff", on_selection: "#1e3a8a",
    ok: "#15803d", warn: "#b45309", danger: "#b91c1c",
    syn_keyword: "#7c3aed", syn_function: "#1d4ed8", syn_type: "#0f766e", syn_string: "#15803d", syn_number: "#c2410c",
    syn_comment: "#6a6a73", syn_comment_code: "#4a4a52", syn_namespace: "#0e7490", syn_property: "#3f3f46", syn_operator: "#52525b", syn_constant: "#c2410c",
    code_line: "#f6f6f7", code_bracket: "#dcdce1", code_highlight: "#e8edfb", code_find: "#fdf0a6", code_find_current: "#fbcf7a",
    sidebar: "#f5f5f6", row_hover: "#ebebee", sel_row: "#d9e4fb", on_sel_row: "#18181b", sel_row_inactive: "#e3e3e7",
    segment: "#e6e6e9", segment_edge: "#00000000", segment_on: "#ffffff", ring: "#2563eb", shadow: "#00000024", scrim: "#00000014",
    radius: 6, corner: "continuous", body: 14, small: 12, contrast: false,
    wide: #{ "#2563eb": "color(display-p3 0.171 0.357 0.955)", "#1d4ed8": "color(display-p3 0.105 0.236 0.926)", "#1e40af": "color(display-p3 0.093 0.166 0.789)", "#15803d": "color(display-p3 0.140 0.512 0.215)", "#b45309": "color(display-p3 0.676 0.332 0.073)", "#b91c1c": "color(display-p3 0.696 0.107 0.099)" }
}

/// The dark theme's tokens.
share let DARK = {
    bg: "#111113", surface: "#161618", raised: "#1c1c1f",
    fg: "#ededef", muted: "#a1a1aa", subtle: "#71717a",
    border: "#3f3f46", hairline: "#2a2a2e",
    accent: "#2563eb", accent_hover: "#1d4ed8", accent_pressed: "#1e40af", on_accent: "#ffffff", link: "#60a5fa",
    hover: "#26262a", pressed: "#303036", selection: "#1e3a8a", on_selection: "#dbeafe",
    ok: "#4ade80", warn: "#fbbf24", danger: "#f87171",
    syn_keyword: "#c4a2fb", syn_function: "#7cb4fa", syn_type: "#5eead4", syn_string: "#8fdfa5", syn_number: "#fdba74",
    syn_comment: "#8b8b94", syn_comment_code: "#b9b9c2", syn_namespace: "#67d4e8", syn_property: "#d4d4d8", syn_operator: "#a1a1aa", syn_constant: "#fdba74",
    code_line: "#18181b", code_bracket: "#38383e", code_highlight: "#232842", code_find: "#33280f", code_find_current: "#4d3613",
    sidebar: "#18181b", row_hover: "#232327", sel_row: "#1f3460", on_sel_row: "#f4f4f5", sel_row_inactive: "#2b2b30",
    segment: "#242428", segment_edge: "#00000000", segment_on: "#3b3b41", ring: "#3b82f6", shadow: "#00000066", scrim: "#00000033",
    radius: 6, corner: "continuous", body: 14, small: 12, contrast: false,
    wide: #{ "#2563eb": "color(display-p3 0.171 0.357 0.955)", "#1d4ed8": "color(display-p3 0.105 0.236 0.926)", "#1e40af": "color(display-p3 0.093 0.166 0.789)", "#3b82f6": "color(display-p3 0.277 0.495 0.974)", "#60a5fa": "color(display-p3 0.420 0.638 0.982)", "#4ade80": "color(display-p3 0.299 0.894 0.448)", "#fbbf24": "color(display-p3 0.967 0.752 0.179)", "#f87171": "color(display-p3 0.963 0.418 0.414)" }
}

/// High contrast on a light system: black on white, a border on every
/// control, the accent deepened.
share let CONTRAST_LIGHT = {
    bg: "#ffffff", surface: "#ffffff", raised: "#ffffff",
    fg: "#000000", muted: "#3f3f46", subtle: "#52525b",
    border: "#000000", hairline: "#000000",
    accent: "#1d4ed8", accent_hover: "#1e40af", accent_pressed: "#1e3a8a", on_accent: "#ffffff", link: "#1d4ed8",
    hover: "#e4e4e7", pressed: "#d4d4d8", selection: "#1d4ed8", on_selection: "#ffffff",
    ok: "#166534", warn: "#92400e", danger: "#991b1b",
    syn_keyword: "#5b21b6", syn_function: "#1e3a8a", syn_type: "#134e4a", syn_string: "#14532d", syn_number: "#7c2d12",
    syn_comment: "#3f3f46", syn_comment_code: "#18181b", syn_namespace: "#164e63", syn_property: "#000000", syn_operator: "#000000", syn_constant: "#7c2d12",
    code_line: "#eeeeee", code_bracket: "#d4d4d8", code_highlight: "#dbe4ff", code_find: "#fde047", code_find_current: "#fca863",
    sidebar: "#ffffff", row_hover: "#e4e4e7", sel_row: "#1d4ed8", on_sel_row: "#ffffff", sel_row_inactive: "#d4d4d8",
    segment: "#ffffff", segment_edge: "#000000", segment_on: "#000000", ring: "#1d4ed8", shadow: "#00000040", scrim: "#00000026",
    radius: 6, corner: "continuous", body: 14, small: 12, contrast: true,
    wide: #{ "#1d4ed8": "color(display-p3 0.105 0.236 0.926)", "#1e40af": "color(display-p3 0.093 0.166 0.789)", "#1e3a8a": "color(display-p3 0.080 0.153 0.660)", "#166534": "color(display-p3 0.110 0.406 0.182)", "#92400e": "color(display-p3 0.552 0.253 0.059)", "#991b1b": "color(display-p3 0.581 0.091 0.089)" }
}

/// High contrast on a dark system: white on black.
share let CONTRAST_DARK = {
    bg: "#000000", surface: "#000000", raised: "#000000",
    fg: "#ffffff", muted: "#d4d4d8", subtle: "#a1a1aa",
    border: "#ffffff", hairline: "#ffffff",
    accent: "#60a5fa", accent_hover: "#93c5fd", accent_pressed: "#bfdbfe", on_accent: "#000000", link: "#93c5fd",
    hover: "#27272a", pressed: "#3f3f46", selection: "#60a5fa", on_selection: "#000000",
    ok: "#86efac", warn: "#fde68a", danger: "#fca5a5",
    syn_keyword: "#e9d5ff", syn_function: "#bfdbfe", syn_type: "#99f6e4", syn_string: "#bbf7d0", syn_number: "#fed7aa",
    syn_comment: "#d4d4d8", syn_comment_code: "#f4f4f5", syn_namespace: "#a5f3fc", syn_property: "#ffffff", syn_operator: "#ffffff", syn_constant: "#fed7aa",
    code_line: "#1a1a1a", code_bracket: "#52525b", code_highlight: "#1e2a4a", code_find: "#713f12", code_find_current: "#9a3412",
    sidebar: "#000000", row_hover: "#27272a", sel_row: "#60a5fa", on_sel_row: "#000000", sel_row_inactive: "#3f3f46",
    segment: "#000000", segment_edge: "#ffffff", segment_on: "#ffffff", ring: "#60a5fa", shadow: "#00000080", scrim: "#00000040",
    radius: 6, corner: "continuous", body: 14, small: 12, contrast: true,
    wide: #{ "#60a5fa": "color(display-p3 0.420 0.638 0.982)", "#86efac": "color(display-p3 0.467 0.972 0.613)", "#fde68a": "color(display-p3 0.991 0.904 0.522)", "#fca5a5": "color(display-p3 0.976 0.639 0.633)" }
}

/// The token sets by name.
share let TOKEN_SETS = { light: LIGHT, dark: DARK, contrast_light: CONTRAST_LIGHT, contrast_dark: CONTRAST_DARK }

/// The set the system's settings ask for: `context` is `#{ dark, contrast }`.
share fn token_set_name(context) = (if context.contrast == true => "contrast_" else => "") + (if context.dark == true => "dark" else => "light")

/// The theme a program runs with in context `context`: the set's tokens,
/// then the program's overrides for every set, then those for this one.
///
/// `"accent": "system"` follows the accent colour the person chose
/// (`context.accent`): the accent and the tokens made from it (hover,
/// pressed, the text on it, the selection) are derived so they hold the
/// contrast the set promises — white text on the accent at 4.5:1, the
/// accent 3:1 against the background (a focus ring, a border); in high
/// contrast 7:1. Where the system says no accent the set's own stands.
/// Tokens the program names itself stay its own.
///
/// `context.reduce_transparency` is the theme's `solid`: what Loom draws
/// translucent (a dragged item's picture, a dialog's backdrop) is drawn
/// opaque or near it.
share fn theme(overrides = #{}, context = #{}) = {
    let name = token_set_name(context)
    let given_overrides = overrides ?? #{}
    let flat = fold(entries(given_overrides), #{}, (for_every_set, name_and_value) => if map_has_key(TOKEN_SETS, name_and_value[0]) => for_every_set else => map_set(for_every_set, name_and_value[0], name_and_value[1]))
    let own_or_unit = map_get_or(given_overrides, name, #{})
    let own = own_or_unit ?? #{}
    let mine = map_merge(flat, own)
    let base = map_get(TOKEN_SETS, name)
    let solid = context.reduce_transparency == true
    let tokens = if mine.accent != "system" => map_merge(base, mine) else => {
        let system_accent = context.accent
        let derived = if typeof(system_accent) == "String" && hex_color_to_rgb(system_accent) != () => accent_tokens_from_color(hex_color_to_rgb(system_accent), name) else => #{}
        map_merge(map_merge(base, derived), map_remove(mine, "accent"))
    }
    map_set(tokens, "solid", solid)
}

// ── the system's accent ──────────────────────────────────────────────

let HEX_DIGITS = "0123456789abcdef"
let HEX_BASE = 16
// The length of `"#rrggbb"`.
let HEX_COLOR_LENGTH = 7
// A colour channel's greatest value.
let CHANNEL_MAX = 255.0
let BLACK_RGB = [0, 0, 0]
let WHITE_RGB = [255, 255, 255]
// The dark set's `bg` and `sidebar` as `[r, g, b]`.
let DARK_BG_RGB = [17, 17, 19]
let DARK_SIDEBAR_RGB = [24, 24, 27]
// The halvings `rgb_within_luminance` makes to find its mix.
let LUMINANCE_SEARCH_STEPS = 18
// Token sets by name, as `token_set_name` spells them.
let DARK_SET = "dark"
let CONTRAST_LIGHT_SET = "contrast_light"
let CONTRAST_DARK_SET = "contrast_dark"
// The system accent's luminance by set (`accent_tokens_from_color`):
// at most 0.175 holds white text on it at 4.5:1, at least 0.13 holds it
// 3:1 from the dark background; high contrast holds white on it at 7:1
// (light) or black on it at 9:1 (dark).
let ACCENT_LUMINANCE_MAX = 0.175
let ACCENT_LUMINANCE_MIN_DARK = 0.13
let ACCENT_LUMINANCE_MAX_CONTRAST_LIGHT = 0.095
let ACCENT_LUMINANCE_MIN_CONTRAST_DARK = 0.40

fn hex_pair_value_at(hex_text, index) = str.index_of(HEX_DIGITS, str.char_at(hex_text, index)) * HEX_BASE + str.index_of(HEX_DIGITS, str.char_at(hex_text, index + 1))

// `"#rrggbb"` as `[r, g, b]`, or `()`.
fn hex_color_to_rgb(color) = {
    let lowered = str.to_lower(color)
    if str.length(lowered) != HEX_COLOR_LENGTH || !str.starts_with(lowered, "#") => () else => [hex_pair_value_at(lowered, 1), hex_pair_value_at(lowered, 3), hex_pair_value_at(lowered, 5)]
}

fn rgb_to_hex_color(rgb) = {
    let hex_pair = (channel) => {
        let rounded = to_int(clamp(to_float(channel), 0.0, CHANNEL_MAX) + 0.5)
        str.substring(HEX_DIGITS, rounded / HEX_BASE, rounded / HEX_BASE + 1) + str.substring(HEX_DIGITS, rounded % HEX_BASE, rounded % HEX_BASE + 1)
    }
    "#" + hex_pair(rgb[0]) + hex_pair(rgb[1]) + hex_pair(rgb[2])
}

fn rgb_channel_to_linear(channel) = {
    let scaled = to_float(channel) / CHANNEL_MAX
    if scaled <= 0.03928 => scaled / 12.92 else => math.pow((scaled + 0.055) / 1.055, 2.4)
}

// WCAG's relative luminance.
fn rgb_relative_luminance(rgb) = 0.2126 * rgb_channel_to_linear(rgb[0]) + 0.7152 * rgb_channel_to_linear(rgb[1]) + 0.0722 * rgb_channel_to_linear(rgb[2])

// `from_rgb` mixed with `to_rgb`, `amount` of the way to `to_rgb`.
fn mix_rgb(from_rgb, to_rgb, amount) = [from_rgb[0] + (to_rgb[0] - from_rgb[0]) * amount, from_rgb[1] + (to_rgb[1] - from_rgb[1]) * amount, from_rgb[2] + (to_rgb[2] - from_rgb[2]) * amount]

// `rgb` darkened (toward black) or lightened (toward white) the least that
// brings its luminance into `lowest .. highest`: by halving the mix, so the hue
// stays.
fn rgb_within_luminance(rgb, lowest, highest) = {
    let luminance = rgb_relative_luminance(rgb)
    if luminance >= lowest && luminance <= highest => rgb else => {
        let toward = if luminance > highest => BLACK_RGB else => WHITE_RGB
        let want = if luminance > highest => highest else => lowest
        let mut low_amount = 0.0
        let mut high_amount = 1.0
        for i in range(0, LUMINANCE_SEARCH_STEPS) {
            let amount = (low_amount + high_amount) / 2.0
            let mixed_luminance = rgb_relative_luminance(mix_rgb(rgb, toward, amount))
            let past = if luminance > highest => mixed_luminance < want else => mixed_luminance > want
            if past => { high_amount = amount } else => { low_amount = amount }
        }
        mix_rgb(rgb, toward, high_amount)
    }
}

/// The accent's tokens in set `name` from the colour `color` (`[r, g, b]`):
/// white text on it at 4.5:1 (light and dark: luminance at most 0.175),
/// itself 3:1 from the background (dark: at least 0.13); in high
/// contrast white on it at 7:1 (light) or black on it at 9:1 (dark).
share fn accent_tokens_from_color(color, name) = {
    let dark = name == DARK_SET || name == CONTRAST_DARK_SET
    let high_contrast = name == CONTRAST_LIGHT_SET || name == CONTRAST_DARK_SET
    let accent = if name == CONTRAST_LIGHT_SET => rgb_within_luminance(color, 0.0, ACCENT_LUMINANCE_MAX_CONTRAST_LIGHT) else if name == CONTRAST_DARK_SET => rgb_within_luminance(color, ACCENT_LUMINANCE_MIN_CONTRAST_DARK, 1.0)
        else if dark => rgb_within_luminance(color, ACCENT_LUMINANCE_MIN_DARK, ACCENT_LUMINANCE_MAX) else => rgb_within_luminance(color, 0.0, ACCENT_LUMINANCE_MAX)
    let deeper = (amount) => mix_rgb(accent, BLACK_RGB, amount)
    let paler = (amount) => mix_rgb(accent, WHITE_RGB, amount)
    let hover = if name == CONTRAST_DARK_SET => paler(0.25) else => deeper(0.15)
    let pressed = if name == CONTRAST_DARK_SET => paler(0.45) else => deeper(0.3)
    let selection = if high_contrast => accent else if dark => mix_rgb(DARK_BG_RGB, accent, 0.45) else => mix_rgb(WHITE_RGB, accent, 0.08)
    let on_selection = if name == CONTRAST_DARK_SET => BLACK_RGB else if high_contrast => WHITE_RGB else if dark => mix_rgb(WHITE_RGB, accent, 0.12) else => rgb_within_luminance(accent, 0.0, 0.05)
    // a sidebar's selected row: the accent, quietly (the text stays the
    // text's colour); in high contrast the accent itself
    let row = if high_contrast => accent else if dark => mix_rgb(DARK_SIDEBAR_RGB, accent, 0.36) else => mix_rgb(WHITE_RGB, accent, 0.17)
    // the focus ring where a control sits on a well (a segmented
    // control's): the accent, lifted in a dark set to hold 3:1 on it
    let ring = if name == DARK_SET => paler(0.18) else => accent
    let base = { accent: rgb_to_hex_color(accent), accent_hover: rgb_to_hex_color(hover), accent_pressed: rgb_to_hex_color(pressed), ring: rgb_to_hex_color(ring),
       sel_row: rgb_to_hex_color(row), on_sel_row: if name == CONTRAST_DARK_SET => "#000000" else if high_contrast => "#ffffff" else if dark => "#f4f4f5" else => "#18181b",
       on_accent: if name == CONTRAST_DARK_SET => "#000000" else => "#ffffff",
       selection: rgb_to_hex_color(selection), on_selection: rgb_to_hex_color(on_selection) }
    // a segmented control's chosen segment in high contrast is the text's
    // colour, the well's edge drawn: never a second accent beside the one
    // action that matters
    base
}

/// A colour by token name, a token at an opacity (`"accent/14"`: 14%),
/// or the value itself when it is neither.
share fn token_color(tokens, value) = {
    if typeof(value) != "String" => value
    else => {
        let color = map_get(tokens, value)
        color ?? token_color_with_opacity(tokens, value)
    }
}

// `"token/NN"` as `#rrggbbaa` (the token's colour at NN%), else `value`.
fn token_color_with_opacity(tokens, value) = {
    let slash = str.index_of(value, "/")
    if slash == () || str.starts_with(value, "#") => return value
    let base = map_get(tokens, str.substring(value, 0, slash))
    let percent = match str.parse_int(str.substring(value, slash + 1, str.length(value))) { Ok(parsed) => parsed, Err(parse_error) => () }
    if typeof(base) != "String" || percent == () || str.length(base) != HEX_COLOR_LENGTH => value
    else => {
        let alpha = to_int(clamp(to_float(percent), 0.0, 100.0) * CHANNEL_MAX / 100.0 + 0.5)
        base + str.substring(HEX_DIGITS, alpha / HEX_BASE, alpha / HEX_BASE + 1) + str.substring(HEX_DIGITS, alpha % HEX_BASE, alpha % HEX_BASE + 1)
    }
}

// The props of a text-bearing node that are its font's style as they stand.
let FONT_PROPS = ["size", "weight", "font", "italic", "line_height"]
// A styled run of a text: `(start, end, look)`.
let SPAN_START = 0
let SPAN_END = 1
let SPAN_LOOK = 2

/// Font sizes of heading levels 1 to 4.
share fn heading_size(level) = if level == 1 => 22 else if level == 2 => 18 else if level == 3 => 16 else => 14

/// The engine style of a text-bearing node's font, from its props.
share fn font_style(tokens, node_props, role) = {
    let level = node_props.level
    let base = if role == "heading" => { size: heading_size(level), weight: 650, color: tokens.fg }
        else => { size: tokens.body, color: tokens.fg }
    let mut font_look = base
    if node_props.muted == true => { font_look = map_set(font_look, "color", tokens.muted) }
    for prop_name in FONT_PROPS {
        let value = map_get(node_props, prop_name)
        if value != () => { font_look = map_set(font_look, prop_name, value) }
    }
    if node_props.color != () => { font_look = map_set(font_look, "color", token_color(tokens, node_props.color)) }
    // a text's styled runs (`(start, end, look)`, characters): the looks' tokens resolved
    if node_props.spans != () => { font_look = map_set(font_look, "spans", map(node_props.spans, (span) => (span[SPAN_START], span[SPAN_END], look_with_style(tokens, #{}, span[SPAN_LOOK])))) }
    if node_props.wrap == true => { font_look = map_set(font_look, "wrap", true) }
    if node_props.truncate == true => { font_look = map_set(font_look, "truncate", true) }
    if node_props.align != () && role != "group" => { font_look = map_set(font_look, "align", node_props.align) }
    font_look
}

/// A program's `style` over a look, tokens resolved.
share fn look_with_style(tokens, look, style) = {
    if style == () => return look
    let mut styled = look
    for (name, value) in entries(style) {
        let resolved = if is_map_or_record(value) => look_with_style(tokens, #{}, value) else => token_color(tokens, value)
        styled = map_set(styled, name, resolved)
    }
    styled
}

/// The look of a button: primary (the accent) or not.
share fn button_look(tokens, primary, disabled) = {
    if disabled => { bg: tokens.hover, color: tokens.subtle, border: tokens.hairline, border_width: 1,
                      radius: tokens.radius, align: "center", valign: "center", size: tokens.body, weight: 500 }
    else if primary => map_merge({ bg: tokens.accent, color: tokens.on_accent, radius: tokens.radius,
                          align: "center", valign: "center", size: tokens.body, weight: 600,
                          hover: { bg: tokens.accent_hover }, pressed: { bg: tokens.accent_pressed } },
                          // high contrast: a border on every control, the filled ones too
                          if tokens.contrast == true => { border: tokens.fg, border_width: 1 } else => #{})
    else => { bg: tokens.raised, color: tokens.fg, border: tokens.border, border_width: 1,
               radius: tokens.radius, align: "center", valign: "center", size: tokens.body, weight: 500,
               hover: { bg: tokens.hover }, pressed: { bg: tokens.pressed } }
}

/// The look of a text field.
share fn field_look(tokens, multiline, disabled) = {
    bg: if disabled => tokens.surface else => tokens.raised,
    border: tokens.border, border_width: 1, radius: tokens.radius,
    pad: if multiline => (8, 10, 8, 10) else => (0, 10, 0, 10),
    size: tokens.body, color: if disabled => tokens.muted else => tokens.fg,
    caret: tokens.fg, placeholder_color: tokens.muted,
    focus: { border: tokens.accent }, focus_ring: false
}

/// The look of a list, and of its rows.
share fn list_look(tokens) = { bg: tokens.raised, border: tokens.border, border_width: 1, radius: tokens.radius, clip: true }

share fn row_look(tokens, selected) = {
    bg: if selected => tokens.selection else => tokens.raised,
    color: if selected => tokens.on_selection else => tokens.fg,
    size: tokens.body, valign: "center", pad: (0, 12, 0, 12),
    hover: { bg: if selected => tokens.selection else => tokens.hover }
}

/// The look of a checkbox's square, ticked or not.
share fn check_look(tokens, checked, disabled) = {
    bg: if checked && !disabled => tokens.accent else => tokens.raised,
    border: if checked && !disabled => tokens.accent else => tokens.border, border_width: 1,
    radius: 4, color: tokens.on_accent, size: 12, weight: 700, align: "center", valign: "center"
}

/// The look of a switch's track, on or off: on, the accent; off, the
/// segmented control's well with the control's border.
share fn switch_look(tokens, on, disabled) = {
    let high_contrast = tokens.contrast == true
    if on && !disabled => { bg: tokens.accent, border: map_get(tokens, if high_contrast => "fg" else => "accent"), border_width: 1, radius: 9 }
    else => { bg: map_get(tokens, if high_contrast => "bg" else => "segment"), border: map_get(tokens, if high_contrast => "fg" else => "border"), border_width: 1, radius: 9 }
}

/// The look of a switch's knob.
share fn knob_look(tokens, on, disabled) = {
    let high_contrast = tokens.contrast == true
    if on && !disabled => { bg: tokens.on_accent, radius: 7 }
    else => { bg: map_get(tokens, if high_contrast => "fg" else if disabled => "hairline" else => "subtle"), radius: 7 }
}

test "a style's colour may be a token at an opacity" {
    let t = { accent: "#2563eb", fg: "#000000" }
    assert_eq(token_color(t, "accent/14"), "#2563eb24")
    assert_eq(token_color(t, "accent"), "#2563eb")
    assert_eq(token_color(t, "nope/14"), "nope/14")
    assert_eq(look_with_style(t, #{}, { bg: "fg/50", hover: { bg: "accent/100" } }), { bg: "#00000080", hover: { bg: "#2563ebff" } })
}
