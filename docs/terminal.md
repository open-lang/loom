# A terminal in a window

`lib/vterm.ol` (SPEC §13.2) puts a terminal in any Loom program: olang's
`vt` screen on a canvas that takes the keyboard as it is, fed by a
`pty_stream` whose reader feeds the screen off the window's thread.

```olang
use loom { pty_stream, write_stream, resize_stream, terminal_view, terminal_colors, terminal_cell_metrics, terminal_grid_size, terminal_key_bytes, theme }

fn init(a) = { let scr = vt.new(24, 80); (#{ "scr": scr, "info": vt.info(scr) }, []) }
fn update(m, x) = match x.tag {
    "sh" => (map_set(m, "info", vt.info(map_get(m, "scr"))), []),                       // output was fed: draw it
    "key" => (m, [write_stream("sh", terminal_key_bytes(x.key_name, x.text, x.mods, map_get(m, "info")))]),
    "size" => {
        let (rows, cols) = terminal_grid_size(terminal_cell_metrics(13), x.arg.w, x.arg.h, 6.0)
        let _r = vt.resize(map_get(m, "scr"), rows, cols)
        (m, [resize_stream("sh", rows, cols)])
    },
    _ => (m, [])
}
fn view(m) = window("w", #{ "size": (720, 420) }, terminal_view("term", map_get(m, "scr"), #{ "info": map_get(m, "info"), "focused": true },
    terminal_cell_metrics(13), terminal_colors(theme()), #{ "label": "Terminal", "on_key": "key", "on_size": "size" }))
fn subscriptions(m) = [pty_stream("sh", ["/bin/zsh", "-l"], #{ "screen": map_get(m, "scr"), "rows": 24, "cols": 80 })]
```

| part | what it is |
|---|---|
| `pty_stream(tag, argv, opts)`, `resize_stream(tag, rows, cols)`, `pty_ok()` | a child on a pseudo-terminal (`cwd`, `env`, `rows`, `cols`, `screen`): its handle first (`#{ pty, pid }`), then `#{ fed }` once until `vt.info` (or `#{ data }` Bytes without a screen); hung up as it leaves the list |
| `terminal_view(key, screen, state, metrics, look, props)` | the canvas: `state` `info`, `top`, `sel`, `matches`, `match`, `hover`, `cursor`, `focused`, `preedit`; `props` its messages (`on_key` with `key_name`, `text`, `mods`; `on_text` the input method's; `on_pointer`, `on_wheel`, `on_size`), `keep_keys`, `label`, `pad` |
| `terminal_colors(theme)` | the 16 ANSI colours, cursor, selection, find, link; every character drawn at 4.5:1 on what is under it (7:1 in high contrast) |
| `terminal_cell_metrics`, `terminal_grid_size`, `terminal_cell_at` | the cell of the code font; rows and columns in a size; the cell under a point |
| `terminal_key_bytes`, `terminal_paste_bytes`, `terminal_mouse_report` | a key, a paste (bracketed), the pointer as a program on a terminal reads them |
| `new_terminal_selection`, `terminal_selection_with_end`, `terminal_selection_range`, `terminal_selection_text` | a selection by the cell, word or line (a wrapped line's rows together) |
| `terminal_links_in_text`, `terminal_link_at` | URLs, `path:line:col`, OSC 8 hyperlinks; across a line's wraps |
