//! palette — a command palette: one box over the command table (and
//! whatever else a program hands it: files, symbols), fuzzy-ranked as
//! you type. ↑ ↓ choose, Enter runs, Escape closes.
//!
//!     // each of palette_tags("pal") (pal.edit, pal.move, pal.run, pal.close):
//!     (m, x) => {
//!         let (ps, run) = palette_update(map_get(m, "pal"), x, palette_entries(m))
//!         (map_set(m, "pal", ps), if run == () => [] else => [send(map_get(run, "msg"))])
//!     }
//!     palette_view("pal", map_get(m, "pal"), palette_entries(m), "pal")
//!     // ↑ and ↓ in its box: palette_key_commands("pal", (m) => map_get(m, "pal") != ())
//!
//! An entry is `#{ label, detail, hint, msg, kind }`: `label` is what is
//! matched; `detail` (quieter) and `hint` (a key, at the right) are
//! shown. `palette_commands(table, model)` makes the entries of a
//! command table (those not hidden, whose `when` holds), their chords as
//! the platform writes them. The ranking: every typed character in
//! order; a run of them, or one at a word's start, counts more; a
//! shorter label wins a tie.

use lib.view { row, column, text, input, dialog, separator }
use lib.effects { focus, announce }
use lib.commands { chord_of, command, command_label }
use lib.message { msg }

// `palette_fuzzy` answers `(score, places)`.
let FUZZY_SCORE = 0
let FUZZY_PLACES = 1
// What a matched character adds to the score beyond 1: when it follows
// the last match, and when it starts a word.
let FUZZY_RUN_BONUS = 5
let FUZZY_WORD_START_BONUS = 4
// A point of score against a character of the label, so a shorter label
// only wins a tie.
let FUZZY_SCORE_WEIGHT = 100
// The last match's place before there is one: no character follows it.
let FUZZY_NO_MATCH_YET = -2
// The rows a palette shows when its props give no `limit`.
let PALETTE_DEFAULT_ROWS = 12
// What `palette_rows_in` takes off a window's height before the rows: the
// sheet's head (the query), the hairline under it, its pads, and a margin
// over and under the sheet.
let PALETTE_HEAD_HEIGHT = 48.0
let PALETTE_HAIRLINE = 1.0
let PALETTE_PADS = 12.0
let PALETTE_MARGINS = 64.0
let PALETTE_ROW_HEIGHT = 32.0
let PALETTE_LEAST_ROWS = 3

/// A palette, open, in `mode` (a program's word: `"commands"`, `"files"`)
/// with the query `query`.
share fn palette_state(mode = "commands", query = "") = { mode: mode, q: query, at: 0, open: true }

/// The palette's mode, or `()` when it is closed.
share fn palette_mode(palette) = if palette.open != true => () else => palette.mode

/// What is typed.
share fn palette_query(palette) = if palette == () => "" else => palette.q

fn is_palette_word_separator(character) = character == " " || character == "/" || character == "." || character == "_" || character == "-" || character == ":"

/// How well `query` matches `label`: `()` for no match, else `(score, at)` —
/// higher is better; `at` the matched characters' places.
share fn palette_fuzzy(query, label) = {
    let query_chars = str.chars(str.to_lower(query))
    let query_length = len(query_chars)
    if query_length == 0 => return (0, [])
    let label_chars = str.chars(str.to_lower(label))
    let mut query_index = 0
    let mut score = 0
    let mut last_match = FUZZY_NO_MATCH_YET
    let mut at = []
    let mut label_index = 0
    while label_index < len(label_chars) && query_index < query_length {
        let character = label_chars[label_index]
        if character == query_chars[query_index] => {
            let at_word_start = label_index == 0 || is_palette_word_separator(label_chars[label_index - 1])
            score = score + 1 + (if label_index == last_match + 1 => FUZZY_RUN_BONUS else => 0) + (if at_word_start => FUZZY_WORD_START_BONUS else => 0)
            last_match = label_index
            at = at + [label_index]
            query_index = query_index + 1
        }
        label_index = label_index + 1
    }
    if query_index < query_length => () else => (score * FUZZY_SCORE_WEIGHT - len(label_chars), at)
}

/// The entries ranked for `query`, best first, at most `limit`; each carries
/// `at` (the matched characters, for drawing); an entry's `also` (other
/// words for it) finds it too, below its own. An empty query keeps the
/// given order.
share fn palette_rank(query, entries, limit = 50) = {
    if str.trim(query) == "" => return take(map(entries, (entry) => map_set(entry, "at", [])), limit)
    let mut scored = []
    for entry in entries {
        let own_match = palette_fuzzy(str.trim(query), entry.label)
        // an entry's other names (`also`: "Settings Preferences" for a
        // Control Center) find it too, below a match of its own words,
        // nothing of its label marked
        let also_match = if own_match == () && entry.also != () => palette_fuzzy(str.trim(query), entry.also) else => ()
        if own_match != () => { scored = scored + [(own_match[FUZZY_SCORE], map_set(entry, "at", own_match[FUZZY_PLACES]))] }
        else if also_match != () => { scored = scored + [(also_match[FUZZY_SCORE] - 1, map_set(entry, "at", []))] }
    }
    let sorted = col.sort_by(scored, (score_and_entry) => 0 - score_and_entry[0])
    take(map(sorted, (score_and_entry) => score_and_entry[1]), limit)
}

let PALETTE_KEY_GLYPHS = #{ "mod": "⌘", "ctrl": "⌃", "alt": "⌥", "shift": "⇧", "super": "⌘", "enter": "↩", "escape": "⎋", "backspace": "⌫",
                 "up": "↑", "down": "↓", "left": "←", "right": "→", "tab": "⇥", "space": "Space", "\\": "\\" }
// The modifiers in the order the Mac's menus write them.
let PALETTE_MODIFIER_ORDER = ["ctrl", "alt", "shift", "mod", "super"]

/// A chord as the Mac writes it, its modifiers in the menus' order
/// (⌃ ⌥ ⇧ ⌘): `"mod+shift+o"` → `"⇧⌘O"`.
share fn palette_chord_text(chord) = {
    let parts = str.split(chord_of(chord), "+")
    let key = last(parts)
    let modifiers = take(parts, len(parts) - 1)
    let marks = fold(PALETTE_MODIFIER_ORDER, [], (marks_so_far, modifier) => if contains(modifiers, modifier) && !contains(marks_so_far, map_get(PALETTE_KEY_GLYPHS, modifier)) => marks_so_far + [map_get(PALETTE_KEY_GLYPHS, modifier)] else => marks_so_far)
    join(marks, "") + (map_get(PALETTE_KEY_GLYPHS, key) ?? str.to_upper(key))
}

/// The entries of command table `table` for `model`: those not hidden
/// whose `when` holds, their first chord as the hint.
share fn palette_commands(table, model) = {
    let shown = filter(table, (definition) => definition.hidden != true && (definition.when == () || (definition.when)(model) == true))
    map(shown, (definition) => {
        let keys = definition.keys
        { label: command_label(definition, model), detail: definition.menu ?? "", kind: "Command",
           hint: if len(keys) == 0 => "" else => palette_chord_text(keys[0]), msg: definition.msg }
    })
}

/// The tags a palette's messages carry: `tag.edit`, `tag.move`,
/// `tag.run`, `tag.close`.
share fn palette_tags(tag) = [tag + ".edit", tag + ".move", tag + ".run", tag + ".close"]

/// The commands that move the choice with ↑ and ↓ in the palette's box
/// (its keys reach the program's commands): `when(model)` says it is open.
share fn palette_key_commands(tag, when) = [
    command(tag + ".up", "Previous", msg(tag + ".move", -1), { keys: ["up"], context: "input", when: when, hidden: true }),
    command(tag + ".down", "Next", msg(tag + ".move", 1), { keys: ["down"], context: "input", when: when, hidden: true })]

/// A message of the palette (one of `palette_tags`) over `entries` (as ranked by the
/// view: the same list): `(state, chosen)` — `chosen` the entry Enter or
/// a click ran (the palette closes), else `()`. A closed palette is `()`.
share fn palette_update(palette, message, entries, ranked = false) = {
    if palette == () => return ((), ())
    let parts = str.split(show(message.tag), ".")
    let what = parts[len(parts) - 1]
    let shown_entries = if ranked => entries else => palette_rank(palette.q, entries)
    let entry_count = len(shown_entries)
    if what == "edit" => (palette |> map_set("q", message.arg ?? "") |> map_set("at", 0), ())
    else if what == "move" => (map_set(palette, "at", if entry_count == 0 => 0 else => (palette.at + message.arg + entry_count) % entry_count), ())
    else if what == "run" => {
        let chosen_row = message.arg ?? palette.at
        if chosen_row < 0 || chosen_row >= entry_count => (palette, ()) else => ((), shown_entries[chosen_row])
    }
    else if what == "close" => ((), ())
    else => (palette, ())
}

/// The first of `entry_count` entries a palette showing `limit` rows shows, so the
/// chosen one (`chosen_row`) is always among them: ↓ past the last row shown
/// moves the rows, never the choice out of sight.
share fn palette_first_shown_row(entry_count, chosen_row, limit) = {
    if limit <= 0 || entry_count <= limit || chosen_row < limit => return 0
    min(chosen_row - limit + 1, entry_count - limit)
}

/// How many rows a palette shows in a window `room` high: `limit`, or
/// fewer so its query never scrolls away (the sheet's head 48, its pads,
/// a margin over and under it; rows of 32), and at least 3.
share fn palette_rows_in(room, limit) = if room == () => limit else => max(PALETTE_LEAST_ROWS,
    min(limit, to_int((to_float(room) - PALETTE_HEAD_HEIGHT - PALETTE_HAIRLINE - PALETTE_PADS - PALETTE_MARGINS) / PALETTE_ROW_HEIGHT)))

/// The messages a palette's keys send, for a program's command table:
/// ↑ and ↓ in its box.
share fn palette_move_for_chord(palette, chord) = if chord == "up" => -1 else if chord == "down" => 1 else => 0

// A label with its matched characters drawn stronger.
fn palette_matched_label(key, label, at, chosen) = {
    let spans = map(at, (i) => (i, i + 1, { weight: 650, color: if chosen => "on_sel_row" else => "fg" }))
    text(key, label, { size: 13, truncate: true, width: "fill", color: if chosen => "on_sel_row" else => "fg", spans: spans })
}

/// The palette, or `()` when closed: a box over the window, high up, with
/// the query and the ranked entries. Its messages are `palette_tags`:
/// `.edit` (the query), `.move` (`arg` ±1), `.run` (`arg` the row, or
/// `()` the chosen one), `.close`. `props`: `placeholder`, `width`,
/// `limit` (rows shown), `name`, `ranked` (the entries are in the order
/// to show: the program ranked them; pass the same to `palette_update`).
share fn palette_view(key, palette, entries, tag, props = #{}) = {
    if palette_mode(palette) == () => return ()
    let limit = palette_rows_in(props.room, props.limit ?? PALETTE_DEFAULT_ROWS)
    // entries a program ranked itself (files by recency and place) keep
    // their order; their matched characters are found for the drawing
    let at = palette.at
    let all_entries = if props.ranked == true => entries else => palette_rank(palette.q, entries)
    let first_row = palette_first_shown_row(len(all_entries), at, limit)
    let ranked = if props.ranked == true => map(take(skip(all_entries, first_row), limit), (entry) => {
        let found = palette_fuzzy(str.trim(palette.q), entry.label)
        map_set(entry, "at", if found == () => [] else => found[FUZZY_PLACES])
    }) else => take(skip(all_entries, first_row), limit)
    let rows = map(enumerate(ranked), (index_and_entry) => {
        let (row_index, entry) = (first_row + index_and_entry[0], index_and_entry[1])
        let chosen = row_index == at
        let row_key = key + ":r" + to_string(row_index)
        let detail = entry.detail ?? ""
        row({ key: row_key, msg: msg(tag + ".run", row_index), a11y_role: "listitem",
               name: entry.label + (if detail == "" => "" else => ", " + detail),
               height: 30, pad: (0, 10, 0, 10), gap: 10, align: "center",
               style: { bg: if chosen => "sel_row" else => "raised", radius: 5, hover: { bg: if chosen => "sel_row" else => "hover" } } }, [
            palette_matched_label(row_key + ":l", entry.label, entry.at ?? [], chosen),
            if detail == "" => () else => text(row_key + ":d", detail, { size: 12, truncate: true, color: if chosen => "on_sel_row" else => "muted", width: 220, align: "end" }),
            if entry.hint ?? "" == "" => () else => text(row_key + ":h", entry.hint, { size: 12, color: if chosen => "on_sel_row" else => "muted" })])
    })
    let body = column({ key: key + ":body", gap: 6 }, [
        // the query as a search field across the top, as a Mac's spotlight
        // is, the entries under a hairline
        input(key + ":q", palette.q, tag + ".edit", { placeholder: props.placeholder ?? "Type a command",
              on_submit: tag + ".run", name: props.name ?? "Command palette", pass_keys: ["up", "down"], height: 38,
              style: { border_width: 0, bg: "transparent", size: 15, pad: (0, 10, 0, 10), focus: { border_width: 0 } } }),
        separator({ key: key + ":edge" }),
        column({ key: key + ":list", gap: 1 }, if len(rows) == 0 => [text(key + ":none", "No matches", { color: "muted", size: 13, pad: (6, 10, 6, 10) })] else => rows)
    ])
    dialog(key, "", body, [], { on_close: tag + ".close", width: props.width ?? 600, pad: 8, gap: 0,
                                 placement: "top", name: props.name ?? "Command palette" })
}

test "the fuzzy rank prefers runs and word starts, and keeps the matched places" {
    let es = [{ label: "Go to Line" }, { label: "Toggle Comment" }, { label: "Go to Symbol" }, { label: "Format Document" }]
    let r = palette_rank("gtl", es)
    assert_eq(r[0].label, "Go to Line")
    assert_eq(r[0].at, [0, 3, 6])
    assert_eq(len(palette_rank("zzz", es)), 0)
    assert_eq(palette_fuzzy("", "x"), (0, []))
    assert(palette_fuzzy("tc", "Toggle Comment")[0] > palette_fuzzy("tc", "Format Document Text Content")[0])
    assert_eq(palette_chord_text("mod+shift+o"), "⇧⌘O")
    let named = [{ label: "Control Center…", also: "Settings Preferences" }, { label: "Reset the Sidebar Sizes" }]
    assert_eq(map(palette_rank("settings", named), (e) => e.label), ["Control Center…"])
    assert_eq(palette_rank("settings", named)[0].at, [])
    assert_eq(map(palette_rank("reset", named), (e) => e.label), ["Reset the Sidebar Sizes"])
    assert_eq(palette_chord_text("alt+shift+mod+c"), "⌥⇧⌘C")
    assert_eq(palette_chord_text("ctrl+mod+left"), "⌃⌘←")
}

test "a palette moves, runs the chosen entry, and closes" {
    let es = [{ label: "Alpha", msg: "a" }, { label: "Beta", msg: "b" }]
    let (p1, r1) = palette_update(palette_state(), msg("p.move", 1), es)
    assert_eq(p1.at, 1)
    let (p2, r2) = palette_update(p1, msg("p.run"), es)
    assert_eq(p2, ())
    assert_eq(r2.msg, "b")
    let (p3, r3) = palette_update(palette_state(), msg("p.edit", "bet"), es)
    let (p4, r4) = palette_update(p3, msg("p.run"), es)
    assert_eq(r4.label, "Beta")
}
