# Loom: a guide

How a Loom program meets the system it runs on, how it is tested and how
it ships. The controls are in [kit.md](kit.md), a terminal in a window in
[terminal.md](terminal.md), what each platform does in
[platforms.md](platforms.md), and the whole design in
[SPEC.md](../SPEC.md).

## Faces and settings

A program declares its faces (`"faces": ["window", "terminal"]`); `run`
picks the window, or the terminal with `--terminal`, `LOOM_FACE=terminal`,
or no display. The program never branches on its context: the system's
appearance, high contrast, and text size (`mod+=`, `mod+-`, `mod+0`) are
the theme's and the runtime's, and a window with `dir: "rtl"` is mirrored.

The system's settings are followed live, with no restart: Appearance
(light, dark, Auto), Increase Contrast (the high-contrast sets), Reduce
Motion (an animated picture stands on its first frame, with a play
button), Reduce Transparency (a dragged item's picture and a dialog's
backdrop drawn solid), and the accent colour when the theme says
`"accent": "system"` (derived per set so white text on it, and the
accent against the background, keep their contrast). A program may
choose its own appearance (`"appearance": "light"`, `"dark"`, or a
function of the model; `"system"` by default), and with
`runtime_messages` hears `loom.settings` (`#{ dark, contrast,
reduce_motion, reduce_transparency, accent, text }`) at boot and on each
change. A test sets them with `set_context(s, #{ ... })`. The same program
hears what the platform asks of the application: `loom.open` with the
paths the Finder asks it to open (Open With, a drop on its Dock icon),
`loom.urls` with URLs in a scheme it declares (`[bundle] url_schemes`),
`loom.new_tab` (a tab bar's +) and `loom.tabs` (`#{ window, tabs }`, a
window's tabs as they stand); a message a window's input made carries
the window's key as `win`. A window shares a tab bar with `tabbing` (and
opens as another's tab with `tab_of: key`); `window_tab(key, "next" |
"previous" | "merge" | "detach" | "bar")` moves through it. A test sends
them with `open_paths(s, paths)`, `open_urls(s, urls)` and `new_tab_pressed(s)`. A window with
`titlebar: "unified"` (macOS) runs its content under a transparent title
bar, the traffic lights kept: `loom.resize` says the bar's `titlebar`
(`#{ height, left, strip }`), and `kit_titlebar` lays a row in it whose
own ground moves the window (`move_window: true` on a group).

## Context menus

A node's `context` is its menu: a list of `#{ label,
msg, keys?, enabled?, checked?, submenu?, command? }` and `"separator"`,
or `(model, arg) => items` read as it opens (`arg` the tree row's id or
the list row's index under the pointer). A right click, ⌃-click,
Shift-F10, the Menu key or `show_context(key)` opens it as the
platform's own menu (macOS; Loom draws its action menu on an engine
without one); a `command` item shows that command's keys and follows
its `when`. Tests: `right_click`, `context_items`, `choose(s, key,
"Copy > Relative Path")`, `dismiss_context`.

## Shipping an application

`olang tools/loom.ol bundle main.ol` builds `dist/NAME.app`
from the project's `olang.toml` `[bundle]` table (see `tools/loom.ol`):
the runtime, the program and its packages as the application's modules,
the fonts, an icon from an SVG or a PNG, the document types it opens, files
it reads as files, a plain olang for the programs it runs, signed ad hoc
or with `LOOM_SIGN_IDENTITY` (the hardened runtime either way, with olang's one
entitlement, allow-jit), its URL schemes (`url_schemes`) and code layers
(`[bundle.layers]`) declared, the runtime's dSYM kept beside it, and
`SOURCE_DATE_EPOCH` making two builds of the same sources the same bytes.

## Testing a program

The tools are in `lib/test.ol`, `lib/fuzz.ol`, `lib/sweep.ol` and
`lib/replay.ol`.

```olang
use loom.lib.test { drive, click, press, model, snapshot, tree_snapshot }
use loom.lib.fuzz { fuzz }
use loom.lib.sweep { sweep }

test "the count goes up" {
    let s = drive(PROGRAM) |> click("inc") |> press("=")
    assert_eq(model(s), 2)
    tree_snapshot(s, "counter")       // what a screen reader is told
    snapshot(s, "counter")            // the pixels
}

test "it holds up" {
    fuzz(PROGRAM, #{ "rounds": 10, "steps": 40 })   // random sessions, shrunk on failure
    sweep(PROGRAM, [0, 1000000])                     // every size, scale, theme
}
```

```bash
LOOM_RECORD=session.lmr olang examples/counter/main.ol   # record a session
olang tools/loom.ol replay session.lmr --verify          # replay it, turn by turn
olang tools/loom.ol replay session.lmr --test --out tests/session_test.ol
olang tools/loom.ol fuzz --program examples.form.app --rounds 40
olang tools/loom.ol sweep --program examples.gallery.app --full
```
