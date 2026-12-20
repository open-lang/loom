# Loom

A desktop UI framework for [olang](https://github.com/open-lang/olang). A
program is a model, an `update` function and a `view` function. Loom lays
the view out and olang's `gui` engine draws it on the GPU. The same
program can also run in a terminal, through
[Heddle](https://github.com/open-lang/heddle).

![The table example: a million orders, sorted by number](docs/table.png)

```olang
use loom { run, window, column, heading, text, button }

fn view(count) = window("main", { title: "Counter", size: (320, 200) },
    column({ pad: 24, gap: 12 }, [
        heading(1, "Counter"),
        text("count", `The count is ${count}.`),
        button("add", "Add one", "add", { primary: true })]))

run({ init: (args) => (0, []), update: (count, message) => (count + 1, []), view: view })
```

## What it has

- Lists, tables and trees that draw only the rows in view, text fields,
  a code editor, dialogs, menus, tabs, splits, charts and a canvas
- One command table for shortcuts, the menu bar and the command palette
- Every control named for the screen reader from the same view tree
- Light, dark and high-contrast themes, text up to 200%, right to left
- Tests that drive a program with no window: clicks, keys, pixel
  snapshots, a fuzzer, a sweep of window sizes, and session replay
- `loom bundle`, which builds a signed macOS application

## Getting started

Loom needs olang 1.1.3 or newer. It finds Heddle in the folder beside it,
so clone the two together:

```bash
git clone https://github.com/open-lang/heddle
git clone https://github.com/open-lang/loom
cd loom
olang examples/counter/main.ol
olang examples/form/main.ol --terminal
```

To use it in a project, name the folder in `olang.toml`:

```toml
[dependencies]
loom = { path = "../loom" }
```

The other examples are `code`, `gallery`, `notes`, `table` and
`workspace`.

## Documentation

- [Guide](docs/guide.md): faces, system settings, menus, testing, shipping
- [Kit](docs/kit.md): the controls for settings and lists
- [Terminal](docs/terminal.md): a terminal inside a window
- [Platforms](docs/platforms.md): what differs between macOS, Windows and Linux
- [Design](SPEC.md): how Loom works and why

## Status

Version 0.4. The API can change before 1.0. Loom is developed and tested
on macOS; Linux and Windows are previews.

## Development

```bash
olang check .
olang test
OLANG=olang tools/verify.sh    # both, plus the benchmarks
```

## License

MIT. See [LICENSE](LICENSE). The bundled fonts are under the SIL Open Font
License; their texts are in [fonts/licenses](fonts/licenses).
