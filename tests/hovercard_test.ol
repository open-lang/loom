//! A hover's card (`kit_hover_card`) and the prose it says its doc in
//! (`markdown_prose_view`): the doc's markdown as nodes (paragraphs, a list's marker
//! and words, inline code and bold as text spans, a fenced block in a
//! quiet well in a language's colours), the card beside its word and
//! never over it (below, else above), no taller than its `max_height`,
//! the pointer coming onto it heard, its actions said with their chords;
//! held to the invariants in light, dark and high contrast.
use lib.view { window, column, row, text, spacer }
use lib.message { msg }
use lib.kit { kit_hover_card }
use lib.markdown { markdown_preview, markdown_prose_view, markdown_inline_text_spans }
use lib.test { drive, model, find, hover, set_context, set_model, a11y, text_of, click }
use lib.invariants { invariants }

let HOVER_DOC_MARKDOWN = "One turn over a batch, then every message they **queued**.\n\nA window's input says which window (`win`) it came from.\n\n- an effect's answer\n- a timer's tick\n\n```olang\nlet rt = run_runtime_turn(rt0, items)\n```"

fn keyword_spans(line) = if str.starts_with(line, "let") => [(0, 3, { color: "syn_keyword" })] else => []

fn hover_card_content(word_y) = {
    code: [("share fn run_runtime_turn(rt0, items)", [(0, 8, { color: "syn_keyword" })])],
    context: "engine.ol:2527 · loom · share fn · 2 parameters",
    doc: markdown_preview(HOVER_DOC_MARKDOWN),
    actions: [{ key: "hc:def", label: "Go to Definition", go: msg("def"), chord: "f12" },
                { key: "hc:copy", label: "Copy Signature", go: msg("copy") }]
}

// A window with a word at `word_y` and the card over it (`max_height`: its cap).
fn hover_card_program(word_y, max_height = 360) = {
    init: (arguments) => (#{}, []),
    update: (state, message) => (map_set(state, show(message.tag), message.over ?? message.arg ?? true), []),
    view: (state) => window("w", { size: (720, 520) }, column({ key: "page", width: "fill", height: "fill", style: { bg: "bg" } }, [
        text("word", "run_runtime_turn", { size: 13 }),
        kit_hover_card("hc", "word", hover_card_content(word_y), { rect: (120.0, to_float(word_y), 60.0, 18.0), width: 560, max_height: max_height, on_hover: "card", code: keyword_spans, name: "Hover" })])),
    handles: ["card", "def", "copy"]
}

test "a doc's markdown as prose: paragraphs, a list, inline code and bold as spans, a fenced block in its language's colours" {
    let session = drive(hover_card_program(40), { size: (720, 520) })
    // the paragraphs' words with their marks gone
    assert_eq(text_of(session, "hc:doc:0:t"), "One turn over a batch, then every message they queued.")
    let first_paragraph_spans = find(session, "hc:doc:0:t").op.style.spans
    assert(len(filter(first_paragraph_spans, (span) => span[2].weight == 600)) == 1)
    let code_paragraph_spans = find(session, "hc:doc:2:t").op.style.spans
    assert(len(filter(code_paragraph_spans, (span) => span[2].font == "mono")) == 1)
    // a list's item: its marker apart, its words after it
    assert_eq(text_of(session, "hc:doc:4:mk"), "•")
    assert_eq(text_of(session, "hc:doc:4:t"), "an effect's answer")
    // the fenced block, monospaced, coloured by the card's `code`
    let code_line = first(filter(["hc:doc:7:r0", "hc:doc:8:r0", "hc:doc:9:r0"], (k) => find(session, k) != ()))
    assert(code_line != ())
    assert_eq(text_of(session, code_line), "let rt = run_runtime_turn(rt0, items)")
    assert_eq(len(find(session, code_line).op.style.spans), 1)
    // a line's inline marks alone (a problem's message)
    let (plain_text, spans) = markdown_inline_text_spans("`total` is never read")
    assert_eq(plain_text, "total is never read")
    assert_eq(len(spans), 1)
}

test "the card sits beside its word, never over it: below where there is room, else above; no taller than its cap, the rest scrolled inside" {
    let below = drive(hover_card_program(40), { size: (720, 520) })
    let below_box = find(below, "hc").abs
    assert(below_box[1] >= 40.0 + 18.0)
    // near the window's foot: above it
    let above = drive(hover_card_program(470), { size: (720, 520) })
    let above_box = find(above, "hc").abs
    assert(above_box[1] + above_box[3] <= 470.0)
    // capped: no taller than asked, wide as it needs up to 560
    let capped = drive(hover_card_program(40, 120), { size: (720, 520) })
    let capped_box = find(capped, "hc").abs
    assert(capped_box[3] <= 120.5)
    assert(capped_box[2] <= 560.5 && capped_box[2] >= 240.0)
}

test "the pointer onto the card is heard; its actions are buttons said with their chords; it holds the invariants in light, dark and high contrast" {
    let session = drive(hover_card_program(40), { size: (720, 520) })
    let hovered = hover(session, "hc:sig:0")
    assert_eq(model(hovered).card, true)
    assert_eq(find(hovered, "hc:def").op.name, "Go to Definition (F12)")
    assert_eq(text_of(hovered, "hc:def:k"), "F12")
    for context in [{ dark: false }, { dark: true }, { dark: false, contrast: true }] {
        let themed = set_context(drive(hover_card_program(40), { size: (720, 520) }), context)
        assert_eq(map(filter(invariants(themed, { full: true, spill: true }), (p) => p.kind != "focus" && p.kind != "mouse_only"), (p) => p.kind + ": " + p.detail), [])
    }
}

test "a card's links and its note under the code: each name a link that sends, the quiet words before them; links and actions too many for a row take another" {
    let names = ["shell_quoted_word", "AGENT_CLIENTS", "agent_client_files", "plan_agent_client_write", "client_write_changed_lines", "read_agent_client_file"]
    let many_actions = [{ key: "hc:def", label: "Go to Definition", go: msg("def"), chord: "f12" }, { key: "hc:refs", label: "12 References", go: msg("refs"), chord: "shift+f12" },
                        { key: "hc:tests", label: "2 Tests", go: msg("tests") }, { key: "hc:peek", label: "Peek", go: msg("peek") }, { key: "hc:copy", label: "Copy Signature", go: msg("copy") },
                        { key: "hc:fix", label: "Quick Fixes…", go: msg("fix"), chord: "mod+period" }]
    let card = {
        code: [("share fn connect_command(client_id, program) = match client_id {", [(0, 8, { color: "syn_keyword" })]), ("    \"claude_code\" => shell_quoted_word(program),", [])],
        code_note: "14 more lines",
        context: "agentclients.ol:68 · studio",
        doc: markdown_preview("The command a person types."),
        links: { label: "Go to", items: map(names, (name) => { key: "hc:go:" + name, label: name, go: msg("go", name) }) },
        actions: many_actions }
    let program = {
        init: (arguments) => (#{}, []),
        update: (state, message) => (map_set(state, show(message.tag), message.arg ?? true), []),
        view: (state) => window("w", { size: (720, 520) }, column({ key: "page", width: "fill", height: "fill", style: { bg: "bg" } }, [
            text("word", "connect_command", { size: 13 }),
            kit_hover_card("hc", "word", card, { rect: (120.0, 40.0, 60.0, 18.0), width: 560, name: "Hover" })])),
        handles: ["go", "def", "refs", "tests", "peek", "copy", "fix"] }
    let session = drive(program, { size: (720, 520) })
    assert_eq(text_of(session, "hc:more"), "14 more lines")
    assert_eq(text_of(session, "hc:links:label:t"), "Go to")
    // a link pressed sends its message; it is said as a link with the label's words
    let gone = click(session, "hc:go:AGENT_CLIENTS")
    assert_eq(model(gone).go, "AGENT_CLIENTS")
    assert(any(a11y(session), (entry) => entry.role == "Link" && entry.name == "Go to shell_quoted_word"), show(filter(a11y(session), (entry) => str.contains(show(entry.name), "shell"))))
    // six names do not fit one row of the card: a second row, each link whole inside the card
    let card_box = find(session, "hc").abs
    assert(find(session, "hc:links:1") != (), "a second row of links")
    for name in names {
        let link_box = find(session, "hc:go:" + name).abs
        assert(link_box[0] >= card_box[0] && link_box[0] + link_box[2] <= card_box[0] + card_box[2] + 0.5, name + " inside the card: " + show(link_box))
    }
    // and the actions: the last on a second row, inside the card
    assert(find(session, "hc:foot:1") != (), "a second row of actions")
    let fix_box = find(session, "hc:fix").abs
    assert(fix_box[0] + fix_box[2] <= card_box[0] + card_box[2] + 0.5)
    assert_eq(model(click(session, "hc:tests")).tests, true)
    for context in [{ dark: false }, { dark: true }, { dark: false, contrast: true }] {
        assert_eq(invariants(set_context(session, context)), [])
    }
}
