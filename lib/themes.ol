//! themes — olang's signature themes: whole looks with their own type.
//!
//! Each is a program's `theme` (lib/theme.ol's overrides): its tokens for
//! the light set and the dark set, its radius, its faces for the
//! interface and for code (`font_body`, `font_mono`: families from the
//! files in `font_files`, Loom's own, registered the first time the
//! theme is drawn: lib/fonts.ol's `theme_fonts`), its terminal's sixteen
//! colours (`ansi`). High contrast keeps Loom's contrast sets, in the
//! theme's type.
//!
//! - **olang** — the default: cool graphite, olang blue, Inter and
//!   JetBrains Mono. Quiet, exact, the one to work in all day.
//! - **Folio** — ink on paper: warm stock, a vermilion seal, IBM Plex.
//!   Dark is lamplight on the same page.
//! - **Nocturne** — midnight and aurora: indigo-black, a violet signal,
//!   Geist, and Victor Mono's cursive italics in the comments. Light is
//!   dawn.
//! - **Kiln** — fired clay: umber, an ember accent, celadon and cobalt
//!   glazes in the code; Instrument Sans and Red Hat Mono.
//! - **Signal** — a graphite instrument with one acid reading: near
//!   black, chartreuse, square corners; Space Grotesk and Geist Mono.
//!
//! Every pair is held to the same bar (tests below): text 7:1 on its
//! background, muted text 4.5:1, each code colour 4.5:1 on the editor
//! and on its current line, the text on the accent 4.5:1, the accent 3:1
//! on the background.

use lib.fonts { signature_faces }
use lib.theme { theme }

/// The signature themes in the order they are offered.
share let THEME_ORDER = ["olang", "folio", "nocturne", "kiln", "signal"]

let OLANG_THEME = {
    name: "olang", tagline: "Graphite and olang blue",
    font_body: "Inter", font_mono: "JetBrains Mono", font_files: [],
    radius: 6,
    light: {
        bg: "#ffffff", surface: "#f7f8fa", raised: "#ffffff",
        fg: "#14161b", muted: "#5d6370", subtle: "#8e94a0",
        border: "#d5d9e0", hairline: "#e6e8ec",
        accent: "#0a66d1", accent_hover: "#0957b3", accent_pressed: "#084995", on_accent: "#ffffff", link: "#0a62c9",
        hover: "#f0f2f5", pressed: "#e4e7ec", selection: "#dceafc", on_selection: "#0a2a52",
        ok: "#127a45", warn: "#a85707", danger: "#c0271b",
        syn_keyword: "#a1239a", syn_function: "#0a5fc2", syn_type: "#08756f", syn_string: "#2b7514", syn_number: "#b04c06",
        syn_comment: "#666c7a", syn_comment_code: "#474d5a", syn_namespace: "#6a3fc6", syn_property: "#363c48", syn_operator: "#555c69", syn_constant: "#b04c06",
        code_line: "#f5f6f8", code_bracket: "#d6dbe3", code_highlight: "#e2ecfb", code_find: "#fbeca8", code_find_current: "#f6c66a",
        sidebar: "#f3f4f7", row_hover: "#e9ebef", sel_row: "#d6e5fa", on_sel_row: "#14161b", sel_row_inactive: "#e2e5ea",
        segment: "#e7e9ed", segment_on: "#ffffff", ring: "#0a66d1", shadow: "#0f172a1f", scrim: "#0f172a14",
        ansi: ["#14161b", "#c0271b", "#2b7514", "#9a6400", "#0a5fc2", "#a1239a", "#08756f", "#d5d9e0",
                 "#5d6370", "#d9372a", "#33881a", "#b47a00", "#2a7de0", "#b83ab1", "#0b8a83", "#f7f8fa"]
    },
    dark: {
        bg: "#0f1115", surface: "#13161b", raised: "#191c22",
        fg: "#e7e9ed", muted: "#9aa1ad", subtle: "#697080",
        border: "#333842", hairline: "#23272f",
        accent: "#1f6fe0", accent_hover: "#1a60c4", accent_pressed: "#1652a8", on_accent: "#ffffff", link: "#6db0ff",
        hover: "#1e2229", pressed: "#282d35", selection: "#1c3a63", on_selection: "#dce9ff",
        ok: "#4fcf8a", warn: "#f0b444", danger: "#ff7a70",
        syn_keyword: "#d88cf0", syn_function: "#70b3ff", syn_type: "#4fd2c4", syn_string: "#9fd67f", syn_number: "#f4a35f",
        syn_comment: "#7f8796", syn_comment_code: "#b4bac6", syn_namespace: "#ab9cff", syn_property: "#d2d6dd", syn_operator: "#9aa1ad", syn_constant: "#f4a35f",
        code_line: "#14171c", code_bracket: "#394050", code_highlight: "#1b2a42", code_find: "#3d3313", code_find_current: "#5d4812",
        sidebar: "#121419", row_hover: "#1c2026", sel_row: "#1b3558", on_sel_row: "#f1f3f6", sel_row_inactive: "#252930",
        segment: "#1d2127", segment_on: "#343a44", ring: "#4d9bff", shadow: "#00000073", scrim: "#00000040",
        ansi: ["#262a31", "#ff7a70", "#9fd67f", "#f0c060", "#70b3ff", "#d88cf0", "#4fd2c4", "#d2d6dd",
                 "#697080", "#ff9d95", "#b8e59d", "#f7d488", "#9acaff", "#e6aff6", "#7fe3d8", "#f7f8fa"]
    }
}

let FOLIO_THEME = {
    name: "Folio", tagline: "Ink on paper, a vermilion seal",
    font_body: "IBM Plex Sans", font_mono: "IBM Plex Mono",
    font_files: ["fonts/IBMPlexSans.ttf.br", "fonts/IBMPlexSans-Italic.ttf.br", "fonts/IBMPlexMono-Regular.ttf.br", "fonts/IBMPlexMono-Medium.ttf.br",
                   "fonts/IBMPlexMono-SemiBold.ttf.br", "fonts/IBMPlexMono-Bold.ttf.br", "fonts/IBMPlexMono-Italic.ttf.br"],
    radius: 4,
    light: {
        bg: "#fbf8f1", surface: "#f4efe4", raised: "#fffdf8",
        fg: "#1d1a15", muted: "#675f51", subtle: "#978e7e",
        border: "#dbd2bf", hairline: "#e8e1d1",
        accent: "#b3341c", accent_hover: "#992b16", accent_pressed: "#802311", on_accent: "#fffdf8", link: "#a3301a",
        hover: "#f2ecdf", pressed: "#e8e0cf", selection: "#f4dccd", on_selection: "#561405",
        ok: "#3a7527", warn: "#9c5f08", danger: "#ad2419",
        syn_keyword: "#a33a24", syn_function: "#1d4c86", syn_type: "#2a6a5f", syn_string: "#56731b", syn_number: "#9b560a",
        syn_comment: "#71695a", syn_comment_code: "#564f42", syn_namespace: "#683b8c", syn_property: "#3a342a", syn_operator: "#655d4f", syn_constant: "#9b560a",
        code_line: "#f4efe3", code_bracket: "#dbd0ba", code_highlight: "#f1e1cc", code_find: "#f2df96", code_find_current: "#e8c262",
        sidebar: "#f3eee2", row_hover: "#ebe4d5", sel_row: "#efd8ca", on_sel_row: "#1d1a15", sel_row_inactive: "#e5ddcd",
        segment: "#ebe4d5", segment_on: "#fffdf8", ring: "#b3341c", shadow: "#3a2a1426", scrim: "#2a1f1014",
        ansi: ["#1d1a15", "#ad2419", "#56731b", "#8a5a00", "#1d4c86", "#683b8c", "#2a6a5f", "#dbd2bf",
                 "#675f51", "#c4362a", "#68892a", "#a36d0a", "#2f63a8", "#8150a8", "#348275", "#fbf8f1"]
    },
    dark: {
        bg: "#1a1814", surface: "#1e1b17", raised: "#24211c",
        fg: "#ece4d4", muted: "#ada28e", subtle: "#7b7261",
        border: "#3e382e", hairline: "#2e2a23",
        accent: "#c0432a", accent_hover: "#a83a24", accent_pressed: "#8f311e", on_accent: "#fff8ef", link: "#f0947b",
        hover: "#2a261f", pressed: "#343027", selection: "#4b2b20", on_selection: "#f8e0d4",
        ok: "#9cc77a", warn: "#e8b04b", danger: "#f07a65",
        syn_keyword: "#ef9073", syn_function: "#93bbe9", syn_type: "#82c8b5", syn_string: "#c3cf88", syn_number: "#e9b468",
        syn_comment: "#958b78", syn_comment_code: "#c3b9a5", syn_namespace: "#c6a4e2", syn_property: "#ddd3c0", syn_operator: "#ada28e", syn_constant: "#e9b468",
        code_line: "#201d18", code_bracket: "#4a4338", code_highlight: "#34291f", code_find: "#4a3b14", code_find_current: "#6b521a",
        sidebar: "#1d1a16", row_hover: "#29251f", sel_row: "#44291f", on_sel_row: "#f5ede0", sel_row_inactive: "#2f2a23",
        segment: "#27231d", segment_on: "#3e382e", ring: "#e0715a", shadow: "#00000080", scrim: "#00000045",
        ansi: ["#2e2a23", "#f07a65", "#c3cf88", "#e9b468", "#93bbe9", "#c6a4e2", "#82c8b5", "#ddd3c0",
                 "#7b7261", "#f59a88", "#d3dca3", "#f0c88a", "#b0cdf0", "#d6bdea", "#a0d6c7", "#fbf5ea"]
    }
}

let NOCTURNE_THEME = {
    name: "Nocturne", tagline: "Midnight and aurora",
    font_body: "Geist", font_mono: "Victor Mono",
    font_files: ["fonts/Geist.ttf.br", "fonts/VictorMono.ttf.br", "fonts/VictorMono-Italic.ttf.br"],
    radius: 8,
    light: {
        bg: "#f8f8fd", surface: "#f1f1f9", raised: "#ffffff",
        fg: "#181a2d", muted: "#5a5f80", subtle: "#8f93b0",
        border: "#d5d7ea", hairline: "#e5e6f2",
        accent: "#5a46dc", accent_hover: "#4a37c3", accent_pressed: "#3d2ca6", on_accent: "#ffffff", link: "#4f3dcf",
        hover: "#ececf7", pressed: "#e1e2f1", selection: "#e4e0ff", on_selection: "#291e76",
        ok: "#11804f", warn: "#a36006", danger: "#c4274a",
        syn_keyword: "#7536d0", syn_function: "#1b61c3", syn_type: "#08776f", syn_string: "#277744", syn_number: "#b84c1a",
        syn_comment: "#656a88", syn_comment_code: "#4b5070", syn_namespace: "#b52a78", syn_property: "#373b59", syn_operator: "#595e7f", syn_constant: "#b84c1a",
        code_line: "#f0f0fa", code_bracket: "#d4d6ec", code_highlight: "#e7e3fc", code_find: "#fbeeb0", code_find_current: "#f5cd6c",
        sidebar: "#f1f1f9", row_hover: "#e7e8f4", sel_row: "#e0dbfd", on_sel_row: "#181a2d", sel_row_inactive: "#e3e4f0",
        segment: "#e6e7f3", segment_on: "#ffffff", ring: "#5a46dc", shadow: "#1a1a4026", scrim: "#1a1a4014",
        ansi: ["#181a2d", "#c4274a", "#277744", "#8f5a00", "#1b61c3", "#7536d0", "#08776f", "#d5d7ea",
                 "#5a5f80", "#dc3a5e", "#2f8f53", "#a86f00", "#3a7ad8", "#8c4fe6", "#0b8f86", "#f8f8fd"]
    },
    dark: {
        bg: "#0c0e1a", surface: "#0f1220", raised: "#151a2b",
        fg: "#e6e8f5", muted: "#9da3c2", subtle: "#686e90",
        border: "#2c3250", hairline: "#1d2238",
        accent: "#6551e8", accent_hover: "#5642d4", accent_pressed: "#4936b8", on_accent: "#ffffff", link: "#aa9fff",
        hover: "#1a1f33", pressed: "#232943", selection: "#2d2a63", on_selection: "#e4e0ff",
        ok: "#5ee3a1", warn: "#f6c66b", danger: "#ff7b93",
        syn_keyword: "#c792ff", syn_function: "#7cc8ff", syn_type: "#5ee3c6", syn_string: "#a3f0b6", syn_number: "#ffb48c",
        syn_comment: "#7d84ab", syn_comment_code: "#aeb4d4", syn_namespace: "#ff90d0", syn_property: "#d4d8ee", syn_operator: "#9da3c2", syn_constant: "#ffb48c",
        code_line: "#121528", code_bracket: "#363c60", code_highlight: "#211f4c", code_find: "#3b3416", code_find_current: "#5c4c18",
        sidebar: "#0e1120", row_hover: "#181c30", sel_row: "#272a5e", on_sel_row: "#f0f1fa", sel_row_inactive: "#1e2238",
        segment: "#161a2c", segment_on: "#2c3250", ring: "#8f82ff", shadow: "#000000a0", scrim: "#05061055",
        ansi: ["#1d2238", "#ff7b93", "#a3f0b6", "#f6c66b", "#7cc8ff", "#c792ff", "#5ee3c6", "#d4d8ee",
                 "#686e90", "#ff9fb1", "#c2f6cf", "#f9d896", "#a5d9ff", "#dab6ff", "#8eeed8", "#f6f7fc"]
    }
}

let KILN_THEME = {
    name: "Kiln", tagline: "Fired clay, ember and glaze",
    font_body: "Instrument Sans", font_mono: "Red Hat Mono",
    font_files: ["fonts/InstrumentSans.ttf.br", "fonts/InstrumentSans-Italic.ttf.br", "fonts/RedHatMono.ttf.br", "fonts/RedHatMono-Italic.ttf.br"],
    radius: 7,
    light: {
        bg: "#fbf6f1", surface: "#f5ede4", raised: "#fffbf7",
        fg: "#2a1d16", muted: "#715c4c", subtle: "#a38d7a",
        border: "#e1d0c0", hairline: "#eee2d6",
        accent: "#b5441d", accent_hover: "#9b3a18", accent_pressed: "#813013", on_accent: "#fffbf7", link: "#a33e19",
        hover: "#f3e9de", pressed: "#e9dbcc", selection: "#f6dac8", on_selection: "#5a1d07",
        ok: "#477a20", warn: "#a15e09", danger: "#b3251a",
        syn_keyword: "#b0421c", syn_function: "#83560a", syn_type: "#2b735c", syn_string: "#57741a", syn_number: "#a8403a",
        syn_comment: "#796658", syn_comment_code: "#5c4a3d", syn_namespace: "#3a5bab", syn_property: "#433329", syn_operator: "#715c4c", syn_constant: "#a8403a",
        code_line: "#f5ece3", code_bracket: "#dfcbb8", code_highlight: "#f3dfcf", code_find: "#f5e29e", code_find_current: "#ebc368",
        sidebar: "#f5ede4", row_hover: "#eee2d5", sel_row: "#f1d4c1", on_sel_row: "#2a1d16", sel_row_inactive: "#eadfd2",
        segment: "#eee3d7", segment_on: "#fffbf7", ring: "#b5441d", shadow: "#3a201026", scrim: "#2a150a14",
        ansi: ["#2a1d16", "#b3251a", "#57741a", "#8f5a00", "#3a5bab", "#9a3a6a", "#2b735c", "#e1d0c0",
                 "#715c4c", "#c8392c", "#678a24", "#a8700a", "#4c70c4", "#b04c80", "#348a6f", "#fbf6f1"]
    },
    dark: {
        bg: "#17120f", surface: "#1b1512", raised: "#221b17",
        fg: "#f1e6dc", muted: "#b6a294", subtle: "#85746a",
        border: "#43362e", hairline: "#2f2621",
        accent: "#c04a22", accent_hover: "#a73f1c", accent_pressed: "#8d3517", on_accent: "#fff6ef", link: "#ff9b6c",
        hover: "#2a221d", pressed: "#352a24", selection: "#4d2a1c", on_selection: "#ffe2d3",
        ok: "#a3c97a", warn: "#f2b04a", danger: "#ff6f5e",
        syn_keyword: "#ff8c5e", syn_function: "#f4c27b", syn_type: "#8fcab2", syn_string: "#c6d78b", syn_number: "#eca28b",
        syn_comment: "#958174", syn_comment_code: "#c9b6a6", syn_namespace: "#93b3f0", syn_property: "#e8dcd1", syn_operator: "#b6a294", syn_constant: "#eca28b",
        code_line: "#1d1713", code_bracket: "#4d3e34", code_highlight: "#3a2419", code_find: "#4b3713", code_find_current: "#6e4e15",
        sidebar: "#1a1411", row_hover: "#271f1a", sel_row: "#4a2819", on_sel_row: "#fbf1e9", sel_row_inactive: "#2e2520",
        segment: "#241d18", segment_on: "#43362e", ring: "#e8714a", shadow: "#000000a0", scrim: "#00000050",
        ansi: ["#2f2621", "#ff6f5e", "#c6d78b", "#f4c27b", "#93b3f0", "#e59ac0", "#8fcab2", "#e8dcd1",
                 "#85746a", "#ff9586", "#d6e3a8", "#f8d49f", "#b2c9f5", "#efb6d2", "#addcc8", "#fdf7f1"]
    }
}

let SIGNAL_THEME = {
    name: "Signal", tagline: "Graphite with one acid reading",
    font_body: "Space Grotesk", font_mono: "Geist Mono",
    font_files: ["fonts/SpaceGrotesk.ttf.br", "fonts/GeistMono.ttf.br"],
    radius: 2,
    light: {
        bg: "#f4f4f1", surface: "#ededea", raised: "#fafaf8",
        fg: "#111110", muted: "#585854", subtle: "#8a8a85",
        border: "#cdcdc7", hairline: "#dfdfda",
        accent: "#3d6a00", accent_hover: "#335800", accent_pressed: "#284600", on_accent: "#ffffff", link: "#3a6500",
        hover: "#e8e8e4", pressed: "#ddddd8", selection: "#e0f5a6", on_selection: "#1d3200",
        ok: "#1d7638", warn: "#955800", danger: "#bd261b",
        syn_keyword: "#3d6a00", syn_function: "#111110", syn_type: "#0a5c86", syn_string: "#945000", syn_number: "#b0381a",
        syn_comment: "#696965", syn_comment_code: "#474743", syn_namespace: "#68399c", syn_property: "#32322f", syn_operator: "#585854", syn_constant: "#b0381a",
        code_line: "#ecece8", code_bracket: "#cfcfc8", code_highlight: "#e9f6c4", code_find: "#f1ea96", code_find_current: "#ddcb3e",
        sidebar: "#ecece8", row_hover: "#e3e3df", sel_row: "#dcf09c", on_sel_row: "#111110", sel_row_inactive: "#dfdfda",
        segment: "#e3e3df", segment_on: "#fafaf8", ring: "#3d6a00", shadow: "#0000001f", scrim: "#00000012",
        ansi: ["#111110", "#bd261b", "#3d6a00", "#8a6200", "#0a5c86", "#68399c", "#0b6b66", "#cdcdc7",
                 "#585854", "#d63a2c", "#4f8400", "#a57700", "#1a76a6", "#8051b8", "#0f857e", "#f4f4f1"]
    },
    dark: {
        bg: "#0d0d0c", surface: "#111110", raised: "#171716",
        fg: "#ececea", muted: "#a2a29d", subtle: "#6e6e69",
        border: "#353533", hairline: "#232322",
        accent: "#c5f24a", accent_hover: "#b3df36", accent_pressed: "#a0ca2a", on_accent: "#0d1004", link: "#d4f77a",
        hover: "#1c1c1b", pressed: "#262625", selection: "#3a4a12", on_selection: "#f0fcca",
        ok: "#7ee08a", warn: "#ffc247", danger: "#ff6b5a",
        syn_keyword: "#c5f24a", syn_function: "#f3f3ef", syn_type: "#8fd3ff", syn_string: "#ffb86b", syn_number: "#ff9370",
        syn_comment: "#80807c", syn_comment_code: "#a8a8a2", syn_namespace: "#c9a6ff", syn_property: "#cfcfca", syn_operator: "#8f8f8a", syn_constant: "#ff9370",
        code_line: "#141413", code_bracket: "#3c3c39", code_highlight: "#232a0f", code_find: "#3d3a12", code_find_current: "#5c5615",
        sidebar: "#10100f", row_hover: "#1b1b1a", sel_row: "#2d3610", on_sel_row: "#f4f4f1", sel_row_inactive: "#222221",
        segment: "#191918", segment_on: "#353533", ring: "#c5f24a", shadow: "#000000b0", scrim: "#00000055",
        ansi: ["#232322", "#ff6b5a", "#c5f24a", "#ffc247", "#8fd3ff", "#c9a6ff", "#6fe3d0", "#cfcfca",
                 "#6e6e69", "#ff8f82", "#d8f77f", "#ffd47f", "#b3e1ff", "#dcc4ff", "#9cefe0", "#fafaf8"]
    }
}

/// The signature themes by id.
share let THEMES = { olang: OLANG_THEME, folio: FOLIO_THEME, nocturne: NOCTURNE_THEME, kiln: KILN_THEME, signal: SIGNAL_THEME }

/// The theme `id` as a program's `theme` (its overrides: the light and
/// dark sets, its radius and type), or `()` when there is none so named.
share fn signature_theme(id) = {
    let signature = map_get(THEMES, id)
    if signature == () => () else => map_remove(map_remove(signature, "name"), "tagline")
}

/// The signature themes as `[#{ id, name, tagline, font_body, font_mono,
/// tokens }]` (`tokens`: the theme as a program's `theme`), in their
/// order. `faces`: their type registered with the engine first (a picker
/// draws each name in its own face).
share fn signature_themes(faces = false) = {
    if faces => signature_faces(map(THEME_ORDER, (id) => map_get(THEMES, id)))
    map(THEME_ORDER, (id) => {
        let signature = map_get(THEMES, id)
        { id: id, name: signature.name, tagline: signature.tagline, font_body: signature.font_body, font_mono: signature.font_mono, tokens: signature_theme(id) }
    })
}

let HEX_DIGITS = "0123456789abcdef"
// What WCAG's contrast adds to each luminance (the flare off a screen).
let CONTRAST_FLARE = 0.05
// A ratio this far under what is wanted still holds it (a rounding).
let CONTRAST_TOLERANCE = 0.005
// The contrast a set must hold: `(token, on, ratio)`.
let WANTED_CONTRASTS = [("fg", "bg", 7.0), ("fg", "sidebar", 7.0), ("fg", "raised", 7.0), ("muted", "bg", 4.5), ("muted", "sidebar", 4.5),
                ("on_accent", "accent", 4.5), ("accent", "bg", 3.0), ("on_selection", "selection", 4.5), ("on_sel_row", "sel_row", 7.0),
                ("link", "bg", 4.5), ("danger", "bg", 4.5), ("ok", "bg", 4.5), ("warn", "bg", 4.5)]
// The code colours: each held on the editor and on its current line.
let CODE_COLOR_TOKENS = ["syn_keyword", "syn_function", "syn_type", "syn_string", "syn_number", "syn_comment", "syn_comment_code", "syn_namespace",
              "syn_property", "syn_operator", "syn_constant"]
// What a code colour must hold on what is under it.
let CODE_CONTRAST = 4.5

// WCAG's contrast of two `#rrggbb` colours.
fn hex_color_contrast_ratio(first_color, second_color) = {
    let linear_channel = (hex_color, index) => {
        let scaled = to_float(str.index_of(HEX_DIGITS, str.char_at(str.to_lower(hex_color), index)) * 16 + str.index_of(HEX_DIGITS, str.char_at(str.to_lower(hex_color), index + 1))) / 255.0
        if scaled <= 0.03928 => scaled / 12.92 else => math.pow((scaled + 0.055) / 1.055, 2.4)
    }
    let luminance = (hex_color) => 0.2126 * linear_channel(hex_color, 1) + 0.7152 * linear_channel(hex_color, 3) + 0.0722 * linear_channel(hex_color, 5)
    let first_luminance = luminance(first_color)
    let second_luminance = luminance(second_color)
    if first_luminance > second_luminance => (first_luminance + CONTRAST_FLARE) / (second_luminance + CONTRAST_FLARE) else => (second_luminance + CONTRAST_FLARE) / (first_luminance + CONTRAST_FLARE)
}

// What a set of a theme falls short of: `[(token, on, ratio, want)]`.
share fn signature_shortfalls(set) = {
    let wanted = WANTED_CONTRASTS +
        fold(CODE_COLOR_TOKENS, [], (code_rows, token) => code_rows + [(token, "bg", CODE_CONTRAST), (token, "code_line", CODE_CONTRAST)])
    fold(wanted, [], (shortfalls, wanted_contrast) => {
        let (token, background, wanted_ratio) = wanted_contrast
        let ratio = hex_color_contrast_ratio(map_get(set, token), map_get(set, background))
        if ratio + CONTRAST_TOLERANCE >= wanted_ratio => shortfalls else => shortfalls + [(token, background, ratio, wanted_ratio)]
    })
}

test "every signature theme holds its contrast in light and dark" {
    let mut all = []
    for id in THEME_ORDER {
        let th = map_get(THEMES, id)
        for s in ["light", "dark"] {
            let short = signature_shortfalls(map_get(th, s))
            if len(short) > 0 => print(id + " " + s + ": " + show(short))
            all = all + short
        }
    }
    assert_eq(all, [])
}

test "a signature theme's sets name every token Loom's sets do" {
    let lt = required_color_tokens()
    for id in THEME_ORDER {
        let th = map_get(THEMES, id)
        for s in ["light", "dark"] {
            let set = map_get(th, s)
            let missing = filter(lt, (k) => map_get(set, k) == ())
            if len(missing) > 0 => print(id + " " + s + " lacks " + show(missing))
            assert_eq(missing, [])
            assert_eq(len(set.ansi), 16)
        }
    }
}

// The colour tokens a theme's set must name (Loom's light set's, the
// ones that are colours).
fn required_color_tokens() = ["bg", "surface", "raised", "fg", "muted", "subtle", "border", "hairline", "accent", "accent_hover", "accent_pressed", "on_accent",
                   "link", "hover", "pressed", "selection", "on_selection", "ok", "warn", "danger", "syn_keyword", "syn_function", "syn_type",
                   "syn_string", "syn_number", "syn_comment", "syn_comment_code", "syn_namespace", "syn_property", "syn_operator", "syn_constant",
                   "code_line", "code_bracket", "code_highlight", "code_find", "code_find_current", "sidebar", "row_hover", "sel_row", "on_sel_row",
                   "sel_row_inactive", "segment", "segment_on", "ring", "shadow", "scrim"]

test "a signature theme is a program's theme: its set by the system's, its type in every set, high contrast Loom's own" {
    let over = signature_theme("signal")
    let d = theme(over, { dark: true })
    assert_eq(d.accent, "#c5f24a")
    assert_eq(d.on_accent, "#0d1004")
    assert_eq(d.radius, 2)
    assert_eq(d.font_mono, "Geist Mono")
    assert_eq(theme(over, { dark: false }).accent, "#3d6a00")
    let hc = theme(over, { dark: true, contrast: true })
    assert_eq(hc.fg, "#ffffff")
    assert_eq(hc.font_body, "Space Grotesk")
    assert_eq(signature_theme("none"), ())
    assert_eq(map(signature_themes(), (t) => t.name), ["olang", "Folio", "Nocturne", "Kiln", "Signal"])
}
