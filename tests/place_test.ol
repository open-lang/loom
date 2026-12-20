//! `window_place`: a program asks where its window is on the screen (to
//! open another beside it) and hears its content's top left and size.
use lib.view { window, column, button }
use lib.effects { window_place }
use lib.test { drive, click, model, settle }

let APP = {
    name: "Place",
    init: (args) => ({ place: "unasked" }, []),
    update: (state, message) => match message.tag {
        "ask" => (state, [window_place("placed")]),
        "placed" => (map_set(state, "place", message.arg), []),
        _ => (state, [])
    },
    view: (state) => window("main", { title: "Place", size: (300, 200) },
        column({ key: "c" }, [button("ask", "Where?", "ask")]))
}

test "a window's place comes back as a message: its top left and its size" {
    let session = settle(click(drive(APP), "ask"))
    let placed = model(session).place
    // headless, a window stands at the screen's top left
    assert_eq(placed, (0.0, 0.0, 300.0, 200.0))
}
