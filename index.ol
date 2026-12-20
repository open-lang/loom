//! Loom — a desktop UI framework for olang (SPEC.md).
//!
//! A program is a map of pure functions and tables: `init(args) →
//! (model, effects)`, `update(model, msg) → (model, effects)`, `view(model)
//! → [window]`, an optional `subscriptions(model) → [sub]`, and a command
//! table. The runtime performs the effects (data), answers with
//! messages, opens and closes windows as the view lists them, lays the
//! view out (in olang), and hands the engine (`gui`) positioned nodes to
//! draw, edit, and speak to the platform.
//!
//!     use loom { run, window, column, text, button, command }
//!
//!     fn view(m) = window("main", #{ "title": "Counter", "size": (320, 200) },
//!         column(#{ "pad": 24, "gap": 12 }, [
//!             text("count", "Count: " + to_string(m)),
//!             button("inc", "Add one", "inc", #{ "primary": true })]))
//!     run(#{ "init": (a) => (0, []), "update": (m, msg) => (m + 1, []), "view": view })
//!
//! The names, by what you are doing:
//!
//!   running     run, run_capture (a host reading a program `run` is
//!               handed), arms, program_of; frame_times_on, frame_times (the
//!               real loop's turns timed, for a program that draws its own);
//!               loop_peek_ask, loop_peek_take (the loop's own state handed
//!               over once, for a program measuring its memory)
//!   the view    window, row, column, stack, spacer, separator, text,
//!               heading, button, input, textarea, checkbox, list_view,
//!               table_view, select, dialog, popover, menu, toast, tabs,
//!               segmented, tab_bar, icon (lib/icons.ol: icon_ops, icon_for_file),
//!               split, log_view, tree_view, tree_rows, canvas, image, scroll, memo; reading one: role_of, key_of, prop, walk,
//!               find_key
//!   messages    msg, message_of, message_text
//!   effects     cmd, after, read_file, write_file, http, task, open_file,
//!               save_file, pick_folder, alert, clipboard_write,
//!               clipboard_read, clipboard_image, image_info, open_url,
//!               open_path, reveal, focus, window_place, scroll_end, scroll_to, announce,
//!               show_actions, show_context, window_op, window_tab, quit, cancel, send, write_stream;
//!               subscriptions every, watch_file, watch_tree (a folder's
//!               whole tree: watch_tree_ok asks olang), stream (a child kept,
//!               its input open, its output framed), pty_stream (a child on
//!               a pseudo-terminal: resize_stream; pty_ok asks the engine)
//!   a terminal  terminal_view (a vt screen on a canvas that takes the keys as
//!               they are), terminal_colors, terminal_cell_metrics, terminal_grid_size, terminal_cell_at,
//!               terminal_key_bytes, terminal_paste_bytes, terminal_mouse_report, new_terminal_selection, terminal_selection_with_end,
//!               terminal_selection_range, terminal_selection_text, terminal_links_in_text, terminal_link_at
//!               (lib/vterm.ol)
//!   an editor   editor_state, editor, editor_popover, editor_update,
//!               editor_query, editor_suggest, editor_text, editor_selection,
//!               editor_edit, editor_set_text, editor_undo, editor_redo; its
//!               markdown mode: MARKDOWN, markdown_line_spans, toggle_markdown_bold, toggle_markdown_italic,
//!               toggle_markdown_code, insert_markdown_link, toggle_markdown_bullets, toggle_markdown_numbers, toggle_markdown_task,
//!               toggle_markdown_task_at_line (a preview's checkbox)
//!   code        code_mode, code_lang_of, code_editor (the gutter, marks,
//!               decorations), code_tokens, code_decode_tokens,
//!               code_brackets, code_enter, code_indent,
//!               code_toggle_comment, code_goto, CODE_STYLES and the looks
//!   a palette   palette_state, palette_rank, palette_commands,
//!               palette_update, palette_view, palette_tags,
//!               palette_key_commands
//!   panels      panels_state, panel_open, panel_close, panel_toggle,
//!               panel_close_front, panel_set_mode, panels_tick,
//!               panels_moving, panels_saved, panels_restored, panels_view,
//!               panels_resized
//!   values      value_tree, sparkline_ops, chart_ops, columns_resized
//!               (lib/inspect.ol); code_editor's `lenses`
//!   profiling   time_chart_ops, spark_area_ops, chart_bin_at and the numbers
//!               (format_count, format_milliseconds, format_bytes, format_duration_seconds, format_seconds_ago, nice_max,
//!               clock_of, …: lib/charts.ol); flame_tree, flame_layout,
//!               flame_ops, flame_overlay_ops, flame_match, flame_frame (a
//!               CPU profile's flame graph: lib/flame.ol); a profiler page's
//!               pieces profiler_card, profiler_tile, profiler_time_chart, profiler_status_pill, … and a
//!               Shuttle server's page server_prof_* over its history
//!               server_ingest, server_*_bins (lib/profiler.ol,
//!               lib/server_profile.ol)
//!   comparing   diff_lines, diff_chars, diff_fold, diff_marked, diff_view
//!               (two texts), png_size, image_fit, image_compare,
//!               image_compare_ops, image_compare_height, image_swipe_at
//!               (two pictures) —
//!               lib/compare.ol
//!   a canvas    viewport, viewport_canvas_x, viewport_canvas_y, viewport_plane_x, viewport_plane_y, viewport_visible_plane,
//!               viewport_panned, viewport_zoomed, viewport_after_wheel, viewport_after_pinch, viewport_push_operation, canvas_follow
//!   commands    command, chord_of, menu_spec, check_commands
//!   layout      layout, measure, layout_ctx, distribute
//!   theme       theme, LIGHT; olang's signature themes (lib/themes.ol):
//!               signature_theme, signature_themes, THEME_ORDER
//!
//! Testing lives in `loom.test` (test.ol): drive, settle, advance, press,
//! type_text, click, resize, find, model, windows, focused, text_of,
//! pixels, a11y, refused, performed, quit_code, scroll_by, rows_shown,
//! stream_line, stream_end, stream_writes, stream_running (a child played),
//! file_changed (a watched file changed), tree_changed, tree_ready and
//! tree_watch_failed (a watched folder's tree),
//! click_at, tree_text, tree_snapshot, gui_window, set_context,
//! animation_of; a canvas: wheel_at,
//! pinch_at, pointer_at; drag and drop:
//! drag_hold, drag_more, release, place_window, act, actions_of; context
//! menus: right_click, context_items, context_shown, choose, dismiss_context;
//! announced.
//!
//! Drag and drop (lib/dnd.ol): a node with `drag: #{ kind, data, label }`
//! can be dragged; one with `on_drop` (and `accepts: [kind]`) takes the
//! drop — on a list, between two rows (`index`). Any node may carry
//! `actions: [#{ label, msg }]` (its assistive actions, and its action
//! menu: Shift-F10 or a right click) and a `description`.

share use lib.run { run, run_capture, frame_times_on, frame_times, loop_peek_ask, loop_peek_take }
share use lib.inspector { window_engine, window_pointer }
share use lib.perform { performer }
share use lib.engine { arms, program_of }
share use lib.view { scope_view, unscope, GUEST_REFUSED, window, row, column, stack, spacer, separator, text, heading, button, input, textarea, checkbox, toggle, list_view, table_view, select, dialog, popover, menu, toast, tabs, segmented, tab_bar, split, log_view, tree_view, tree_rows, canvas, image, scroll, memo,
    role_of, key_of, prop, prop_or, walk, find_key }
share use lib.kit { KIT, KIT_ALERT, kit_motion_ms, kit_label, kit_value, kit_meta, made_with, kit_chord_text, is_shortcut_chord, kit_keycap, kit_keycaps, kit_button, kit_link, kit_hover_card, kit_icon_button, kit_switch, kit_checkbox, kit_stepper,
    kit_select, kit_segmented, kit_field, kit_search_field, kit_shortcut_recorder, kit_setting_row, kit_rule, kit_list_row, kit_section_rail, kit_sheet, kit_sheet_head, kit_disclosure, kit_empty, kit_meter,
    kit_tip, hint_state, hint_over, hint_focus, hint_rested, hint_now, kit_titlebar, kit_status_bar, kit_status_item, kit_status_text, kit_glyph_count, kit_tabs, kit_tab_width, kit_tabs_first_shown, kit_panel_head, kit_keycap_text, kit_palette,
    kit_pick_row, kit_pick_list, kit_card, kit_group, kit_stat, kit_state_label, kit_tag, kit_search_option, kit_slider, kit_slider_value }
share use lib.icons { icon, icon_ops, icon_for_file, ICON_NAMES }
share use lib.message { msg, message_of, message_text }
share use lib.effects { cmd, after, read_file, write_file, http, task, open_file, save_file, pick_folder, alert, clipboard_write, clipboard_read, clipboard_image, image_info, open_url, open_path, reveal, focus, window_place, scroll_end, scroll_to, announce, show_actions, show_context, window_op, window_tab, quit, cancel, send, commands_set, every, watch_file, watch_tree, watch_tree_ok, stream, write_stream, pty_stream, resize_stream, pty_ok }
share use lib.vterm { terminal_colors, terminal_cell_metrics, terminal_grid_size, terminal_cell_at, terminal_key_bytes, terminal_paste_bytes, terminal_mouse_report, new_terminal_selection, terminal_selection_with_end, terminal_selection_range, terminal_selection_text, terminal_links_in_text, terminal_link_at, terminal_view }
share use lib.dnd { DRAG_SLOP }
share use lib.editor { editor_state, editor, editor_popover, editor_update, editor_query, editor_suggest, editor_suggesting, editor_text, editor_selection,
    editor_edit, editor_set_text, editor_undo, editor_redo, editor_can_undo, editor_can_redo, editor_caret_line, editor_selected_lines,
    editor_top, editor_scroll_to, editor_select, editor_place, editor_edits, editor_last_lines, editor_fits, editor_took_whole, editor_multi, editor_multi_place, editor_single, editor_select_next }
share use lib.markdown { MARKDOWN, markdown_line_spans, markdown_list_item, toggle_markdown_bold, toggle_markdown_italic, toggle_markdown_code, insert_markdown_link, toggle_markdown_bullets, toggle_markdown_numbers, toggle_markdown_task, toggle_markdown_task_at_line,
    markdown_preview, markdown_preview_editor_state, markdown_preview_link_at, markdown_heading_anchor, markdown_inline_marks, MARKDOWN_PREVIEW_STYLES, markdown_prose_view, markdown_inline_text_spans }
share use lib.code { code_mode, code_lang_of, code_editor, code_tokens, code_lex_lines, code_decode_tokens, code_style_of, code_brackets, code_enter, code_indent,
    code_toggle_comment, code_goto, code_place, code_line_start, code_gutter_width, CODE_STYLES, CODE_KEYWORD, CODE_FUNCTION, CODE_TYPE, CODE_STRING,
    CODE_NUMBER, CODE_COMMENT, CODE_NAMESPACE, CODE_PROPERTY, CODE_OPERATOR, CODE_CONSTANT, CODE_BRACKET, CODE_HIGHLIGHT, CODE_FIND, CODE_FIND_CURRENT,
    CODE_ERROR, CODE_WARNING, CODE_INFO, CODE_SELECTION, CODE_UNNECESSARY, CODE_PAIRS, code_move_lines, code_copy_lines, code_delete_lines, code_join_lines, code_scopes, code_scopes_moved }
share use lib.palette { palette_state, palette_mode, palette_query, palette_fuzzy, palette_rank, palette_chord_text, palette_commands, palette_tags,
    palette_key_commands, palette_update, palette_view, palette_first_shown_row, palette_rows_in }
share use lib.panels { panels_state, panel_is_open, panel_open, panel_close, panel_toggle, panel_close_front, panel_set_mode, panel_mode, panel_resize,
    panels_moving, panels_tick, panels_saved, panels_restored, panels_view, panels_resized, panel_resized_name, PANEL_SLIDE_MS }
share use lib.canvas { viewport, viewport_canvas_x, viewport_canvas_y, viewport_plane_x, viewport_plane_y, viewport_visible_plane, viewport_panned, viewport_zoomed, viewport_after_wheel, viewport_after_pinch, viewport_push_operation, canvas_follow }
share use lib.commands { command, command_label, chord_of, menu_spec, check_commands }
share use lib.layout { layout, measure, layout_ctx, distribute }
share use lib.theme { theme, LIGHT }
share use lib.themes { signature_theme, signature_themes, THEME_ORDER }
share use lib.paint { paint_view, view_boxes, boxes_text }
share use lib.inspect { value_tree, sparkline_ops, chart_ops, columns_resized }
share use lib.charts { time_chart_ops, time_chart_base_ops, time_chart_cross_ops, time_chart_top, spark_area_ops, chart_bin_at, TIME_CHART_LEFT_MARGIN, TIME_CHART_RIGHT_MARGIN, TIME_CHART_TOP_MARGIN, TIME_CHART_BOTTOM_MARGIN, num_of, fixed, format_count, format_milliseconds, format_milliseconds_axis_label, format_bytes, format_kilobytes_as_megabytes,
    format_duration_seconds, format_percent_of_whole, format_seconds_ago, nice_max, nice_range, iso_secs, clock_of, clip, local_tz }
share use lib.flame { flame_tree, flame_layout, flame_rows, flame_match, flame_ops, flame_overlay_ops, flame_frame, flame_tier_name, flame_tier_color, FLAME_ROW_HEIGHT }
share use lib.server_profile { new_server_history, server_ingest, server_request_bins, server_route_bins, server_route_trends, server_samples_in, server_slowest,
    server_point_bins, server_window_stats, server_percentile, server_cpu_seconds }
share use lib.profiler { profiler_card, profiler_tile, profiler_legend, profiler_time_chart, profiler_layered_time_chart, profiler_time_axis_labels, profiler_fraction_bar, profiler_link_row, profiler_fact_lines, profiler_status_pill, profiler_muted_line, profiler_ghost_button,
    profiler_sort_column_head, PROFILER_MESSAGE_TAGS, new_server_profiler, rebuild_server_profiler_cache, server_profiler_summary_text, server_profiler_poll_interval_ms, is_next_server_poll_deep, is_server_profiler_poll_due, server_profiler_with_poll_answer,
    step_server_profiler, server_profiler_sidebar_status, server_profiler_page_view, server_profiler_section_view, server_profiler_head_view }
share use lib.compare { diff_lines, diff_chars, diff_fold, diff_marked, diff_view, png_size, image_fit, image_compare, image_compare_ops, image_compare_height, image_swipe_at }

/// The version of this package.
share let VERSION = "0.4.0"
