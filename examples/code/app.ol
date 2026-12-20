//! code — a small code editor on Loom's code mode (lib/code.ol): the
//! gutter and its marks, the matching bracket, auto-indent, a comment
//! toggled, go to line; the command palette (⌘K) over the command table;
//! a navigator that slides in at the left (⌘1) and a panel at the bottom
//! (⌘J), each overlaid or docked, Escape closing the frontmost; and a
//! child process kept as a stream (an echo of what it is sent); lenses
//! (bands drawn under a line: a result, a sparkline) the caret passes
//! over, and the character the pointer rests on.
use lib.view { window, column, row, text, button }
use lib.commands { command }
use lib.message { msg }
use lib.effects { send, every, stream, write_stream, focus }
use lib.editor { editor_state, editor_update, editor_text, editor_top }
use lib.code { code_mode, code_editor, code_brackets, code_toggle_comment, code_goto, code_tokens, code_lex_lines }
use lib.palette { palette_state, palette_update, palette_view, palette_commands, palette_tags, palette_key_commands, palette_mode }
use lib.panels { panels_state, panel_toggle, panel_close_front, panels_view, panels_moving, panels_tick, panel_set_mode, panel_mode }

share let SAMPLE = "// a sample\nfn add(a, b) = {\n    let s = a + b\n    s\n}\nprintln(str.upper(\"done\"))"

fn cmds() = [
    command("palette", "Command Palette", "pal.open", { keys: ["mod+k"], menu: "View" }),
    command("comment", "Toggle Comment", "ed.comment", { keys: ["mod+/"], menu: "Edit" }),
    command("top", "Go to Top", "ed.goto:0", { keys: ["mod+shift+up"], menu: "Go" }),
    command("nav", "Navigator", "panel.toggle:nav", { keys: ["mod+1"], menu: "View" }),
    command("out", "Output", "panel.toggle:out", { keys: ["mod+j"], menu: "View" }),
    command("dock", "Dock the Navigator", "panel.dock:nav", { menu: "View" }),
    command("close_panel", "Close Panel", "panel.escape", { keys: ["escape"], hidden: true, when: (m) => palette_mode(m.pal) == () }),
    command("echo", "Send to the Echo", "echo.send", { menu: "Go" })
] + palette_key_commands("pal", (m) => palette_mode(m.pal) != ())

// The lines in view (and a page past), styled by the lexer if not yet.
fn lexed(st) = code_lex_lines(st, editor_top(st), editor_top(st) + 80)

share fn init(args) = ({ ed: lexed(editor_state(if len(args) > 0 => args[0] else => SAMPLE, code_mode("olang"))),
                          pal: (), panels: panels_state({ nav: { side: "left", size: 220 }, out: { side: "bottom", size: 140 } }),
                          echoed: [], echo: len(args) > 1 && args[1] == "echo", lenses: [], lens_hit: (), hovered: () }, [])

fn model_with_editor(m, st) = map_set(m, "ed", st)

fn update_palette_and_refocus(m, x) = {
    let (ps, run) = palette_update(m.pal, x, palette_commands(cmds(), m))
    (map_set(m, "pal", ps), if run == () => [focus("ed")] else => [send(run.msg), focus("ed")])
}

share fn update(m, x) = match x.tag {
    "ed" => {
        let (st, fx) = editor_update(m.ed, x)
        let m2 = if x.what == "lens" => map_set(m, "lens_hit", (x.line, x.arg ?? x.lens))
            else if x.what == "hover" => map_set(m, "hovered", if x.line < 0 => () else => (x.line, x.col))
            else => m
        (model_with_editor(m2, lexed(st)), fx)
    },
    "ed.comment" => (model_with_editor(m, code_toggle_comment(m.ed, x.at ?? 0)), []),
    "ed.goto" => (model_with_editor(m, lexed(code_goto(m.ed, x.arg))), [focus("ed")]),
    "ed.tokens" => (model_with_editor(m, code_tokens(m.ed, x.arg[0], x.arg[1], x.arg[2])), []),
    "pal.open" => (map_set(m, "pal", palette_state("commands")), [focus("pal:q")]),
    "pal.edit" => update_palette_and_refocus(m, x),
    "pal.move" => update_palette_and_refocus(m, x),
    "pal.run" => update_palette_and_refocus(m, x),
    "pal.close" => update_palette_and_refocus(m, x),
    "panel.toggle" => (map_set(m, "panels", panel_toggle(m.panels, x.arg)), []),
    "panel.dock" => (map_set(m, "panels", panel_set_mode(m.panels, x.arg, if panel_mode(m.panels, x.arg) == "docked" => "overlay" else => "docked")), []),
    "panel.escape" => {
        let (ps, closed) = panel_close_front(m.panels)
        (map_set(m, "panels", ps), [])
    },
    "panels.tick" => (map_set(m, "panels", panels_tick(m.panels, 16)), []),
    "echo.send" => (m, [write_stream("echo", "hello\n")]),
    "echo" => (map_set(m, "echoed", m.echoed + [x.arg]), []),
    _ => (m, [])
}

share fn subscriptions(m) = (if panels_moving(m.panels) => [every(16, "panels.tick")] else => []) +
    (if m.echo == true => [stream("echo", ["cat"], { stdin: "open" })] else => [])

share fn view(m) = {
    let st = m.ed
    let ed = code_editor("ed", st, "ed", { height: "fill", name: "Code", marks: [(1, "●", "danger")], decorations: code_brackets(st),
                                            lenses: m.lenses, on_hover: "ed", changes: m.changes })
    window("main", { title: "Code", size: (760, 480), min: (420, 300) }, column({ width: "fill", height: "fill" }, [
        panels_view("shell", m.panels, ed, {
            nav: column({ pad: 12, gap: 6 }, [text("nav:t", "Files", { weight: 600, size: 12, color: "muted" }), text("nav:f", "main.ol", { size: 13 })]),
            out: column({ pad: 12 }, [text("out:t", join(m.echoed, " "), { size: 12, font: "mono" })]) }),
        palette_view("pal", m.pal, palette_commands(cmds(), m), "pal")
    ]))
}

share let PROGRAM = { name: "Code", module: "examples.code.app", init: init, update: update, view: view, subscriptions: subscriptions,
                       commands: cmds(), handles: ["ed", "ed.comment", "ed.goto", "ed.tokens", "pal.open", "panel.toggle", "panel.dock", "panel.escape", "panels.tick", "echo.send", "echo"] + palette_tags("pal") }
