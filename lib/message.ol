//! message — what `update` receives (the shape Heddle's messages have, so the terminal face carries them unchanged).
//!
//! A message is an object with a fixed set of fields, so a program reads
//! `msg.tag` and `msg.arg` with a dot and never meets a missing field:
//!
//!   tag     the name `update` matches on (a key's action, an effect's tag)
//!   arg     the argument: `1` from `"move:1"`, an index, an edit
//!   result  an effect's answer on success, `()` otherwise
//!   error   an effect's failure as text, `()` on success
//!   key     the node key a message came from (a list, an input), or `()`
//!   source  "key", "mouse", "effect", "timer", "sub", "runtime", or "app"
//!
//! Messages cross the runtime as data: `message_of` accepts the spelling
//! a key table uses (`"move:1"`), a map, or an object, and answers the
//! one shape.

// What parts a spec's tag from its argument: `"move:1"`.
let TAG_ARG_SEPARATOR = ":"
// The fields a spec may carry besides its tag and its argument.
let OPTIONAL_MESSAGE_FIELDS = ["result", "error", "key", "source"]

fn message_arg_from_text(argument_text) = {
    match str.parse_int(argument_text) {
        Ok(number) => number,
        Err(error) => if argument_text == "true" => true else if argument_text == "false" => false else => argument_text
    }
}

/// A message with `tag` and `arg` (default `()`).
share fn msg(tag, arg = ()) = { tag: tag, arg: arg, result: (), error: (), key: (), source: "app" }

/// The message a spec names: `"tag"` or `"tag:arg"` (an integer `arg`
/// reads as an Int), a map or object with at least a `tag`, or `()`.
share fn message_of(spec) = {
    if spec == () => return ()
    let spec_type = typeof(spec)
    if spec_type == "String" => {
        let colon_at = str.index_of(spec, TAG_ARG_SEPARATOR)
        if colon_at == () => msg(spec) else => msg(str.substring(spec, 0, colon_at), message_arg_from_text(str.substring(spec, colon_at + 1, str.length(spec))))
    } else if spec_type == "Map" || spec_type == "Object" || spec_type == "JsonObject" => {
        let base = msg(spec.tag, spec.arg)
        let mut message = base
        for field in OPTIONAL_MESSAGE_FIELDS {
            let value = map_get(spec, field)
            if value != () => { message = map_set(message, field, value) }
        }
        message
    } else => msg(to_string(spec))
}

/// `message` with field `field` set to `value`.
share fn with_field(message, field, value) = map_set(message, field, value)

/// A message's canonical text, `"tag"` or `"tag:arg"`: the action's name
/// in the palette, the help, a remap, and a recording.
share fn message_text(message) = {
    if message == () => return ""
    let tag = message.tag
    let arg = message.arg
    if arg == () => show(tag) else => show(tag) + TAG_ARG_SEPARATOR + show(arg)
}

/// The tag of a message spec, whatever its spelling.
share fn tag_of(spec) = {
    let message = message_of(spec)
    message.tag
}

/// Raise a runtime error with `error_text` as its message (olang's `raise`;
/// `attempt` answers `Err(error_text)`). The name stays: every caller says
/// `refuse`.
share fn refuse(error_text) = raise(error_text)
