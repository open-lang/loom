# The kit

`lib/kit.ol` (all in `use loom { … }`) is a small set of controls for a
tool's settings and lists, one look over the theme's tokens (SPEC §13.1). Each is a pure view over
its arguments; each is tested headless with its pixels in light, dark
and high contrast (tests/kit_test.ol).

```olang
use loom { kit_setting_row, kit_rule, kit_switch, kit_stepper, kit_select, kit_shortcut_recorder, hint_over, hint_rested, hint_now, kit_tip }

fn editor_rows(m) = [
    kit_setting_row("r:font", "Font", kit_select("r:font:c", FONTS, m.font_at, "font", #{ "name": "Font" })),
    kit_setting_row("r:size", "Size", kit_stepper("r:size:c", to_string(m.size) + " pt", msg("size", m.size - 1), msg("size", m.size + 1), #{ "name": "Size", "at_min": m.size <= 9 })),
    kit_rule("r:rule"),
    kit_setting_row("r:wrap", "Wrap long lines", kit_switch("r:wrap:c", m.wrap, "wrap", "Wrap long lines"), #{ "hover": "hover" })]
```

| part | arguments | sends |
|---|---|---|
| `KIT` | the tokens: `label` 13, `value` 12, `meta` 11, `strong` 600; the grid `s1`…`s6` (4–32); `row` 36, `row_dense` 30, `control` 24, `header` 48; `r_chip` 4, `r_control` 6, `r_sheet` 12; `hairline` 1; `fast` 120, `base` 200, `rest` 450 ms | |
| `kit_motion_ms(ctx, ms)` | a duration, 0 under Reduce Motion | |
| `kit_label`, `kit_value`, `kit_meta` | `(key, text, opts)`: 13 the text's colour; 12 monospaced; 11 muted | |
| `kit_setting_row(key, label, control, opts)` | `hover` (a tag), `meta` (a note or a node before the control, it gives way first), `tone`, `dim`, `height` | `hover` with `arg` the key and `over` |
| `kit_rule(key)` | a hairline, 12 above and below | |
| `kit_switch(key, on, msg, name, opts)` | Loom's `toggle` leaf: 36 × 24, said as a switch with its state; `disabled` | `msg` with the new state |
| `kit_stepper(key, value, dec, inc, opts)` | `name`, `at_min`, `at_max`, `width` | `dec` / `inc` |
| `kit_select`, `kit_segmented`, `kit_field` | Loom's select, segmented control and input at 24 high (a segment 24 in a 28 well); `name`, `width`, `mono`, `placeholder`, `on_submit`; `kit_segmented` with `underline: true` is a row of words, the chosen one over a line in the accent, and with `bar: false` too a row with no line, its choice said by weight and colour | their `on_change` |
| `kit_search_field(key, value, on_change, opts)` | the field is the box; `placeholder`, `name`, `width`, `on_clear` (✕), `pass_keys` | `on_change`, `on_clear` |
| `kit_shortcut_recorder(key, chords, go, opts)` | a recorder: `recording`, `on_key`, `name`, `said`, `tone`, `hot`, `hint`, `width`; recording it takes every chord (`pass_keys: "all"`) | `go` to start; `on_key` with the chord |
| `kit_keycap(s)`, `kit_chord_text`, `is_shortcut_chord` | a chord as ⇧⌘K on a chip; whether a chord can be a shortcut | |
| `kit_button(key, label, msg, opts)`, `kit_icon_button(key, glyph, msg, name, opts)` | `primary`, `quiet`, `disabled`, `name`, `width`; a glyph button's `ops` (its own glyph, a 16 box), `on` (a quiet well: what it opens shows), `hover`, `size`, `color` | `msg`; `hover` |
| `kit_list_row(key, label, opts)` | `msg`, `selected`, `role`, `name`, `lead`, `detail`, `meta`, `trail`, `strong`, `dim`, `hover`, `height` | `msg` |
| `kit_search_option(key, glyphs, on, msg, name)` | a search's option (Aa, W, .*): monospaced glyphs on a 28 × 24 target, a quiet well while on, said with its state | `msg` |
| `kit_titlebar(key, bar, left, centre, right, opts)` | a unified title bar's row: the lights' room kept at the left, `centre` in the middle of the window, its ground moving the window and a double press zooming it; `bar` is `loom.resize`'s `titlebar` |
| `kit_status_bar(key, left, middle, right, opts)`, `kit_status_item(key, label, msg, opts)` | a 28-high bar under a hairline on the window's background; an item 24 high: `lead`, `trail`, `tone` (muted, fg, warn, danger), `value` (12 monospaced), `max`, `on`, `name`, `hover` (`msg` `()`: words only) | `msg`; `hover` |
| `kit_glyph_count(key, glyph, n, tone)` | a count with its glyph, the glyph in `tone` while above zero | |
| `kit_tabs(key, tabs, at, on_select, on_close, opts)` | document tabs `#{ id, label, dirty, icon, detail }`, 32 high: the one shown opens onto its editor, a 24-pixel close button (a dot while edited); `width` (the room) and past it a chevron listing them (`on_more`, `more`, `on_more_close`); `drag` (a kind): a tab dragged to another place in any row that takes it (`dragging` dims it; `gaps` `(index, width, bar)` the room made where it would land, `kit_tab_width` a tab's); keys `<key>:t:<id>`, `:x`, `:gap:<i>` | `on_select`, `on_close` with the id; `on_drop` with Loom's drop (`index` among the tabs) |
| `kit_panel_head(key, tabs, tools, controls)` | a panel's head, 36 high: its tabs, the tools taking the room left (cut at their start), the controls parted by a hairline at the right edge (`<key>:ctl`) | |
| `kit_palette(key, ps, entries, tag, props)` | Loom's palette as the kit draws it: the same state, messages and keys (`<key>:q`, `<key>:r<i>`); a 32-high row, the matched characters heavier, a detail, the chord (`hint`) as a keycap in a column of its own; `placeholder`, `width`, `limit`, `name`, `ranked`, `empty` | `<tag>.edit/.move/.run/.close` |
| `kit_keycap_text(key, s, opts)` | a chord already written (⇧⌘P) on a keycap | |
| `kit_pick_row(key, label, opts)`, `kit_pick_list(key, anchor, rows, opts)` | a floating list (completions): 24-high rows of one line, `glyph`, `detail` (cut with an ellipsis: at the right, or after the label with `flow`), `on`, `mono`; the list under `anchor` or a caret's `rect`, not modal, a `foot` under a hairline (the chosen row's whole detail) | the row's `msg` |
| `kit_card(key, anchor, lines, opts)` | a card with the help tag's look and rhythm (a hover, a signature): `rect`, `width`, `name`, `on_close` | `on_close` |
| `kit_group(key, title, extra, body)`, `kit_stat(w, key, label, value, unit, sub, spark, tone, go)` | an instrument's page: a group's name over a hairline (no box); a reading on the page (its value monospaced, a sparkline) — the arguments of Loom's `profiler_card` and `profiler_tile` | `go` |
| `kit_state_label(key, label, tone)`, `kit_tag(key, label, tone)` | how something stands, a dot and words (no pill); a word that qualifies a row | |
| `kit_section_rail(key, items, at, on_select, opts)` | `items` `(id, label, note)`; `width`, `dim`, `name` | `on_select` with the id |
| `kit_sheet(key, w, h, head, body, opts)`, `kit_sheet_head(key, lead, trail)` | a dialog with a shadow, radius 12, its content through the flat core; `on_close`, `name` | `on_close` |
| `kit_disclosure(key, label, open, go, child, opts)` | `meta` | `go` |
| `kit_empty(key, line, action, opts)` | what is not here and what would put it here: one quiet line, its action (a kit button, or two) under it, centred across and down in its room; `fill` (false: across only, a row among others) | the action's |
| `kit_meter(key, frac, opts)` | `width`, `name`, `value`, `warn`, `tone`; said as a progress bar | |
| `kit_slider(key, value, tag, opts)`, `kit_slider_value(m, value, opts)` | a value on a 4-pixel track, its knob 16 on a 24-high control: pressed or dragged it follows the pointer, ← → ↑ ↓ step it, Page Up and Down a page, Home and End the ends; said as a slider (its name, value and range; VoiceOver steps and sets it); `min`, `max`, `step` (`0` continuous), `page`, `name`, `text` (the value as said), `format`, `width`, `disabled`. The update turns its message into the new value with `kit_slider_value` (the same `opts`): on its step, in its range, an Int when they are whole, `()` when it did not move | `tag`, its `arg` what moved it |
| `kit_tip(key, anchor, text, opts)`, `hint_state`, `hint_over`, `hint_focus`, `hint_rested`, `hint_now` | a help tag under `anchor`, not modal; its timing (armed on the pointer, shown after `KIT.rest`, at once on the focus) | `hint_over` answers an `after` effect |

Two engine-level props came with it, for any program: a group's
`on_hover` (its message once as the pointer comes into its box, `over:
true`, and once as it leaves), and `pass_keys: "all"` with `on_key` (the
focused node hears every chord, a menu's key equivalent too).
A third came later: a node's `on_alt_click` (its message on an ⌥-click
anywhere inside it — the left button let go with option held — whatever
else the press did; a test's `click(s, key, #{ alt: true })`).
