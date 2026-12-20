//! code — a code editor: lib/editor.ol in code mode. The text styled by
//! tokens (a language server's semantic tokens, applied a range of lines
//! at a time), a light lexer for a line just edited and for files no
//! server reads, a gutter (line numbers and a mark column), the matching
//! bracket, auto-indent, Tab and ⇧Tab over lines, a comment toggled, and
//! go to line.
//!
//!     let st = editor_state(text, code_mode("olang"))
//!     code_editor("ed", st, "ed", #{ "marks": [(12, "●", "danger")], "decorations": code_brackets(st) })
//!     // tokens from a server, lines `first .. last`:
//!     let st2 = code_tokens(st, first, last, [(line, start, end, "function", ["declaration"])])
//!
//! The field is the engine's styled field (`rich: true`): only the lines
//! in view are laid out, so a 50,000-line file opens and edits at the
//! cost of a page. The mode is lazy: no line is styled until it is
//! edited (by the lexer) or its tokens arrive.
//!
//! Colours are theme tokens (`syn_keyword`, `syn_function`, …,
//! `code_line`, `code_bracket`, …: lib/theme.ol), so a program's theme
//! restyles code as it restyles everything else.

use lib.view { textarea }
use lib.editor { editor, editor_edit, editor_text, editor_selection, editor_place, editor_select, editor_scroll_to, editor_selected_lines, editor_multi_place, editor_state, editor_undo }

// ── looks ────────────────────────────────────────────────────────────

/// Style indexes of the code mode's looks.
share let CODE_KEYWORD = 0
share let CODE_FUNCTION = 1
share let CODE_TYPE = 2
share let CODE_STRING = 3
share let CODE_NUMBER = 4
share let CODE_COMMENT = 5
share let CODE_NAMESPACE = 6
share let CODE_PROPERTY = 7
share let CODE_OPERATOR = 8
share let CODE_CONSTANT = 9
/// Decorations' looks: the matching bracket, a highlight of the word
/// under the caret, the find's matches and its current one, problems.
share let CODE_BRACKET = 10
share let CODE_HIGHLIGHT = 11
share let CODE_FIND = 12
share let CODE_FIND_CURRENT = 13
share let CODE_ERROR = 14
share let CODE_WARNING = 15
share let CODE_INFO = 16
/// A further selection (⌘D's), drawn as the field's own is.
share let CODE_SELECTION = 17
/// What the server says is unnecessary (an unused name): its glyphs in
/// the quiet text colour, nothing under or behind them.
share let CODE_UNNECESSARY = 18
/// Code quoted in a comment (between backticks): upright, in a colour
/// of its own beside the comment's, no box.
share let CODE_COMMENT_CODE = 19

/// The looks, by index.
share let CODE_STYLES = [
    { color: "syn_keyword" }, { color: "syn_function" }, { color: "syn_type" }, { color: "syn_string", ligatures: false },
    { color: "syn_number" }, { color: "syn_comment", italic: true, ligatures: false }, { color: "syn_namespace" },
    { color: "syn_property" }, { color: "syn_operator" }, { color: "syn_constant" },
    { bg: "code_bracket" }, { bg: "code_highlight" }, { bg: "code_find" }, { bg: "code_find_current" },
    { underline: true, wavy: true, color: "danger" }, { underline: true, wavy: true, color: "warn" }, { underline: true, color: "accent" },
    { bg: "selection" }, { color: "muted" },
    { color: "syn_comment_code", italic: false, ligatures: false }
]

/// The pairs a code editor closes as they are typed (opener → closer).
share let CODE_PAIRS = #{ "(": ")", "[": "]", "{": "}", "\"": "\"", "'": "'" }

// A token as `code_tokens` takes it: `(line, start, end, type, modifiers)`.
let TOKEN_LINE = 0
let TOKEN_START = 1
let TOKEN_END = 2
let TOKEN_TYPE = 3
let TOKEN_MODIFIERS = 4
// The integers one token takes in a language server's data.
let SEMANTIC_TOKEN_DATA_WIDTH = 5
// The editor's place: `(anchor line, anchor column, focus line, focus column)`.
let PLACE_ANCHOR_LINE = 0
let PLACE_ANCHOR_COLUMN = 1
let PLACE_FOCUS_LINE = 2
let PLACE_FOCUS_COLUMN = 3
// The columns between Tab's stops (CODE_INDENT_UNIT's length).
let CODE_INDENT_WIDTH = 4
// More than any line's indent: where the search for a block's least indent starts.
let INDENT_ABOVE_ANY = 1000000
// More lines than a file has: a scope's first and last line packed into one sort key.
let SCOPE_SORT_LINE_LIMIT = 10000000
// The lines left above the line `code_goto` shows.
let GOTO_LINES_ABOVE = 8
// The text's size when `props` says none.
let CODE_DEFAULT_TEXT_SIZE = 13
// A monospaced digit's width as a share of the text's size.
let GUTTER_DIGIT_WIDTH_RATIO = 0.62
// The gutter beside its numbers: 16 for the mark column, 12 before the number, 14 after.
let GUTTER_WIDTH_AROUND_NUMBERS = 42.0
// The gutter with its numbers hidden: the mark column alone.
let GUTTER_WIDTH_WITHOUT_NUMBERS = 16.0

// A semantic token's type (the protocol's names) as a look, or () for
// one drawn in the text's own colour (a variable, a parameter: calm,
// and the same before the server answers as after).
let SEMANTIC_TOKEN_TYPE_STYLES = { namespace: 6, type: 2, class: 2, "struct": 2, "enum": 2, interface: 2, typeParameter: 2,
                  enumMember: 9, function: 1, method: 1, macro: 1, property: 7, keyword: 0, modifier: 0,
                  string: 3, regexp: 3, number: 4, comment: 5, operator: 8,
                  // other servers' own (rust-analyzer's, basedpyright's)
                  boolean: 9, builtinConstant: 9, builtinType: 2, typeAlias: 2, lifetime: 2, selfKeyword: 0, selfTypeKeyword: 0,
                  character: 3, escapeSequence: 3, formatSpecifier: 3, decorator: 1, attribute: 1 }

/// The look of a semantic token: its type's name and its modifiers'.
share fn code_style_of(kind, modifiers) = {
    let style = map_get(SEMANTIC_TOKEN_TYPE_STYLES, kind)
    style ?? (if (kind == "variable" || kind == "parameter") && (contains(modifiers, "readonly") || contains(modifiers, "constant")) => CODE_CONSTANT
    else => ())
}

// ── the lexer (a line at a time) ─────────────────────────────────────

let OLANG_KEYWORDS = { "fn": 1, "let": 1, "if": 1, "else": 1, "match": 1, "for": 1, "while": 1, "loop": 1, "break": 1, "continue": 1,
                     "return": 1, "true": 1, "false": 1, "struct": 1, "enum": 1, share: 1, error: 1, test: 1, type: 1,
                     trait: 1, impl: 1, use: 1, meta: 1, mut: 1, par: 1, in: 1, spawn: 1, self: 1 }
let OLANG_MODULE_NAMES = { str: 1, col: 1, math: 1, json: 1, toml: 1, csv: 1, re: 1, dates: 1, time: 1, random: 1,
                          crypto: 1, base64: 1, bytes: 1, fs: 1, os: 1, http: 1, db: 1, testing: 1, stats: 1,
                          plot: 1, cell: 1, chan: 1, task: 1, proc: 1, tty: 1, gui: 1, caps: 1, bigint: 1, collections: 1 }
let RUST_KEYWORDS = { "fn": 1, "let": 1, mut: 1, "pub": 1, "struct": 1, "enum": 1, impl: 1, trait: 1, use: 1, mod: 1, "match": 1,
                    "if": 1, "else": 1, "for": 1, "while": 1, "loop": 1, "return": 1, self: 1, Self: 1, crate: 1, super: 1,
                    where: 1, as: 1, in: 1, ref: 1, move: 1, "async": 1, "await": 1, dyn: 1, "const": 1, static: 1,
                    type: 1, unsafe: 1, extern: 1, "true": 1, "false": 1, "break": 1, "continue": 1 }
let SHELL_KEYWORDS = { "if": 1, then: 1, "else": 1, elif: 1, fi: 1, "for": 1, do: 1, done: 1, "while": 1, until: 1, case: 1,
                  esac: 1, function: 1, in: 1, export: 1, local: 1, "return": 1, set: 1, exit: 1, echo: 1 }
let DATA_LITERAL_WORDS = { "true": 1, "false": 1, null: 1 }
let PYTHON_KEYWORDS = { "def": 1, "class": 1, "if": 1, "elif": 1, "else": 1, "for": 1, "while": 1, "return": 1, "import": 1, "from": 1, "as": 1, "with": 1,
                  "try": 1, "except": 1, "finally": 1, "raise": 1, "pass": 1, "break": 1, "continue": 1, "lambda": 1, "yield": 1, "in": 1, "is": 1, "not": 1,
                  "and": 1, "or": 1, "None": 1, "True": 1, "False": 1, "global": 1, "nonlocal": 1, "async": 1, "await": 1, "assert": 1, "del": 1, "self": 1 }
let JAVASCRIPT_KEYWORDS = { "function": 1, "const": 1, "let": 1, "var": 1, "if": 1, "else": 1, "for": 1, "while": 1, "do": 1, "return": 1, "import": 1,
                  "export": 1, "from": 1, "default": 1, "class": 1, "extends": 1, "new": 1, "this": 1, "super": 1, "try": 1, "catch": 1, "finally": 1, "throw": 1,
                  "typeof": 1, "instanceof": 1, "in": 1, "of": 1, "async": 1, "await": 1, "yield": 1, "switch": 1, "case": 1, "break": 1, "continue": 1,
                  "null": 1, "undefined": 1, "true": 1, "false": 1, "delete": 1, "void": 1, "static": 1 }
let TYPESCRIPT_KEYWORDS = #{ ...JAVASCRIPT_KEYWORDS, "interface": 1, "type": 1, "enum": 1, "implements": 1, "private": 1, "public": 1, "protected": 1, "readonly": 1,
                   "declare": 1, "namespace": 1, "abstract": 1, "as": 1, "keyof": 1, "satisfies": 1, "any": 1, "unknown": 1, "never": 1,
                   "string": 1, "number": 1, "boolean": 1 } // allow: rule_record_as_map (a keyword table: JavaScript's and more)
let ZIG_KEYWORDS = { "fn": 1, "const": 1, "var": 1, "pub": 1, "return": 1, "if": 1, "else": 1, "while": 1, "for": 1, "switch": 1, "break": 1,
                   "continue": 1, "defer": 1, "errdefer": 1, "try": 1, "catch": 1, "orelse": 1, "and": 1, "or": 1, "struct": 1, "enum": 1,
                   "union": 1, "error": 1, "test": 1, "comptime": 1, "inline": 1, "export": 1, "extern": 1, "packed": 1, "opaque": 1,
                   "usingnamespace": 1, "unreachable": 1, "undefined": 1, "null": 1, "true": 1, "false": 1, "async": 1, "await": 1,
                   "suspend": 1, "resume": 1, "nosuspend": 1, "noreturn": 1, "anytype": 1, "anyerror": 1, "type": 1, "void": 1,
                   "bool": 1, "threadlocal": 1, "volatile": 1, "allowzero": 1, "align": 1, "linksection": 1, "callconv": 1, "noalias": 1, "asm": 1 }
let SQL_KEYWORDS = fold(["select", "from", "where", "and", "or", "not", "in", "is", "null", "as", "join", "left", "right", "inner", "outer", "on",
                      "group", "by", "order", "having", "limit", "offset", "insert", "into", "values", "update", "set", "delete", "create",
                      "table", "index", "view", "drop", "alter", "add", "primary", "key", "foreign", "references", "unique", "default",
                      "distinct", "union", "all", "case", "when", "then", "else", "end", "exists", "like", "between", "asc", "desc",
                      "with", "returning", "begin", "commit", "rollback", "transaction", "if", "true", "false", "integer", "text",
                      "real", "blob", "varchar", "boolean", "pragma"], #{}, (keywords, word) => map_set(keywords, word, 1))

// A language's lexical rules: `comment` (a line's), `block` (a comment's
// opener and closer, across lines), `kw`, `modules`, `defs` (the words
// that name a function after them: `fn` when unsaid), `template`
// (backtick strings across lines), `triple` (Python's three quotes,
// across lines), `lifetimes` (Rust's `'a` is no string), `decorators`
// (`@name` a call), `calls`, `vars` (`$name`), `keys`, `nocase` (its
// keywords in any case: SQL's).
let CODE_LANGUAGE_RULES = {
    olang: { comment: "//", kw: OLANG_KEYWORDS, modules: OLANG_MODULE_NAMES, template: true, calls: true },
    rust: { comment: "//", block: ("/*", "*/"), kw: RUST_KEYWORDS, modules: #{}, template: false, calls: true, lifetimes: true },
    python: { comment: "#", kw: PYTHON_KEYWORDS, modules: #{}, defs: { def: 1 }, template: false, calls: true, triple: true, decorators: true },
    javascript: { comment: "//", block: ("/*", "*/"), kw: JAVASCRIPT_KEYWORDS, modules: #{}, defs: { function: 1 }, template: true, calls: true },
    typescript: { comment: "//", block: ("/*", "*/"), kw: TYPESCRIPT_KEYWORDS, modules: #{}, defs: { function: 1 }, template: true, calls: true, decorators: true },
    // Zig: `@builtin` a call (the decorators' rule), `fn` names a function
    zig: { comment: "//", kw: ZIG_KEYWORDS, modules: #{}, template: false, calls: true, decorators: true },
    sql: { comment: "--", block: ("/*", "*/"), kw: SQL_KEYWORDS, modules: #{}, template: false, calls: true, nocase: true },
    shell: { comment: "#", kw: SHELL_KEYWORDS, modules: #{}, defs: { function: 1 }, template: false, calls: false, vars: true },
    toml: { comment: "#", kw: DATA_LITERAL_WORDS, modules: #{}, template: false, calls: false, keys: true },
    json: { comment: "//", block: ("/*", "*/"), kw: DATA_LITERAL_WORDS, modules: #{}, template: false, calls: false, keys: true },
    // (YAML is lexed by its own, LINE_LEXERS_BY_LANGUAGE: its comment is for ⌘/)
    yaml: { comment: "#", kw: #{}, modules: #{}, template: false, calls: false },
    plain: { comment: (), kw: #{}, modules: #{}, template: false, calls: false }
}

/// The language of a file, by its name: `"olang"`, `"rust"`, `"python"`,
/// `"javascript"`, `"typescript"`, `"toml"`, `"json"`, `"yaml"`, `"html"`,
/// `"css"`, `"sql"`, `"zig"`, `"shell"`, `"markdown"`, or `"plain"`.
share fn code_lang_of(path) = {
    let lowered_path = str.to_lower(path)
    let dot = str.last_index_of(lowered_path, ".")
    let extension = if dot == () => "" else => str.substring(lowered_path, dot, str.length(lowered_path))
    map_get_or(CODE_LANGUAGE_BY_EXTENSION, extension, "plain")
}

// Each language's extensions.
let CODE_LANGUAGE_BY_EXTENSION = #{ ".ol": "olang", ".rs": "rust", ".py": "python", ".pyi": "python", ".js": "javascript", ".mjs": "javascript", ".cjs": "javascript", ".toml": "toml", ".lock": "toml", ".json": "json", ".jsonc": "json", ".sh": "shell", ".bash": "shell", ".zsh": "shell",
                 ".ts": "typescript", ".tsx": "typescript", ".mts": "typescript", ".cts": "typescript", ".yaml": "yaml", ".yml": "yaml",
                 ".html": "html", ".htm": "html", ".css": "css", ".sql": "sql", ".zig": "zig", ".zon": "zig",
                 ".md": "markdown", ".markdown": "markdown", ".olmd": "markdown" }

fn is_code_identifier_start(character: String) -> Bool = (character >= "a" && character <= "z") || (character >= "A" && character <= "Z") || character == "_"
fn is_code_identifier_character(character: String) -> Bool = is_code_identifier_start(character) || (character >= "0" && character <= "9")
fn is_code_digit(character: String) -> Bool = character >= "0" && character <= "9"
fn is_code_uppercase_letter(character: String) -> Bool = character >= "A" && character <= "Z"
let CODE_OPERATOR_CHARACTERS = #{ "+": 1, "-": 1, "*": 1, "/": 1, "%": 1, "=": 1, "<": 1, ">": 1, "!": 1, "?": 1, "|": 1, "&": 1 }

// The end (exclusive) of a string opened at `start` by `quote`, or the line's
// end; whether it closed.
fn code_string_end(characters: [String], start: Int, quote: String, raw: Bool) -> (Int, Bool) = {
    let character_count = len(characters)
    let mut cursor = start
    let mut closed = false
    while cursor < character_count && !closed {
        let character = characters[cursor]
        if character == "\\" && !raw => { cursor = cursor + 2 }
        else if character == quote => { cursor = cursor + 1; closed = true }
        else => { cursor = cursor + 1 }
    }
    (min(cursor, character_count), closed)
}

// The next non-space character at or after `start`, or "".
fn next_non_space_character(characters: [String], start: Int) -> String = {
    let mut cursor = start
    while cursor < len(characters) && characters[cursor] == " " { cursor = cursor + 1 }
    if cursor < len(characters) => characters[cursor] else => ""
}

// The word ending just before `position` (skipping spaces), or "".
fn code_word_before(characters: [String], position: Int) -> String = {
    let mut cursor = position - 1
    while cursor >= 0 && characters[cursor] == " " { cursor = cursor - 1 }
    let word_end = cursor + 1
    while cursor >= 0 && is_code_identifier_character(characters[cursor]) { cursor = cursor - 1 }
    if word_end > cursor + 1 => join(col.slice(characters, cursor + 1, word_end), "") else => ""
}

/// A line's spans by the lexer of `lang`'s rules, and the state after it
/// (a string or a template still open).
// A comment's characters `comment_start .. comment_end` of `characters` as spans: the code it quotes
// between backticks apart (CODE_COMMENT_CODE), the backticks and the
// rest a comment's; a backtick left open quotes nothing.
fn comment_spans_with_quoted_code(characters: [String], comment_start: Int, comment_end: Int) -> [(Int, Int, Int)] = {
    let mut out = []
    let mut position = comment_start
    let mut from = comment_start
    while position < comment_end {
        if characters[position] == "`" => {
            let mut quote_end = position + 1
            while quote_end < comment_end && characters[quote_end] != "`" { quote_end = quote_end + 1 }
            if quote_end < comment_end && quote_end > position + 1 => {
                out = out + [(from, position + 1, CODE_COMMENT), (position + 1, quote_end, CODE_COMMENT_CODE)]
                from = quote_end
                position = quote_end + 1
            } else => { position = quote_end + 1 }
        } else => { position = position + 1 }
    }
    if from < comment_end => out + [(from, comment_end, CODE_COMMENT)] else => out
}

// A line's spans with the code its comments quote apart (a server's
// tokens say a comment whole).
fn line_spans_with_quoted_code(line, spans) = if !str.contains(line, "`") || !contains(map(spans, (span) => span[2]), CODE_COMMENT) => spans
    else => {
        let characters = str.chars(line)
        fold(spans, [], (split_spans, span) => if span[2] == CODE_COMMENT => split_spans + comment_spans_with_quoted_code(characters, span[0], min(span[1], len(characters))) else => split_spans + [span])
    }

// The end (exclusive) of `close` found from `start`, or the line's end;
// whether it closed. `backslash_escapes`: a backslash escapes the next character.
fn code_closer_end(characters: [String], start: Int, close: String, backslash_escapes: Bool) -> (Int, Bool) = {
    let character_count = len(characters)
    let closer_length = str.length(close)
    let head = str.substring(close, 0, 1)
    let mut cursor = start
    let mut found = false
    while cursor < character_count && !found {
        if backslash_escapes && characters[cursor] == "\\" => { cursor = cursor + 2 }
        else if characters[cursor] == head && (closer_length == 1 || join(col.slice(characters, cursor, min(character_count, cursor + closer_length)), "") == close) => { cursor = cursor + closer_length; found = true }
        else => { cursor = cursor + 1 }
    }
    (min(cursor, character_count), found)
}

// A line's start, open from the line before: a block comment (the state
// its closer), a string in three quotes (the quotes) or a string (its
// quote). `(spans, where the line goes on, the state after)`.
fn lex_carried_line_start(characters: [String], state: String) -> ([(Int, Int, Int)], Int, String | ()) = {
    let triple = str.length(state) == 3
    let (carried_end, closed) = if state == "*/" => code_closer_end(characters, 0, state, false)
                      else if triple => code_closer_end(characters, 0, state, true)
                      else => code_string_end(characters, 0, state, state == "`")
    let spans = if carried_end == 0 => [] else if state == "*/" => comment_spans_with_quoted_code(characters, 0, carried_end) else => [(0, carried_end, CODE_STRING)]
    (spans, carried_end, if closed => () else => state)
}

// What a language's own rules open at `position`: a block comment, a string
// in three quotes, a lifetime, a decorator. `(spans, its end, the state
// it leaves open)`, or `()` for none of them.
fn lex_language_opener(rules, characters: [String], position: Int, character: String, character_pair: String) -> ([(Int, Int, Int)], Int, String | ()) | () = {
    let character_count = len(characters)
    let block = rules.block
    let character_triple = if rules.triple == true && position + 2 < character_count => character_pair + characters[position + 2] else => character_pair
    if block != () && character_pair == block[0] => {
        let (opener_end, closed) = code_closer_end(characters, position + 2, block[1], false)
        (comment_spans_with_quoted_code(characters, position, opener_end), opener_end, if closed => () else => block[1])
    }
    else if rules.triple == true && (character_triple == "\"\"\"" || character_triple == "'''") => {
        let (opener_end, closed) = code_closer_end(characters, position + 3, character_triple, true)
        ([(position, opener_end, CODE_STRING)], opener_end, if closed => () else => character_triple)
    }
    // a lifetime (`'a`, `'static`), not a character
    else if rules.lifetimes == true && character == "'" && position + 2 < character_count && is_code_identifier_start(characters[position + 1]) && characters[position + 2] != "'" => {
        let name_end = code_name_end(characters, position + 1, false)
        ([(position, name_end, CODE_TYPE)], name_end, ())
    }
    else if rules.decorators == true && character == "@" && position + 1 < character_count && is_code_identifier_start(characters[position + 1]) => {
        let name_end = code_name_end(characters, position + 1, true)
        ([(position, name_end, CODE_FUNCTION)], name_end, ())
    }
    else => ()
}

// The end of a name from `start` (with its dots when `dots`).
fn code_name_end(characters: [String], start: Int, dots: Bool) -> Int = {
    let mut cursor = start
    while cursor < len(characters) && (is_code_identifier_character(characters[cursor]) || (dots && characters[cursor] == ".")) { cursor = cursor + 1 }
    cursor
}

// The look of the word `word_start .. word_end` of `characters` by the language's rules (its
// characters alone: take/skip copied the line up to it, and a line of
// 170,000 characters lexed in 7 s, a keystroke on it as long).
fn code_word_style(rules, characters: [String], word_start: Int, word_end: Int) -> Int | () = {
    let word = join(col.slice(characters, word_start, word_end), "")
    let next_character = next_non_space_character(characters, word_end)
    let before = if word_start > 0 => characters[word_start - 1] else => ""
    if map_get(rules.kw, if rules.nocase == true => str.to_lower(word) else => word) != () => CODE_KEYWORD
    else if rules.keys == true && (next_character == "=" || word_start == 0) => CODE_PROPERTY
    else if before == "." => (if next_character == "(" => CODE_FUNCTION else => CODE_PROPERTY)
    else if next_character == "." && map_get(rules.modules, word) != () => CODE_NAMESPACE
    else if map_get(rules.defs ?? DEFAULT_FUNCTION_DEFINING_WORDS, code_word_before(characters, word_start)) != () => CODE_FUNCTION
    else if is_code_uppercase_letter(characters[word_start]) => (if str.to_upper(word) == word && str.length(word) > 1 => CODE_CONSTANT else => CODE_TYPE)
    else if next_character == "(" && rules.calls == true => CODE_FUNCTION
    else => ()
}

// The word naming a function after it, unless a language says others.
let DEFAULT_FUNCTION_DEFINING_WORDS = { "fn": 1 }

fn lex_code_line(rules, line: String, state: String | ()) -> ([(Int, Int, Int)], String | ()) = {
    let characters = str.chars(line)
    let character_count = len(characters)
    let mut out = []
    let mut position = 0
    let mut state_after = ()
    // a comment or a string open from the line before
    if state != () => {
        let (carried_spans, span_end, after_) = lex_carried_line_start(characters, state)
        out = out + carried_spans
        position = span_end
        state_after = after_
    }
    let comment = rules.comment
    while position < character_count {
        let character = characters[position]
        let character_pair = if position + 1 < character_count => character + characters[position + 1] else => character
        // what a language's own rules open (a block comment, three quotes, a
        // lifetime, a decorator) begins only with these: no other character pays
        let opened = if character == "/" || character == "\"" || character == "'" || character == "@" => lex_language_opener(rules, characters, position, character, character_pair) else => ()
        if character == " " || character == "\t" => { position = position + 1 }
        else if comment != () && (if str.length(comment) == 1 => character == comment else => character_pair == comment) => {
            out = out + comment_spans_with_quoted_code(characters, position, character_count)
            position = character_count
        }
        else if opened != () => {
            out = out + opened[0]
            if opened[2] != () => { state_after = opened[2] }
            position = opened[1]
        }
        else if character == "\"" || character == "'" || (character == "`" && rules.template == true) || (character == "r" && position + 1 < character_count && characters[position + 1] == "\"" && rules.calls == true) => {
            let raw = character == "r" || character == "`"
            let quote = if character == "r" => "\"" else => character
            let (span_end, closed) = code_string_end(characters, position + (if character == "r" => 2 else => 1), quote, raw)
            // a key (`"name":` in JSON) is a property
            let key = rules.keys == true && next_non_space_character(characters, span_end) == ":"
            out = out + [(position, span_end, if key => CODE_PROPERTY else => CODE_STRING)]
            if !closed && (quote == "\"" || quote == "`") && character != "'" => { state_after = quote }
            position = span_end
        }
        else if is_code_digit(character) => {
            let mut token_end = position + 1
            while token_end < character_count && (is_code_identifier_character(characters[token_end]) || (characters[token_end] == "." && token_end + 1 < character_count && is_code_digit(characters[token_end + 1]))) { token_end = token_end + 1 }
            out = out + [(position, token_end, CODE_NUMBER)]
            position = token_end
        }
        else if rules.vars == true && character == "$" => {
            let mut token_end = position + 1
            while token_end < character_count && (is_code_identifier_character(characters[token_end]) || characters[token_end] == "{" || characters[token_end] == "}") { token_end = token_end + 1 }
            out = out + [(position, token_end, CODE_CONSTANT)]
            position = token_end
        }
        else if is_code_identifier_start(character) => {
            let token_end = code_name_end(characters, position + 1, false)
            let look = code_word_style(rules, characters, position, token_end)
            if look != () => { out = out + [(position, token_end, look)] }
            position = token_end
        }
        else if map_get(CODE_OPERATOR_CHARACTERS, character) != () => {
            let operator_width = if character_pair == "|>" || character_pair == "=>" || character_pair == "==" || character_pair == "!=" || character_pair == "<=" || character_pair == ">=" || character_pair == "&&" || character_pair == "||" || character_pair == "->" => 2 else => 1
            out = out + [(position, position + operator_width, CODE_OPERATOR)]
            position = position + operator_width
        }
        else if character == "[" && rules.keys == true && position == 0 => {
            // a TOML table's header
            out = out + [(0, character_count, CODE_TYPE)]
            position = character_count
        }
        else => { position = position + 1 }
    }
    (out, state_after)
}

// ── languages with a lexer of their own ─────────────────────────────
//
// A language is either rules for the code lexer (`CODE_LANGUAGE_RULES`: its
// keywords, its comment, whether calls and keys are coloured) or a line
// lexer of its own (`LINE_LEXERS_BY_LANGUAGE`: `(line, state) → (spans, state)`, spans
// `(start, end, style)` in characters, `state` what a line leaves open for
// the next); `code_lang_of` names it by the file's extension
// (`CODE_LANGUAGE_BY_EXTENSION`). A new language is an entry in one of the two and its
// extensions.

// Markdown as its source reads: headings, quotes and rules, a list's
// marker, inline code, a fenced block (its lines in its language's
// colours, or a string's when it names none Loom lexes; its fences
// quiet), a link's text and its target, emphasis. Nothing of a
// program's (no keywords, numbers, or calls in prose).
fn lex_markdown_source_line(line, state) = {
    let characters = str.chars(line)
    let character_count = len(characters)
    let trimmed = str.trim_start(line)
    let lead = character_count - str.length(trimmed)
    let fence = str.starts_with(trimmed, "```") || str.starts_with(trimmed, "~~~")
    if state != () => return if fence && str.starts_with(trimmed, state.fence) => ([(0, character_count, CODE_COMMENT)], ()) else => lex_markdown_fenced_line(line, character_count, state)
    if fence => return ([(0, character_count, CODE_COMMENT)], { fence: str.substring(trimmed, 0, 3), lang: fence_info_language(str.substring(trimmed, 3, str.length(trimmed))), inner: () })
    if character_count == 0 => return ([], ())
    if str.starts_with(trimmed, "#") && is_markdown_source_heading(trimmed) => return ([(lead, character_count, CODE_KEYWORD)], ())
    if str.starts_with(trimmed, ">") => return ([(lead, character_count, CODE_COMMENT)], ())
    if is_markdown_source_rule(trimmed) => return ([(lead, character_count, CODE_COMMENT)], ())
    if str.starts_with(trimmed, "<!--") => return ([(lead, character_count, CODE_COMMENT)], ())
    let marker_length = markdown_source_marker_length(trimmed)
    let head = if marker_length > 0 => [(lead, lead + marker_length, CODE_OPERATOR)] else => []
    (head + lex_markdown_source_inline(characters, lead + marker_length, character_count), ())
}

// A fenced block's line: by its language's lexer (what that leaves open
// kept in the block's state), else a string's.
fn lex_markdown_fenced_line(line, character_count, state) = {
    if state.lang == () => return (if character_count == 0 => [] else => [(0, character_count, CODE_STRING)], state)
    let (spans, inner) = (line_lexer_of_language(state.lang))(line, state.inner)
    (spans, map_set(state, "inner", inner))
}

// The words a fence's info string opens a language with.
let FENCE_LANGUAGE_BY_INFO_WORD = { olang: "olang", ol: "olang", rust: "rust", rs: "rust", python: "python", py: "python", sh: "shell", bash: "shell",
                        shell: "shell", zsh: "shell", console: "shell", js: "javascript", javascript: "javascript", mjs: "javascript",
                        ts: "typescript", typescript: "typescript", tsx: "typescript", toml: "toml", json: "json", jsonc: "json",
                        yaml: "yaml", yml: "yaml", html: "html", css: "css", sql: "sql", zig: "zig" }

// The language a fence's info string (```olang, ```rust title="x") names, or ().
fn fence_info_language(info) = {
    let word = first(str.split(str.trim(info), " ")) ?? ""
    map_get(FENCE_LANGUAGE_BY_INFO_WORD, str.to_lower(first(str.split(word, "{")) ?? ""))
}

// A language's line lexer: its own, else the code lexer by its rules.
fn line_lexer_of_language(lang) = {
    let own = map_get(LINE_LEXERS_BY_LANGUAGE, lang)
    if own != () => own else => { let rules = map_get_or(CODE_LANGUAGE_RULES, lang, CODE_LANGUAGE_RULES.plain); (line, state) => lex_code_line(rules, line, state) }
}

// `# Title` … `###### Title`: the hashes and a space (or the line's end).
fn is_markdown_source_heading(trimmed: String) -> Bool = {
    let mut hash_count = 0
    let trimmed_length = str.length(trimmed)
    while hash_count < trimmed_length && hash_count < 7 && str.substring(trimmed, hash_count, hash_count + 1) == "#" { hash_count = hash_count + 1 }
    hash_count >= 1 && hash_count <= 6 && (hash_count == trimmed_length || str.substring(trimmed, hash_count, hash_count + 1) == " ")
}

// `---`, `***`, `___` (three or more, spaces between allowed).
fn is_markdown_source_rule(trimmed: String) -> Bool = {
    let marks = str.replace(trimmed, " ", "")
    str.length(marks) >= 3 && (marks == str.repeat("-", str.length(marks)) || marks == str.repeat("*", str.length(marks)) || marks == str.repeat("_", str.length(marks)))
}

// A list item's marker (`- `, `* `, `+ `, `1. `, `- [ ] `): its length, or 0.
fn markdown_source_marker_length(trimmed: String) -> Int = {
    let trimmed_length = str.length(trimmed)
    if trimmed_length >= 2 && (str.starts_with(trimmed, "- ") || str.starts_with(trimmed, "* ") || str.starts_with(trimmed, "+ ")) => {
        return if str.starts_with(str.substring(trimmed, 2, trimmed_length), "[ ] ") || str.starts_with(str.substring(trimmed, 2, trimmed_length), "[x] ") => 6 else => 2
    }
    let mut digit_count = 0
    while digit_count < trimmed_length && digit_count < 9 && is_code_digit(str.substring(trimmed, digit_count, digit_count + 1)) { digit_count = digit_count + 1 }
    if digit_count > 0 && digit_count + 1 < trimmed_length && (str.substring(trimmed, digit_count, digit_count + 1) == "." || str.substring(trimmed, digit_count, digit_count + 1) == ")") && str.substring(trimmed, digit_count + 1, digit_count + 2) == " " => digit_count + 2 else => 0
}

// Inline: `code`, [text](target), **strong** and *emphasis* (or _…_).
fn lex_markdown_source_inline(characters: [String], from: Int, character_count: Int) -> [(Int, Int, Int)] = {
    let mut out = []
    let mut position = from
    while position < character_count {
        let character = characters[position]
        if character == "`" => {
            let mut cursor = position + 1
            while cursor < character_count && characters[cursor] != "`" { cursor = cursor + 1 }
            out = out + [(position, min(character_count, cursor + 1), CODE_STRING)]
            position = cursor + 1
        }
        else if character == "[" => {
            let mut cursor = position + 1
            while cursor < character_count && characters[cursor] != "]" { cursor = cursor + 1 }
            if cursor + 1 < character_count && characters[cursor + 1] == "(" => {
                let mut target_end = cursor + 2
                while target_end < character_count && characters[target_end] != ")" { target_end = target_end + 1 }
                out = out + [(position, cursor + 1, CODE_FUNCTION), (cursor + 1, min(character_count, target_end + 1), CODE_PROPERTY)]
                position = target_end + 1
            } else => { position = position + 1 }
        }
        else if (character == "*" || character == "_") && position + 1 < character_count && characters[position + 1] != " " && (position == 0 || !is_code_identifier_character(characters[position - 1]) || character == "*") => {
            let two = position + 1 < character_count && characters[position + 1] == character
            let marker_width = if two => 2 else => 1
            let mut cursor = position + marker_width
            while cursor < character_count && !(characters[cursor] == character && (marker_width == 1 || (cursor + 1 < character_count && characters[cursor + 1] == character))) { cursor = cursor + 1 }
            if cursor < character_count && cursor > position + marker_width => {
                out = out + [(position, cursor + marker_width, if two => CODE_CONSTANT else => CODE_TYPE)]
                position = cursor + marker_width
            } else => { position = position + marker_width }
        }
        else => { position = position + 1 }
    }
    out
}

// Plain text: nothing coloured.
fn lex_plain_line(line, state) = ([], ())

// ── YAML, HTML and CSS: lexers of their own ─────────────────────────

let YAML_LITERAL_WORDS = { "true": 1, "false": 1, "null": 1, yes: 1, no: 1, on: 1, off: 1, "~": 1 }
let YAML_VALUE_RULES = { comment: "#", kw: YAML_LITERAL_WORDS, modules: #{}, template: false, calls: false }

// YAML: a document's markers, a list item's dash, a key before its colon,
// and its value (strings, numbers, true/false/null, an anchor or alias, a
// tag, a comment after a space).
fn lex_yaml_line(line, state) = {
    let characters = str.chars(line)
    let character_count = len(characters)
    let trimmed = str.trim_start(line)
    let lead = character_count - str.length(trimmed)
    if str.starts_with(trimmed, "#") => return ([(lead, character_count, CODE_COMMENT)], ())
    if trimmed == "---" || trimmed == "..." => return ([(lead, character_count, CODE_OPERATOR)], ())
    let dash = if str.starts_with(trimmed, "- ") || trimmed == "-" => [(lead, lead + 1, CODE_OPERATOR)] else => []
    let from = lead + len(dash) * 2
    let colon = yaml_key_colon_position(characters, from)
    let key = if colon == () => [] else => [(from, colon, CODE_PROPERTY)]
    let at = if colon == () => from else => colon + 1
    (dash + key + lex_yaml_value(characters, at), ())
}

// Where a key's colon is (a colon followed by a space or the line's end,
// before any quote or comment), or ().
fn yaml_key_colon_position(characters: [String], from: Int) -> Int | () = {
    let character_count = len(characters)
    let mut position = from
    while position < character_count {
        let character = characters[position]
        if character == "\"" || character == "'" || character == "#" || character == "[" || character == "{" => return ()
        if character == ":" && (position + 1 == character_count || characters[position + 1] == " ") => return (if position > from => position else => ())
        position = position + 1
    }
    ()
}

// A value's spans from `at`: an anchor, alias or tag, else the code
// lexer's (strings, numbers, the words), shifted to the line.
fn lex_yaml_value(characters: [String], at: Int) -> [(Int, Int, Int)] = {
    let character_count = len(characters)
    let mut position = at
    while position < character_count && characters[position] == " " { position = position + 1 }
    if position >= character_count => return []
    let character = characters[position]
    if character == "&" || character == "*" || character == "!" => {
        let token_end = code_closer_end(characters, position, " ", false)[0]
        return [(position, token_end, if character == "!" => CODE_KEYWORD else => CODE_TYPE)] + lex_yaml_value(characters, token_end)
    }
    if character == "|" || character == ">" => return [(position, position + 1, CODE_OPERATOR)]
    // quoted, a number or a flow collection: the code lexer's
    if character == "\"" || character == "'" || character == "[" || character == "{" || is_code_digit(character) || character == "-" => {
        let (spans, _s) = lex_code_line(YAML_VALUE_RULES, join(col.slice(characters, position, character_count), ""), ())
        return map(spans, (span) => (span[0] + position, span[1] + position, span[2]))
    }
    // a plain scalar is text: a word of the language's own, else nothing, then a comment after a space
    let hash = first(filter(range(position + 1, character_count), (index) => characters[index] == "#" && characters[index - 1] == " "))
    let end_ = hash ?? character_count
    let word = str.trim(join(col.slice(characters, position, end_), ""))
    let own = if map_get(YAML_LITERAL_WORDS, str.to_lower(word)) != () => [(position, position + str.length(word), CODE_KEYWORD)] else => []
    own + (if hash == () => [] else => [(hash, character_count, CODE_COMMENT)])
}

// HTML: a tag's name, its attributes and their values, a comment (across
// lines: the state `-->`), a tag across lines (the state `<`), an entity.
fn lex_html_line(line, state) = {
    let characters = str.chars(line)
    let character_count = len(characters)
    let mut out = []
    let mut position = 0
    let mut state_after = ()
    if state == "-->" => {
        let (span_end, closed) = code_closer_end(characters, 0, "-->", false)
        out = [(0, span_end, CODE_COMMENT)]
        position = span_end
        state_after = if closed => () else => "-->"
    } else if state == "<" => {
        let (attribute_spans, span_end, open_) = lex_html_attributes(characters, 0)
        out = attribute_spans
        position = span_end
        state_after = if open_ => "<" else => ()
    }
    while position < character_count && state_after == () {
        let character = characters[position]
        if character == "<" && position + 3 < character_count && join(col.slice(characters, position, position + 4), "") == "<!--" => {
            let (span_end, closed) = code_closer_end(characters, position + 4, "-->", false)
            out = out + [(position, span_end, CODE_COMMENT)]
            if !closed => { state_after = "-->" }
            position = span_end
        } else if character == "<" && position + 1 < character_count && (is_code_identifier_start(characters[position + 1]) || characters[position + 1] == "/" || characters[position + 1] == "!") => {
            let name_start = if characters[position + 1] == "/" || characters[position + 1] == "!" => position + 2 else => position + 1
            let token_end = html_name_end(characters, name_start)
            let (attribute_spans, span_end, open_) = lex_html_attributes(characters, token_end)
            out = out + [(position, name_start, CODE_OPERATOR), (name_start, token_end, CODE_KEYWORD)] + attribute_spans
            if open_ => { state_after = "<" }
            position = span_end
        } else if character == "&" => {
            let token_end = code_closer_end(characters, position, ";", false)[0]
            out = out + [(position, token_end, CODE_CONSTANT)]
            position = token_end
        } else => { position = position + 1 }
    }
    (out, state_after)
}

fn html_name_end(characters: [String], start: Int) -> Int = {
    let mut cursor = start
    while cursor < len(characters) && (is_code_identifier_character(characters[cursor]) || characters[cursor] == "-" || characters[cursor] == ":") { cursor = cursor + 1 }
    cursor
}

// A tag's attributes from `start` to its `>`: `(spans, where it ended, whether
// it goes on to the next line)`.
fn lex_html_attributes(characters: [String], start: Int) -> ([(Int, Int, Int)], Int, Bool) = {
    let character_count = len(characters)
    let mut out = []
    let mut position = start
    while position < character_count {
        let character = characters[position]
        if character == ">" || (character == "/" && position + 1 < character_count && characters[position + 1] == ">") => {
            let span_end = if character == ">" => position + 1 else => position + 2
            return (out + [(position, span_end, CODE_OPERATOR)], span_end, false)
        }
        if character == "\"" || character == "'" => {
            let (span_end, _c) = code_string_end(characters, position + 1, character, true)
            out = out + [(position, span_end, CODE_STRING)]
            position = span_end
        } else if is_code_identifier_start(character) => {
            let name_end = html_name_end(characters, position)
            out = out + [(position, name_end, CODE_PROPERTY)]
            position = name_end
        } else => { position = position + 1 }
    }
    (out, character_count, true)
}

// CSS: comments across lines, a selector's parts outside braces (an id,
// a class, a pseudo-class, an at-rule), a property before its colon and
// its value inside them (numbers with units, colours, strings, calls,
// !important). The state: `{ cm, d }` (in a comment, the braces' depth).
fn lex_css_line(line, state) = {
    let characters = str.chars(line)
    let character_count = len(characters)
    let mut out = []
    let mut position = 0
    let mut in_comment = state.cm == true
    let mut depth = state.d ?? 0
    while position < character_count {
        let character = characters[position]
        let character_pair = if position + 1 < character_count => character + characters[position + 1] else => character
        if in_comment || character_pair == "/*" => {
            let (span_end, closed) = code_closer_end(characters, if in_comment => position else => position + 2, "*/", false)
            out = out + [(position, span_end, CODE_COMMENT)]
            in_comment = !closed
            position = span_end
        } else if character == "{" || character == "}" => {
            depth = max(0, depth + (if character == "{" => 1 else => -1))
            position = position + 1
        } else if character == "\"" || character == "'" => {
            let (span_end, _c) = code_string_end(characters, position + 1, character, false)
            out = out + [(position, span_end, CODE_STRING)]
            position = span_end
        } else => {
            let (part_spans, span_end) = if depth == 0 => lex_css_selector_part(characters, position) else => lex_css_declaration_part(characters, position)
            out = out + part_spans
            position = max(span_end, position + 1)
        }
    }
    (out, if !in_comment && depth == 0 => () else => { cm: in_comment, d: depth })
}

// A selector's part at `position`: `(spans, its end)`.
fn lex_css_selector_part(characters: [String], position: Int) -> ([(Int, Int, Int)], Int) = {
    let character = characters[position]
    if is_code_digit(character) => { let part_end = css_word_end(characters, position + 1); return ([(position, part_end, CODE_NUMBER)], part_end) }
    let lead = character == "@" || character == "#" || character == "." || character == ":"
    let part_end = css_word_end(characters, if lead => position + 1 else => position)
    if part_end == position || (lead && part_end == position + 1) => return ([], position + 1)
    let look = if character == "@" => CODE_KEYWORD else if character == "#" => CODE_CONSTANT else if character == "." => CODE_TYPE else if character == ":" => CODE_FUNCTION else => CODE_KEYWORD
    ([(position, part_end, look)], part_end)
}

// A declaration's part at `position`: a property before its colon, a number with
// its unit, a colour, a call, !important.
fn lex_css_declaration_part(characters: [String], position: Int) -> ([(Int, Int, Int)], Int) = {
    let character = characters[position]
    if is_code_digit(character) || (character == "." && position + 1 < len(characters) && is_code_digit(characters[position + 1])) || character == "#" => {
        let part_end = css_word_end(characters, position + 1)
        return ([(position, part_end, CODE_NUMBER)], part_end)
    }
    if character == "!" => { let part_end = css_word_end(characters, position + 1); return ([(position, part_end, CODE_KEYWORD)], part_end) }
    let part_end = css_word_end(characters, position)
    if part_end == position => return ([], position + 1)
    let next_character = next_non_space_character(characters, part_end)
    let look = if next_character == ":" && is_css_property_start(characters, position) => CODE_PROPERTY else if next_character == "(" => CODE_FUNCTION else => ()
    (if look == () => [] else => [(position, part_end, look)], part_end)
}

// Whether the word at `position` starts its declaration (after `{`, `;` or the
// line's start): a property, not a value's `a:b`.
fn is_css_property_start(characters: [String], position: Int) -> Bool = {
    let mut cursor = position - 1
    while cursor >= 0 && characters[cursor] == " " { cursor = cursor - 1 }
    cursor < 0 || characters[cursor] == "{" || characters[cursor] == ";"
}

fn css_word_end(characters: [String], start: Int) -> Int = {
    let mut cursor = start
    while cursor < len(characters) && (is_code_identifier_character(characters[cursor]) || characters[cursor] == "-" || characters[cursor] == "%" || characters[cursor] == ".") { cursor = cursor + 1 }
    cursor
}

let LINE_LEXERS_BY_LANGUAGE = { markdown: lex_markdown_source_line, yaml: lex_yaml_line, html: lex_html_line, css: lex_css_line, plain: lex_plain_line }

// ── the mode ─────────────────────────────────────────────────────────

/// The editor mode for `language` (`code_lang_of`): the looks, the lexer, a
/// lazy start (no line styled until edited or given tokens), Enter that
/// keeps the indent, and Tab over lines.
share fn code_mode(language) = {
    let rules = map_get_or(CODE_LANGUAGE_RULES, language, CODE_LANGUAGE_RULES.plain)
    let own = map_get(LINE_LEXERS_BY_LANGUAGE, if map_get(CODE_LANGUAGE_RULES, language) == () && map_get(LINE_LEXERS_BY_LANGUAGE, language) == () => "plain" else => language)
    { styles: CODE_STYLES, start: (), lazy: true, tabs: true, lang: language,
       line: own ?? ((line, state) => lex_code_line(rules, line, state)),
       enter: (state, now) => code_enter(state, now),
       tab: (state, back, now) => code_indent(state, back, now),
       comment: rules.comment,
       pairs: if language == "plain" || language == "markdown" => () else => CODE_PAIRS }
}

// ── tokens ───────────────────────────────────────────────────────────

/// Lines `first .. last` (inclusive) styled by `tokens`: `(line, start, end,
/// type, modifiers)` (characters; the protocol's type and modifier
/// names). A line in the range with no token loses its styling; a line
/// outside it keeps its own.
share fn code_tokens(state, first, last, tokens) = {
    let lines = state.lines
    let line_count = len(lines)
    let low = max(0, first)
    let high = min(line_count - 1, last)
    if high < low => return state
    // the spans by line, in order
    let mut rows = col.filled(high - low + 1, [])
    for token in tokens {
        let line_number = token[TOKEN_LINE]
        if line_number >= low && line_number <= high => {
            let look = code_style_of(token[TOKEN_TYPE], token[TOKEN_MODIFIERS])
            if look != () => {
                let row_index = line_number - low
                rows = col.set(rows, row_index, rows[row_index] + [(token[TOKEN_START], token[TOKEN_END], look)])
            }
        }
    }
    let mut spans = state.spans
    let mut row_index = 0
    while row_index < len(rows) {
        // a line whose spans did not change keeps its list (the engine
        // knows it by identity and lays nothing out again)
        let row_ = line_spans_with_quoted_code(lines[low + row_index], rows[row_index])
        if spans[low + row_index] != row_ => { spans = col.set(spans, low + row_index, row_) }
        row_index = row_index + 1
    }
    map_set(state, "spans", spans)
}

/// Lines `first .. last` (inclusive) not styled yet, styled by the
/// mode's lexer: what is in view shows its colours at once, before (or
/// without) a server's tokens. A line already styled (by tokens, or by
/// an edit) is left as it is.
share fn code_lex_lines(state, first, last) = {
    let mode = state.mode
    let line = mode.line
    let lines = state.lines
    let low = max(0, first)
    let high = min(len(lines) - 1, last)
    let mut spans = state.spans
    let mut outs = state.outs
    let mut line_index = low
    while line_index <= high {
        let before = if line_index == 0 => mode.start else => outs[line_index - 1]
        if spans[line_index] == [] && lines[line_index] != "" => {
            let (line_spans, out) = line(lines[line_index], before)
            if line_spans != [] => { spans = col.set(spans, line_index, line_spans) }
            if out != outs[line_index] => { outs = col.set(outs, line_index, out) }
        }
        // an empty line leaves open what was open (a docstring, a block
        // comment, a fenced block) for the line after it
        else if lines[line_index] == "" && outs[line_index] != before => { outs = col.set(outs, line_index, before) }
        line_index = line_index + 1
    }
    state |> map_set("spans", spans) |> map_set("outs", outs)
}

/// Decode a language server's semantic tokens (`data`: five integers a
/// token, relative) with its legend (`types`, `modifiers`: lists of
/// names) into `(line, start, end, type, modifiers)`. Columns are taken
/// as characters (UTF-16 units: the same but past the Basic Multilingual
/// Plane).
share fn code_decode_tokens(data: [Int], types: [String], modifiers: [String]) -> [(Int, Int, Int, String, [String])] = {
    let mut out = []
    let mut line = 0
    let mut start = 0
    let mut offset = 0
    let usable_length = len(data) - len(data) % SEMANTIC_TOKEN_DATA_WIDTH
    while offset < usable_length {
        let line_delta = data[offset]
        line = line + line_delta
        start = if line_delta == 0 => start + data[offset + 1] else => data[offset + 1]
        let kind = if data[offset + 3] < len(types) => types[data[offset + 3]] else => ""
        let bits = data[offset + 4]
        let mut token_modifiers = []
        let mut bit = 0
        let mut bit_value = 1
        while bit < len(modifiers) {
            if (bits / bit_value) % 2 == 1 => { token_modifiers = token_modifiers + [modifiers[bit]] }
            bit = bit + 1
            bit_value = bit_value * 2
        }
        out = out + [(line, start, start + data[offset + 2], kind, token_modifiers)]
        offset = offset + SEMANTIC_TOKEN_DATA_WIDTH
    }
    out
}

// ── reading the text by line ─────────────────────────────────────────

/// The selection by line, `(anchor line, column, focus line, column)`:
/// the field's own word, or (until it has said it) found from the
/// character offsets.
share fn code_place(state) = {
    let place = editor_place(state)
    if place != () => place else => {
        let (anchor, focus) = editor_selection(state)
        let (anchor_line, anchor_column) = code_line_and_column_at(state, anchor)
        let (focus_line, focus_column) = code_line_and_column_at(state, focus)
        (anchor_line, anchor_column, focus_line, focus_column)
    }
}

// The line and column of character offset `at`.
fn code_line_and_column_at(state, at) = {
    let lines = state.lines
    let mut rest = at
    let mut line_index = 0
    while line_index < len(lines) - 1 && rest > str.length(lines[line_index]) {
        rest = rest - str.length(lines[line_index]) - 1
        line_index = line_index + 1
    }
    (line_index, rest)
}

/// The character offset where line `line` starts.
share fn code_line_start(state, line) = {
    let lines = state.lines
    let mut at = 0
    let mut line_index = 0
    let stop = min(line, len(lines))
    while line_index < stop {
        at = at + str.length(lines[line_index]) + 1
        line_index = line_index + 1
    }
    at
}

// The offset of line `line`'s start, known from the place when it is the
// caret's or the anchor's line (no walk from the top).
fn code_line_start_from_place(state, line) = {
    let (anchor, focus) = editor_selection(state)
    let place = editor_place(state)
    if place != () && place[PLACE_FOCUS_LINE] == line => focus - place[PLACE_FOCUS_COLUMN]
    else if place != () && place[PLACE_ANCHOR_LINE] == line => anchor - place[PLACE_ANCHOR_COLUMN]
    else => code_line_start(state, line)
}

fn leading_indent_of_line(line) = {
    let characters = str.chars(line)
    let mut indent_length = 0
    while indent_length < len(characters) && (characters[indent_length] == " " || characters[indent_length] == "\t") { indent_length = indent_length + 1 }
    join(take(characters, indent_length), "")
}

// ── edits ────────────────────────────────────────────────────────────

let CODE_INDENT_UNIT = "    "

/// Enter: a new line at the caret's indent, one deeper after an opening
/// bracket or an arrow at the line's end; between a bracket pair, the
/// closer goes to its own line at the old indent.
share fn code_enter(state, now) = {
    let (anchor, focus) = editor_selection(state)
    let selection_start = min(anchor, focus)
    let selection_end = max(anchor, focus)
    let (anchor_line, anchor_column, focus_line, focus_column) = code_place(state)
    let line_index = min(anchor_line, focus_line)
    let column = if anchor_line < focus_line || (anchor_line == focus_line && anchor_column <= focus_column) => anchor_column else => focus_column
    let line = state.lines[line_index]
    let head = str.trim_end(str.substring(line, 0, column))
    let indent = leading_indent_of_line(line)
    let last = if str.length(head) == 0 => "" else => str.substring(head, str.length(head) - 1, str.length(head))
    let opens = last == "{" || last == "(" || last == "[" || str.ends_with(head, "=>") || str.ends_with(head, "=")
    let tail = str.substring(line, column + (selection_end - selection_start), str.length(line))
    let closes = opens && (str.starts_with(tail, "}") || str.starts_with(tail, ")") || str.starts_with(tail, "]"))
    let inner = if opens => indent + CODE_INDENT_UNIT else => indent
    let inserted = if closes => "\n" + inner + "\n" + indent else => "\n" + inner
    let caret = selection_start + 1 + str.length(inner)
    editor_edit(state, selection_start, selection_end - selection_start, inserted, (caret, caret), now)
}

/// Tab and ⇧Tab: a selection over lines is indented (or outdented) a
/// unit each; with none, Tab puts spaces to the next stop and ⇧Tab
/// outdents the caret's line.
share fn code_indent(state, back, now) = {
    let (anchor, focus) = editor_selection(state)
    let (anchor_line, anchor_column, focus_line, focus_column) = code_place(state)
    if anchor == focus && !back => {
        let pad_width = CODE_INDENT_WIDTH - focus_column % CODE_INDENT_WIDTH
        let pad = str.repeat(" ", pad_width)
        editor_edit(state, focus, 0, pad, (focus + pad_width, focus + pad_width), now)
    } else => {
        let first = min(anchor_line, focus_line)
        let last_touched = max(anchor_line, focus_line)
        // a selection that ends at a line's start leaves that line be
        let end_column = if anchor_line > focus_line => anchor_column else if focus_line > anchor_line => focus_column else => max(anchor_column, focus_column)
        let last = if last_touched > first && end_column == 0 => last_touched - 1 else => last_touched
        let start = code_line_start_from_place(state, first)
        let lines = take(skip(state.lines, first), last - first + 1)
        let changed = map(lines, (line) => if back => line_without_one_indent(line) else => (if str.trim(line) == "" => line else => CODE_INDENT_UNIT + line))
        let old = join(lines, "\n")
        let new = join(changed, "\n")
        let first_line_delta = str.length(changed[0]) - str.length(lines[0])
        let length_delta = str.length(new) - str.length(old)
        let new_anchor = if anchor <= focus => max(start, anchor + first_line_delta) else => anchor + length_delta
        let new_focus = if anchor <= focus => focus + length_delta else => max(start, focus + first_line_delta)
        editor_edit(state, start, str.length(old), new, (new_anchor, new_focus), now)
    }
}

fn line_without_one_indent(line) = {
    let characters = str.chars(line)
    let mut space_count = 0
    while space_count < CODE_INDENT_WIDTH && space_count < len(characters) && characters[space_count] == " " { space_count = space_count + 1 }
    let removed_count = if space_count == 0 && len(characters) > 0 && first(characters) == "\t" => 1 else => space_count
    str.substring(line, removed_count, str.length(line))
}

/// The selected lines (or the caret's) commented, or uncommented when
/// every one of them is: the comment marker at the block's least indent.
/// One step of undo.
share fn code_toggle_comment(state, now) = {
    let mark = state.mode.comment
    if mark == () => return state
    let (anchor, focus) = editor_selection(state)
    let (anchor_line, anchor_column, focus_line, focus_column) = code_place(state)
    let first = min(anchor_line, focus_line)
    let last_touched = max(anchor_line, focus_line)
    let end_column = if anchor_line > focus_line => anchor_column else if focus_line > anchor_line => focus_column else => max(anchor_column, focus_column)
    let last = if last_touched > first && end_column == 0 && anchor != focus => last_touched - 1 else => last_touched
    let start = code_line_start_from_place(state, first)
    let lines = take(skip(state.lines, first), last - first + 1)
    let filled = filter(lines, (line) => str.trim(line) != "")
    let all_on = len(filled) > 0 && len(filter(filled, (line) => str.starts_with(str.trim_start(line), mark))) == len(filled)
    let least = fold(filled, INDENT_ABOVE_ANY, (least_so_far, line) => min(least_so_far, str.length(leading_indent_of_line(line))))
    let changed = map(lines, (line) => {
        if str.trim(line) == "" => line
        else if all_on => {
            let indent = leading_indent_of_line(line)
            let rest = str.substring(line, str.length(indent) + str.length(mark), str.length(line))
            indent + (if str.starts_with(rest, " ") => str.substring(rest, 1, str.length(rest)) else => rest)
        }
        else => str.substring(line, 0, least) + mark + " " + str.substring(line, least, str.length(line))
    })
    let old = join(lines, "\n")
    let new = join(changed, "\n")
    let first_line_delta = str.length(changed[0]) - str.length(lines[0])
    let length_delta = str.length(new) - str.length(old)
    let selection = if anchor == focus => (max(start, anchor + first_line_delta), max(start, anchor + first_line_delta))
        // (neither end before the block's start: a selection inside the
        // mark taken off, `//` with its first character selected, ended at -2)
        else if anchor <= focus => (max(start, anchor + first_line_delta), max(start, focus + length_delta)) else => (max(start, anchor + length_delta), max(start, focus + first_line_delta))
    editor_edit(state, start, str.length(old), new, selection, now)
}

// ── lines moved, copied, deleted, joined ─────────────────────────────

// The lines the selection touches: `(first, last, start of first, end of
// last)` (a selection ending at a line's start leaves that line be).
fn selected_line_block(state) = {
    let (first, last, start) = editor_selected_lines(state)
    let lines = state.lines
    let text = join(take(skip(lines, first), last - first + 1), "\n")
    (first, last, start, start + str.length(text), text)
}

/// ⌥↑ / ⌥↓: the selected lines (or the caret's) moved up or down a line,
/// the selection with them. One step of undo.
share fn code_move_lines(state, down, now = 0) = {
    let (first, last, start, end_, block) = selected_line_block(state)
    let lines = state.lines
    let (anchor, focus) = editor_selection(state)
    if !down && first == 0 => return state
    if down && last >= len(lines) - 1 => return state
    if down => {
        let below = lines[last + 1]
        let shift = str.length(below) + 1
        editor_edit(state, start, str.length(block) + shift, below + "\n" + block, (anchor + shift, focus + shift), now)
    } else => {
        let above = lines[first - 1]
        let shift = str.length(above) + 1
        editor_edit(state, start - shift, shift + str.length(block), block + "\n" + above, (anchor - shift, focus - shift), now)
    }
}

/// ⌥⇧↓ / ⌥⇧↑: the selected lines (or the caret's) copied below (the
/// selection on the copy) or above (the selection kept on the upper
/// copy). One step of undo.
share fn code_copy_lines(state, down, now = 0) = {
    let (first, last, start, end_, block) = selected_line_block(state)
    let (anchor, focus) = editor_selection(state)
    let shift = str.length(block) + 1
    if down => editor_edit(state, end_, 0, "\n" + block, (anchor + shift, focus + shift), now)
    else => editor_edit(state, start, 0, block + "\n", (anchor, focus), now)
}

/// ⇧⌘K: the selected lines (or the caret's) deleted, the caret on the
/// line that takes their place at the column it had. One step of undo.
share fn code_delete_lines(state, now = 0) = {
    let (first, last, start, end_, block) = selected_line_block(state)
    let lines = state.lines
    let line_count = len(lines)
    let (anchor_line, anchor_column, focus_line, focus_column) = code_place(state)
    if last < line_count - 1 => {
        let next = lines[last + 1]
        let caret = start + min(focus_column, str.length(next))
        editor_edit(state, start, str.length(block) + 1, "", (caret, caret), now)
    } else if first > 0 => {
        let prev = lines[first - 1]
        let previous_start = start - str.length(prev) - 1
        let caret = previous_start + min(focus_column, str.length(prev))
        editor_edit(state, start - 1, str.length(block) + 1, "", (caret, caret), now)
    } else => editor_edit(state, 0, str.length(block), "", (0, 0), now)
}

/// ⌃J: the caret's line joined with the next (or the selected lines into
/// one): each line break and the next line's indent become one space
/// (none before a closer or after an opener, none for an empty line);
/// the caret where they met. One step of undo.
share fn code_join_lines(state, now = 0) = {
    let (first, last_selected, start, end0, block0) = selected_line_block(state)
    let lines = state.lines
    let last = if last_selected == first => min(first + 1, len(lines) - 1) else => last_selected
    if last == first => return state
    let parts = take(skip(lines, first), last - first + 1)
    let mut out = parts[0]
    let mut caret = 0
    for part in skip(parts, 1) {
        let trimmed = str.trim_start(part)
        let head = str.trim_end(out)
        let glue = if trimmed == "" || head == "" || str.starts_with(trimmed, ")") || str.starts_with(trimmed, "]") || str.starts_with(trimmed, "}") || str.starts_with(trimmed, ",") || str.starts_with(trimmed, ".")
                      || str.ends_with(head, "(") || str.ends_with(head, "[") => "" else => " "
        out = head + glue
        caret = str.length(out)
        out = out + trimmed
    }
    let old_len = str.length(join(parts, "\n"))
    editor_edit(state, start, old_len, out, (start + caret, start + caret), now)
}

// ── scopes (sticky scroll) ───────────────────────────────────────────

/// The scopes of `lines` whose first line stays in view while the view is
/// inside them: `(first line, last line)`, outer before inner. Code: a
/// block opened by `{` on one line and closed lines later (strings and
/// line comments skipped; a signature over several lines starts where
/// its brackets opened). Markdown: a heading, to the next of its level
/// or above.
share fn code_scopes(lines, language = "olang") = if language == "markdown" => markdown_heading_scopes(lines) else => {
    let mut out = []
    let mut stack = []
    let mut line_index = 0
    let line_count = len(lines)
    while line_index < line_count {
        let line = lines[line_index]
        if str.contains(line, "{") || str.contains(line, "}") || str.contains(line, "(") || str.contains(line, ")") || str.contains(line, "[") || str.contains(line, "]") => {
            let characters = str.chars(line)
            let mut position = 0
            let mut quote = ""
            let mut escaped = false
            // where a bracket closed on this line was opened (a signature's first line)
            let mut head = line_index
            while position < len(characters) {
                let character = characters[position]
                if escaped => { escaped = false }
                else if quote != "" => { if character == "\\" => { escaped = true } else if character == quote => { quote = "" } }
                else if character == "\"" || character == "`" => { quote = character }
                else if character == "/" && position + 1 < len(characters) && characters[position + 1] == "/" => { position = len(characters) }
                else if character == "{" => { stack = stack + [("{", head)] }
                else if character == "(" || character == "[" => { stack = stack + [(character, line_index)] }
                else if character == "}" || character == ")" || character == "]" => {
                    if len(stack) > 0 => {
                        let (kind, at) = stack[len(stack) - 1]
                        stack = take(stack, len(stack) - 1)
                        if kind == "{" && line_index - at >= 2 => { out = out + [(at, line_index)] }
                        if kind != "{" && at < head => { head = at }
                    }
                }
                position = position + 1
            }
        }
        line_index = line_index + 1
    }
    col.sort_by(out, (scope) => scope[0] * SCOPE_SORT_LINE_LIMIT + (SCOPE_SORT_LINE_LIMIT - scope[1]))
}

// A markdown file's headings as scopes.
fn markdown_heading_scopes(lines) = {
    let mut heads = []
    let mut fence = false
    for line_index in range(0, len(lines)) {
        let line = lines[line_index]
        if str.starts_with(line, "```") => { fence = !fence }
        else if !fence && str.starts_with(line, "#") => {
            let level = len(filter(take(str.chars(line), 7), (character) => character == "#"))
            if level > 0 && level <= 6 && str.substring(line, level, level + 1) == " " => { heads = heads + [(line_index, level)] }
        }
    }
    let line_count = len(lines)
    let mut out = []
    for head_index in range(0, len(heads)) {
        let (line_index, level) = heads[head_index]
        let mut end_ = line_count - 1
        let mut next_index = head_index + 1
        while next_index < len(heads) && end_ == line_count - 1 {
            if heads[next_index][1] <= level => { end_ = heads[next_index][0] - 1 }
            next_index = next_index + 1
        }
        if end_ - line_index >= 2 => { out = out + [(line_index, end_)] }
    }
    out
}

/// Scopes moved with an edit: lines `first .. first + removed` became
/// `added` lines (a scope wholly after them moves; one around them
/// grows or shrinks; one they swallowed is dropped).
share fn code_scopes_moved(scopes, first, removed, added) = {
    let delta = added - removed
    if delta == 0 => scopes else => filter(map(scopes, (scope) => {
        let (scope_first, scope_last) = scope
        if scope_first >= first + removed => (scope_first + delta, scope_last + delta)
        else if scope_last >= first + removed - 1 && scope_first < first => (scope_first, scope_last + delta)
        else if scope_first < first && scope_last < first => scope
        else => ()
    }), (scope) => scope != () && scope[1] > scope[0])
}

/// The caret at the start of line `line` (counted from 0), scrolled to
/// show it a few lines below the top.
share fn code_goto(state, line, column = 0) = {
    let line_count = len(state.lines)
    let target_line = clamp(line, 0, line_count - 1)
    let at = code_line_start(state, target_line) + clamp(column, 0, str.length(state.lines[target_line]))
    editor_scroll_to(editor_select(state, (at, at)), max(0, target_line - GOTO_LINES_ABOVE))
}

// ── the matching bracket ─────────────────────────────────────────────

let BRACKET_CLOSER_BY_OPENER = #{ "(": ")", "[": "]", "{": "}" }
let BRACKET_OPENER_BY_CLOSER = #{ ")": "(", "]": "[", "}": "{" }
/// How far the matching bracket is looked for, in lines.
let BRACKET_MATCH_REACH_LINES = 3000

/// Decorations for the bracket beside the caret and its match:
/// `[(line, start, end, CODE_BRACKET)]`, or `[]`.
share fn code_brackets(state) = {
    let (anchor, focus) = editor_selection(state)
    let place = editor_place(state)
    if anchor != focus || place == () => [] else => {
        let line_index = place[PLACE_FOCUS_LINE]
        let column = place[PLACE_FOCUS_COLUMN]
        let lines = state.lines
        let line = lines[line_index]
        let after = if column < str.length(line) => str.substring(line, column, column + 1) else => ""
        let before = if column > 0 => str.substring(line, column - 1, column) else => ""
        let at = if map_get(BRACKET_CLOSER_BY_OPENER, after) != () || map_get(BRACKET_OPENER_BY_CLOSER, after) != () => column
                 else if map_get(BRACKET_CLOSER_BY_OPENER, before) != () || map_get(BRACKET_OPENER_BY_CLOSER, before) != () => column - 1 else => -1
        if at < 0 => [] else => {
            let bracket = str.substring(line, at, at + 1)
            let matched = find_matching_bracket(lines, line_index, at, bracket)
            if matched == () => [] else => [(line_index, at, at + 1, CODE_BRACKET), (matched[0], matched[1], matched[1] + 1, CODE_BRACKET)]
        }
    }
}

// The bracket matching `bracket` at (`line_index`, `at`): scanning forward from an
// opener, back from a closer, counting nesting; `()` if none in reach.
fn find_matching_bracket(lines: [String], line_index: Int, at: Int, bracket: String) -> (Int, Int) | () = {
    let forward = map_get(BRACKET_CLOSER_BY_OPENER, bracket) != ()
    let want = if forward => map_get(BRACKET_CLOSER_BY_OPENER, bracket) else => map_get(BRACKET_OPENER_BY_CLOSER, bracket)
    let mut depth = 0
    let mut found = ()
    let mut scan_line = line_index
    let mut first = true
    let stop = if forward => min(len(lines) - 1, line_index + BRACKET_MATCH_REACH_LINES) else => max(0, line_index - BRACKET_MATCH_REACH_LINES)
    let mut going = true
    while going && found == () {
        let characters = str.chars(lines[scan_line])
        let mut position = if first => at else => (if forward => 0 else => len(characters) - 1)
        first = false
        while found == () && position >= 0 && position < len(characters) {
            let character = characters[position]
            if character == bracket => { depth = depth + 1 }
            else if character == want => {
                depth = depth - 1
                if depth == 0 => { found = (scan_line, position) }
            }
            position = if forward => position + 1 else => position - 1
        }
        if found == () => {
            if scan_line == stop => { going = false } else => { scan_line = if forward => scan_line + 1 else => scan_line - 1 }
        }
    }
    found
}

// ── the view ─────────────────────────────────────────────────────────

/// The gutter's width for a text of `line_count` lines: the mark column (16 from
/// the gutter's left edge: a 12-pixel mark 4 in), 12 between it and the
/// widest number, the number, 14 after it.
share fn code_gutter_width(line_count, size = CODE_DEFAULT_TEXT_SIZE) = to_float(str.length(to_string(max(line_count, 99)))) * to_float(size) * GUTTER_DIGIT_WIDTH_RATIO + GUTTER_WIDTH_AROUND_NUMBERS

/// The field: the editor in code mode, monospaced, with the gutter in its
/// left padding. `props`: a textarea's, and `marks` (`(line, glyph,
/// colour token)`, or `(line, canvas operations, ())` for a shape drawn
/// in a 12 × 12 box on the line, or `(line, name, ())` for one of
/// `mark_shapes` (`#{ name: operations }`: a shape many marks draw, its
/// colours resolved once a frame); the pointer resting in the gutter is the
/// field's `on_hover` with `col` -2 and the box), `decorations` (`(line, start, end, look)`), `size`,
/// `numbers` (false hides them), `line_bg` (false: no caret line),
/// `ligatures` (true draws the font's ligatures, `=>` as one arrow; off
/// by default: in code each character is what was typed), `top` (the
/// space above the first line, 6), `gutter_width` (wider than its numbers
/// need: a gutter dragged), `eol` (`(line, text, colour token)`: quiet
/// text after a line's end), `sticky` (`#{ scopes, max }`: each scope's
/// first line pinned while the view is inside it; a press on one is the
/// field's `lens` message with `lens` "sticky" and its `line`), `rulers`
/// (columns), `wrap` (false: lines run on, the text scrolls sideways),
/// `changes` (`(line, kind, colour token)`, `kind` `added`, `modified` or
/// `removed`: the lines' changes against a version kept elsewhere, a
/// repository's index, in a lane between the numbers and the text — a
/// bar down a changed line, a tick at the edge a removal came out of; a
/// press in the lane is the field's `lens` message with `lens` "change"
/// and its `line`).
share fn code_editor(key, state, tag, props = #{}) = {
    let line_count = len(state.lines)
    let size = props.size ?? CODE_DEFAULT_TEXT_SIZE
    let base_gutter_width = if props.numbers == false => GUTTER_WIDTH_WITHOUT_NUMBERS else => code_gutter_width(line_count, size)
    // a gutter dragged wider (or narrower: never below what its numbers need)
    let gutter_width = if props.gutter_width == () => base_gutter_width else => max(base_gutter_width, to_float(props.gutter_width))
    // further selections (⌘D): drawn as the selection is, a caret at each
    let (pieces, focuses) = editor_multi_place(state)
    let more = map(pieces, (piece) => (piece[0], piece[1], piece[2], CODE_SELECTION))
    let gutter = { numbers: props.numbers != false, color: "muted", current: "fg",
                    line_bg: if props.line_bg == false => () else => "code_line",
                    marks: props.marks ?? [], shapes: props.mark_shapes, changes: props.changes }
    let style = map_merge({ pad: (props.top ?? 6, 12, 6, gutter_width), font: "mono", size: size, line_height: 1.45, radius: 0, border_width: 0, bg: "bg",
                             ligatures: props.ligatures == true, focus: { border_width: 0 } }, props.style ?? #{})
    let editor_props = props |> map_remove("marks") |> map_remove("mark_shapes") |> map_remove("changes") |> map_remove("size") |> map_remove("numbers") |> map_remove("line_bg") |> map_remove("ligatures") |> map_remove("top") |> map_remove("gutter_width")
                  |> map_set("gutter", gutter) |> map_set("decorations", more + (props.decorations ?? []))
                  |> map_set("carets", focuses)
                  |> map_set("style", style)
    editor(key, state, tag, editor_props)
}

test "a line of 170,000 characters is lexed in a moment, each word's colour as on a short line (a word was copied with the line before it)" {
    let rules = CODE_LANGUAGE_RULES.olang
    let line = "fn f() = " + join(map(range(0, 20000), (i) => "x" + to_string(i) + ".len()"), " + ")
    let t0 = time.monotonic()
    let (sp, st) = lex_code_line(rules, line, ())
    let ms = time.monotonic() - t0
    assert(ms < 3000.0, "lexed in " + to_string(ms) + " ms")
    assert_eq(sp[0], (0, 2, CODE_KEYWORD))
    assert_eq(sp[1], (3, 4, CODE_FUNCTION))
    assert(contains(sp, (len(str.chars(line)) - 5, len(str.chars(line)) - 2, CODE_FUNCTION)))
}

test "the lexer colours an olang line and carries a string over lines" {
    let rules = CODE_LANGUAGE_RULES.olang
    let (sp, st) = lex_code_line(rules, "fn add(a, b) = str.upper(\"x\") // done", ())
    assert_eq(sp[0], (0, 2, CODE_KEYWORD))
    assert_eq(sp[1], (3, 6, CODE_FUNCTION))
    assert(contains(sp, (15, 18, CODE_NAMESPACE)))
    assert(contains(sp, (19, 24, CODE_FUNCTION)))
    assert(contains(sp, (25, 28, CODE_STRING)))
    assert_eq(sp[len(sp) - 1], (30, 37, CODE_COMMENT))
    assert_eq(st, ())
    let (sp2, st2) = lex_code_line(rules, "let s = \"open", ())
    assert_eq(st2, "\"")
    let (sp3, st3) = lex_code_line(rules, "still\" + 1", st2)
    assert_eq(sp3[0], (0, 6, CODE_STRING))
    assert_eq(st3, ())
}

test "code quoted in a comment is a span of its own, from the lexer and from a server's tokens" {
    let rules = CODE_LANGUAGE_RULES.olang
    let (sp, _s) = lex_code_line(rules, "x // fire `per_client` requests, `open", ())
    assert_eq(sp, [(2, 11, CODE_COMMENT), (11, 21, CODE_COMMENT_CODE), (21, 38, CODE_COMMENT)])
    // a server says the comment whole: the quote is split out of it
    let st = code_tokens(editor_state("// a `b` c", code_mode("olang")), 0, 0, [(0, 0, 10, "comment", [])])
    assert_eq(st.spans[0], [(0, 6, CODE_COMMENT), (6, 7, CODE_COMMENT_CODE), (7, 10, CODE_COMMENT)])
    // a string's backticks are a string's
    let (sp2, _t) = lex_code_line(rules, "let s = \"`a`\"", ())
    assert(!contains(map(sp2, (x) => x[2]), CODE_COMMENT_CODE))
}

test "semantic tokens decode and become a line's spans" {
    let types = ["namespace", "type", "enumMember", "function", "method", "parameter", "variable", "property", "keyword"]
    let mods = ["declaration", "defaultLibrary", "documentation", "readonly"]
    // `fn` (keyword) at 0:0, `add` (function, declaration) at 0:3, `X` (variable, readonly) at 1:4
    let toks = code_decode_tokens([0, 0, 2, 8, 0, 0, 3, 3, 3, 1, 1, 4, 1, 6, 8], types, mods)
    assert_eq(toks[1], (0, 3, 6, "function", ["declaration"]))
    assert_eq(toks[2], (1, 4, 5, "variable", ["readonly"]))
    assert_eq(code_style_of("variable", []), ())
    assert_eq(code_style_of("variable", ["readonly"]), CODE_CONSTANT)
}

test "lines moved, copied, deleted and joined, each one step of undo, the selection with them" {
    let st0 = editor_select(editor_state("a\nbb\nccc", code_mode("olang")), (3, 3))
    // ⌥↑: "bb" over "a", the caret with it
    let up = code_move_lines(st0, false)
    assert_eq(editor_text(up), "bb\na\nccc")
    assert_eq(editor_selection(up), (1, 1))
    assert_eq(len(up.undo), 1)
    assert_eq(editor_text(code_move_lines(up, false)), "bb\na\nccc")
    // ⌥↓
    let down = code_move_lines(st0, true)
    assert_eq(editor_text(down), "a\nccc\nbb")
    assert_eq(editor_selection(down), (7, 7))
    // two lines selected move together
    let two = code_move_lines(editor_select(st0, (0, 4)), true)
    assert_eq(editor_text(two), "ccc\na\nbb")
    // ⌥⇧↓: copied below, the selection on the copy; ⌥⇧↑: kept on the upper
    let cd = code_copy_lines(st0, true)
    assert_eq(editor_text(cd), "a\nbb\nbb\nccc")
    assert_eq(editor_selection(cd), (6, 6))
    let cu = code_copy_lines(st0, false)
    assert_eq(editor_text(cu), "a\nbb\nbb\nccc")
    assert_eq(editor_selection(cu), (3, 3))
    // ⇧⌘K: the line gone, the caret on the next at its column
    let del = code_delete_lines(st0)
    assert_eq(editor_text(del), "a\nccc")
    assert_eq(editor_selection(del), (3, 3))
    assert_eq(editor_text(code_delete_lines(editor_select(st0, (8, 8)))), "a\nbb")
    // ⌃J: joined with one space, the next line's indent gone; none before a closer
    let j0 = editor_select(editor_state("let x = f(\n    1,\n    2\n)", code_mode("olang")), (0, 0))
    let j1 = code_join_lines(j0)
    assert_eq(editor_text(j1), "let x = f(1,\n    2\n)")
    let j2 = code_join_lines(editor_select(j0, (0, str.length(editor_text(j0)))))
    assert_eq(editor_text(j2), "let x = f(1, 2)")
    // undone in one step
    assert_eq(editor_text(editor_undo(j2)), editor_text(j0))
}

test "scopes for sticky scroll: blocks over lines, a signature from where its brackets opened, headings in markdown; moved with an edit" {
    let src = ["fn outer(", "    a,", "    b", ") = {", "    let s = \"{ not a block\" // nor { this", "    for x in xs {", "        x", "        y", "    }", "    a", "}"]
    assert_eq(code_scopes(src), [(0, 10), (5, 8)])
    let md = ["# Title", "intro", "## One", "a", "b", "c", "## Two", "d", "e", "f"]
    assert_eq(code_scopes(md, "markdown"), [(0, 9), (2, 5), (6, 9)])
    // two lines put in at line 6: the inner scope moves, the outer grows
    assert_eq(code_scopes_moved([(0, 10), (5, 8)], 6, 0, 2), [(0, 12), (5, 10)])
    assert_eq(code_scopes_moved([(0, 10), (5, 8)], 1, 0, 1), [(0, 11), (6, 9)])
}
