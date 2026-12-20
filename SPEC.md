# Loom — a desktop UI framework for olang

This is Loom's design and the reasons for it. Drawing is on the GPU,
layout runs in olang, a program can have both a window and a terminal
face, and the most common fonts ship with it.

Loom is a framework for writing desktop applications in olang: tools with
windows (a database browser, a git client, a log viewer, a dashboard over
an API), utilities that live in a menu bar or a tray, and the dialogs and
inspectors around them. It draws every pixel itself — no webview, no
platform widget toolkit — and ships as one executable. The same program
can also run in a terminal: a Loom program has a window face and,
through Heddle, a terminal face, and picks one at launch.

It depends on olang, its standard library, and Heddle (for the terminal
face). It shares
an idea with Heddle — a program is a pure function of its
state, and everything else is data the runtime performs — and it shares
Heddle's vocabulary: the program map, effects with owners, keys as one
table, a semantic view, and testing built in. A Heddle author should be
at home in Loom in an afternoon.

---

## 1. Why another desktop framework

The field is crowded, and each choice costs something. Electron and Tauri
put a browser between the program and the screen: a web stack to learn,
a second language, and in Electron's case a second runtime. Qt and GTK
are large, native-toolkit-shaped, and bound to C++ or C. egui and Dear
ImGui are immediate-mode and fast to start, but their state hides in the
frame and their accessibility is partial. Flutter draws its own pixels
well, in Dart, with its own engine. iced and Slint are the closest in
spirit, in Rust and in their own DSL.

Loom is not a port of any of them. It exists for seven things none of
them does as a whole for an olang program:

1. **Accessible by construction, natively.** A view is a tree of roles
   (list, table, input, dialog, status), not of painted shapes. The same
   tree is drawn for sighted users and handed to the platform's
   accessibility API — VoiceOver, Narrator and NVDA, Orca — as the
   platform's own objects. A self-drawn UI is usually invisible to a
   screen reader; in Loom there is no way to draw a control the screen
   reader cannot see.

2. **Tested without a screen, down to the pixel.** A headless window, a
   software renderer that paints the same pixels on every machine, a
   controlled clock, and effects that are data make every program
   deterministic under test. Every Loom program gets, for free: a
   scripted driver, semantic queries, pixel snapshots, a fuzzer over its
   own commands and pointer targets, a sweep over window sizes, scale
   factors, text sizes, and themes, and session recording a user can
   attach to a bug report.

3. **Commands are one table.** Shortcuts, the menu bar, context menus,
   the command palette, the help, the fuzzer's vocabulary, user
   remapping, and the conflict check at boot all come from one
   declaration. On macOS the table becomes the native menu bar; elsewhere
   it becomes the window's menu. A command cannot be bound without being
   findable, and cannot be listed without being bound.

4. **Effects have owners and lifetimes.** An asynchronous effect (a child
   process, a timer, a file read, an HTTP call, a file dialog) is keyed
   and owned. A newer request for the same key supersedes the old one,
   and closing the window or leaving the view that asked cancels it. No
   leaked task keeps painting a window that moved on.

5. **Text is right the first time.** Shaping, bidirectional text, font
   fallback, emoji, input methods (Japanese, Chinese, Korean, dead keys),
   and grapheme-correct editing are part of v1.
   Desktop users type in every script; a field that cannot take a
   Japanese IME is a broken field.

6. **One file, fast to start, the same on every machine.** An
   application is the olang runtime, Loom's engine, the program's image,
   and its fonts and icons, in one executable. The bundled fonts cover
   the scripts most people read, so a window looks the same on a fresh
   Windows install, a minimal Linux, and a Mac. It opens a window in
   under 250 ms and idles at zero CPU.

7. **One program, a window and a terminal.** A Loom program's view is
   built from roles both faces understand. Run with a display, it opens
   windows; run over SSH, in a terminal, or with `--terminal`, it is
   a Heddle program, with the same model, `update`, commands, and
   effects. The command table becomes Heddle's key table; a menu becomes
   the palette.

What Loom deliberately does not do (section 15) matters as much: no web
renderer, no CSS, no platform widgets, no mobile, no 3D.

---

## 2. Who it is for

- **Tool builders** who want a real window for a program they would
  otherwise ship as a TUI or a localhost web page — explorers,
  dashboards, editors of structured data — with tests that do not flake.
- **olang application authors** who already have a model and an update
  function (in Heddle, say) and want a desktop face for it.
- **CLI and TUI authors** whose users ask for "a real app" while others
  live in SSH sessions: one program serves both.
- **Teams that ship to other people**, where "a screen reader cannot use
  it", "my IME does not work", and "it is blurry on my monitor" are bugs,
  not shrugs.

---

## 3. The program

A Loom program is a map of pure functions and tables, shaped as Heddle's:

```olang
use loom { run, window, column, row, text, button, list_view, list_move, command, quit, cmd }

let COMMANDS = [
    command("next", "Next branch", "move:1", #{ "keys": ["j", "down"], "menu": "Go" }),
    command("prev", "Previous branch", "move:-1", #{ "keys": ["k", "up"], "menu": "Go" }),
    command("open", "Show last commit", "open", #{ "keys": ["enter"], "menu": "Go" }),
    command("quit", "Quit", "quit", #{ "keys": ["mod+q"], "menu": "app" })]

fn init(args) = (#{ "items": [], "at": 0, "detail": "" }, [cmd("load", ["git", "branch", "--format=%(refname:short)"])])

fn update(m, msg) = match msg.tag {
    "load"   => (map_set(m, "items", lines_of(msg.result)), []),
    "move"   => (map_set(m, "at", list_move(m.at, len(m.items), msg.arg)), []),
    "select" => (map_set(m, "at", msg.arg), []),
    "open"   => (m, [cmd("detail", ["git", "log", "-1", m.items[m.at]])]),
    "detail" => (map_set(m, "detail", msg.result), []),
    "quit"   => (m, [quit()]),
    other    => (m, [])
}

fn view(m) = [
    window("main", #{ "title": "Branches", "size": (900, 600), "min": (480, 320) },
        row(#{ "gap": 12, "pad": 12 }, [
            list_view("branches", m.items, m.at, #{ "width": 260, "on_select": "select" }),
            column(#{ "fill": 1, "gap": 8 }, [
                text("detail", m.detail, #{ "wrap": true, "font": "mono" }),
                button("show", "Show last commit", "open")])]))]

run(#{ "init": init, "update": update, "view": view, "commands": COMMANDS,
        "faces": ["window", "terminal"] })
```

- `init(args) → (model, effects)`; `update(model, msg) → (model, effects)`;
  `view(model) → [window]`. All three are pure: they never read the
  screen, the clock, a file, or a cell.
- **Windows are part of the view.** `view` answers a list of keyed
  `window` nodes. A window opens when its key appears and closes when it
  leaves; the user closing one sends `close_requested` with its key, and
  the program decides (an unsaved document asks first). A program with no
  window and a `tray` declaration lives in the menu bar or the tray.
- A **message** is an object with a `tag` and optional `arg`, `result`,
  `error`, `key`, `window`, and `source` fields. Commands, pointer and
  key events on nodes, effect results, timers, window events, and focus
  changes all arrive as messages.
- An **effect** is data (section 8). The runtime performs it and answers
  with a message.
- `subscriptions(model) → [sub]` (optional) declares what the program
  listens to while a model holds: an interval, a file watch, a
  folder's whole tree watched (`watch_tree`: the system's notices, a
  burst as one message), a child
  process's output, the system appearance. The runtime starts and stops
  them as the list changes.
- `faces` (optional, default `["window"]`) lists the faces the program
  supports. With both, `run` picks the window face when a display is
  available and stdin is not an SSH session, the terminal face otherwise;
  `--face window|terminal` and `LOOM_FACE` override. A program never
  branches on its face; `update` and the effects are the same in both
  (section 12).

A larger program splits `update` into tables of arms, one per module,
merged with `arms(...)`; the runtime refuses at boot a tag two tables
both claim.

---

## 4. The view: a semantic tree

A node is `#{ role, key, props, children }`. Authors build it with
constructors; nothing in a view is a raw draw call, except inside a
`canvas`, which still carries a role and a label.

| constructor | role | notes |
|---|---|---|
| `window(key, props, child)` | `window` | title, size, min and max, resizable, position memory, `modal_to` |
| `row`, `column`, `stack`, `grid` | `group` | layout containers (section 5); optional `label` makes a named group |
| `text(key, content, props)` | `text` | spans with style tokens; `wrap`, `truncate` (`end`, `middle`, `start`), `selectable` |
| `rich(spans)` | `text` | `[(text, style)]` for inline emphasis and links |
| `heading(level, text)` | `heading` | levels 1–4; the screen reader's outline |
| `image(key, source, props)` | `image` | PNG, JPEG, WebP, GIF (its first frame), SVG, from a path or Bytes; `alt` is required unless `decorative: true`; `fit` `contain`, `cover`, `fill`, or `none` (its own size, one image pixel to one display pixel); decoded off the window's thread and kept at the size it shows |
| `icon(name)` | `image` | from the bundled icon set or the program's; decorative unless labelled |
| `list_view`, `table_view`, `tree_view` | `list`, `table`, `tree` | virtualized; selection and focus are model fields; a list's rows may be nodes (a source `#{ count, node }`), rows not held ask for themselves (`on_range`) |
| `input`, `textarea`, `search` | `input` | value and selection live in the model (section 6) |
| `editor(key, state, tag, props)` | `input` | a styled text editor (lib/editor.ol): a `textarea` with `rich: true`, each line's spans from a mode (lib/markdown.ol), undo in groups, the program's edits, suggestions at the caret (`editor_popover`) |
| `button`, `checkbox`, `radio`, `switch`, `select`, `slider` | control roles | activate by key, pointer, or assistive action |
| `tabs`, `split`, `sidebar` | `tablist`, `group` | a split's ratio lives in the model |
| `dialog(title, body, actions)` | `dialog` | a layer above the window's page; traps focus |
| `popover`, `menu`, `tooltip` | `dialog`, `menu`, `tooltip` | anchored to a node key, or to a rect (`rect`: a caret's); `modal: false` leaves the focus where it is (a list of suggestions under the caret) |
| `toast`, `status_bar` | `status` | announced politely |
| `log_view` | `log` | append-only, follows the tail unless scrolled |
| `progress`, `spinner` | `progressbar` | determinate or not |
| `scroll(key, child, props)` | `region` | scrolls a child larger than its box; `axis: "both"` across too; `focusable`: the keys scroll it; `follow`: kept at its end as it grows; `anchor: [keys]`: the first of those children in view stays put on the screen when what is above it changes height, in the same frame |
| `canvas(key, ops, props)` | `image` or `figure` | an immediate-mode draw list: rectangles, lines, paths, circles, gradients, text, images, a stack of clips and transforms, hit regions; a `label`, and its focused shape said by a stand-in (`canvas_follow`, its `active` descendant); `on_pointer`, `on_wheel`, `on_pinch`, `on_size`, `focusable` |

**Drag and drop.** Any node may say `drag: #{ kind, data, label }` (it
can be dragged), `on_drop` with `accepts: [kind]` (a drag lands on it;
on a `list_view`, between two rows, with the row it lands before as
`index`), `actions: [#{ label, msg }]` (its assistive actions, also its
action menu: Shift-F10, a right click, `show_actions(key)`), and a
`description`, and `on_files` (files dragged from another program, a
file manager, land on it: while they hover over the window every node
that takes them is outlined, and a drop sends the message with `#{
paths, window, zone, x, y }`; files need a keyboard way too, the open
panel — and on Linux it is the only way: winit has no Wayland drag and
drop). The drag is the runtime's: its picture follows the
pointer, into another of the program's windows too (where a window can
learn its place on the screen: macOS and Windows; on Wayland a drag
stays in its window), the zone under it
is outlined, Escape cancels, and a model that changes under it does not
end it. Every drag a program offers needs its keys and actions besides
(lib/dnd.ol).

**Context menus.** Any node may say `context`: its menu's items —
`#{ label, msg, keys?, enabled?, checked?, submenu?, command? }` or
`"separator"` (a `()` item is left out, separators stand only between
items) — or a function `(model, arg) => items` read when the menu
opens, `arg` the row under the pointer (a tree's id, a list's or a
table's index) or the node's `context_arg`; so a tree of a thousand rows
carries one function, not a thousand menus, and the menu is the model's
as it is when it opens. A `command` item takes that command's label,
message, keys and `when` (disabled while it answers false); a list's
item whose message has no argument takes `arg`. A right press, a
⌃-click (the engine reports it as the right button on macOS),
Shift-F10, the Menu key, or `show_context(key)` opens it — under the
pointer, or under the focused node's selected row from the keyboard —
and the item chosen sends its message (`source: "context"`). It is the
platform's own menu where the engine has one (`gui.context_menu`:
NSMenu on macOS, keys shown as the menu bar shows them, submenus,
check marks, disabled items; `gui.platform().context_menu`); on an
older engine Loom's drawn action menu instead (submenus flattened as
"Parent › Item"), so a newer Loom never breaks on an older olang. A
node's `context` given as a list is its assistive actions too (its
labelled items outside submenus), unless it has `actions`. Tests:
`right_click(key)`, `context_items(key)`, `context_shown()`,
`choose(key, label)` (`"Parent > Item"` in a submenu; `key` `()` the
menu open now), `dismiss_context()`; `drive`'s `context_menus:
"native"` keeps what the platform would be asked to show in the
session's `natives`. A native menu cannot be driven headless: a live
script arms a choice with `gui.input(w, #{ kind: "context_pick", label
})` — the real menu shows, then closes as though that item was chosen —
and a program with `runtime_messages` hears `loom.context` (`#{ id,
items, picked, at, frame, size }`: the titles as the native menu held
them; for a pick, the point asked for and the menu's own window as
AppKit placed it, both in the screen's points (y down from the main
display's top), and the menu's size, so a check can see
the menu opened where the pointer was).

**Canvases that pan and zoom.** A canvas draws what its program lists,
each frame: the program keeps a viewport over a plane in its model
(lib/canvas.ol: `viewport`, `viewport_after_wheel`, `viewport_after_pinch`, `viewport_zoomed`, `viewport_panned`,
`viewport_visible_plane`), lists what is visible, and draws the plane through
`viewport_push_operation(vp)`, a transform that scales geometry and never a stroke, a
corner, or a text's size. The wheel and a trackpad's two fingers reach
`on_wheel` before any region around the canvas scrolls (⌘ held: zoom); a
pinch reaches `on_pinch`; `on_size` says the canvas's size as laid out.
An operation with `hit` is a hit region the pointer's message names. A
canvas says nothing of its shapes to a screen reader, so a program puts
a stand-in over the focused one (`canvas_follow`: drawn as nothing,
never under the pointer) and names it the canvas's `active` descendant,
and gives the same data as a `table_view` too. The driver wheels,
pinches, and drags over a canvas (`wheel_at`, `pinch_at`, `pointer_at`).

Every node that can take focus or carry state has a stable `key`. The
engine keeps focus, scroll position, selection, and hover attached to
keys across repaints, so a list re-sorted by an update does not lose the
reader's place.

**Visual states are declared, not computed.** A node's props may carry
`hover`, `pressed`, `focus`, and `disabled` style variants. The engine
applies them as the pointer and focus move, without a turn of the
program, so hovering a toolbar costs no `update` and no `view`.

**A box's shape and elevation are the engine's** (on an engine whose
`gui.platform()` says `corner` and `shadow`; Loom passes them only
then). A style's `corner: "continuous"` draws the Mac's continuous
corners — the curve eases in from the straight edge, reaching about one
and a half times the radius along it, as deep at the diagonal as a
quarter circle, a capsule's ends still round — and `"round"` quarter
circles; a window's default is the theme's `corner` token (Loom's sets
say `"continuous"`). A style's `shadow: #{ color, blur, x, y, spread }`
draws a soft shadow under the box, the exact Gaussian blur of its
rounded shape (a sheet's, a popover's), never rings of boxes.

**Every role has a terminal form.** The roles are a superset of
Heddle's, and each role Heddle lacks has a defined terminal rendering
(section 12): an `image` shows its `alt`, a `canvas` its label and data
table, a `switch` a checkbox, a `slider` a number with arrow-key steps.
A program that declares the terminal face is checked at boot for a node
with no terminal form (a decorative image is dropped; an unlabelled
canvas is refused).

A **component** is a pair: a view function and the pure helpers that move
its state (`list_move`, `table_sort`, `split_drag`). Component state lives
in the program's model, never hidden inside the framework, so it is
serializable, testable, and replayable.

---

## 5. Layout

Flexbox and a small grid, computed **in olang** in logical pixels:

- Containers: `row`, `column` (`gap`, `pad` of 1 to 4 values, `align`,
  `justify`: `start`, `center`, `end`, `between`), `stack` (children
  layered in one box), and `grid` (`columns` and `rows` as fixed, `fit`,
  or `fr` tracks).
- Sizes per child: fixed logical pixels, a percentage, `fill` with an
  optional weight, `fit` (content size), plus `min` and `max`.
- Overflow is explicit: `clip`, `truncate` and `wrap` (text), or `scroll`
  (inside a `scroll`). Nothing overflows silently — the sweep (section
  10) reports any node whose content was cut without one of these.
- Layers per window: the page, then popovers and menus, then dialogs,
  then toasts, then tooltips. A layer above never takes input meant for
  the one below unless it is modal.
- Every coordinate is in **logical pixels**; the engine maps them to the
  display's scale factor (1×, 1.25×, 1.5×, 2×, 3×) and snaps edges to
  device pixels, so a 1-pixel border is one device-crisp line on every
  display, and a window moved between monitors redraws at the new scale
  without a new layout.

**Why olang.** Layout is policy — how space is shared, what wraps, what
gives way — and policy belongs where it can be read, changed, and tested
by the people who use the framework. It is a pure function `layout(node,
width, height, measure) → frame`, tested natively without a window, and
it is the same function in both faces: the terminal face calls it with
a cell-sized `measure` and integer rounding, the window face with the
engine's text measurement. Loom's `lib/layout.ol` starts from Heddle's,
generalised from cells to a unit and a measure function.

**What keeps it fast.**

- **Text is measured by the engine, not shaped in olang.** `measure`
  calls `gui.measure(text, style, max_width)`, which shapes once and
  answers the size, the line breaks, and a handle to the shaped lines;
  the engine caches by text, style, and width, and drawing the text uses
  the handle, so nothing is shaped twice.
- **Layout is incremental.** A node's frame is reused when its subtree,
  its props, and the space offered to it are unchanged; the keyed diff
  marks what changed, and only those subtrees and their ancestors are
  laid out again. A hover, a scroll, or a transition lays out nothing.
- **Virtualized containers lay out what is visible.** A list or table of
  a million rows lays out the rows in its viewport and an overscan, with
  a fixed or estimated row height for the rest.
- **The hot path stays on the bytecode tier.** Like Heddle's per-cell
  path, `lib/layout.ol` uses no form the tier refuses, and `olang check
  --tier lib/layout.ol` is a verify step.
- **Budget.** Section 14 sets one: a 2,000-node view laid out from
  scratch in under 4 ms, and a typical update's incremental layout in
  under 1 ms.

The engine receives positioned nodes (`gui.apply`), so hit testing,
drawing, and the accessibility tree use exactly the boxes olang computed,
and the test driver's `bounds(key)` reads the same numbers.

---

## 6. Text and input are correct

- **Shaping and fallback.** Text is shaped (ligatures, combining marks,
  complex scripts) and falls back across fonts per cluster: the program's
  fonts, then the bundled set, then the system's. The bundled set comes
  before the system's on purpose: a window looks the same on every
  machine, and a snapshot taken on one passes on another. Emoji draw in
  colour. A variable font is set at the instance its weight asks and at
  the optical size of the text's size (`opsz`, as Core Text and CSS do:
  Inter's display forms above 14 px, SF Pro's Text and Display).
- **Drawn as the Mac draws it.** Glyphs are thickened as Core Graphics'
  font smoothing thickens them — light text on a dark ground the most —
  tuned against AppKit's own text fields at 1× and 2×, light and dark
  (the ink within a few per cent of theirs). Baselines, underlines and
  strikes sit on whole device pixels; a styled field scrolls by whole
  device pixels (its slow wheels still add up), as AppKit's views do.
  Shaped text is cached by text, style, width and scale across frames,
  in two generations, so a frame's text survives however much else was
  shaped.
- **Bidirectional text.** Right-to-left and mixed runs are laid out by
  the Unicode bidi algorithm; a window may set `dir: "rtl"`, which
  mirrors layout. Cursor movement in mixed text is visual, deletion is
  logical.
- **Measured by display, not by bytes.** Wrapping follows UAX #14 line
  breaks and is computed by the engine's text measurement (section 5);
  truncation never cuts inside a grapheme cluster.
- **Editing is native-fast and model-owned.** `input` and `textarea` are
  edited by the engine — cursor movement by grapheme and word, selection
  with keyboard and pointer, double- and triple-click (a drag after one
  extends by words or lines), a drag past the field's edge scrolling it
  on, the clipboard,
  drag of a selection, undo and redo within the field, and the
  platform's input method with its composition drawn in place. The
  platform's text input reads the focused field (macOS's
  NSTextInputClient: its selection, a range's text and place, the
  character under a point), so dictation and the Character Viewer put
  text in, an input method's window sits at the text, and Look Up (⌃⌘D,
  a force click on a word) finds the word. A field may ask for
  `spellcheck: true` (off by default: code and data are not prose): its
  misspelled words take the system's red dotted underline, the word at
  the caret left until it is done (feature-detected, `spellcheck` in
  `gui.platform()`). Each
  committed edit answers a message with the new value and selection
  (`changed`), and the model's value is the authority: if `update`
  answers a different value (an uppercase filter, a length cap), the
  field shows that one. Composition in progress is never sent as a value.
- **Styled editing.** A `textarea` with `rich: true` lays out each line
  on its own (an edit lays out the lines it touched; a frame draws the
  lines in view), styles it with the program's `spans` (`(start, end,
  look)` a line; a look sets weight, italic, mono, size, colour,
  underline, strike, a background behind the run or the whole line),
  scrolls itself, and reports more: each edit by line and by character
  with the caret's place in the window (`delta`, `caret`), moves of the
  selection (`select`), the keys it hands over (`on_key`, `pass_keys`:
  Enter, ⌘Z when the program keeps undo, `shift+tab`). The program may
  set the selection (`select: (anchor, focus, seq)`). Its text reaches
  assistive output as a run a line with the selection in them.
  lib/editor.ol keeps the rest in the model: the lines and their spans,
  undo in groups (typing to a pause or a new word; a format, a paste, a
  continued list each a step; undo restores the selection), and
  suggestions at the caret.
- **Hostile text is shown, not obeyed.** Control characters in data are
  drawn as visible escapes; a bidi override in a filename cannot reorder
  the rest of a row.

**The bundled fonts.** Loom ships the fonts for the scripts most of the
world's readers use, all under the SIL Open Font License (their licence
texts ship in the bundle and in `loom licenses`):

| font | covers |
|---|---|
| Inter (variable) | the interface: Latin, Greek, Cyrillic, Vietnamese |
| JetBrains Mono (variable) | `mono`: code, data, logs |
| Noto Sans CJK, Regular and Bold | Chinese (Simplified and Traditional), Japanese, Korean, in one collection; the regional glyph forms follow the window's `lang`, then the locale |
| Noto Sans Arabic, Hebrew, Devanagari, Bengali, Tamil, Thai | right-to-left and the most-read South and Southeast Asian scripts |
| Noto Sans Symbols 2 | arrows, shapes, and technical symbols |
| Noto Color Emoji (COLRv1) | emoji, in colour, at any size |

- **Stored compressed, opened on demand.** The fonts are embedded
  brotli-compressed and decompressed the first time a script needs one,
  so a window of English text never pays for the CJK collection in
  memory or start-up time.
- **Two sets.** `fonts: "full"` (the default) is the table above.
  `fonts: "core"` is Inter, JetBrains Mono, and the emoji font, for a
  small executable; other scripts then fall back to the system's fonts,
  and the sweep warns that the program's look depends on the machine.
- **A program's own fonts** are added with `fonts: #{ "body": "fonts/Brand.ttf", … }`
  and come first in the fallback order.

---

## 7. Drawing

The engine keeps a retained scene per window, built from the tree and
its layout, and redraws it on the display's refresh when something
changed (it draws the whole window: damage tracking is not built):

- **The GPU draws.** The renderer is wgpu (Metal on macOS, Direct3D 12
  on Windows, Vulkan on Linux, with OpenGL where Vulkan is missing): a
  batched pipeline of rectangles with per-corner radii (round or
  continuous), borders, analytic shadows, a glyph atlas with subpixel
  positioning, and images, every edge antialiased by its distance. A
  `canvas`'s rectangles, lines along an axis, circles and text are these
  same primitives (so a canvas of hundreds of shapes costs as many boxes,
  and a pan rasterizes nothing new); its paths — lines and curves, their
  caps, joins and dashes — are drawn by the GPU itself into a coverage
  atlas (a fill counted into a stencil, a stroke by its distance), so a
  chart of 10,000 points pans at the refresh; a gradient's stops are
  mixed in linear light, along it or out from its centre (`dir:
  "radial"`). Boxes, borders and hairlines sit on whole device pixels at
  every scale (a 1-point rule at 1.5× is one crisp pixel). Each window has
  its own surface; frames are presented on the display's refresh, and
  only damaged regions are redrawn where the platform allows.
- **The software renderer is the reference and the fallback.** tiny-skia
  draws the same primitives into a pixel buffer. It runs under test (so
  snapshots are identical on every machine and in CI without a GPU),
  where no adapter is usable (a VM without acceleration, some remote
  desktops), and under `LOOM_RENDERER=software`. A GPU frame that
  differs from it beyond a small per-channel tolerance is a renderer bug;
  the suites compare the two on a reference scene.
- **Scrolling and transitions are the engine's.** Scrolling a `scroll`
  or a virtualized list moves a layer; it does not run `view`. A list
  asks the program for rows it has not built yet (`rows_needed` with a
  range) and shows the last frame's rows until they arrive. Scrolling
  moves as AppKit's does: a trackpad's gesture pulls a region or a
  styled field past its ends against a rubber band and springs back as
  the fingers lift, its momentum (the system's) runs to an end and
  bounces there, a mouse wheel's notch glides over 160 ms; the overlay
  bars fade as the system's. The program hears offsets inside the
  region only.
- **A node may declare a `transition`** that the engine runs between
  two views at the display's refresh, with no program turn (olang's
  gui/motion.rs; on an engine whose `gui.platform()` says
  `transitions`, else the node is drawn still):

  ```
  row(#{ "key": "panel", "width": w, "transition": #{
      "duration": 200, "curve": "ease_out",      // or ease, ease_in, ease_in_out, linear, spring (+ bounce)
      "animate": ["opacity", "box", "color"],    // what eases when a frame changes it; "hover": colours as the pointer comes and goes
      "enter": #{ "opacity": 0, "y": -4, "scale": 0.97 },   // the pose it comes in from
      "exit": #{ "opacity": 0 } } }, [...])                  // the pose it leaves to
  ```

  A box moves and resizes (its children with it), opacity and colours
  ease; a spring retargeted mid-flight keeps its velocity. A node a
  patch adds comes in from `enter` (not in a window's first frame); one
  removed is drawn leaving to `exit` from what it last showed, over
  everything, under nothing (the pointer and assistive output never find
  it). What the program and assistive output see is the new view at
  once: only the drawing moves. Reduced motion makes every transition
  instant, and so does a headless window unless a test asks
  (`session_with_motion(s)`: then `advance` moves them). Damage needs nothing
  of its own: a moving node's tiles are drawn again, nothing else.
  `node_with_transition(node, tr)` gives one to a node already made. Loom's
  layers come and go as the Mac's do (a popover fades in growing a
  touch, a help tag fades, a dialog settles in over a backdrop that
  fades, a menu fades as it closes); the kit's hover looks fade and a
  disclosure's body comes in from just above.
- **Idle is idle.** With nothing animating and no input, the engine
  presents no frames and the process does not wake.

---

## 8. Effects and their lifetimes

Effects are data the runtime performs:

| effect | answers with |
|---|---|
| `cmd(tag, argv, opts)` | the exit code, stdout, stderr; `opts.timeout_ms`, `cwd`, `env`, `stream: true` for line-by-line messages |
| `after(ms, msg)` | `msg` |
| `read_file(tag, path)` / `write_file(tag, path, text)` | `Ok` or `Err` |
| `http(tag, request)` | the response |
| `task(tag, fn)` | the function's value, run off the UI thread |
| `open_file(tag, opts)` / `save_file(tag, opts)` / `pick_folder(tag, opts)` | the chosen path or paths, or `()` when cancelled (the platform's dialog) |
| `alert(tag, opts)` | the button chosen (the platform's message box) |
| `clipboard_write(content)` / `clipboard_read(tag)` | nothing / the text |
| `clipboard_image(tag)` | the clipboard's image as PNG Bytes with its size (macOS so far) |
| `image_info(tag, source)` | a picture's size and format, read off the UI thread |
| `open_url(url)` / `open_path(path)` / `reveal(path)` | nothing (the default browser; the file's own program; the file manager) |
| `notify(opts)` | `notification_clicked` later, if the user clicks it |
| `focus(key)` / `announce(text, opts)` | nothing (`announce`: a polite live region in the window last used; `urgent: true`, an assertive one, said at once) |
| `show_actions(key)` | nothing: the node's action menu opens |
| `scroll_end(key)` | nothing: the region (a `scroll` that follows, a `log`) scrolled to its end, following it again |
| `show_context(key)` | nothing: the node's context menu opens (as Shift-F10 opens it) |
| `window_op(key, op)` | nothing: raise, minimize, maximize, fullscreen, center |
| `quit(code)` | nothing: every window closes and the program ends |

A subscription may be a child on a **pseudo-terminal**:
`pty_stream(tag, argv, #{ cwd, env, rows, cols, screen })` (a shell,
`vim`). Its first message is its handle (`#{ pty, pid }`: `pty.foreground`
says what runs in it); given a `vt` screen, its output is read into the
screen on the reader's own thread and said once (`#{ fed }`) until the
program calls `vt.info` — a megabyte is a few frames, not a message a
chunk — else it arrives as Bytes (`#{ data }`). `write_stream` types into
it, `resize_stream(tag, rows, cols)` sizes it (SIGWINCH); leaving the
list hangs it up (SIGHUP to its groups, SIGKILL half a second later), as
does the program's end. `pty_ok()` asks the engine (`gui.platform()`'s
`terminal`) first, so a newer Loom runs on an older olang.

**Ownership.** Every asynchronous effect has a key: its tag by default,
or `opts.key`. A new effect with the same key cancels the one in flight;
its late answer is dropped, never delivered. An effect may name an
`owner` node key or a window key; when that node or window leaves the
view, the effect is cancelled. A cancelled child process is ended with
its process group, so no grandchild survives.

**One frame per turn.** Messages that arrive together are all applied,
then the view is computed and diffed once. A burst of 10,000 streamed
log lines is at most one frame per display refresh, not 10,000 views.

**Failure is visible and safe.** A raise in `update` or `view` does not
leave a window half-drawn or frozen: the runtime keeps the last good
frame, shows the error in a dialog in development builds (and logs it in
release builds), and ends the program cleanly. Child processes and open
files are released on every exit path.

### 8.1 An app's performer

`run(program, #{ perform })` (and the test driver's `drive(program,
#{ perform })`) may hand the asynchronous effects to the app's own
performer: a function `(req, inbox, handles) => handles` (every one of
Loom's asynchronous kinds, Loom's cancel, write and resize, as before),
or a record made by `performer` (lib/perform.ol):

```olang
performer(#{
    perform: (req, inbox, handles) => handles,   // needed
    kinds: ["builtin", "ws_ask", "ws_send"],     // default ["builtin"]
    cancel: (id, handles) => handles,            // default Loom's cancel_request
    write_stream: (handles, fx) => (),           // default Loom's write_stream_to
    resize_stream: (handles, fx) => (),          // default Loom's resize_stream_to
})
```

`kinds` names what it takes. One of Loom's asynchronous kinds (`cmd`
— a plain child, a `stream`, a `pty_stream`, a `watch_file` and a
`watch_tree` are all `cmd` requests —, `read_file`, `write_file`,
`http`, `task`, `dialog`, `clipboard_read`, `clipboard_image`,
`image_info`) takes it from Loom's performer; `"builtin"` takes them all;
any other name is a kind of the app's own, which the engine keys, owns,
times out (`fx.timeout_ms`) and cancels as one of its own (its key
`fx.key`, else its tag) instead of refusing it. What it does not take
stays with Loom's `perform`. Loom's performer starts its workers only
when it is handed a request, so a performer that takes `"builtin"`
leaves Loom with no thread but the relay that carries the engine's
events (`tools/threads.ol`: 24 tasks at once and a stream, 8 → 35
threads on Loom's performer, 10 → 10 on a performer of the app's with a
pool of two).

What a performer must do to stay correct:

1. **On the loop's thread, never waiting.** Every call (`perform`,
   `cancel`, `write_stream`, `resize_stream`) is made from the loop, in
   its turn; it starts the work elsewhere and returns at once.
   `handles` is the loop's map of what the performers hold, by
   `to_string(id)`: a call answers it with its own entry changed and the
   others kept. Loom's performer shares the map when only some kinds are
   taken (ids never meet).
2. **The request.** `req` is `#{ id, fx }`: `id` an Int, new for each
   request of the run; `fx` the effect as the program asked it (its
   `tag`, `key`, `owner`, `opts`, and for a `task` its `fn` and
   `cancellable`).
3. **Answers, on the inbox.** `chan.send(inbox, #{ src: "fx", answer })`,
   from any thread: any number of `#{ id, kind: "line", line }` (a
   stream's line, a watch's change, a terminal's `#{ pty, pid }` first,
   then `#{ data }` or `#{ fed }`: each the program's message `tag` with
   `arg`), then exactly one `#{ id, kind: "done", ok, value }` or `#{ id,
   kind: "done", ok: false, error }` (a `cmd`'s also `code`, `stdout`,
   `stderr`, `ms`; a cancellable task stopped, `cancelled: true`). A
   watch answers only lines. Nothing after `done`. An answer for an id
   let go is dropped by the engine and counted (`dropped`): the
   performer need not race its cancel, only stop the work.
4. **Errors.** A failed answer of Loom's kinds reaches the program as a
   String (`show`n); one of a kind of the app's own reaches it as the
   performer said it (a record `{ kind, detail }` stays one).
5. **Cancel.** `cancel(id, handles)` comes when the request is let go:
   another under its key, its owner gone from the view, `cancel(key)`,
   its timeout, a subscription left (a stream's new `epoch` is the old
   one left and a new one listed), and at the program's end for every
   request in flight and every handle kept, whether it kept a handle or
   not. It ends the work: a child and its process group killed, a watch
   stopped, a `cancellable: true` task stopped where it is (an olang
   `cancel` token, as Loom's performer sets one); a task not asked to be
   cancellable may run to its end (a write cut half way would cost what
   was there). Loom removes the request's handle after `cancel` returns,
   and after a request's `done` (its `ended`, the next flush), so a drop
   guard held in the handle (`chan.on_drop`) is heard once either way.
6. **Order in a turn.** Loom flushes a turn as: the cancels, in order;
   the handles of requests that ended; the new requests, in order; then
   the writes and resizes, in order. So a stream restarted by its epoch
   is the old one's `cancel` before the new one's `perform`, and a
   write comes after its stream's `perform` in the same flush. The
   performer keeps a stream's writes in the order it was handed them,
   holds those that come before its own child is up (its start may be
   asynchronous) and writes them first, framed as `opts.framing` says,
   and drops a write to a request it let go. A write the program asks
   before its stream is listed is kept by the engine (at most 256) and
   handed over once it starts.
7. **What stays Loom's.** Timers (`after`, `every`, a `cmd`'s or a
   kind's timeout, the drag's autoscroll) are the loop's clock and start
   no thread; the effects done at once (`clipboard_write`, `open_url`,
   `open_path`, `reveal`, `window_op`) are done on the loop's thread.

---

## 9. Commands as one table

```olang
command(id, label, message, opts)
```

- `opts.keys` is a list of chords: `"mod+s"` (`cmd` on macOS, `ctrl`
  elsewhere), `"ctrl+shift+p"`, `"f5"`, `"alt+enter"`, and sequences like
  `"g g"`.
- `opts.menu` places it: `"app"`, `"File"`, `"Edit"`, `"View"`, a custom
  menu, or a path (`"View/Zoom"`). `opts.context` lists the node roles or
  keys whose context menu shows it.
- `opts.when` is a context (a function of the model, or a named context
  such as `"list"`, `"dialog"`, or `"input"`); the command applies and
  shows enabled only there. A text field owns printable keys and the
  platform's editing chords while it has focus.
- `opts.checked` (a function of the model) makes a toggle item.
- `opts.hidden` leaves a command out of the palette and the help.
  Nothing else can hide it.

From the one table the runtime builds:

- the **shortcuts**, dispatched by the focused context first, then
  outward, then to the window, then to the application;
- the **menu bar** — the native one on macOS, with the platform's
  standard Edit and Window items supplied when the program does not
  replace them; the window's own menu on Windows and Linux
  (`lib/menubar.ol`: a row of titles over each window's content, the
  same menus, their keys written as the platform writes them; F10 opens
  it from the keyboard, and Alt with a title's letter opens that title's
  menu, the letters underlined while the keyboard walks the bar);
- **context menus** on the roles and keys that ask for them;
- the **command palette** (`mod+shift+p` by default), every labelled
  command, fuzzy-searched;
- the **help**: every command with its keys, grouped by menu;
- the **fuzzer's vocabulary** (section 10);
- **user remapping** from a `keys.toml` in the program's config
  directory, validated against the table;
- the **boot check**: two bindings of one chord in one context (but
  commands that take turns, each with its `when`), a
  message no arm handles, a remap of an unknown command, or a platform
  chord stolen without `opts.override` refuses to start, naming each
  conflict.

Commands may take turns at one chord in one context when each says
`when` (the program's promise that one applies at a time: a welcome
window's ⌘1 opens its first recent folder, a project's shows its
navigator); the key runs the one that applies (`command_at_chord`). The menu
bar's item is its own command's, whatever its chord: while that command
does not apply the item is greyed and carries no key equivalent (so the
key reaches the window and runs whichever applies), and choosing an item
never runs another command (a click on View › Navigator is the
navigator's, not ⌘1's).

A key equivalent the menu bar takes gives way to a command bound to the
same chord for the focused node's role (a terminal's ⌘K clears it while
the menu's ⌘K is the palette's elsewhere). A node with `on_key` and
`pass_keys: "plain"` (a terminal) hears every chord without ⌘ — the
menu's ⌃-chords too — but those it keeps for the program (`keep_keys`).

The pointer is supported everywhere, but it is never the only way to do
anything: the boot check and the sweep refuse an action reachable only
by pointer, and every pointer target is at least 24×24 logical pixels.

---

## 10. Testing is first-class

`loom.test` is part of the framework, not an add-on:

```olang
use loom.test { drive }

test "enter on a branch shows its last commit" {
    let s = drive(PROGRAM, #{ "size": (900, 600), "effects": #{ "load": Ok("main\nfeature\n"), "detail": Ok("abc123 fix the parser") } })
    let s2 = s |> press("j") |> press("enter") |> settle()
    assert_eq(s2.focused(), "branches")
    assert(str.contains(s2.text("detail"), "abc123 fix the parser"))
}
```

- **The headless window.** `drive` runs the real runtime and the real
  engine — layout, text, the scene, the accessibility tree — against an
  offscreen window and the software renderer, with a controlled clock.
  `press`, `type`, `compose` (an IME composition and its commit),
  `paste`, `paste_image` (an image on the session's clipboard, never
  the user's), `hover_files`, `drop_files`, `cancel_files` (files from
  another program), `click(key)`, `hover(key)`, `drag(from, to)` (and
  `drag_hold`, `drag_more`, `release`, `place_window` for a drag under
  way or into another window), `act(key, label)` (an assistive action),
  `right_click(key)` and `choose(key, label)` (a context menu), `scroll(key,
  dy)`, `resize`, `scale(factor)`, `command(id)`, `close(window)`, and
  `advance(ms)` send input; `settle()` runs until no message, effect, or
  transition is pending. `text(key)`, `bounds(key)`, `focused()`,
  `node(key)`, `find(role, name)`, `windows()`, `menus()`, `announced()`, and `a11y()`
  (the tree the screen reader would get) read back.
- **Effects are stubbed by tag.** A test hands the answers; an effect it
  did not answer fails the test by name. A file dialog is an effect, so
  it is stubbed too (the driver answers `clipboard_image` from
  `paste_image` and `image_info` from the file itself when a test gives
  no answer). No test opens a real window, starts a process, or
  touches the network unless it opts in.
- **Pixel snapshots.** `snapshot(s, name)` writes the window's pixels
  from the software renderer, with the full bundled set only (whatever
  set the program ships, and never the system's), under
  `__snapshots__/`, and compares by perceptual difference with a small
  tolerance; a failure writes the actual image and a difference image
  beside it. `LOOM_UPDATE_SNAPSHOTS=1` accepts new ones. A semantic
  snapshot (`tree_snapshot`) pins the accessibility tree as text.
- **The fuzzer.** `fuzz(PROGRAM, #{ rounds, seed })` drives random
  sequences drawn from the program's own command table and from every
  pointer target on the current screen, with resizes, scale changes,
  pastes of hostile text (wide characters, bidi overrides, control
  characters, 10,000 characters long), IME compositions, and effect
  answers of every shape, including errors and timeouts. It fails on a
  raise, a broken invariant, or a frame over budget, and shrinks the
  failing sequence to the fewest steps that still fail.
- **The sweep.** `sweep(PROGRAM, states)` renders each state at window
  sizes from the declared minimum to 2560×1600, at scale factors 1, 1.5,
  and 2, at text sizes 100% and 200%, in light, dark, and high contrast,
  and with `dir: "rtl"` when the program declares it, and checks the
  invariants:
  - no text cut without an overflow rule; no line in a row wider than its
    box, and no text drawn on more lines than its box is high (a
    wrapping one, or one the engine shapes at its box's width: aligned to
    its end or centre), wherever it is — a popover's rows too;
  - the focused node is visible and its focus indicator has 3:1 contrast;
  - text meets 4.5:1 contrast (3:1 for large text) in every theme;
  - every pointer target is at least 24×24 and reachable by keyboard;
  - every image, icon button, and canvas has a name or is decorative;
  - no two windows' modal dialogs are open at once;
  - every input shows its cursor when focused.
- **Both faces under test.** `drive(PROGRAM, #{ "face": "terminal" })`
  runs the terminal face on Heddle's headless terminal. A test written
  with the semantic readers (`press`, `command`, `text(key)`,
  `focused()`, `find`) runs unchanged against either face, and
  `drive_each(PROGRAM, opts, fn)` runs it against every face the program
  declares. The fuzzer and the sweep cover every declared face; the
  terminal sweep is Heddle's, from 20×6 to 240×70.
- **Record and replay.** With `LOOM_RECORD=session.lmr`, a program writes
  every input event, window event, effect answer, and clock reading to a
  file. `loom replay session.lmr` re-runs it deterministically, in a real
  window or headless, and `loom replay --test` turns it into a failing
  test. A user attaches the file to a bug report instead of a description.

---

## 11. Every context

The program does not branch on any of these; the engine and the theme
answer them:

| context | source | what changes |
|---|---|---|
| light and dark | the system appearance, live | the theme's token set |
| high contrast | the platform setting (macOS increased contrast; Windows contrast themes and Linux's settings are not read yet) | the high-contrast token set; borders on every control |
| text size | `mod+=` / `mod+-` per program (a platform text scale is not read) | every font size and the layout with it, up to 200% |
| reduced motion | the platform setting (read on macOS only so far) | an animated picture stands on its first frame (transitions are not built) |
| scale factor | per monitor, live | rasterization; logical layout is unchanged |
| keyboard only | always | a visible focus ring on every focusable node, focus order by tree order |
| screen reader | the platform's accessibility API, always on | the semantic tree as platform objects: names, roles, states, actions, live regions |
| right-to-left | the window's `dir` or the locale | mirrored layout, bidi text |

**Accessibility is the same tree.** The engine publishes the semantic
tree to the platform (NSAccessibility on macOS, UI Automation on
Windows, AT-SPI on Linux) and keeps it in step with every frame. Focus
moves announce the node's role, name, and position ("list, branches, 2 of
14, feature"); a `status` or toast is a polite live region; a dialog
announces its title. Assistive actions (press, increment, scroll into
view, set value) arrive as the same messages a pointer or key would
send.

**What the tree says, in depth** (on an engine whose `gui.platform()`
says `a11y_depth`; an older one is given what it knows). A virtualized
list's, table's and tree's rows each say their place in the whole set
(`pos`: "41 of 1,000"), though only the rows on screen are laid out; a
table says its rows and columns, its headers, each cell its column and
row (VoiceOver's table navigation); a tree's row its level, its place
among its siblings, and opens and closes by assistive action. Any group
may present a role with `a11y_role`, the landmarks among them
(`navigation`, `main`, `banner`, `complementary`, `contentinfo`,
`form`; a `region` is one when named) and `spinbutton`, `meter`,
`toolbar`, `radiogroup`, `grid`; such a group also says a leaf's
`value`, `range` (`(value, min, max)`), `live` (`"polite"`,
`"assertive"`, `"off"`), `level` and `pos`. A `spinbutton` group steps
by assistive action through its `on_increment` and `on_decrement`
messages (the kit's stepper). VoiceOver's rotor finds headings,
landmarks, links, form controls and tables
(`AXUIElementsForSearchPredicate`); a live node's value said when it
changes; a plain field's text and caret are text runs, so Zoom follows
the focus and the caret. `invariants` (with `full`) checks what a
screen reader is given (`a11y`: a control with no name, an item past
its set's size, the focus left out of the tree or with no size).

**The inspector** (`LOOM_DEBUG=inspect`, ⌃⌥⌘I; lib/inspector.ol): a
layer over each window, never under the pointer and never said, that
outlines the node under the pointer (its box as the engine holds it,
its padding, its parent) and tags it; a panel with its ancestors and
props, or (⌃⌥⌘T) what a screen reader is given for it; and (⌃⌥⌘R, on an
engine that says `flash`) the repaint rainbow, every region a frame
draws tinted with that frame's colour.

---

## 12. The terminal face

A program that declares `"terminal"` among its faces runs as a Heddle
program when `run` picks that face. Loom does not reimplement a terminal
UI: it hands Heddle a view and a key table translated from its own.

| Loom | in the terminal |
|---|---|
| the model, `update`, effects, subscriptions | the same, unchanged |
| the command table | Heddle's key table; menus become the palette's groups and the help's sections; `mod+` chords become `ctrl+`; a chord the terminal cannot send (`mod+shift+p` under a legacy keyboard protocol) is refused at boot with the alternative named |
| several windows | one at a time, full-screen; the others are listed in a window switcher (`ctrl+w` by default), and a window marked `modal_to` is a dialog |
| logical pixels | cells, at 8 logical pixels per column and 16 per row, rounded to the nearest cell; percentages, `fill`, and `fit` mean what they mean |
| fonts, weights, sizes | the terminal's font; `heading` levels become bold and a rule; `small` becomes `muted` |
| `hover` and `pressed` variants, transitions | ignored |
| `image`, `icon` | the `alt` text, or nothing when decorative |
| `canvas` | its label (its data table is not shown yet) |
| `switch`, `slider` | a checkbox; a number stepped with the arrow keys |
| `popover`, `tooltip` | a dialog; the tooltip text in the status line when its anchor has focus |
| `open_file`, `save_file`, `pick_folder` | Heddle's own file picker, a dialog |
| `alert` | a dialog |
| `notify` | a toast |
| `clipboard_write` | OSC 52, with the platform copier as the fallback, as Heddle does |
| the tray | not available: a program whose only face is the tray cannot declare the terminal face |

The terminal face keeps every Heddle guarantee: plain and accessible
rendering, the restore on every exit path, record and replay. A theme's
tokens map onto Heddle's by name, so the palette carries over.

---

## 13. Theme

- A theme is a small set of **tokens**: `bg`, `surface`, `raised`, `fg`,
  `muted`, `accent`, `on_accent`, `ok`, `warn`, `danger`, `border`,
  `selection`, `focus`, plus the type scale (`body`, `small`, `title`,
  `mono`) and the spacing and radius scales. Each token is defined for
  light, dark, and high contrast.
- Views name tokens, never colours. Colour is reserved for meaning
  (state, selection, focus, severity) and the accent. The default theme
  takes the platform's accent colour where the platform has one.
- The default theme aims to look like a carefully made commercial
  application, not a toolkit demo: flat surfaces separated by space and
  hairline borders, one accent, restrained radii, no decorative stripes
  or gradients on controls.
- A program may define its own theme by overriding tokens; the sweep
  checks every token pair it uses for contrast in each set.
- Tokens are sRGB (`#rrggbb`). A set's `wide` names the colours drawn
  past sRGB on a wide screen: its sRGB tokens (the accent and its hover
  and pressed looks, the ring, the link, `ok`, `warn`, `danger`) mapped
  to Display P3 colours (`color(display-p3 r g b)`) of the same hue and
  lightness, more saturated, so text on them and they on the background
  keep their contrast. The sRGB token stays the colour everywhere else:
  every computation over tokens, the software renderer, snapshots, a
  screen that is not wide. A token the program overrides is drawn as
  given.
- A docked side panel may show the desktop through it as a Mac sidebar
  does (`panels_state`'s `material: "window"`); its content then leaves
  its own background off. Its `sidebar` token is the fallback (software,
  headless, Reduce Transparency, which macOS turns on with Increase
  Contrast). Secondary text over the material is fainter than over the
  token: a program that uses it checks its muted text there.
- A program's theme may be a function of the model (a theme chosen while
  it runs); a change lays every window out again.
- A view another party built (a plugin's pane) is shown through
  `scope_view`: its keys and messages prefixed, and what would escape its
  place or run code during layout dropped.


### 13.1 The kit

A small set of controls for a tool's settings and lists (lib/kit.ol;
docs/kit.md's table is its API), one look over the theme's tokens, so a
program's screens agree without each drawing its own:

- **Tokens** (`KIT`): one type scale (13 a label, 12 a value in the
  monospaced face, 11 a note; 600 the one heavier weight), a 4-pixel
  grid, 24-pixel controls in 36-pixel rows, radii 4 / 6 / 12, a 1-pixel
  hairline, motion of 120 / 200 ms and a 450 ms rest before help, none
  under Reduce Motion (`kit_motion_ms`). No colour of its own: the theme's
  tokens, so light, dark and high contrast hold.
- **Rules**: a control's label is its row's; secondary text appears only
  on request (a help tag on hover or focus); values are monospaced, words
  are not; one accent (on, chosen, focused, the one action); hairlines
  between groups, no cards; every control 24 × 24 at least, named, and
  ringed by the engine's focus ring.
- **Parts**: a setting's row, a switch (a leaf: `toggle`), a stepper, a
  select, a segmented control, a field, a search field, a shortcut
  recorder, keycaps, buttons, a list's row, a section rail, a sheet, a
  disclosure, an empty state, a meter, a help tag and its timing; for a
  window's chrome, a status bar and its items, a count, document tabs, a
  panel's head, the palette as the kit draws it (Loom's state and
  messages), a floating list and a card, a search's options; for an
  instrument's page, a group under a hairline, a reading, a state and a
  qualifying word (the arguments of the profiler's card, tile and status,
  so a page swaps one for the other).
- **The ring on a well**: a control on a well (a segment) is ringed in
  the `ring` token — the accent, lifted in a dark set to hold 3:1 on it.
- **The invariants** take a text field's caret for its focus when it
  turned its ring off (an editor filling a pane, a palette's query); a
  popover anchored to a node sits where a scroll region shows the node.
- **What the engine side gained** for it: `on_hover` on a group (enter and
  leave, never a turn a move), `pass_keys: "all"` (a recorder hears every
  chord, the menu bar's too), a popover anchored inside an earlier layer,
  and a dialog's content laid out by the flat core.

Each part is pure over its arguments and tested headless with its pixels
in light, dark and high contrast and the frame's invariants
(tests/kit_test.ol). A program opts in; nothing else's look changes.

### 13.2 A terminal in a window

`lib/vterm.ol` is a terminal for any Loom program: olang's `vt` screen (the parser, the cells,
the scrollback, the drawing, in Rust) on a canvas that takes the
keyboard as it is, fed by a `pty_stream` (§8). Around it, pure functions
of the program's model:

- `terminal_colors(theme)`: the 16 ANSI colours per light, dark and high
  contrast, the text and background the window's, a selection, find's
  matches, a link; every character is drawn at 4.5:1 at least on what is
  under it (7:1 in high contrast) — a program's white on a light
  background, or its text on a match, moved toward black or white
  (`vt.render`'s `min_contrast`);
- `terminal_cell_metrics(size, font)`, `terminal_grid_size`, `terminal_cell_at`: the code font's cell
  (measured once), how many rows and columns fit, the cell under a point;
- `terminal_key_bytes(key, text, mods, info, #{ meta })`: a key as a program on
  a terminal reads it (the cursor keys in either mode, Home and End, the
  page and function keys (F1–F20) with their modifiers, ⌃-keys, ⌥ as the Mac
  types or as Meta; ⌥← → a word, ⌘← → ⌫ the line's ends and its
  deletion), `terminal_paste_bytes` (bracketed when asked), `terminal_mouse_report` (1000, 1002,
  1003; SGR or the old encoding);
- `xt_sel_*`: a selection by the cell, the word (two clicks) or the line
  (three: a line that wrapped, all its rows), its text;
- `terminal_links_in_text`, `terminal_link_at`: URLs, `path:line:col` (a compiler's, grep's,
  olang's) and a program's OSC 8 hyperlinks; a line that wrapped is read
  whole, so a long path across rows is one link (`from`/`to` the part on
  the row asked about);
- `terminal_view(key, screen, state, metrics, look, props)`: the canvas,
  focusable, `input` (Tab its own, the input method's text as
  `on_text`), `pass_keys: "plain"` with the program's `keep_keys`.

What a program keeps per terminal: the screen, its last `vt.info`, the
line at the top when scrolled back, the selection, the cursor's blink.
tests/vterm_test.ol: the sequences read (a table), keys, a paste, the
mouse, a selection copied, links, a program driven headless (its output a
stream, ⌘'s commands and the menu's key equivalents, the input method),
its pixels and invariants in the three sets.

---

## 14. Performance targets

Measured on an M-class laptop at 2× scale (a mid-range Windows laptop
too, once Windows is verified), and enforced by the benchmark gate
(`tools/gate.ol`, a stage of `tools/verify.sh`) that fails a regression
above 20%.

| measure | target |
|---|---|
| launch to the first frame shown (a small program) | < 250 ms |
| a keypress to the frame that shows it, typical view | < 12 ms |
| hover and pressed states | the next display refresh, with no program turn |
| scrolling a `list_view` of 1,000,000 rows | the display's refresh rate (60 or 120 Hz), memory flat, rows filled within one frame at up to three screens a second |
| a stream of 50,000 log lines a second into `log_view` | the window stays responsive (a keypress < 16 ms) |
| resizing a window | no frame later than the next refresh, no flash of an empty window |
| idle | no frames presented, no wakeups above 1 a second |
| layout of a 2,000-node view from scratch, in olang | < 4 ms |
| incremental layout after a typical update | < 1 ms |
| resident memory, a small program, Latin text | < 80 MB |
| the executable, a small program, `fonts: "full"` | < 60 MB |
| the executable, a small program, `fonts: "core"` | < 25 MB |

`view` runs at most once per frame. The runtime diffs the new tree
against the last by key, lays out only what changed (section 5), and
sends the engine a patch; the engine rebuilds only those nodes' scene. A
`memo(key, inputs, build)` helper skips subtrees whose inputs have not
changed, so a `view` over a large model costs what changed, not what
exists. The memo answers last frame's node itself (its build is not called),
and a `list_view` over a source of nodes builds and lays out only the
rows in view, so a list of 100,000 rich rows costs a screenful.

---

## 15. Non-goals (v1)

- **No webview or HTML renderer.** Loom draws its own pixels; a program
  that wants a page opens it in the browser (`open_url`).
- **No CSS or stylesheet language.** Props and tokens only; one way to
  style a node.
- **No platform widgets.** Controls are drawn by Loom and look the same
  on every platform. What is the platform's is the platform's: the menu
  bar on macOS, file dialogs, message boxes, notifications, the tray,
  and the input method.
- **No mobile or web targets.** Desktop only: macOS 12+, Windows 10+,
  Linux on Wayland. macOS is the platform verified; Windows and Linux
  are parked since 2026-10-07, as olang's are (what differs between
  them, and what has been tried where: docs/platforms.md;
  `gui.platform()` at run time). X11 is not supported; an X11-only
  session is told so at `gui.open`, with the `--terminal` alternative
  named.
- **No 3D and no custom shaders.** `canvas` is 2D.
- **No word processor.** The styled editor (`editor`) styles a plain
  text's lines from its own markup (markdown, a query language); it does
  not hold formatting apart from the text, embed pictures, or lay out
  pages.
- **No retained widget objects.** Every piece of state is in the model.
- **No plugin system.** Components are olang functions; a library is a
  module.

---

## 16. What olang provides

Below Loom's layout is olang's `gui` engine: windows, text shaping and
measuring, drawing, editing fields, the accessibility tree, the clipboard,
input methods and the platform's dialogs.

---

## 17. Package layout

```
loom/
  index.ol             the front door: run, the constructors, the effects, command, arms
  test.ol              the front door for loom.test
  lib/engine.ol        the loop: messages, effects, ownership, subscriptions, windows, one frame per turn
  lib/run.ol           the real loop: the relay, windows opened and closed, patches, the menu, performing
  lib/view.ol          node constructors and roles
  lib/layout.ol        flexbox in logical pixels, incremental; the leaf rules and the spec the engine lays out by
  lib/flex.ol          the layout's core over typed arrays (olang's native tier)
  lib/diff.ol          a frame as gui.apply operations
  lib/terminal.ol      the terminal face: the view and the command table translated for Heddle
  lib/commands.ol      the command table: shortcuts, menus, context menus, palette, help, remap, boot check
  lib/theme.ol         tokens, the light, dark, and high-contrast sets, contrast checks
  lib/kit.ol           the kit (section 13.1)
  lib/perform.ol       real effects: processes (the tree kill), files, HTTP, tasks, dialogs, notifications
  lib/editor.ol, markdown.ol, code.ol, palette.ol, panels.ol, inspect.ol, charts.ol, …   the components beyond the constructors
  lib/canvas.ol        a canvas's viewport (pan, zoom, the wheel, a pinch) and the stand-in that says its focused shape
  lib/vterm.ol         a terminal in a window (section 13.2)
  lib/test.ol          drive, stubs, readers, snapshots
  lib/fuzz.ol          the fuzzer, shrinking
  lib/sweep.ol         the sweep; lib/invariants.ol, the invariants
  lib/record.ol, replay.ol   record and replay
  tools/loom.ol        the CLI: replay, fuzz, sweep, bundle
  tools/bench.ol, gate.ol, verify.sh   the benchmark, the gate, everything
  fonts/               the bundled set, brotli-compressed, with their licences
  examples/            the examples
```

The constructors live in lib/view.ol, not one module a component; the
guide is docs/guide.md and the reference is the modules' own comments.

Shipping (`loom bundle`) wraps `olang build --app`: a macOS `.app` with
its icon and `Info.plist`, signed ad hoc or with `LOOM_SIGN_IDENTITY`,
notarized and stapled when `LOOM_NOTARY_PROFILE` names stored
credentials; on Linux (or with `--target linux`) the folder a package
installs at `--prefix` (the program, a plain olang, the files, a desktop
entry, the icon and the MIME types it declares); a Windows executable and MSI
and a Linux AppImage are planned, parked with those platforms. What the
application is comes
from the project's `olang.toml` `[bundle]` table (its name, identifier,
icon — an SVG drawn at every size, or a PNG —, category, the document
types it opens with the types it declares, files it reads as files
copied into `Contents/Resources/<package>/`, and a plain olang beside the
runtime for the programs it runs: `Contents/Helpers/olang`, a link to the
runtime, which olang runs as itself outside `Contents/MacOS`), and a
`bundle.json` says what it was built from (each package's version and
commit). A program hears what the Finder asks it to open as `loom.open`
(Open With, its Dock icon), a tab bar's + as `loom.new_tab`, a window's
tabs as `loom.tabs`; a window may share a tab bar (`tabbing`, `tab_of`)
and `window_tab` moves through it.
