//! `made_with`: olang's signature, the mark and "Made with olang", a link
//! the runtime follows itself (the program is not asked).
use lib.view { window, column, text }
use lib.kit { made_with }
use lib.test { drive, click, model, performed, find }

let APP = {
    name: "Signed",
    init: (args) => ({ heard: [] }, []),
    update: (state, message) => (map_set(state, "heard", state.heard + [show(message.tag)]), []),
    view: (state) => window("main", { title: "Signed", size: (300, 120) },
        column({ key: "c", pad: 16 }, [text("t", "An app"), made_with()]))
}

test "the signature says its words, and is a link" {
    let session = drive(APP)
    assert(find(session, "made_with:t") != ())
    assert(find(session, "made_with:o") != ())
    assert_eq(find(session, "made_with").node.props.a11y_role, "link")
}

test "a press opens olang.dev; the program hears nothing of it" {
    let session = click(drive(APP), "made_with")
    assert(any(performed(session), (effect) => effect.fx == "open_url" && effect.url == "https://olang.dev"))
    assert(!contains(model(session).heard, "loom.open_url"))
}
