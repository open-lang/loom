//! fonts — the bundled set (SPEC §6), registered with the engine once a
//! process: Inter for the interface, JetBrains Mono for `mono`, and Noto
//! Color Emoji. They come before the system's fonts, so a window — and a
//! pixel snapshot — looks the same on every machine. The files are
//! brotli-compressed in `fonts/` (their licences in `fonts/licenses/`);
//! an application built with `olang build --app` carries them.
//!
//! This is the core set. Chinese, Japanese, Korean, Arabic, Hebrew, the
//! Indic scripts, and Thai fall back to the system's fonts.

/// The bundled files, by their path in Loom's package.
share let CORE_FONTS = ["fonts/Inter.ttf.br", "fonts/Inter-Italic.ttf.br", "fonts/JetBrainsMono.ttf.br",
                        "fonts/JetBrainsMono-Italic.ttf.br", "fonts/NotoColorEmoji.ttf.br"]

let CORE_FONTS_REGISTERED = cell(false)

// The package the bundled files are read from, and the families the
// engine's "body" and "mono" are when a theme names no other.
let LOOM_PACKAGE = "loom"
let BUNDLED_BODY_FAMILY = "Inter"
let BUNDLED_MONO_FAMILY = "JetBrains Mono"

/// Register the bundled fonts and a program's own (`program.fonts`: paths
/// or Bytes, first in the fallback order) with the engine, once. Answers
/// the number of faces added, or 0 when they were already. `background`:
/// decompressed and registered on the engine's own thread while the
/// program boots (text measured meanwhile waits for them), answering the
/// number of fonts handed over — a real window's start (`run`) registers
/// them so: they were tens of milliseconds of its first frame.
share fn register_fonts(program = #{}, background = false) = {
    if cell.get(CORE_FONTS_REGISTERED) => 0 else => {
        cell.set(CORE_FONTS_REGISTERED, true)
        let own = map(program.fonts ?? [], (font) => if typeof(font) == "String" => unwrap(fs.read_bytes(font)) else => font)
        let bundled = filter(map(CORE_FONTS, (path) => match asset.read(LOOM_PACKAGE, path) { Ok(face) => face, Err(error) => () }), (face) => face != ())
        if background => gui.fonts(own + bundled, { background: true }) else => gui.fonts(own + bundled)
    }
}

// The theme faces registered so far (their paths), and the families
// `"body"` and `"mono"` stand for now.
let THEME_FONT_FILES_REGISTERED = cell(#{})
let THEME_FONT_FAMILIES = cell(("", ""))

/// A theme's type in effect: its `font_files` (Loom's own, by path in its
/// package) registered the first time, and the engine's `"body"` and
/// `"mono"` made its `font_body` and `font_mono` ("" or none: the bundled
/// Inter and JetBrains Mono). Only on an engine that has `families`
/// (`gui.platform().font_families`); answers whether the families changed.
share fn theme_fonts(theme) = {
    if theme == () || !engine_has_font_families() => return false
    let files = filter(theme.font_files ?? [], (path) => !map_has_key(cell.get(THEME_FONT_FILES_REGISTERED), path))
    let faces = filter(map(files, (path) => match asset.read(LOOM_PACKAGE, path) { Ok(face) => face, Err(error) => () }), (face) => face != ())
    if len(files) > 0 => cell.set(THEME_FONT_FILES_REGISTERED, fold(files, cell.get(THEME_FONT_FILES_REGISTERED), (registered, path) => map_set(registered, path, true)))
    let body = if theme.font_body == BUNDLED_BODY_FAMILY => "" else => theme.font_body ?? ""
    let mono = if theme.font_mono == BUNDLED_MONO_FAMILY => "" else => theme.font_mono ?? ""
    let want = (body, mono)
    if want == cell.get(THEME_FONT_FAMILIES) && len(faces) == 0 => return false
    cell.set(THEME_FONT_FAMILIES, want)
    set_engine_font_families(faces, body, mono)
    true
}

fn engine_has_font_families() = match attempt(() => gui.platform()) { Ok(platform) => platform.font_families == true, Err(error) => false }

// The engine call alone (a newer engine's option: lib/engine's rule).
fn set_engine_font_families(faces, body, mono) = gui.fonts(faces, { families: { body: body, mono: mono } })

/// Every signature theme's faces registered (a theme picker draws each
/// name in its own type), the families left as they are. Once a process.
share fn signature_faces(themes) = {
    let files = fold(themes, [], (files_so_far, theme) => files_so_far + (theme.font_files ?? []))
    let fresh = filter(files, (path) => !map_has_key(cell.get(THEME_FONT_FILES_REGISTERED), path))
    if len(fresh) == 0 || !engine_has_font_families() => return 0
    cell.set(THEME_FONT_FILES_REGISTERED, fold(fresh, cell.get(THEME_FONT_FILES_REGISTERED), (registered, path) => map_set(registered, path, true)))
    register_engine_faces(filter(map(fresh, (path) => match asset.read(LOOM_PACKAGE, path) { Ok(face) => face, Err(error) => () }), (face) => face != ()))
}

fn register_engine_faces(faces) = gui.fonts(faces)
