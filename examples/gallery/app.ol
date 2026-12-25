//! gallery — the layered components: a select, a menu, a dialog, a
//! popover, and toasts; and the kit's slider.
use lib.view { window, column, row, heading, text, button, select, menu, dialog, popover, toast }
use lib.kit { kit_slider, kit_slider_value, kit_value }
use lib.effects { after }

share let THEMES = ["Light", "Dark", "Match the system"]

// The slider's range and step, shared by its view and its update.
share let VOLUME = { min: 0, max: 100, step: 5, name: "Volume", width: 150 }

share fn init(args) = ({ theme: 0, menu: false, confirm: false, info: false, toast: (), deleted: false, renamed: 0, volume: 40 }, [])

fn say(m, text_) = (map_set(m, "toast", text_), [after(3000, "clear_toast")])

share fn update(m, msg) = match msg.tag {
    "theme" => say(map_set(m, "theme", msg.arg), "Theme: " + THEMES[msg.arg] + "."),
    "open_menu" => (map_set(m, "menu", true), []),
    "close_menu" => (map_set(m, "menu", false), []),
    "rename" => say(map_set(m, "renamed", m.renamed + 1), "Renamed."),
    "duplicate" => say(m, "Duplicated."),
    "ask_delete" => (map_set(m, "confirm", true), []),
    "cancel_delete" => (map_set(m, "confirm", false), []),
    "delete" => say(#{ ...m, "confirm": false, "deleted": true }, "Deleted."),
    "info" => (map_set(m, "info", !m.info), []),
    "close_info" => (map_set(m, "info", false), []),
    "clear_toast" => (map_set(m, "toast", ()), []),
    "volume" => {
        let v = kit_slider_value(msg, m.volume, VOLUME)
        (if v == () => m else => map_set(m, "volume", v), [])
    },
    _ => (m, [])
}

share fn view(m) = window("main", { title: "Gallery", size: (560, 380), min: (420, 300) },
    column({ pad: 24, gap: 12 }, [
        heading(1, "Gallery"),
        row({ gap: 12, align: "center" }, [
            text((), "Theme", { muted: true, width: 60 }),
            select("theme", THEMES, m.theme, "theme", { name: "Theme", width: 200 })
        ]),
        row({ gap: 12, align: "center" }, [
            text((), "Volume", { muted: true, width: 60 }),
            kit_slider("volume", m.volume, "volume", VOLUME),
            kit_value("volume_value", to_string(m.volume), { width: 28, decorative: true })
        ]),
        row({ gap: 8 }, [
            button("actions", "Actions", "open_menu"),
            button("info_button", "About this", "info")
        ]),
        text("state", if m.deleted => "The document was deleted." else => "Renamed " + to_string(m.renamed) + " times.", { muted: true }),
        if m.menu => menu("actions_menu", "actions", [
            { label: "Rename", msg: "rename" },
            { label: "Duplicate", msg: "duplicate" },
            "separator",
            { label: "Delete…", msg: "ask_delete" }
        ], "close_menu") else => (),
        if m.info => popover("info", "info_button",
            text("info_text", "Layers are lifted out of the page: wherever they sit in the view, they draw over it.", { wrap: true }),
            { on_close: "close_info", width: 280, name: "About" }) else => (),
        if m.confirm => dialog("confirm", "Delete the document?",
            text("confirm_text", "This cannot be undone.", { muted: true }),
            [button("cancel", "Cancel", "cancel_delete"), button("do_delete", "Delete", "delete", { primary: true })],
            { on_close: "cancel_delete" }) else => (),
        if m.toast != () => toast("toast", m.toast) else => ()
    ]))

share let PROGRAM = { name: "Gallery", module: "examples.gallery.app", rtl: true, faces: ["window", "terminal"], init: init, update: update, view: view,
                       handles: ["theme", "open_menu", "close_menu", "rename", "duplicate", "ask_delete", "cancel_delete", "delete", "info", "close_info", "clear_toast", "volume"] }
