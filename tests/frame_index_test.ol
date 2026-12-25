//! What a frame's placements say, read by the engine (`gui.flat_index`)
//! as render_runtime_frame's own loop reads it: the same index, keys shown, regions
//! that follow or ask where they are scrolled, and placements that ask
//! for more — over every example's frame and frames made to hold each case.
use lib.layout { layout, layout_ctx }
use lib.theme { theme }
use lib.view { windows_of, children_of, role_of }
use examples.counter.app as counter_app { PROGRAM as COUNTER }
use examples.form.app as form_app { PROGRAM as FORM }
use examples.gallery.app as gallery_app { PROGRAM as GALLERY }
use examples.table.app as table_app { PROGRAM as TABLE }
use examples.workspace.app as workspace_app { PROGRAM as WORKSPACE }

// Where a placement's height is in its `abs` box (x, y, width, height).
let BOX_HEIGHT = 3

fn program_content(program) = {
    let (app_model, _effects) = (program.init)([])
    children_of(windows_of((program.view)(app_model))[0])[0]
}

fn node_prop(view_node, name) = if view_node == () => () else => map_get(view_node.props, name)

// render_runtime_frame's loop as it reads every placement (lib/engine.ol)
fn index_in_olang(nodes, window_key) = {
    let mut index = #{}
    let mut present_keys = map_set(#{}, window_key, true)
    let mut follow_regions = #{}
    let mut follow_content = #{}
    let mut scroll_regions = #{}
    let mut scroll_content = #{}
    let mut follow_count = 0
    let mut scroll_count = 0
    let mut key_count = 0
    let mut rare = []
    for placement in nodes {
        let global_key = placement.gkey
        if !map_has_key(index, global_key) => { key_count = key_count + 1 }
        index = map_set(index, global_key, placement)
        present_keys = map_set(present_keys, global_key, true)
        let view_node = placement.node
        let view_key = view_node.key
        if view_key != () && view_key != global_key => { present_keys = map_set(present_keys, if typeof(view_key) == "String" => view_key else => show(view_key), true) }
        let props = view_node.props
        if follow_count > 0 && map_has_key(follow_regions, placement.parent) && !map_has_key(follow_content, placement.parent) => { follow_content = map_set(follow_content, placement.parent, placement.abs[BOX_HEIGHT]) }
        if props.follow == true && role_of(view_node) == "region" => {
            follow_regions = map_set(follow_regions, global_key, placement.abs[BOX_HEIGHT])
            follow_count = follow_count + 1
        }
        if scroll_count > 0 && map_has_key(scroll_regions, placement.parent) && !map_has_key(scroll_content, placement.parent) => { scroll_content = map_set(scroll_content, placement.parent, placement.abs[BOX_HEIGHT]) }
        if placement.list != () || placement.range != () || placement.reveal_to != () || placement.follow_to != () || placement.op.scroll == true
            || (props != () && (props.on_drop != () || props.on_files != () || props.on_size != () || props.on_scroll != () || props.drop_slot != ())) => {
            let scroller_key = view_node.key
            if scroller_key != () && placement.op.scroll == true && node_prop(view_node, "on_scroll") != () && show(scroller_key) == show(global_key) => {
                scroll_regions = map_set(scroll_regions, global_key, (view_node, placement.abs[BOX_HEIGHT], placement.op.content))
                scroll_count = scroll_count + 1
            }
            rare = rare + [placement]
        }
    }
    { index: index, present: present_keys, nkeys: key_count, fregions: follow_regions, fcontent: follow_content,
       sregions: scroll_regions, scontent: scroll_content, rare: rare }
}

fn assert_indexes_alike(nodes) = {
    let engine_index = gui.flat_index(nodes, "win")
    let olang_index = index_in_olang(nodes, "win")
    for key in map_keys(olang_index) { assert_eq(map_get(engine_index, key), map_get(olang_index, key)) }
    assert_eq(map_keys(engine_index), map_keys(olang_index))
}

// A placement: its gkey, parent, height, view node, and fields of its own.
fn new_placement(global_key, parent, height, view_node, own_fields) = #{ "gkey": global_key, "parent": parent, "abs": (0.0, 0.0, 10.0, height), "node": view_node, "op": own_fields.op ?? #{}, ...map_remove(own_fields, "op") }

test "the engine reads a frame's placements as render_runtime_frame's loop does" {
    if gui.platform().flat_index == true => {
        for program in [COUNTER, FORM, GALLERY, TABLE, WORKSPACE] {
            let frame = layout(program_content(program), 900.0, 700.0, layout_ctx(theme()))
            assert_indexes_alike(frame.nodes)
        }
        let new_node = (role, key, props) => { role: role, key: key, props: props, children: [] }
        let follow = new_node("region", "log", { follow: true })
        let scroller = new_node("region", "sc", { on_scroll: "s" })
        let made = [
            new_placement("root", (), 100.0, new_node("group", "root", #{}), #{}),
            new_placement("log", "root", 50.0, follow, { op: { scroll: true } }),
            new_placement("log-body", "log", 400.0, new_node("group", (), #{}), #{}),
            new_placement("log-next", "log", 20.0, new_node("group", (), #{}), #{}),
            new_placement("sc", "root", 60.0, scroller, { op: { scroll: true, content: (10.0, 900.0) } }),
            new_placement("sc-body", "sc", 800.0, new_node("group", (), #{}), #{}),
            new_placement("dup", "root", 1.0, new_node("text", 7, #{}), #{}),
            new_placement("dup", "root", 2.0, new_node("text", "other", { on_size: "z" }), #{}),
            new_placement("row", "root", 3.0, new_node("group", "row", { drop_slot: 1 }), { list: new_node("list", "l", #{}), range: (0, 3) }),
            new_placement("rev", "root", 4.0, new_node("group", (), ()), { reveal_to: 30.0, follow_to: 2.0 }),
        ]
        assert_indexes_alike(made)
        let engine_index = gui.flat_index(made, "win")
        assert_eq(engine_index.fregions, { log: 50.0 })
        assert_eq(engine_index.fcontent, { log: 400.0 })
        assert_eq(map_keys(engine_index.sregions), ["sc"])
        assert_eq(engine_index.scontent, { sc: 800.0 })
        assert_eq(engine_index.nkeys, 9)
        assert_eq(map_keys(engine_index.present), ["win", "root", "log", "log-body", "log-next", "sc", "sc-body", "dup", "7", "other", "row", "rev"])
        assert_eq(map(engine_index.rare, (p) => p.gkey), ["log", "sc", "dup", "row", "rev"])
        assert_indexes_alike([])
    }
}
