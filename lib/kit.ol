//! kit — a small set of quiet, exact controls for a tool's settings and
//! lists, and the tokens they share (SPEC §13.1). Each is a pure view
//! over the values it is given: no state of its own, nothing read but its
//! arguments, so a `memo` around a row of them holds.
//!
//! The look is one system: one type scale (13 a label, 12 a value in the
//! monospaced face, 11 a note), a 4-pixel grid, 24-pixel controls in
//! 36-pixel rows, hairlines instead of cards, one accent (what is on,
//! chosen, focused, or the one action that matters), no decorative
//! fills. The focus ring is the engine's, in the accent, on every
//! control. High contrast needs nothing of its own: the tokens carry it.
//!
//!     kit_setting_row("r:wrap", "Wrap long lines", kit_switch("r:wrap:c", on, "wrap", "Wrap long lines"))
//!
//! A row may say `hover` (a tag): its message comes with `over: true`
//! when the pointer enters it and `false` when it leaves (Loom's
//! `on_hover`), so a program shows the row's help only then — a help tag
//! (`kit_tip`) once the pointer has rested (`hint_*` keep the timing).

use lib.view { row, column, stack, spacer, text, input, select, segmented, canvas, dialog, popover, separator, toggle, checkbox, scroll, menu, node_with_transition }
use lib.palette { palette_mode, palette_fuzzy, palette_rank, palette_first_shown_row, palette_rows_in }
use lib.charts { spark_area_ops }
use lib.icons { icon, icon_ops }
use lib.message { msg }
use lib.effects { after }
use lib.markdown { markdown_prose_view, markdown_inline_text_spans }
use lib.debug { is_map_or_record }
use lib.menubar { menu_chord_text }

/// The kit's tokens: the type scale, the grid, the heights, the radii,
/// the hairline, the motion. Colours are the theme's (lib/theme.ol).
/// The role of something that wants the person now (a file changed on
/// disk under edits): `alert`, said at once and interrupting, on an
/// engine that has it; a status (said politely) on an older one.
share let KIT_ALERT = match attempt(() => gui.roles()) { Ok(roles) => if contains(roles, "alert") => "alert" else => "status", Err(problem) => "status" }

share let KIT = {
    // type: a label, a value (monospaced), a note; the one heavier weight
    label: 13, value: 12, meta: 11, strong: 600,
    // the grid: every gap and pad a multiple of 4
    s1: 4, s2: 8, s3: 12, s4: 16, s5: 24, s6: 32,
    // heights: a row, a dense row (a list's), a control, a sheet's header
    row: 36, row_dense: 30, control: 24, header: 48,
    // radii: a keycap, a control, a sheet
    r_chip: 4, r_control: 6, r_sheet: 12,
    hairline: 1,
    // motion, in milliseconds (none under Reduce Motion: `kit_motion_ms`); the
    // rest before a help tag shows
    fast: 120, base: 200, rest: 450
}

/// A duration under the system's settings: `milliseconds`, or 0 when the person
/// asked for Reduce Motion (`context.reduce_motion`).
share fn kit_motion_ms(context, milliseconds) = if context.reduce_motion == true => 0 else => milliseconds

// ── type ─────────────────────────────────────────────────────────────

/// A label: 13, the text's colour.
share fn kit_label(key, content, options = #{}) = text(key, content, map_merge({ size: 13, color: "fg" }, options))

/// A value: 12, monospaced (a key, a version, a path, a number).
share fn kit_value(key, content, options = #{}) = text(key, content, map_merge({ size: 12, font: "mono", color: "fg" }, options))

/// A note: 11, muted.
share fn kit_meta(key, content, options = #{}) = text(key, content, map_merge({ size: 11, color: "muted" }, options))

/// olang's signature: "Made with olang", as quiet as a note (11, muted,
/// "olang" a little stronger), a link to olang.dev the runtime follows
/// itself. A program written in olang wears it once, where it says its
/// own name or version: an About window, a welcome, a footer. `options`:
/// `size`, `color`.
share fn made_with(key = "made_with", options = #{}) = {
    let size = options.size ?? 11
    let color = options.color ?? "muted"
    row({ key: key, height: max(24, size + 9), gap: 3, pad: (0, 4, 0, 4), align: "center", a11y_role: "link",
           name: "Made with olang (opens olang.dev)", msg: msg("loom.open_url", "https://olang.dev"),
           style: { radius: 4, hover: { bg: "hover" } }, transition: KIT_HOVER_FADE_TRANSITION }, [
        text(key + ":t", "Made with", { size: size, color: color }),
        text(key + ":o", "olang", { size: size, color: if options.color == () => "fg" else => color, weight: 600 })])
}

// ── chords ───────────────────────────────────────────────────────────

// Motion, short and functional (SPEC §7; still under reduced motion, in a
// headless window, and on an engine without transitions): a hover look
// fades in and out (a selection or a press lands at once), a disclosure's
// body comes in from just above.
let KIT_HOVER_FADE_TRANSITION = { duration: 150, curve: "ease_out", animate: ["hover"] }
let KIT_REVEAL_TRANSITION = { duration: 180, curve: "ease_out", animate: [], enter: { opacity: 0, y: -4 } }

let KIT_MODIFIER_GLYPHS = [("ctrl", "⌃"), ("alt", "⌥"), ("shift", "⇧"), ("mod", "⌘"), ("cmd", "⌘"), ("super", "⌘")]
let KIT_KEY_GLYPHS = { up: "↑", down: "↓", left: "←", right: "→", enter: "↩", "return": "↩", escape: "⎋", backspace: "⌫", delete: "⌦",
                  tab: "⇥", space: "Space", pageup: "⇞", pagedown: "⇟", home: "↖", end: "↘", comma: ",", period: ".", minus: "-",
                  equal: "=", slash: "/", backslash: "\\" }

// The names a chord gives its modifiers: none of them is a key on its own.
let KIT_MODIFIER_NAMES = ["shift", "ctrl", "alt", "mod", "cmd", "super"]

// The function keys run from f1 to f20.
let KIT_LAST_FUNCTION_KEY = 20

// The system this runs on: a Mac writes a chord in glyphs, the others in words.
let KIT_SYSTEM = os.os_type()
let KIT_MAC_SYSTEM = "macos"

/// A chord as the system writes it. A Mac: `mod+shift+k` → `⇧⌘K` (the
/// modifiers in the Mac's order, ⌃ ⌥ ⇧ ⌘, then the key). Linux and
/// Windows, where `mod` is the control key: `Ctrl+Shift+K`, as the drawn
/// menu bar writes it (lib/menubar.ol's `menu_chord_text`).
share fn kit_chord_text(chord) = {
    let chord_name = show(chord)
    let known = map_get(cell.get(KIT_CHORD_GLYPH_CACHE), chord_name)
    if known != () => known else => {
        let made = kit_chord_glyphs(chord_name)
        let _t = cell.set(KIT_CHORD_GLYPH_CACHE, map_set(cell.take(KIT_CHORD_GLYPH_CACHE), chord_name, made))
        made
    }
}

// The glyphs made, by chord (a few hundred at most: a table's).
let KIT_CHORD_GLYPH_CACHE = cell(#{})

fn kit_chord_glyphs(chord) = {
    if KIT_SYSTEM != KIT_MAC_SYSTEM => return menu_chord_text(chord, KIT_SYSTEM)
    let parts = str.split(str.to_lower(show(chord)), "+")
    let key_name = parts[len(parts) - 1]
    let modifiers = take(parts, len(parts) - 1)
    let seen = fold(KIT_MODIFIER_GLYPHS, [], (glyphs, modifier_and_glyph) => {
        let (modifier, glyph) = modifier_and_glyph
        if contains(modifiers, modifier) && !contains(glyphs, glyph) => glyphs + [glyph] else => glyphs
    })
    let name = map_get(KIT_KEY_GLYPHS, key_name)
    join(seen, "") + (name ?? str.to_upper(key_name))
}

/// Whether a chord can be a shortcut: a modifier (⌘ ⌃ ⌥) with a key, or
/// a function key alone; ⇧ alone with a letter types a letter.
share fn is_shortcut_chord(chord) = {
    let parts = str.split(str.to_lower(show(chord)), "+")
    let key_name = parts[len(parts) - 1]
    let modifiers = take(parts, len(parts) - 1)
    let strong = len(filter(modifiers, (x) => x == "mod" || x == "ctrl" || x == "alt" || x == "cmd" || x == "super")) > 0
    key_name != "" && !contains(KIT_MODIFIER_NAMES, key_name) && (strong || is_function_key_name(key_name))
}

fn is_function_key_name(key_name) = str.length(key_name) >= 2 && str.length(key_name) <= 3 && str.starts_with(key_name, "f") && match str.parse_int(str.substring(key_name, 1, str.length(key_name))) { Ok(number) => number >= 1 && number <= KIT_LAST_FUNCTION_KEY, Err(problem) => false }

/// A chord drawn as a keycap: its glyphs in the monospaced face on a
/// quiet chip with a hairline.
share fn kit_keycap(key, chord, options = #{}) = row({ key: key, height: 20, pad: (0, 6, 0, 6), align: "center", name: options.name,
    style: { radius: 4, bg: "surface", border: "hairline", border_width: 1 } }, [
    text(key + ":t", kit_chord_text(chord), { size: 12, font: "mono", color: options.color ?? "fg" })])

/// Several chords as keycaps, side by side (none: nothing).
share fn kit_keycaps(key, chords, options = #{}) = row({ key: key, gap: 6, align: "center" },
    map(enumerate(chords), (index_and_chord) => kit_keycap(key + ":" + to_string(index_and_chord[0]), index_and_chord[1], options)))

// ── controls ─────────────────────────────────────────────────────────

/// A button: words on a 24-pixel control. `options`: `primary` (the accent:
/// the one action that matters here), `quiet` (no border until the
/// pointer is over it: an action beside text), `disabled`, `name` (for
/// assistive output when the words are a glyph), `width`.
share fn kit_button(key, label, go, options = #{}) = {
    let off = options.disabled == true
    let primary = options.primary == true && !off
    let quiet = options.quiet == true && !primary
    row({ key: key, height: 24, pad: (0, 10, 0, 10), align: "center", justify: "center", width: options.width,
           msg: if off => () else => go, disabled: off, a11y_role: if off => () else => "button", name: (options.name ?? label) + (if off => " (unavailable)" else => ""),
           description: options.description, transition: KIT_HOVER_FADE_TRANSITION,
           style: { radius: 6, bg: if primary => "accent" else if quiet => "transparent" else => "raised",
                       border: if primary => "accent" else if quiet => "transparent" else => "border", border_width: 1,
                       hover: if off => #{} else if primary => { bg: "accent_hover", border: "accent_hover" } else => { bg: "hover", border: "border" },
                       pressed: if off => #{} else if primary => { bg: "accent_pressed" } else => { bg: "pressed" } } }, [
        text(key + ":t", label, { size: 12, weight: 500, color: if off => "muted" else if primary => "on_accent" else => "fg" })])
}

/// A link: words that go somewhere (a file's place, `calc.ol:19`) in
/// the `link` tone on a 24-high target, no border, no fill; the pointer
/// over it underlines nothing and moves nothing — its hover is a quiet
/// well. `options`: `mono` (a place or a value: 12 monospaced; else 12),
/// `name` (said for it), `size`.
share fn kit_link(key, label, go, options = #{}) = row({ key: key, height: 24, pad: (0, 2, 0, 2), align: "center", msg: go, a11y_role: "link",
        name: options.name ?? label, style: { radius: 4, hover: { bg: "hover" } } }, [
    text(key + ":t", label, { size: options.size ?? 12, font: if options.mono == true => "mono" else => (), color: "link", truncate: options.truncate == true })])

/// A glyph button: an icon (lib/icons.ol) on a 24-pixel square, no
/// border until the pointer is over it. `name` is required: it says
/// nothing else. `options`: `size` (the glyph's, 12), `color` (`muted`),
/// `ops` (canvas operations in a 16-pixel box instead of an icon: a
/// program's own glyph), `on` (what it shows is showing: a quiet well
/// under it), `hover` (a tag: the pointer coming and going, as
/// `kit_setting_row`'s — its help tag), `disabled`.
share fn kit_icon_button(key, glyph, go, name, options = #{}) = {
    let on = options.on == true
    let ops = options.ops
    row({ key: key, width: 24, height: 24, align: "center", justify: "center",
           msg: go, a11y_role: "button", name: name, disabled: options.disabled == true, selected: if map_has_key(options, "on") => on else => (),
           on_hover: if options.hover == () => () else => msg(options.hover, key), transition: KIT_HOVER_FADE_TRANSITION,
           style: { radius: 6, bg: if on => "sel_row_inactive" else => (), hover: { bg: if on => "sel_row_inactive" else => "hover" }, pressed: { bg: "pressed" } } }, [
        if ops != () => canvas(key + ":g", ops, { width: 16, height: 16, decorative: true })
        else => icon(key + ":i", glyph, { size: options.size ?? 12, color: options.color ?? "muted" })])
}

/// An option of a search (match case, whole words, a pattern): its glyphs
/// (monospaced) on a 24-pixel target, a quiet well while on; said with
/// its state.
share fn kit_search_option(key, glyphs, on, go, name) = row({ key: key, width: 28, height: 24, align: "center", justify: "center", msg: go, a11y_role: "button",
    name: name + (if on => ", on" else => ", off"), selected: on,
    style: { radius: 6, bg: if on => "sel_row_inactive" else => (), hover: { bg: if on => "sel_row_inactive" else => "hover" } } }, [
    text(key + ":t", glyphs, { size: 12, font: "mono", color: if on => "fg" else => "muted" })])

/// A check box with no label of its own (a list's row says what it is):
/// a 16-pixel box in a 24 × 24 target, ticked in the accent when `on`;
/// activating it sends `go` with the new state. `name` says what it
/// chooses, for VoiceOver ("Replace in main.ol").
share fn kit_checkbox(key, on, go, name, options = #{}) = checkbox(key, "", on, go, { name: name, width: 24, height: 24, disabled: options.disabled == true })

/// A switch (Loom's `toggle`): on or off, applied at once. `name` says
/// what it switches.
share fn kit_switch(key, on, go, name, options = #{}) = toggle(key, on, go, { name: name, disabled: options.disabled == true, description: options.description, align: "end" })

// The stepper's − and + as two lines.
fn stepper_sign_ops(plus, color) = [{ op: "line", x1: 8.0, y1: 12.0, x2: 16.0, y2: 12.0, color: color, width: 1.4 }] +
    (if plus => [{ op: "line", x1: 12.0, y1: 8.0, x2: 12.0, y2: 16.0, color: color, width: 1.4 }] else => [])

fn kit_stepper_button(key, plus, go, off, name) = row({ key: key, width: 24, height: 24, align: "center", justify: "center",
    msg: if off => () else => go, disabled: off, a11y_role: if off => () else => "button", name: name,
    style: { radius: 5, hover: if off => #{} else => { bg: "hover" }, pressed: if off => #{} else => { bg: "pressed" } } }, [
    canvas(key + ":g", stepper_sign_ops(plus, if off => "hairline" else => "fg"), { width: 24, height: 24, decorative: true })])

/// A stepper: a number between − and +, one bordered control.
/// `value` is the text shown (monospaced); `decrement`/`increment` the messages;
/// `options`: `at_min`, `at_max` (that end disabled), `name` (what it sets:
/// "Smaller <name>", "Larger <name>"), `width` (the value's, 44).
share fn kit_stepper(key, value, decrement, increment, options = #{}) = {
    let name = options.name ?? ""
    // the frame drawn under the parts, so each part is a whole 24 × 24
    // VoiceOver hears a stepper: its name, its value, and ⌃⌥⇧↑/↓ (or a
    // swipe) steps it as − and + do
    let said = if KIT_HAS_ACCESSIBILITY_DEPTH => { key: key, height: 24, a11y_role: "spinbutton", name: if name == "" => () else => name, value: show(value),
                                on_increment: if options.at_max == true => () else => increment, on_decrement: if options.at_min == true => () else => decrement }
               else => { key: key, height: 24, a11y_role: "group", name: if name == "" => () else => name + ", " + show(value) }
    stack(said, [
        row({ key: key + ":frame", width: "fill", height: 24, inert: true, style: { radius: 6, bg: "raised", border: "border", border_width: 1 } }, []),
        row({ key: key + ":parts", height: 24, align: "center", gap: 0 }, [
            kit_stepper_button(key + ":dec", false, decrement, options.at_min == true, "Smaller" + (if name == "" => "" else => " " + str.to_lower(name))),
            text(key + ":v", value, { size: 12, font: "mono", color: "fg", align: "center", width: options.width ?? 44 }),
            kit_stepper_button(key + ":inc", true, increment, options.at_max == true, "Larger" + (if name == "" => "" else => " " + str.to_lower(name)))])])
}

/// A select (Loom's), sized as a kit control: 24 high, its text 12.
/// `opts`: `name`, `width` (160), `disabled`.
share fn kit_select(key, options, at, on_change, opts = #{}) = select(key, options, at, on_change, { name: opts.name, disabled: opts.disabled == true,
    width: opts.width ?? 160, height: 24, style: { size: 12, weight: 400, radius: 6, pad: (0, 26, 0, 10) } })

/// A segmented control: one choice of a few, 28 high (its segments 24,
/// pointer targets). The segments not chosen in the text's colour (the
/// well under them is not a background muted text holds 4.5:1 on); the
/// chosen one raised. ← → on the focused segment move the choice.
/// `options`: `name`, `fill`, `width` (a segment's), `pad` (a segment's
/// across, 12; 8 for many tabs in a panel's head), `underline` (words on
/// the bar as a panel's tabs are, the chosen one over a line in the
/// accent; with `bar: false` no line, the choice said by weight and
/// colour alone: a row that sits right above other tabs).
share fn kit_segmented(key, labels, at, on_change, options = #{}) = {
    if options.underline == true => return kit_panel_tab_row(key, labels, at, on_change, options)
    let fill = options.fill == true
    let segment_pad = options.pad ?? 12
    row({ key: key, gap: 2, pad: 2, a11y_role: "tablist", name: options.name, width: if fill => "fill" else => (),
           style: { bg: "segment", radius: 7, border: "segment_edge", border_width: 1 } },
        map(enumerate(labels), (index_and_label) => {
            let (index, label) = index_and_label
            { role: "tab", key: key + ":seg:" + to_string(index), children: [],
            props: { label: show(label), index: index, selected: index == at, on_change: on_change, of: key, count: len(labels), segment: true,
                        height: 24, width: if fill => "fill" else => options.width, dw: if segment_pad == 12 => () else => 2 * segment_pad,
                        style: if index == at => { size: 12, pad: (0, segment_pad, 0, segment_pad), focus_ring: "ring" } else => { color: "fg", size: 12, weight: 400, pad: (0, segment_pad, 0, segment_pad), focus_ring: "ring" } } }
        }))
}

// A panel's tabs as the document tabs say theirs: words on the bar, the
// chosen one in the text's colour at the heavier weight over a 2-pixel
// line in the accent, the others quiet; ← → move the choice. 36 high.
fn kit_panel_tab_row(key, labels, at, on_change, opts) = {
    let segment_pad = opts.pad ?? 10
    row({ key: key, gap: 0, height: 36, align: "center", a11y_role: "tablist", name: opts.name },
        map(enumerate(labels), (index_and_label) => {
            let (index, label) = index_and_label
            { role: "tab", key: key + ":seg:" + to_string(index), children: [],
            props: { label: show(label), index: index, selected: index == at, on_change: on_change, of: key, count: len(labels), segment: false, bar: opts.bar,
                        height: 36, dw: 2 * segment_pad,
                        style: { size: 13, weight: if index == at => 600 else => 400, radius: 0, pad: (0, segment_pad, 0, segment_pad), focus_ring: "ring",
                                    color: if index == at => "fg" else => "muted", hover: { bg: "transparent", color: "fg" } } } }
        }))
}

/// A text field, 24 high. `options`: `placeholder`, `name`, `width` (160),
/// `mono` (a value: columns, a path), `on_submit`, `select` (the
/// selection the program sets, `(anchor, focus, seq)`), `danger` (its
/// border in the danger tone: what it holds is refused).
share fn kit_field(key, value, on_change, options = #{}) = input(key, value, on_change, { placeholder: options.placeholder ?? "", name: options.name,
    on_submit: options.on_submit, width: options.width ?? 160, height: 24, select: options.select,
    style: kit_field_style(options.mono == true, options.danger == true) })

fn kit_field_style(mono, danger) = {
    let base = { size: 12, font: if mono => "mono" else => (), radius: 6, pad: (0, 8, 0, 8) }
    if danger => map_set(base, "border", "danger") else => base
}

/// A search field: a magnifier, the field, and ✕ to clear it once it
/// holds something. `options`: `placeholder`, `name`, `width` (240),
/// `on_clear` (the message ✕ sends), `pass_keys` (keys the field hands
/// on: ↑ ↓ to move through results).
share fn kit_search_field(key, value, on_change, options = #{}) = {
    let has_text = value != () && show(value) != ""
    let clears = has_text && options.on_clear != ()
    // the field is the box (its focus the field's own); the magnifier and
    // ✕ lie over it in a layer the pointer passes through but for ✕
    stack({ key: key + ":box", width: options.width ?? 240, height: 28 }, [
        input(key, value, on_change, { placeholder: options.placeholder ?? "Search", name: options.name ?? "Search", width: "fill", height: 28,
                                        pass_keys: options.pass_keys, on_submit: options.on_submit,
                                        style: { size: 13, bg: "surface", border: "hairline", radius: 6, pad: (0, if clears => 30 else => 10, 0, 28) } }),
        row({ key: key + ":over", width: "fill", height: 28, pad: (0, 2, 0, 10), align: "center", inert: true }, [
            icon(key + ":i", "magnifier", { size: 12, color: "muted" }),
            spacer(),
            if clears => kit_icon_button(key + ":clear", "xmark", options.on_clear, "Clear the search", { size: 10 }) else => ()])])
}

/// A shortcut recorder. Not recording: the command's keycaps (or, with
/// none, `hint` while `hot`), a press or Enter starts it (`go`).
/// Recording: every chord typed is the node's (`on_key`, its `arg` the
/// chord — ⌘P too, not Go to File), drawn in the accent; the program
/// keeps one, refuses one (`said`, `tone`), or stops on Escape.
/// `options`: `recording`, `on_key`, `name` (the command), `said`, `tone`,
/// `hint`, `hot`, `width` (132).
share fn kit_shortcut_recorder(key, chords, go, options = #{}) = {
    let width = options.width ?? 132
    let name = options.name ?? ""
    if options.recording == true => {
        let said = options.said ?? "Type a shortcut"
        row({ key: key, width: width, height: 24, pad: (0, 8, 0, 8), align: "center", justify: "end", msg: go,
               on_key: options.on_key, pass_keys: "all", a11y_role: "button",
               name: "Recording a shortcut for " + name + ". Type it; Escape keeps the one it has; Delete leaves none",
               style: { radius: 6, bg: "accent/10", border: "accent", border_width: 1, focus_ring: false, focus: { border: "accent", border_width: 1 } } }, [
            text(key + ":said", said, { size: 11, color: options.tone ?? "fg", truncate: true })])
    } else if len(chords) == 1 => {
        // one chord: the recorder is its keycap (one control, the chip its face)
        row({ key: key, height: 24, pad: (0, 7, 0, 7), align: "center", msg: go, a11y_role: "button",
               name: name + ": " + kit_chord_text(chords[0]) + ". Record a new one",
               style: { radius: 5, bg: "surface", border: "hairline", border_width: 1, hover: { border: "border", bg: "hover" } } }, [
            text(key + ":k:0", kit_chord_text(chords[0]), { size: 12, font: "mono", color: "fg" })])
    } else => {
        let none = len(chords) == 0
        row({ key: key, width: width, height: 24, pad: (0, 2, 0, 2), align: "center", justify: "end", msg: go, a11y_role: "button",
               name: name + ": " + (if none => "no shortcut" else => join(map(chords, kit_chord_text), ", ")) + ". Record a new one",
               style: { radius: 6, hover: { bg: "hover" } } }, [
            if !none => kit_keycaps(key + ":k", chords)
            else if options.hot == true => text(key + ":hint", options.hint ?? "Record Shortcut", { size: 11, color: "muted", pad: (0, 6, 0, 0) })
            else => ()])
    }
}

// ── rows, lists, the rail ────────────────────────────────────────────

/// A setting's row: its label at the left, its control at the right edge
/// every row shares, 36 high. `options`: `hover` (a tag: the row's
/// message, with its key as `arg` and `over`, as the pointer comes and
/// goes), `meta` (a note before the control: a value said, a state),
/// `tone` (the note's colour), `dim` (the label muted: a setting that
/// does not apply now).
share fn kit_setting_row(key, label, control, options = #{}) = {
    let note = options.meta
    // the label keeps its words; a note gives way first (it is cut at its
    // end, and its row's help says it whole)
    row({ key: key, width: "fill", height: options.height ?? 36, gap: 16, align: "center",
           on_hover: if options.hover == () => () else => msg(options.hover, key) }, [
        text(key + ":l", label, { size: 13, color: if options.dim == true => "muted" else => "fg" }),
        row({ key: key + ":n", width: "fill", justify: "end", align: "center" }, [
            if note == () => () else if typeof(note) == "String" => text(key + ":m", note, { size: 11, color: options.tone ?? "muted", truncate: true }) else => note]),
        control])
}

/// A hairline between groups of rows, on the grid: 12 above and below.
share fn kit_rule(key) = column({ key: key, width: "fill", pad: (12, 0, 12, 0) }, [separator({ key: key + ":l" })])

/// A row of a list: an optional leading node, its label, a trailing note
/// (monospaced: a version, a count, a time) and an optional trailing
/// node; 32 high, a press sends `options.msg`. `options`: `msg`, `selected`,
/// `name`, `lead`, `meta`, `trail`, `strong`, `hover` (as `kit_setting_row`'s),
/// `detail` (a quieter text after the label; on the selection's colour
/// while chosen, so it holds 4.5:1 there), `dim` (the label muted: a
/// row that cannot be chosen now).
share fn kit_list_row(key, label, options = #{}) = {
    let is_selected = options.selected == true
    let note = options.meta
    let detail = options.detail
    row({ key: key, width: "fill", height: options.height ?? 32, pad: (0, 8, 0, 8), gap: 10, align: "center",
           msg: options.msg, selected: if options.msg == () => () else => is_selected, a11y_role: options.role,
           // a row that is pressed is a button: named by its label (a
           // screen reader says nothing of a button with no name)
           name: options.name ?? (if options.msg == () => () else if typeof(label) == "String" => label else => show(label)),
           on_hover: if options.hover == () => () else => msg(options.hover, key), transition: if options.msg == () => () else => KIT_HOVER_FADE_TRANSITION,
           style: { radius: 6, bg: if is_selected => "sel_row" else => "transparent", hover: if options.msg == () => #{} else => { bg: if is_selected => "sel_row" else => "row_hover" } } }, [
        options.lead,
        text(key + ":l", label, { size: 13, weight: if options.strong == true => 600 else => 400, color: if is_selected => "on_sel_row" else if options.dim == true => "muted" else => "fg", truncate: true }),
        if detail == () => () else => text(key + ":d", detail, { size: 11, color: if is_selected => "on_sel_row" else => "muted", width: "fill", truncate: true }),
        if detail == () => spacer() else => (),
        if note == () => () else => text(key + ":m", note, { size: 11, font: "mono", color: if is_selected => "on_sel_row" else => options.tone ?? "muted" }),
        options.trail])
}

/// The section rail: `items` `(id, label, meta)`, `at` the id shown; a
/// press sends `on_select` with its id. Text only, the chosen one in the
/// heavier weight on a quiet well; a note (a count) at the right,
/// monospaced. `options`: `name`, `width` (176), `dim` (a search is
/// showing: none is chosen).
share fn kit_section_rail(key, items, at, on_select, options = #{}) = column({ key: key, width: options.width ?? 176, height: "fill", gap: 2, pad: (12, 8, 12, 8),
    a11y_role: "tablist", name: options.name ?? "Sections" },
    map(items, (item) => {
        let (id, label, note) = (item[0], item[1], item[2])
        let on = id == at && options.dim != true
        let row_key = key + ":" + id
        row({ key: row_key, height: 28, pad: (0, 10, 0, 10), gap: 8, align: "center", msg: msg(on_select, id), a11y_role: "tab", selected: on, name: label,
               transition: KIT_HOVER_FADE_TRANSITION, style: { radius: 6, bg: if on => "sel_row_inactive" else => "transparent", hover: { bg: if on => "sel_row_inactive" else => "row_hover" } } }, [
            text(row_key + ":t", label, { size: 13, weight: if on => 600 else => 400, color: if on || options.dim != true => "fg" else => "muted", width: "fill" }),
            if note == () || show(note) == "" => () else => text(row_key + ":m", show(note), { size: 11, font: "mono", color: if on => "fg" else => "muted" })])
    }))

// ── a window's chrome: the status bar, document tabs, a panel's head ─

// A title strip taller than this is the lights' whole view, tab bar included:
// it is read as the Mac's own strip.
let KIT_TITLE_STRIP_MAX_HEIGHT = 44.0
let KIT_MAC_TITLE_STRIP_HEIGHT = 32.0

// The room the traffic lights take when the engine does not say.
let KIT_TRAFFIC_LIGHTS_WIDTH = 70

/// A unified title bar's row (a window with `titlebar: "unified"`):
/// `left` and `right` (lists of nodes) at its ends, the traffic lights'
/// room kept clear before `left`, and `centre` (a node, or `()`) in the
/// middle of the window whatever the ends hold. A press on the bar
/// itself moves the window, and a double press zooms it; its controls
/// keep their presses. `bar` is `loom.resize`'s `titlebar` (`#{ height,
/// left, strip, full }`): the row is the title strip's height, and the
/// native tab bar, when the window has one, gets the room under it. In
/// full screen (`full`, or `()`: headless) there are no lights: the tab
/// bar the system keeps at the top, if any, gets its room (`height`), and
/// the row under it is `options.height`, 36. On the window's own background,
/// a hairline under it.
share fn kit_titlebar(key, bar, left, centre, right, options = #{}) = {
    let full_screen = bar == () || bar.full == true
    let own = options.height ?? 36
    let above = if full_screen => bar.height ?? 0 else => 0
    // a title strip is never taller than 44: an engine that says the
    // lights' whole view (the tab bar in it) is read as the Mac's 32
    let said = bar.strip ?? bar.height ?? own
    let strip = if !full_screen && said > KIT_TITLE_STRIP_MAX_HEIGHT => KIT_MAC_TITLE_STRIP_HEIGHT else => said
    let height = if full_screen => own else => max(strip, options.min ?? 0)
    let under = if full_screen => 0 else => max((bar.height ?? height) - height, 0)
    let lights = if full_screen => 0 else => bar.left ?? KIT_TRAFFIC_LIGHTS_WIDTH
    column({ key: key + ":w", width: "fill", style: { bg: "bg" } },
        (if above > 0 => [row({ key: key + ":tabs", width: "fill", height: above }, [])] else => [])
        + [stack({ key: key, width: "fill", height: height, align: "center", move_window: !full_screen,
                   a11y_role: "toolbar", name: options.name ?? "Title Bar" }, [
              row({ key: key + ":ends", width: "fill", height: height, align: "center", gap: 4, move_window: !full_screen,
                     pad: (0, 10, 0, lights + 12) }, left + [spacer()] + right)]
              + (if centre == () => [] else => [row({ key: key + ":c", height: height, align: "center", move_window: !full_screen }, [centre])]))]
        + (if under > 0 => [row({ key: key + ":tabs", width: "fill", height: under }, [])] else => [])
        + [separator({ key: key + ":edge" })])
}

/// A status bar: `left` and `right` (lists of nodes; `()` skipped) at the
/// window's foot, `middle` (a node taking the room between them, or `()`)
/// — 28 high on the window's own background under a hairline, its items
/// 24 (`kit_status_item`). `options`: `name` ("Status"). It is a band kept
/// clear (`keep_clear`): no help tag is placed over it.
share fn kit_status_bar(key, left, middle, right, options = #{}) = column({ key: key + ":w", width: "fill" }, [
    separator({ key: key + ":edge" }),
    row({ key: key, height: 28, width: "fill", pad: (0, 6, 0, 6), gap: 2, align: "center", style: { bg: "bg" }, keep_clear: true,
           a11y_role: if KIT_HAS_ACCESSIBILITY_DEPTH => "contentinfo" else => "region", name: options.name ?? "Status" },
        left + [middle ?? spacer()] + right)])

/// A status bar's item: words (11, the note's size) or a value (12,
/// monospaced: a position, a count) on a 24-pixel target, quiet until
/// the pointer is over it; a press sends `go` (`()`: words only, no
/// target). `options`: `lead` (a node before the words: a glyph, a dot),
/// `tone` (the words' colour: `muted`; `fg` when what it says matters
/// now; `warn`, `danger`), `value` (monospaced), `name` (what a screen
/// reader is told: what it shows and what a press does), `hover` (a tag:
/// the pointer coming and going, for its help tag), `trail` (a node after
/// the words: a quieter note), `max` (the most width
/// the words take, cut at their end), `on` (what it opens is showing: a
/// quiet well).
share fn kit_status_item(key, label, go, options = #{}) = {
    let mono = options.value == true
    let on = options.on == true
    let said = if label == () => "" else => show(label)
    // a value's numbers monospaced, its words the bar's (one rule for
    // the whole bar: `Ln 37, Col 1` is words and two numbers)
    let words = if said == "" => () else if mono => kit_status_text(key + ":l", said, options.tone ?? "muted")
        else => text(key + ":l", said, { size: 11, color: options.tone ?? "muted", truncate: options.max != (), max_width: options.max })
    row({ key: key, height: 24, gap: 6, pad: (0, 8, 0, if options.lead == () => 8 else => 7), align: "center",
           msg: go, a11y_role: if go == () => () else => "button", name: options.name,
           on_hover: if options.hover == () => () else => msg(options.hover, key),
           style: { radius: 6, bg: if on => "sel_row_inactive" else => (), hover: if go == () => #{} else => { bg: if on => "sel_row_inactive" else => "hover" } } }, [
        options.lead, words, options.trail])
}

// Parts the key, the words and the tone in a cache key.
let KIT_CACHE_KEY_SEPARATOR = "\u{1}"

// Past this many entries the cache of status texts starts again.
let KIT_STATUS_TEXT_CACHE_LIMIT = 512

// A run is `(text, number)`: whether it is a number.
let KIT_RUN_IS_NUMBER = 1

let KIT_DIGITS = "0123456789"

// What may stand between two digits of one number.
let KIT_NUMBER_SEPARATORS = [",", ".", ":", "–"]

/// Words and numbers as the status bar says them: each number (its
/// digits, and a `,` `.` `:` or `–` between two of them; a sign before
/// one) monospaced at 12, the words at 11, in `tone`.
share fn kit_status_text(key, content, tone = "muted") = {
    // made once for a key, its words and its tone (a status bar's
    // position is made again at every keystroke)
    let cache_key = key + KIT_CACHE_KEY_SEPARATOR + content + KIT_CACHE_KEY_SEPARATOR + show(tone)
    let known = map_get(cell.get(KIT_STATUS_TEXT_CACHE), cache_key)
    if known != () => return known
    let made = kit_status_text_node(key, content, tone)
    let held = cell.take(KIT_STATUS_TEXT_CACHE)
    let _t = cell.set(KIT_STATUS_TEXT_CACHE, map_set(if len(map_keys(held)) > KIT_STATUS_TEXT_CACHE_LIMIT => #{} else => held, cache_key, made))
    made
}

// The runs made, by key, words and tone (a few hundred at most).
let KIT_STATUS_TEXT_CACHE = cell(#{})

fn kit_status_text_node(key, content, tone) = {
    let runs = text_to_number_runs(content)
    if len(runs) == 1 && !runs[0][KIT_RUN_IS_NUMBER] => return text(key, content, { size: 11, color: tone })
    // a word run's spaces at its ends as room beside it (a text's own
    // ends are trimmed)
    let gap = (suffix) => row({ key: key + ":g" + suffix, width: 4, height: 1 }, [])
    row({ key: key, gap: 0, align: "center", name: content }, fold(enumerate(runs), [], (nodes, index_and_run) => {
        let (run_text, is_number) = index_and_run[1]
        let index_text = to_string(index_and_run[0])
        if is_number => nodes + [text(key + ":" + index_text, run_text, { size: 12, font: "mono", color: tone })]
        else => nodes + (if str.starts_with(run_text, " ") => [gap(index_text + "a")] else => []) +
                (if str.trim(run_text) == "" => [] else => [text(key + ":" + index_text, str.trim(run_text), { size: 11, color: tone })]) +
                (if str.ends_with(run_text, " ") && str.trim(run_text) != "" => [gap(index_text + "b")] else => [])
    }))
}

// A text cut into `(text, number)` runs: numbers and the words between.
share fn text_to_number_runs(source) = {
    let characters = str.chars(source)
    let length = len(characters)
    let is_digit = (i) => i >= 0 && i < length && str.contains(KIT_DIGITS, characters[i])
    let is_number_part = (i) => is_digit(i) || (contains(KIT_NUMBER_SEPARATORS, characters[i]) && is_digit(i - 1) && is_digit(i + 1)) || ((characters[i] == "+" || characters[i] == "−") && is_digit(i + 1) && !is_digit(i - 1))
    let mut runs = []
    let mut i = 0
    while i < length {
        let in_number = is_number_part(i)
        let mut j = i + 1
        while j < length && is_number_part(j) == in_number { j = j + 1 }
        runs = runs + [(join(skip(take(characters, j), i), ""), in_number)]
        i = j
    }
    runs
}

/// A count with its glyph, for a status item's lead or a row's end: the
/// glyph in `tone` while the count is above zero (else quiet), the count
/// monospaced.
share fn kit_glyph_count(key, glyph, count, tone) = row({ key: key, gap: 4, align: "center" }, [
    icon(key + ":i", glyph, { size: 12, color: if count > 0 => tone else => "muted" }),
    text(key + ":n", to_string(count), { size: 12, font: "mono", color: if count > 0 => "fg" else => "muted" })])

// A tab's width is estimated: a character of its 13-pixel name and of its
// 11-pixel detail, the gap before the detail, and the room its glyph, close
// button and padding take.
let KIT_TAB_LABEL_CHARACTER_WIDTH = 7.4
let KIT_TAB_DETAIL_CHARACTER_WIDTH = 6.2
let KIT_TAB_DETAIL_GAP = 6.0
let KIT_TAB_FIXED_WIDTH = 68.0

// The room kept for the chevron that lists the tabs that do not fit.
let KIT_TABS_MORE_BUTTON_ROOM = 56.0

// The tabs are too many once they pass the row's width less this.
let KIT_TABS_OVERFLOW_SLACK = 32.0

// A gap of `kit_tabs` is `(index, width, bar)`.
let KIT_TAB_GAP_INDEX = 0
let KIT_TAB_GAP_WIDTH = 1
let KIT_TAB_GAP_HAS_BAR = 2

// A tab's width, roughly (13-pixel words, its glyph and close button).
fn kit_tab_natural_width(tab) = min(KIT_TAB_LABEL_MAX_WIDTH, to_float(str.length(show(tab.prefix ?? "") + show(tab.label))) * KIT_TAB_LABEL_CHARACTER_WIDTH) + (if tab.detail == () => 0.0 else => to_float(str.length(show(tab.detail))) * KIT_TAB_DETAIL_CHARACTER_WIDTH + KIT_TAB_DETAIL_GAP) + KIT_TAB_FIXED_WIDTH

// A tab's name is cut past this width (its whole name is the chevron's
// list's and VoiceOver's).
let KIT_TAB_LABEL_MAX_WIDTH = 220.0

// The engine draws a style's hover look over an ancestor's hover too (a
// tab's close button shown while the pointer is over the tab): an older
// one shows the button always.
let ENGINE_HAS_GROUP_HOVER = gui.platform().group_hover == true

// The engine takes the landmark roles, a stepper's and a meter's role,
// and a group's value and range (`a11y_depth`): an older one is given the
// roles it knows (a role it does not know is a problem).
let KIT_HAS_ACCESSIBILITY_DEPTH = gui.platform().a11y_depth == true

/// The first tab `kit_tabs` shows when `tabs_` are wider than `width` (its
/// `options.width`), given the first it showed before (`first`: its
/// `options.first`, `()` at the start). The row stays where it is while
/// the tab shown (`at`) is in view: a press on a tab in view moves none
/// of them. A tab shown from before the row's start becomes its first,
/// one from past its end its last (the least move that brings it into
/// view), and room left at the end by tabs closed is taken by those
/// before. 0 when every tab fits. A program keeps the answer and hands
/// it back as `first`.
share fn kit_tabs_first_shown(tabs_, at, width, first = ()) = {
    if width == () || len(tabs_) < 2 => return 0
    let widths = map(tabs_, kit_tab_natural_width)
    if fold(widths, 0.0, (total, tab_width) => total + tab_width) <= to_float(width) - KIT_TABS_OVERFLOW_SLACK => return 0
    let room = to_float(width) - KIT_TABS_MORE_BUTTON_ROOM
    let shown_index = fold(enumerate(tabs_), -1, (found, index_and_tab) => if index_and_tab[1].id == at => index_and_tab[0] else => found)
    let mut start = clamp(first ?? 0, 0, len(tabs_) - 1)
    if shown_index >= 0 && shown_index < start => { start = shown_index }
    if shown_index >= 0 => {
        let mut sum = fold(take(skip(widths, start), shown_index - start + 1), 0.0, (total, tab_width) => total + tab_width)
        while start < shown_index && sum > room {
            sum = sum - widths[start]
            start = start + 1
        }
    }
    let mut tail = fold(skip(widths, start), 0.0, (total, tab_width) => total + tab_width)
    while start > 0 && tail + widths[start - 1] <= room {
        start = start - 1
        tail = tail + widths[start]
    }
    start
}

// How many tabs fit from `first` in `room`.
fn kit_tabs_fitting_count(tabs_, first, room) = {
    let mut fitting = 0
    let mut used = 0.0
    for tab in skip(tabs_, first) {
        let width = kit_tab_natural_width(tab)
        if used + width > room && fitting > 0 => break
        used = used + width
        fitting = fitting + 1
    }
    fitting
}

// A tab's name's look: the prefix (a folder) quiet before it, only when
// there is one (a text with spans is laid out as a styled run).
// A tab whose file is gone from the disk: its name struck through, muted.
fn kit_missing_tab_label_style(on, whole) = { size: 13, color: "muted", weight: if on => 600 else => 400, truncate: true, max_width: KIT_TAB_LABEL_MAX_WIDTH,
                               spans: [(0, str.length(whole), { color: "muted", strike: true })] }

fn kit_tab_label_style(on, prefix) = {
    let base = { size: 13, color: if on => "fg" else => "muted", weight: if on => 600 else => 400, truncate: true, max_width: KIT_TAB_LABEL_MAX_WIDTH }
    if prefix == "" => base else => map_set(base, "spans", [(0, str.length(prefix), { weight: 400, color: "muted" })])
}

// A tab's close button: × on the tab shown, else shown only while the
// pointer is over its tab; an edited file's dot where × would be (× over
// it while the pointer is on the tab).
fn kit_tab_close_button(tab_key, id, label, on, dirty, on_close) = {
    let quiet = !on && ENGINE_HAS_GROUP_HOVER
    let show_x = (opacity) => { opacity: opacity, group_hover: true, hover: { opacity: 1.0 } }
    let hide_dot = { opacity: 1.0, group_hover: true, hover: { opacity: 0.0 } }
    row({ key: tab_key + ":x", width: 24, height: 24, align: "center", justify: "center", msg: msg(on_close, id), a11y_role: "button",
           name: "Close " + label + (if dirty => " (edited: it asks to save)" else => ""),
           style: { radius: 6, hover: { bg: "pressed" } } }, [
        if dirty && ENGINE_HAS_GROUP_HOVER => stack({ key: tab_key + ":x:s", width: 10, height: 10 }, [
            row({ key: tab_key + ":x:dw", width: 10, height: 10, style: hide_dot }, [
                canvas(tab_key + ":x:dot", [{ op: "circle", cx: 5.0, cy: 5.0, r: 3.5, fill: "fg" }], { width: 10, height: 10, decorative: true })]),
            row({ key: tab_key + ":x:iw", width: 10, height: 10, align: "center", justify: "center", style: show_x(0.0) }, [
                icon(tab_key + ":x:i", "xmark", { size: 9, color: "fg" })])])
        else if dirty => canvas(tab_key + ":x:dot", [{ op: "circle", cx: 5.0, cy: 5.0, r: 3.5, fill: "fg" }], { width: 10, height: 10, decorative: true })
        else => canvas(tab_key + ":x:iw", icon_ops("xmark", 0, 0, 9, if on => "fg" else => "muted"), { width: 9, height: 9, decorative: true,
                                                                                                   style: show_x(if quiet => 0.0 else => 1.0) })])
}

/// About how wide a tab of `kit_tabs` is (`tab` as it is given): the room
/// a row of tabs makes for one dragged over it.
share fn kit_tab_width(tab) = kit_tab_natural_width(tab)

// The room a row of tabs makes where a dragged tab would land: `width` wide
// (opening or closing), the line where it lands at its start when `bar`
// (by the tab before it: the dragged tab's picture, under the pointer, is
// over the room's middle).
fn kit_tab_drop_gap(key, index, width, bar) = row({ key: key + ":gap:" + to_string(index), width: max(0.0, width), height: 32, align: "center", justify: "start", pad: (0, 0, 0, 1), inert: true, style: { clip: true } }, [
    if bar => row({ key: key + ":gap:" + to_string(index) + ":bar", width: 2, height: 20, style: { bg: "accent", radius: 1 } }, []) else => ()])

/// Document tabs over an editor: `tabs` are `#{ id, label, dirty, icon,
/// detail, prefix }`; `at` the id shown. 32 high on the window's quiet
/// surface. The tab shown is plainly the one: on the editor's background
/// and open onto it (no hairline beneath it), its name in the text's
/// colour at the heavier weight, a 2-pixel line in the accent along its
/// top (chosen); the others' names quiet, on the row's hairline.
/// Hairlines part them. A tab's `prefix` (a folder, when names repeat:
/// `loadtest/`) leads its name, quiet, on every tab. Its close button
/// (24 pixels) shows on the tab shown and under the pointer; a file with
/// edits not saved shows a dot there instead (× under the pointer). A
/// press on a tab sends `on_select` with its id, on its close button
/// `on_close`. When the tabs are wider than `options.width` (the room) the
/// tabs that do not fit give way to a chevron that counts them and lists
/// every tab (`on_more`: its message; `more`: that list shows). `options`:
/// `name`, `width`, `on_more`, `more`, `on_more_close`, `context` (a
/// tab's context menu: Loom's `context`, read with the tab's id), `first`
/// (the first tab the row showed before, kept by the program from
/// `kit_tabs_first_shown`: without it the row starts over at each tab
/// shown, and a press on a tab in view moves it to the row's end), `lead`
/// (nodes before the tabs, on the row's surface: a program's own
/// buttons; `width` is then the room left for the tabs). With
/// `drag` (a kind) a tab moves by its drag: dragged as that kind (its id
/// the data, dimmed while `dragging` names it), it lands between the
/// tabs of any row that takes the kind, whose `on_drop` hears the index
/// among `tabs_` (Loom's `loom.drag` `over` says it as it changes); the
/// room the row makes there is the program's (`gaps`: `(index, width,
/// bar)`, the line where it lands drawn in it when `bar`).
share fn kit_tabs(key, tabs_, at, on_select, on_close, options = #{}) = {
    let room = options.width
    let drag = options.drag
    let over = room != () && len(tabs_) > 1 && fold(tabs_, 0.0, (total, tab) => total + kit_tab_natural_width(tab)) > to_float(room) - KIT_TABS_OVERFLOW_SLACK
    // past the room the tab shown stays in view, and the row where it was
    // (`first`): the tabs out of view give way to the chevron's list
    let first = if over => kit_tabs_first_shown(tabs_, at, room, options.first) else => 0
    let fits = if over => kit_tabs_fitting_count(tabs_, first, to_float(room) - KIT_TABS_MORE_BUTTON_ROOM) else => len(tabs_)
    let hidden = len(tabs_) - fits
    // only whole tabs: those that would be cut give way to the chevron
    let items = map(filter(enumerate(tabs_), (index_and_tab) => index_and_tab[0] >= first && index_and_tab[0] < first + fits), (index_and_tab) => {
        let (index, tab) = index_and_tab
        let id = tab.id
        let tab_key = key + ":t:" + show(id)
        let on = id == at
        let dirty = tab.dirty == true
        let label = show(tab.label)
        let prefix = show(tab.prefix ?? "")
        let whole = prefix + label
        let icon_name = tab.icon
        let lifted = drag != () && options.dragging == id
        let tab_row = row({ key: tab_key, height: 29, gap: 6, align: "center", pad: (0, 4, 0, 12), a11y_role: "tab", selected: on,
                   name: whole + (if dirty => ", edited" else => "") + (if tab.gone == true => ", deleted on disk" else => ""), msg: msg(on_select, id), context: options.context, context_arg: id,
                   drag: if drag == () => () else => { kind: drag, data: id, label: whole },
                   style: { bg: if on => "bg" else => "transparent", hover: { bg: if on => "bg" else => "hover" }, opacity: if lifted => 0.4 else => () } }, [
                if icon_name == () => () else => canvas(tab_key + ":i", icon_ops(icon_name, 0, 0, 14, if on => tab.icon_color ?? "fg" else => tab.icon_color ?? "muted"), { width: 14, height: 14, decorative: true }),
                text(tab_key + ":l", whole, if tab.gone == true => kit_missing_tab_label_style(on, whole) else => kit_tab_label_style(on, prefix)),
                if tab.detail == () => () else => text(tab_key + ":d", show(tab.detail), { size: 11, color: "muted" }),
                kit_tab_close_button(tab_key, id, whole, on, dirty, on_close)])
        // the chosen one: the accent's line along its top, and open onto its
        // editor below (no hairline); the others stand on the row's line
        // (one shape for every tab: choosing another changes colours only)
        column({ key: tab_key + ":c", gap: 0, drop_slot: if drag == () => () else => index }, [
            row({ key: tab_key + ":top", width: "fill", height: 2, style: { bg: if on => "accent" else => "transparent" } }, []),
            tab_row,
            row({ key: tab_key + ":base", width: "fill", height: 1, style: { bg: if on => "bg" else => "transparent" } }, [])])
    })
    // the room made where a dragged tab would land (`gaps`: `(index, width,
    // bar)`, the index among `tabs_`; its width the program's to animate)
    let gaps = options.gaps ?? []
    let gap_at = (index) => map(filter(gaps, (gap) => gap[KIT_TAB_GAP_INDEX] == index), (gap) => kit_tab_drop_gap(key, index, gap[KIT_TAB_GAP_WIDTH], gap[KIT_TAB_GAP_HAS_BAR] == true))
    let parted = fold(enumerate(items), [], (nodes, index_and_item) => nodes + gap_at(first + index_and_item[0]) + [index_and_item[1], canvas(key + ":sep:" + to_string(index_and_item[0]),
        [{ op: "line", x1: 0.5, y1: 0.0, x2: 0.5, y2: 31.0, color: "hairline", width: 1 }],
                                                                                   { width: 1, height: 32, decorative: true })]) + gap_at(first + len(items))
    column({ key: key, width: "fill", gap: 0 }, [
        // the row's line runs the bar's width, under the tabs; the tab shown covers it
        stack({ key: key + ":bar", width: "fill", height: 32, style: { bg: "surface" } }, [
          column({ key: key + ":line", width: "fill", height: 32, gap: 0, inert: true }, [
            row({ key: key + ":line:a", width: "fill", height: 31 }, []),
            row({ key: key + ":line:b", width: "fill", height: 1, style: { bg: "hairline" } }, [])]),
          // with `drag` (a kind), a tab is dragged as that kind, its id the
          // data, and the row takes one between its tabs (`on_drop` with the
          // index among `tabs_`), drawing the room `gaps` makes itself
          row({ key: key + ":all", width: "fill", height: 32, gap: 0 }, [
           if len(options.lead ?? []) == 0 => () else => row({ key: key + ":lead", height: 31, gap: 0, pad: (0, 4, 0, 6), align: "center" }, options.lead),
           row({ key: key + ":front", width: "fill", height: 32, gap: 0,
                 on_drop: if drag == () => () else => options.on_drop, accepts: if drag == () => () else => [drag], drop_axis: "x", drop_outline: false }, [
            scroll(key + ":scroll", row({ key: key + ":row", height: 32, gap: 0, a11y_role: "tablist", name: options.name ?? "Open files" }, parted),
                   { axis: "x", width: "fill", height: 32 }),
            if !over => row({ key: key + ":rest", width: 0, height: 32 }, [])
            else => column({ key: key + ":more:c", gap: 0 }, [
                row({ key: key + ":more:w", height: 31, pad: (0, 4, 0, 4), align: "center" }, [
                    // how many give way, and the chevron listing them all
                    row({ key: key + ":more", height: 24, gap: 3, pad: (0, 6, 0, 8), align: "center", msg: options.on_more, a11y_role: "button",
                           name: to_string(hidden) + " more open files; all " + to_string(len(tabs_)) + " listed", selected: options.more == true,
                           style: { radius: 6, bg: if options.more == true => "sel_row_inactive" else => (), hover: { bg: if options.more == true => "sel_row_inactive" else => "hover" } } }, [
                        if hidden <= 0 => () else => text(key + ":more:n", "+" + to_string(hidden), { size: 12, font: "mono", color: "fg" }),
                        icon(key + ":more:i", "chevron.down", { size: 10, color: "fg" })])]),
                row({ key: key + ":more:base", width: "fill", height: 1 }, [])])])])]),
        if !over || options.more != true => ()
        else => menu(key + ":more:menu", key + ":more", map(tabs_, (tab) => { label: show(tab.prefix ?? "") + show(tab.label) + (if tab.dirty == true => " ●" else => "") + (if tab.id == at => " (shown)" else => ""),
                                                                              msg: msg(on_select, tab.id) }), options.on_more_close, { name: "Open files" })])
}

// Nothing to show: no node, or a row or column with no children.
fn is_kit_node_empty(node) = node == () || (is_map_or_record(node) && node.children != () && len(filter(node.children, (child) => child != () && !is_kit_node_empty(child))) == 0 && node.role != "text" && node.role != "canvas")

/// A panel's head: its tabs (a segmented control at the kit's sizes),
/// the tools of the tab shown taking the room left (cut at their start
/// when it is short), and the panel's own controls at the right edge,
/// parted by a hairline. 36 high.
share fn kit_panel_head(key, tabs_node, tools, controls) = row({ key: key, height: 36, width: "fill", pad: (0, 6, 0, 8), gap: 8, align: "center" }, [
    tabs_node,
    row({ key: key + ":tools", width: "fill", height: 36, gap: 4, align: "center", justify: "end", style: { clip: true } }, [tools]),
    // the rule parts the tools from the controls: none without tools
    if is_kit_node_empty(tools) => () else => canvas(key + ":part", [{ op: "line", x1: 0.5, y1: 6.0, x2: 0.5, y2: 18.0, color: "hairline", width: 1 }], { width: 1, height: 24, decorative: true }),
    row({ key: key + ":ctl", gap: 0, align: "center" }, controls)])

// ── an instrument's page: groups, readings, a state ─────────────────

/// A group of a page: its name as a note over a hairline, what it holds
/// under it — no box, no fill. `extra` (nodes) sit at the name's right
/// edge (a legend, a unit, a quiet button). The same arguments as Loom's
/// `profiler_card`, so a page swaps one for the other.
share fn kit_group(key, title, extra, body) = column({ key: key, gap: 8, pad: (0, 0, 8, 0), width: "fill" }, [
    separator({ key: key + ":rule" }),
    row({ key: key + ":h", gap: 10, height: 28, align: "center", width: "fill" }, [text(key + ":t", title, { size: 11, weight: 600, color: "muted" }), spacer()] + extra),
    body])

/// A reading: its name (a note), its value (monospaced, the heavier
/// weight) with its unit, a line about it, and its recent course as a
/// sparkline — on the page, no box. A press sends `go` (then it is a
/// button, its hover a quiet well). The same arguments as Loom's
/// `profiler_tile`.
share fn kit_stat(width, key, label, value, unit, sub, spark, tone = "fg", go = (), zero = true) = column({ key: key, gap: 2, pad: (8, 8, 8, 8), width: "fill",
    msg: go, a11y_role: if go == () => () else => "button", name: label + " " + value + " " + unit,
    style: { radius: 6, hover: if go == () => #{} else => { bg: "row_hover" } } }, [
    text(key + ":k", label, { size: 11, color: "muted" }),
    row({ key: key + ":v", gap: 4, align: "end", height: 20 }, [text(key + ":n", value, { size: 13, weight: 600, font: "mono", color: if tone == "fg" => "fg" else => tone }),
                                                                       text(key + ":u", unit, { size: 11, color: "muted" })]),
    text(key + ":s", sub, { size: 11, color: "muted", truncate: true }),
    canvas(key + ":sp", spark_area_ops(spark, width - 16.0, 24.0, if tone == "fg" => "accent" else => tone, zero), { width: width - 16.0, height: 24, decorative: true })])

/// How something stands, said quietly: a dot in its tone and the words
/// (11) — no pill. `tone`: `ok`, `muted`, `warn`, `danger`. The same
/// arguments as Loom's `profiler_status_pill`.
share fn kit_state_label(key, label, tone) = row({ key: key, gap: 6, align: "center", height: 24, pad: (0, 4, 0, 4) }, [
    icon(key + ":dot", "dot", { size: 10, color: tone }),
    text(key + ":t", label, { size: 11, color: if tone == "ok" || tone == "muted" || tone == "accent" => "muted" else => tone, truncate: true })])

/// A word that qualifies a row (`live`, `no samples`): 11, in its tone,
/// on nothing.
share fn kit_tag(key, label, tone = "muted") = text(key, label, { size: 11, color: if tone == "ok" || tone == "accent" => "muted" else => tone })

// ── a chooser over the window: the palette ───────────────────────────

/// A chord's glyphs as text on a keycap (the palette's hint, already
/// written as the Mac writes it).
share fn kit_keycap_text(key, content, options = #{}) = row({ key: key, height: 20, pad: (0, 6, 0, 6), align: "center",
    style: { radius: 4, bg: options.bg ?? "surface", border: "hairline", border_width: 1 } }, [
    text(key + ":t", content, { size: 12, font: "mono", color: options.color ?? "fg" })])

// The palette's chord column is as wide as the widest keycap among the
// rows shown, and never narrower than its least: a Mac writes a chord in
// a few glyphs (⇧⌘P) and they fit the least; Linux and Windows write it
// in words (Ctrl+Alt+Space) and need more. A keycap is its characters,
// monospaced at 12, with its padding and border.
let KIT_PALETTE_CHORD_COLUMN_LEAST_WIDTH = 72
let KIT_KEYCAP_CHARACTER_WIDTH = 7.2
let KIT_KEYCAP_ROOM_BESIDE_TEXT = 14

/// How wide `kit_palette`'s chord column is for `entries` (the rows
/// shown): the widest `hint`'s keycap, at least the column's least.
share fn kit_palette_chord_column_width(entries) = fold(entries, KIT_PALETTE_CHORD_COLUMN_LEAST_WIDTH, (widest, entry) =>
    max(widest, to_int(math.ceil(to_float(len(str.chars(show(entry.hint ?? "")))) * KIT_KEYCAP_CHARACTER_WIDTH)) + KIT_KEYCAP_ROOM_BESIDE_TEXT))

// A row's label with the characters a query matched in the heavier weight.
fn kit_matched_label(key, label, at, on) = text(key, label, { size: 13, truncate: true, width: "fill", color: if on => "on_sel_row" else => "fg",
    spans: map(at, (i) => (i, i + 1, { weight: 600, color: if on => "on_sel_row" else => "fg" })) })

/// The palette as the kit draws it: a sheet high over the window — the
/// query across its top, a hairline, the entries as rows (a 32-pixel
/// row: the label with its matched characters heavier, a quieter detail,
/// the chord as a keycap at the right edge), the chosen one on the
/// selection's well. The same messages and keys as Loom's `palette_view`
/// (`<tag>.edit/.move/.run/.close`; `<key>:q`, `<key>:r<i>`), so a
/// program swaps one for the other. `options`: `placeholder`, `width`
/// (640), `limit` (12), `name`, `ranked`, `empty` (what to say when
/// nothing matches).
share fn kit_palette(key, palette_state, entries, tag, options = #{}) = {
    if palette_mode(palette_state) == () => return ()
    // `room`: the window's height, the rows fewer where it is short
    let limit = palette_rows_in(options.room, options.limit ?? 12)
    let query = str.trim(palette_state.q)
    let at = palette_state.at
    let all = if options.ranked == true => entries else => palette_rank(palette_state.q, entries)
    let first = palette_first_shown_row(len(all), at, limit)
    let ranked = if options.ranked == true => map(take(skip(all, first), limit), (entry) => {
        let fuzzy_match = palette_fuzzy(query, entry.label)
        map_set(entry, "at", if fuzzy_match == () => [] else => fuzzy_match[1])
    }) else => take(skip(all, first), limit)
    let chord_column_width = kit_palette_chord_column_width(ranked)
    let rows = map(enumerate(ranked), (index_and_entry) => {
        let (index, entry) = (first + index_and_entry[0], index_and_entry[1])
        let on = index == at
        let row_key = key + ":r" + to_string(index)
        let detail = entry.detail ?? ""
        let hint = entry.hint ?? ""
        row({ key: row_key, msg: msg(tag + ".run", index), a11y_role: "listitem", selected: on,
               name: entry.label + (if detail == "" => "" else => ", " + detail) + (if hint == "" => "" else => ", " + hint),
               height: 32, pad: (0, 10, 0, 10), gap: 12, align: "center",
               style: { bg: if on => "sel_row" else => "transparent", radius: 6, hover: { bg: if on => "sel_row" else => "row_hover" } } }, [
            kit_matched_label(row_key + ":l", entry.label, entry.at ?? [], on),
            if detail == "" => () else => text(row_key + ":d", detail, { size: 11, truncate: true, color: if on => "on_sel_row" else => "muted", max_width: 240 }),
            // the chords in a column of their own, so the details stand aligned
            row({ key: row_key + ":hw", width: chord_column_width, justify: "end", align: "center" }, [
                if hint == "" => () else => kit_keycap_text(row_key + ":h", hint, { bg: if on => "bg" else => "surface" })])])
    })
    let body = column({ key: key + ":body", gap: 0, width: "fill" }, [
        row({ key: key + ":head", height: 48, pad: (0, 16, 0, 16), gap: 10, align: "center", width: "fill" }, [
            icon(key + ":mag", "magnifier", { size: 13, color: "muted" }),
            input(key + ":q", palette_state.q, tag + ".edit", { placeholder: options.placeholder ?? "Type a command",
                  on_submit: tag + ".run", name: options.name ?? "Command palette", pass_keys: ["up", "down"], height: 32, width: "fill",
                  style: { border_width: 0, bg: "transparent", size: 15, pad: (0, 2, 0, 2), focus_ring: false, focus: { border_width: 0 } } })]),
        separator({ key: key + ":edge" }),
        column({ key: key + ":list", gap: 0, pad: 6, width: "fill" },
            if len(rows) == 0 => [kit_empty(key + ":none", options.empty ?? "No matches", (), { fill: false })] else => rows)])
    dialog(key, "", body, [], { on_close: tag + ".close", width: options.width ?? 640, pad: 0, gap: 0, radius: 12, shadow: true,
                                 placement: "top", name: options.name ?? "Command palette" })
}

// ── what floats: a list to choose from, a card ──────────────────────

// A hover card's code line is `(text, spans)`, its note `(text, tone)`.
let KIT_CODE_LINE_TEXT = 0
let KIT_CODE_LINE_SPANS = 1
let KIT_NOTE_TEXT = 0
let KIT_NOTE_TONE = 1

/// A row of a list that floats (completions): 24 high, one line, a
/// kind's glyph (monospaced, quiet), the label (monospaced: code), a
/// detail cut with an ellipsis to fit; `on` the chosen one, on the
/// selection's well. The detail stands at the right, at most
/// `detail_width` wide (a type); with `flow` it follows the label and
/// takes the room left (a command's description: the list's `foot` says
/// the chosen one's whole). `options`: `msg`, `on`, `glyph`, `detail`,
/// `detail_width`, `flow`, `name`, `mono` (false: the label in words).
share fn kit_pick_row(key, label, options = #{}) = {
    let on = options.on == true
    let mono = options.mono != false
    let detail = options.detail ?? ""
    let flow = options.flow == true
    let has_detail = !(detail == () || detail == "")
    row({ key: key, msg: options.msg, height: 24, pad: (0, 8, 0, 8), gap: 8, align: "center", name: options.name ?? (if flow && has_detail => label + ", " + show(detail) else => label),
           a11y_role: "listitem", selected: on, width: "fill", style: { bg: if on => "sel_row" else => "transparent", radius: 4, hover: { bg: if on => "sel_row" else => "row_hover" }, clip: true } }, [
        if options.glyph == () => () else => text(key + ":k", options.glyph, { size: 11, font: "mono", width: 14, color: if on => "on_sel_row" else => "muted" }),
        // a detail never aligned to its end: the engine shapes an aligned
        // text at its box's width, wrapping it onto the rows below (its
        // box is never wider than the text, so it sits at the right all
        // the same)
        text(key + ":l", label, { size: if mono => 12 else => 13, font: if mono => "mono" else => (), truncate: true, width: if flow && has_detail => () else => "fill",
                                   max_width: if flow && has_detail => 200 else => (), color: if on => "on_sel_row" else => "fg" }),
        if !has_detail => ()
        else if flow => text(key + ":d", detail, { size: 11, truncate: true, width: "fill", color: if on => "on_sel_row" else => "muted" })
        else => text(key + ":d", detail, { size: 11, truncate: true, max_width: options.detail_width ?? 200, color: if on => "on_sel_row" else => "muted" })])
}

/// A list floating under the caret (`rect`, a field's) or under the node
/// `anchor`: its rows (`kit_pick_row`), 4 around them; under a hairline,
/// a `foot` (a text: the chosen row's whole detail, wrapped) when given.
/// Not modal: the keys stay in the field. `options`: `rect`, `width`,
/// `name`, `on_close`, `foot`.
share fn kit_pick_list(key, anchor, rows, options = #{}) = {
    let foot = options.foot
    let tail = if foot == () || foot == "" => [] else => [
        column({ key: key + ":foot", pad: (4, 0, 0, 0), gap: 0, width: "fill" }, [
            separator({ key: key + ":foot:rule" }),
            column({ key: key + ":foot:b", pad: (6, 8, 4, 8), width: "fill" }, [
                text(key + ":foot:t", show(foot), { size: 11, color: "muted", wrap: true, width: "fill" })])])]
    let body = column({ key: key + ":list", pad: 4, gap: 0 }, rows + tail)
    popover(key, anchor, body, { rect: options.rect, modal: false, width: options.width ?? 380, name: options.name ?? "Completions", on_close: options.on_close })
}

/// A card floating over a place (a hover's, a signature's): the help
/// tag's look and rhythm — 8 and 12 around, 4 between its lines, the
/// text 12 — with whatever lines it is given. Not modal. `options`: `rect`,
/// `width` (at most 520), `name`, `on_close`.
/// A hover's card: what is under the pointer said as a reading. `card`:
/// `code` (the signature or the declaration: lines, each `(text, spans)`,
/// a language's colours as text spans), `code_note` (a quiet line under
/// the code: how much more there is), `context` (a quiet line: where it
/// lives, what it is), `doc` (an `markdown_preview` of its documentation:
/// prose), `links` (`#{ label, items }`, each item `#{ key, label, go }`:
/// the names it mentions that can be gone to, monospaced, after the
/// label's quiet words), `note` (`(text, tone)`: a problem there, in its
/// tone), `actions` (`#{ key, label, go, chord }`: quiet in a footer under
/// a hairline, each with its chord). Links and actions that do not fit
/// one row take another. The kit's popover look, as wide as it needs up
/// to `width` (560), no taller than `max_height` (360: the rest scrolls
/// inside), beside its `rect` and never over it (below, else above).
/// `options`: `rect`, `width`, `max_height`, `name`, `on_close`,
/// `on_hover` (a tag: the pointer coming onto the card and leaving it),
/// `code` (a code block's line as spans, for the doc's fenced code).
share fn kit_hover_card(key, anchor, card, options = #{}) = {
    let code = card.code ?? []
    let actions = card.actions ?? []
    let link_items = card.links.items ?? []
    let code_style = { size: 12, font: "mono" }
    let wide = (measured_text, style) => if measured_text == () || measured_text == "" => 0.0 else => to_float(gui.measure(show(measured_text), style, #{}).width)
    let doc_lines = if card.doc == () => [] else => card.doc.lines ?? []
    let action_width = (action) => wide(action.label, { size: 12 }) + (if action.chord == () => 0.0 else => wide(kit_chord_text(action.chord), { size: 11, font: "mono" }) + 6.0) + 18.0
    let link_width = (item) => wide(item.label, code_style) + 6.0
    let need = fold(code, 0.0, (widest, line) => max(widest, wide(line[KIT_CODE_LINE_TEXT], code_style))) |> max(wide(card.context, { size: 11 })) |> max(wide(card.code_note, { size: 11 }))
        |> max(fold(doc_lines, 0.0, (widest, line) => max(widest, wide(line, { size: 12 }))))
        |> max(fold(actions, 0.0, (total, action) => total + action_width(action) + KIT_CARD_ACTION_GAP))
    let width = clamp(need + 26.0, 240.0, to_float(options.width ?? 560))
    let room = width - 24.0
    let head = filter([
        if len(code) == 0 => () else => column({ key: key + ":sig", width: "fill", gap: 2 }, map(enumerate(code), (index_and_line) => {
            let (index, line) = index_and_line
            text(key + ":sig:" + to_string(index), line[KIT_CODE_LINE_TEXT], { size: 12, font: "mono", color: "fg", spans: line[KIT_CODE_LINE_SPANS] ?? [], wrap: true, width: "fill", ligatures: false })
        })),
        if card.code_note == () || card.code_note == "" => () else => text(key + ":more", card.code_note, { size: 11, color: "muted", truncate: true, width: "fill" }),
        if card.context == () || card.context == "" => () else => text(key + ":ctx", card.context, { size: 11, color: "muted", truncate: true, width: "fill" })], (x) => x != ())
    // a problem there first: what matters now, its glyph and words in its tone
    let note = if card.note == () => () else => {
        let (note_text, note_spans) = markdown_inline_text_spans(card.note[KIT_NOTE_TEXT])
        let tone = card.note[KIT_NOTE_TONE] ?? "fg"
        row({ key: key + ":note:r", width: "fill", gap: 6, align: "start" }, [
            if tone == "danger" || tone == "warn" => icon(key + ":note:i", if tone == "danger" => "xmark.circle" else => "warning", { size: 12, color: tone }) else => (),
            text(key + ":note", note_text, { size: 12, color: tone, wrap: true, width: "fill", spans: note_spans })])
    }
    // the names it mentions, each a link: after the label's quiet words
    let link_label = show(card.links.label ?? "")
    let links = if len(link_items) == 0 => [] else => kit_rows_that_fit(key + ":links",
        (if link_label == "" => [] else => [(row({ key: key + ":links:label", height: 24, align: "center" }, [text(key + ":links:label:t", link_label, { size: 11, color: "muted" })]), wide(link_label, { size: 11 }))]) +
        map(link_items, (item) => (kit_link(item.key, item.label, item.go, { mono: true, name: link_label + " " + item.label }), link_width(item))), room, KIT_CARD_LINK_GAP)
    let body = filter([if len(doc_lines) == 0 => () else => markdown_prose_view(key + ":doc", card.doc, { size: 12, code: options.code, gap: 4 })], (x) => x != ()) + links
    let rule = (rule_key) => column({ key: rule_key, width: "fill", pad: (2, 0, 2, 0) }, [separator({ key: rule_key + ":l" })])
    let foot = if len(actions) == 0 => [] else => [rule(key + ":foot:rule")] +
        kit_rows_that_fit(key + ":foot", map(actions, (action) => (kit_card_action(action.key, action.label, action.chord, action.go), action_width(action))), room, KIT_CARD_ACTION_GAP)
    let lead = if note == () => [] else => [note] + (if len(head) + len(body) > 0 => [rule(key + ":note:rule")] else => [])
    let parts = lead + head + (if len(head) > 0 && len(body) > 0 => [rule(key + ":rule")] else => []) + body + foot
    popover(key, anchor, column({ key: key + ":body", pad: (8, 12, 8, 12), gap: 6, width: "fill",
                                  on_hover: if options.on_hover == () => () else => msg(options.on_hover, key) }, parts),
        { rect: options.rect, modal: false, width: width, max_height: options.max_height ?? 360, name: options.name ?? "Help", on_close: options.on_close })
}

// The room between a card's actions, and between its links.
let KIT_CARD_ACTION_GAP = 2.0
let KIT_CARD_LINK_GAP = 8.0

// Nodes laid in rows, as many to a row as fit `room`: `items` are `(node,
// width)`. The first row keeps `key` (a card's footer is found by it).
fn kit_rows_that_fit(key, items, room, gap) = {
    let mut rows = []
    let mut current = []
    let mut used = 0.0
    for item in items {
        let (node, node_width) = item
        if len(current) > 0 && used + gap + node_width > room => {
            rows = rows + [current]
            current = [node]
            used = node_width
        } else => {
            used = used + (if len(current) > 0 => gap else => 0.0) + node_width
            current = current + [node]
        }
    }
    let all_rows = if len(current) > 0 => rows + [current] else => rows
    map(enumerate(all_rows), (index_and_row) => row({ key: if index_and_row[0] == 0 => key else => key + ":" + to_string(index_and_row[0]), width: "fill", gap: gap, align: "center" }, index_and_row[1]))
}

// An action in a card's footer: its words and its chord, quiet, a
// 24-pixel target.
fn kit_card_action(key, label, chord, go) = row({ key: key, height: 24, gap: 6, pad: (0, 8, 0, 8), align: "center", msg: go, a11y_role: "button",
        name: label + (if chord == () => "" else => " (" + kit_chord_text(chord) + ")"), style: { radius: 6, hover: { bg: "hover" } } }, [
    text(key + ":t", label, { size: 12, color: "fg" }),
    if chord == () => () else => text(key + ":k", kit_chord_text(chord), { size: 11, font: "mono", color: "muted" })])

share fn kit_card(key, anchor, lines, options = #{}) = popover(key, anchor, column({ key: key + ":body", pad: (8, 12, 8, 12), gap: 4, width: "fill" }, lines),
    { rect: options.rect, modal: false, width: options.width ?? 520, name: options.name ?? "Help", on_close: options.on_close })

// ── the sheet, a disclosure, an empty state, a meter, a help tag ─────

/// A sheet over the window: `head` above a hairline, `body` under it; a
/// shadow, radius 12, no padding of its own. Escape, a press beside it,
/// or `on_close` closes it. `options`: `on_close`, `name`.
share fn kit_sheet(key, width, height, head, body, options = #{}) = dialog(key, "", column({ key: key + ":sheet", width: width, height: height, style: { bg: "bg" } }, [
        head, separator({ key: key + ":head:sep" }), body]),
    [], { on_close: options.on_close, dismiss: true, shadow: true, radius: 12, pad: 0, width: width, name: options.name })

/// A sheet's header, 48 high: the leading nodes, then the trailing ones
/// at the right edge.
share fn kit_sheet_head(key, lead, trail) = row({ key: key, height: 48, width: "fill", pad: (0, 12, 0, 16), gap: 12, align: "center" },
    lead + [spacer()] + trail)

// A disclosure's chevron: right when closed, down when open.
fn disclosure_chevron_ops(open) = if open => [{ op: "path", points: [(2.5, 4.5), (6.0, 8.0), (9.5, 4.5)], stroke: "muted", width: 1.4 }]
    else => [{ op: "path", points: [(4.5, 2.5), (8.0, 6.0), (4.5, 9.5)], stroke: "muted", width: 1.4 }]

/// A disclosure: a row with a chevron that shows `child` under it while
/// `open`; a press sends `go`. `options`: `meta` (a note at its right).
share fn kit_disclosure(key, label, open, go, child, options = #{}) = column({ key: key, width: "fill", gap: 0 }, [
    row({ key: key + ":h", width: "fill", height: 32, pad: (0, 4, 0, 2), gap: 8, align: "center", msg: go, a11y_role: "button",
           name: label + (if open => ", shown" else => ", hidden"), transition: KIT_HOVER_FADE_TRANSITION, style: { radius: 6, hover: { bg: "row_hover" } } }, [
        canvas(key + ":chev", disclosure_chevron_ops(open), { width: 12, height: 12, decorative: true }),
        text(key + ":t", label, { size: 13, color: "fg", width: "fill" }),
        if options.meta == () => () else => text(key + ":m", options.meta, { size: 11, color: "muted" })]),
    if open => node_with_transition(child, KIT_REVEAL_TRANSITION) else => ()])

/// The most characters an empty state's line says (`kit_empty`).
share let KIT_EMPTY_LINE_MAX = 200

/// An empty state: what is not here and what would put it here, in one
/// line, quietly (13, `muted`, wrapping in a narrow room, never cut), with
/// the action that would put it here under it — a kit button, or a list
/// of two side by side; `()` for none. Centred in the room it is given,
/// across and down: a panel's body or a list's whole room (`options.fill`
/// false: across only, a row among others, as a palette's "No matches").
share fn kit_empty(key, line, action = (), options = #{}) = {
    let actions = if action == () => [] else if typeof(action) == "List" => filter(action, (a) => a != ()) else => [action]
    let base = { key: key, width: "fill", pad: (16, 16, 16, 16), gap: 10, align: "center", justify: "center" }
    // a line that quotes what the person typed (a filter, a query) says at
    // most `KIT_EMPTY_LINE_MAX` characters of it: a paste of thousands wrapped
    // to more lines than any room has
    let said = if str.length(line) > KIT_EMPTY_LINE_MAX => str.substring(line, 0, KIT_EMPTY_LINE_MAX) + "…" else => line
    column(if options.fill == false => base else => map_set(base, "height", "fill"), [
        text(key + ":t", said, { size: 13, color: "muted", align: "center", wrap: true, max_width: 520 }),
        if len(actions) == 0 => () else => row({ key: key + ":a", gap: 8, align: "center" }, actions)])
}

/// A meter: `raw_fraction` of a whole (0 to 1, past 1 is over) as a 4-pixel bar.
/// Quiet while it is low; the warning's colour past `warn` (0.6), the
/// danger's at 1. `options`: `width` (80), `name` (what it measures; said
/// with `value`, the text of its amount), `value`.
share fn kit_meter(key, raw_fraction, options = #{}) = {
    let width = to_float(options.width ?? 80)
    let fraction = clamp(to_float(raw_fraction), 0.0, 1.0)
    let tone = if to_float(raw_fraction) >= 1.0 => "danger" else if to_float(raw_fraction) > to_float(options.warn ?? 0.6) => "warn" else => options.tone ?? "muted"
    // its amount said as its value, its fraction as its range (a
    // program's meters are progress too: a clone's)
    let said = if KIT_HAS_ACCESSIBILITY_DEPTH => { key: key, width: width, height: 8, align: "center", a11y_role: "progressbar", name: show(options.name ?? ""),
                                value: if options.value == () => to_string(math.round(100.0 * fraction)) + "%" else => show(options.value), range: (fraction, 0.0, 1.0) }
               else => { key: key, width: width, height: 8, align: "center", a11y_role: "progressbar",
                          name: show(options.name ?? "") + (if options.value == () => "" else => ", " + show(options.value)) }
    row(said, [
        canvas(key + ":bar", [{ op: "rect", x: 0.0, y: 2.0, w: width, h: 4.0, radius: 2.0, fill: "pressed" },
                              { op: "rect", x: 0.0, y: 2.0, w: if fraction <= 0.0 => 0.0 else => max(3.0, width * fraction), h: 4.0, radius: 2.0, fill: tone }],
               { width: width, height: 8, decorative: true })])
}

// A slider with no `min`, `max` or `step` runs from 0 to 100 in ones.
let KIT_SLIDER_DEFAULT_MIN = 0
let KIT_SLIDER_DEFAULT_MAX = 100
let KIT_SLIDER_DEFAULT_STEP = 1

// The keys a focused slider takes.
let KIT_SLIDER_KEYS = ["left", "right", "up", "down", "pageup", "pagedown", "home", "end"]

// A value this near a whole number is said as one.
let KIT_WHOLE_NUMBER_TOLERANCE = 0.000001

// A step is said to at most this many decimal places.
let KIT_MOST_DECIMAL_PLACES = 6

/// A slider: a value between `min` and `max` on a 4-pixel track, a knob
/// at the value, 24 high. Pressed or dragged, the value follows the
/// pointer; focused, ← ↓ and → ↑ step it, Page Up and Page Down a page
/// (a tenth of the range), Home and End to the ends; VoiceOver hears it as
/// a slider — its name, its value, its range — and steps or sets it.
/// Every move sends `tag` (its `arg` says what moved it); the program's
/// update turns it into the new value with `kit_slider_value(message, value,
/// options)` (the same `options`), as a canvas's pan and zoom are kept.
/// `options`: `min` (0), `max` (100), `step` (1; `0`: continuous), `page`
/// (a tenth of the range), `name` (what it sets), `text` (the value as
/// VoiceOver says it; else `format(value)`, else its digits), `width`
/// (the track's, 160), `disabled`.
share fn kit_slider(key, value, tag, options = #{}) = {
    let width = to_float(options.width ?? 160)
    let low = to_float(options.min ?? KIT_SLIDER_DEFAULT_MIN)
    let high = to_float(options.max ?? KIT_SLIDER_DEFAULT_MAX)
    let current = clamp(to_float(value ?? low), min(low, high), max(low, high))
    let fraction = if high - low == 0.0 => 0.0 else => clamp((current - low) / (high - low), 0.0, 1.0)
    let off = options.disabled == true
    let knob_radius = KIT_SLIDER_KNOB_RADIUS
    let knob_x = knob_radius + fraction * (width - 2.0 * knob_radius)
    let said = options.text ?? kit_slider_value_text(current, options)
    let ops = [{ op: "rect", x: knob_radius, y: 10.0, w: width - 2.0 * knob_radius, h: 4.0, radius: 2.0, fill: "pressed" },
               { op: "rect", x: knob_radius, y: 10.0, w: if off => 0.0 else => max(0.0, knob_x - knob_radius), h: 4.0, radius: 2.0, fill: "accent" },
               { op: "circle", cx: knob_x, cy: 12.0, r: knob_radius, fill: if off => "bg" else => "raised", stroke: if off => "hairline" else => "border", width: 1 }]
    let go = (arg) => if off => () else => { tag: tag, arg: arg }
    stack({ key: key, width: width, height: 24, a11y_role: "slider", name: options.name, value: said, range: (current, low, high),
             // a press is the track's (`msg`, its own arg, moves nothing:
             // it makes the slider one control the keyboard reaches)
             msg: go("press"), disabled: off, on_key: go(()), pass_keys: if off => [] else => KIT_SLIDER_KEYS,
             on_increment: go("increment"), on_decrement: go("decrement"), on_change: go(()),
             style: { radius: 12 } }, [
        canvas(key + ":track", ops, { width: width, height: 24, decorative: true, on_pointer: go(()) })])
}

// The knob's radius: 8, a 16-pixel knob on the 24-pixel control.
let KIT_SLIDER_KNOB_RADIUS = 8.0

// A slider's value as words: an integer's digits, a fraction's to its
// step's places.
fn kit_slider_value_text(value, opts) = {
    if opts.format != () => return show((opts.format)(value))
    let step = to_float(opts.step ?? KIT_SLIDER_DEFAULT_STEP)
    if step >= 1.0 && math.abs(value - to_float(math.round(value))) < KIT_WHOLE_NUMBER_TOLERANCE => to_string(math.round(value))
    else => str.fixed(value, step_decimal_places(step))
}

// The decimal places a step needs (0.25: 2; 0: 3).
fn step_decimal_places(step) = if step <= 0.0 => 3 else => {
    let mut places = 0
    let mut scaled = step
    while places < KIT_MOST_DECIMAL_PLACES && math.abs(scaled - to_float(math.round(scaled))) > KIT_WHOLE_NUMBER_TOLERANCE { scaled = scaled * 10.0; places = places + 1 }
    places
}

/// The value slider `kit_slider(…, options)`'s message `message` moves it to from
/// `value`, on its step and inside its range; `()` when it does not move
/// it (a move with no press held, a key it does not take). An Int when
/// the range and the step are whole.
share fn kit_slider_value(message, value, options = #{}) = {
    let low = to_float(options.min ?? KIT_SLIDER_DEFAULT_MIN)
    let high = to_float(options.max ?? KIT_SLIDER_DEFAULT_MAX)
    let step = to_float(options.step ?? KIT_SLIDER_DEFAULT_STEP)
    let page = to_float(options.page ?? (if step > 0.0 => max(step, to_float(math.ceil((high - low) / 10.0 / step)) * step) else => (high - low) / 10.0))
    let tick = if step > 0.0 => step else => (high - low) / 100.0
    let current = clamp(to_float(value ?? low), min(low, high), max(low, high))
    let arg = message.arg
    let pointer = if is_map_or_record(arg) => arg else => ()
    let raw = if pointer != () => {
            // the pointer: pressed, or dragged while held (a move after the
            // release, or over it unpressed, moves nothing)
            let action = pointer.action
            if action == "down" || (action == "move" && pointer.held == true) => {
                let knob_radius = KIT_SLIDER_KNOB_RADIUS
                let width = to_float(pointer.w ?? 0.0)
                let fraction = if width <= 2.0 * knob_radius => 0.0 else => clamp((to_float(pointer.x) - knob_radius) / (width - 2.0 * knob_radius), 0.0, 1.0)
                low + fraction * (high - low)
            } else => ()
        }
        else if arg == "increment" || arg == "right" || arg == "up" => current + tick
        else if arg == "decrement" || arg == "left" || arg == "down" => current - tick
        else if arg == "pageup" => current + page
        else if arg == "pagedown" => current - page
        else if arg == "home" => low
        else if arg == "end" => high
        // assistive output's value set: a number, or its digits
        else if typeof(arg) == "Int" || typeof(arg) == "Float" => to_float(arg)
        else if typeof(arg) == "String" => match str.parse_float(str.trim(arg)) { Ok(parsed) => parsed, Err(problem) => () }
        else => ()
    if raw == () => return ()
    let snapped = if step > 0.0 => low + to_float(math.round((raw - low) / step)) * step else => raw
    let clamped = clamp(snapped, min(low, high), max(low, high))
    let whole = typeof(options.min ?? KIT_SLIDER_DEFAULT_MIN) == "Int" && typeof(options.max ?? KIT_SLIDER_DEFAULT_MAX) == "Int" && typeof(options.step ?? KIT_SLIDER_DEFAULT_STEP) == "Int"
    if whole => math.round(clamped) else => match str.parse_float(str.fixed(clamped, step_decimal_places(step) + 1)) { Ok(parsed) => parsed, Err(problem) => clamped }
}

/// A help tag: `content` in a small popover under the node keyed `anchor` (above
/// it when there is no room below, else beside it; always inside the
/// window, off its anchor and any band kept clear: `help_tag_position`),
/// not modal (the keys stay where they were) and never under the pointer
/// (a press where it shows reaches what it covers). `options`: `on_close`,
/// `width` (at most 320), `tone` (`"danger"`: a refusal said).
share fn kit_tip(key, anchor, content, options = #{}) = popover(key, anchor, column({ key: key + ":box", pad: (6, 10, 7, 10), max_width: options.width ?? 320 }, [
        text(key + ":t", content, { size: 12, color: options.tone ?? "fg", wrap: true })]),
    { modal: false, name: "Help", on_close: options.on_close, pass: true })

// ── a help tag's timing ──────────────────────────────────────────────

/// No help shown.
share fn hint_state() = { key: (), text: (), shown: false, by: () }

/// The pointer came over (`over`) or left the row `key` whose help is
/// `help_text`: over it, the help is armed and shown once it rests (`tag` comes
/// back after `KIT.rest`, `kit_motion_ms`'s for `context`); off it, gone. `anchor`:
/// the node the tag sits under when `key` names the help rather than the
/// node (a message's `key`, the node that said it). Answers `(hint,
/// effects)`.
share fn hint_over(hint, key, help_text, over, tag, context = #{}, anchor = ()) = {
    if over && help_text != () && help_text != "" => {
        if hint.key == key => (hint, [])
        else => ({ key: key, text: help_text, shown: false, by: "pointer", anchor: anchor }, [after(max(1, kit_motion_ms(context, KIT.rest)), msg(tag, key))])
    }
    else if !over && hint.key == key && hint.by == "pointer" => (hint_state(), [])
    else => (hint, [])
}

/// The focus moved to the row `key` (its help `help_text`, `()` for none): its
/// help shows at once, as the keyboard's reader expects.
share fn hint_focus(hint, key, help_text) = if help_text == () || help_text == "" => (if hint.by == "focus" => hint_state() else => hint) else => { key: key, text: help_text, shown: true, by: "focus" }

/// The rest came back for `key`: shown, if it is still the one.
share fn hint_rested(hint, key) = if hint.key == key => map_set(hint, "shown", true) else => hint

/// The help showing now, `(anchor, text)` (the anchor its key when it
/// was given none), or `()`.
share fn hint_now(hint) = if hint.shown != true || hint.key == () => () else => (hint.anchor ?? hint.key, hint.text)
