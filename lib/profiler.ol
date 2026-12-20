//! profiler — a profiler page's pieces, shared by every Loom program that
//! watches a running thing, and the whole page for a Shuttle server's `/profile.json`.
//!
//! The pieces: `profiler_card` (a titled card), `profiler_tile` (a number with
//! its sparkline, leading to its tab), `profiler_legend`, `profiler_time_chart` (a
//! time chart whose crosshair every chart on the page shares),
//! `profiler_time_axis_labels`, `profiler_fraction_bar` (a bar inline in a table), `profiler_link_row`,
//! `profiler_fact_lines`, `profiler_status_pill` (live, paused, stale with how long),
//! `profiler_muted_line`, `profiler_ghost_button`, `profiler_sort_column_head` (a sortable
//! column's head).
//!
//! The server's page: its state (`new_server_profiler`), the pure steps its
//! controls send (`step_server_profiler`: pause, the poll's pace, the range,
//! a tab, the crosshair, a route chosen, the sort, the filters, the mark —
//! "what happened since"), a poll answered (`server_profiler_with_poll_answer`: the history
//! a document longer, the deep read's sections kept, back-off while the
//! server is away), when to poll (`is_server_profiler_poll_due`, `server_profiler_poll_interval_ms`,
//! `is_next_server_poll_deep`), the summary to copy, and the page
//! (`server_profiler_page_view`). The program owns the fetch (its own headers,
//! its own task) and the window. Tags: `prof.*` (`PROFILER_MESSAGE_TAGS`).
use lib.view { row, column, stack, spacer, text, input, button, select, tabs, scroll, canvas, separator, memo, prop }
use lib.message { msg }
use lib.charts { time_chart_ops, time_chart_base_ops, time_chart_cross_ops, time_chart_top, spark_area_ops, chart_bin_at, format_count, format_milliseconds, format_milliseconds_axis_label, format_bytes, format_duration_seconds, format_kilobytes_as_megabytes, num_of, fixed, clip, format_seconds_ago,
                 iso_secs, nice_max, nice_range, clock_of, local_tz }
use lib.server_profile { new_server_history, server_ingest, server_request_bins, server_route_bins, server_route_trends, server_point_bins, server_window_stats,
                         server_percentile, server_samples_in, server_slowest }
use lib.debug { is_map_or_record }

let SERVER_PROFILER_POLL_INTERVALS_MS = [500, 1000, 2000, 5000]
let SERVER_PROFILER_POLL_INTERVAL_LABELS = ["0.5 s", "1 s", "2 s", "5 s"]
let SERVER_PROFILER_RANGES_SECONDS = [60, 300, 900, 3600]
let SERVER_PROFILER_RANGE_LABELS = ["1 min", "5 min", "15 min", "60 min"]
let SERVER_PROFILER_TAB_LABELS = ["Overview", "Requests", "Logs", "Process", "Storage", "Checks"]
let SERVER_PROFILER_REQUEST_KINDS = ["all", "rpc", "page", "job", "op", "client"]
let SERVER_PROFILER_LOG_LEVELS = ["all", "error", "warn", "info", "debug"]
let SERVER_PROFILER_CHART_BINS = 60
let SERVER_PROFILER_POLLS_PER_DEEP_READ = 10
let SERVER_PROFILER_BACKGROUND_POLL_MS = 5000
// How many of the range's requests the cache keeps for "Requests as they happen".
let SERVER_PROFILER_RECENT_KEPT = 200
// How many rows the slowest lists and the summary show.
let SERVER_PROFILER_SLOWEST_SHOWN = 8
// A history point is a tuple: its second, then what was measured then.
let HISTORY_POINT_SECONDS = 0
let MEMORY_POINT_RESIDENT_MB = 1
let MEMORY_POINT_VALUES_MB = 3
let CPU_POINT_PERCENT = 1
// After a failed poll the wait grows with the failures in a row, in
// steps of this, up to the cap.
let POLL_BACKOFF_STEP_MS = 1000
let POLL_BACKOFF_CAP_MS = 30000
// A mark's row is `(count, errors)` (`route_counts_at_mark`).
let MARK_ROW_COUNT = 0
let MARK_ROW_ERRORS = 1
// A request, or a route's p95, slower than this is shown as slow.
let SLOW_REQUEST_MS = 500.0
// A request in flight longer than this is a warning.
let LONG_WAIT_MS = 5000.0


/// A server's profiler that has just opened: `server` its address (a
/// change of server is a new profiler).
share fn new_server_profiler(server) = { hist: new_server_history(), doc: (), deep: #{}, polls: 0, fails: 0, err: (), ok_ms: (), busy: false, next_ms: 0,
                 every: 1, paused: false, range: 1, tab: 0, hover: (), sel: (), sort: "count", desc: true, kind: 0, filter: "",
                 log_level: 0, log_scope: "all", log_q: "", mark: (), win_w: 1240.0, cache: #{},
                 open: false, server: server, want_deep: true, tz: local_tz() }

// The bins every chart of the window reads, made once a document (and
// again when the range changes), never while the pointer moves.
/// The bins every chart reads, made once a document (and again when the
/// range changes), never while the pointer moves.
share fn rebuild_server_profiler_cache(profiler) = {
    let history = profiler.hist
    let end_s = history.last_t
    if end_s == () => map_set(profiler, "cache", #{}) else => {
        let range_seconds = SERVER_PROFILER_RANGES_SECONDS[profiler.range]
        let recent = server_samples_in(history, end_s, range_seconds)
        map_set(profiler, "cache", { end: end_s, range: range_seconds,
            req: server_request_bins(history, end_s, range_seconds, SERVER_PROFILER_CHART_BINS),
            trends: server_route_trends(history, end_s, range_seconds, SERVER_PROFILER_CHART_BINS),
            recent: take(recent, SERVER_PROFILER_RECENT_KEPT), slow: server_slowest(recent, SERVER_PROFILER_SLOWEST_SHOWN),
            rss: server_point_bins(history.mem, MEMORY_POINT_RESIDENT_MB, end_s, range_seconds, SERVER_PROFILER_CHART_BINS),
            values: server_point_bins(history.mem, MEMORY_POINT_VALUES_MB, end_s, range_seconds, SERVER_PROFILER_CHART_BINS),
            cpu: server_point_bins(history.cpu, CPU_POINT_PERCENT, end_s, range_seconds, SERVER_PROFILER_CHART_BINS),
            w10: server_window_stats(history, end_s, 10), w60: server_window_stats(history, end_s, 60), wr: server_window_stats(history, end_s, range_seconds) })
    }
}

fn route_counts_at_mark(doc) = fold((doc.requests ?? #{}).rows ?? [], #{}, (counts, route_row) => map_set(counts, show(route_row.name), (route_row.count, route_row.errors)))

/// The window's numbers as text: what "Copy summary" puts on the clipboard.
share fn server_profiler_summary_text(profiler) = {
    let doc = profiler.doc
    let app = doc.app ?? #{}
    let cache = profiler.cache
    let window_stats = cache.wr ?? #{}
    let process = doc.process ?? #{}
    let rows = sort_request_rows((doc.requests ?? #{}).rows ?? [], "ms_p95", true)
    join([(app.title ?? "app") + " · olang " + (app.olang ?? "?") + " · up " + format_duration_seconds(app.uptime_s),
          "last " + SERVER_PROFILER_RANGE_LABELS[profiler.range] + ": " + format_count(window_stats.n) + " requests, " + format_count(window_stats.e) + " errors, p50 " + format_milliseconds(window_stats.p50) + ", p95 " + format_milliseconds(window_stats.p95) + ", max " + format_milliseconds(window_stats.max),
          "memory " + format_kilobytes_as_megabytes(process.rss_kb) + " MB resident; cpu time " + show(process.cpu_time ?? "?"),
          "Slowest by p95:"] + map(take(rows, SERVER_PROFILER_SLOWEST_SHOWN), (route_row) => "  " + show(route_row.name) + "  p95 " + format_milliseconds(route_row.ms_p95) + "  ×" + format_count(route_row.count)), "\n")
}

fn sort_request_rows(rows, key, desc) = {
    let sorted_rows = col.sort_by(rows, (route_row) => if key == "name" => show(route_row.name) else => num_of(map_get(route_row, key)))
    if desc => reverse(sorted_rows) else => sorted_rows
}


/// A muted line saying there is nothing here.
share fn profiler_muted_line(key, line) = text(key, line, { muted: true, size: 13 })

/// A quiet button: no box until hovered.
share fn profiler_ghost_button(key, label, message, options = #{}) = button(key, label, message,
    map_merge({ style: { bg: "#00000000", border_width: 0, color: "fg", hover: { bg: "hover" } } }, options))

/// A sortable column's head: `label` upper case, the arrow when it is the
/// sort (`is_sort_column`, `descending`), sending `message`; `align` `"start"` or `"end"`.
share fn profiler_sort_column_head(key, label, width, is_sort_column, descending, message, align = "end") = row({ key: key, msg: message, width: width, height: 26, align: "center", justify: align, name: "Sort by " + label,
    style: { radius: 4, hover: { bg: "hover" }, focus: { border: "accent", border_width: 1 } } }, [
    text(key + ":t", label + (if is_sort_column => (if descending => " ↓" else => " ↑") else => ""), { size: 11, weight: 600, color: if is_sort_column => "fg" else => "muted" })])

/// The pill that says how a watch stands: `(label, tone)` — tone `ok`
/// (live), `muted` (paused, connecting) or `danger` (stale, failed).
share fn profiler_status_pill(key, label, tone) = row({ key: key, gap: 6, align: "center", pad: (3, 10, 3, 10), keep: tone != "danger", style: { bg: "surface", radius: 12, border: "hairline", border_width: 1 } }, [
    row({ key: key + ":dot", width: 8, height: 8, style: { bg: tone, radius: 4 } }, []),
    text(key + ":t", label, { size: 12, color: if tone == "ok" => "fg" else => tone, truncate: true })])

/// `profiler_time_chart` for a page whose data changes seldom and whose pointer
/// moves often: the drawing built once while `inputs` hold (a memo: say
/// what it reads, a revision of the data, the range, the width), the
/// crosshair a light canvas over it that hears the pointer (`key` is it).
share fn profiler_layered_time_chart(key, inputs, width, height, bin_count, series, ylabel, xlabels, hover, readout, options = #{}, on_pointer = ()) = {
    let spec = { w: width, h: height, n: bin_count, series: series, ylabel: ylabel, xlabels: xlabels, hover: hover, readout: readout, max: options.max, min: options.min }
    // the scale is the drawing's: found once with it, read back for the crosshair
    let base = memo(key + ":m", (inputs, width, height, bin_count), () => canvas(key + ":b", time_chart_base_ops(spec), { width: width, height: height, decorative: true, scale_top: time_chart_top(spec) }))
    stack({ key: key + ":l", width: width, height: height }, [base,
        canvas(key, time_chart_cross_ops(map_set(spec, "max", prop(base, "scale_top"))), { width: width, height: height, on_pointer: on_pointer, label: options.label ?? "Chart over time" })])
}

// ── the server's page: state and steps ───────────────────────────────

/// Every tag the server's page sends.
share let PROFILER_MESSAGE_TAGS = ["prof.open", "prof.close", "prof.tick", "prof.retry", "prof.goto", "prof.got", "prof.pause", "prof.every", "prof.range", "prof.tab", "prof.hover",
    "prof.sel", "prof.sort", "prof.kind", "prof.filter", "prof.log_level", "prof.log_q", "prof.mark", "prof.unmark", "prof.rid", "prof.copy", "prof.export", "prof.export.path", "prof.exported"]

/// The poll's pace while the page is shown (ms).
share fn server_profiler_poll_interval_ms(profiler) = SERVER_PROFILER_POLL_INTERVALS_MS[profiler.every]

/// Whether the next poll should be the deep read (the tables, the checks):
/// the page's first, then every tenth.
share fn is_next_server_poll_deep(profiler) = profiler.open == true && (profiler.want_deep == true || profiler.polls % SERVER_PROFILER_POLLS_PER_DEEP_READ == 0)

/// Whether a poll is due at `now` (ms): not paused, none waiting, past the
/// back-off; `live` whether the program would poll at all.
share fn is_server_profiler_poll_due(profiler, live, now) = live && !profiler.paused && !profiler.busy && now >= profiler.next_ms

/// A poll answered: `answer` is `#{ ok, data }` or a failure (`message`), `deep`
/// whether it was the deep read, at `now` (ms). A failure keeps the last
/// document on screen and backs off (2 s, 5, 10, 17, 26, then 30 s); a document
/// lengthens the history.
share fn server_profiler_with_poll_answer(profiler, answer, deep, now, error_text = ()) = {
    if answer.ok != true => {
        let fails = profiler.fails + 1
        let wait = min(POLL_BACKOFF_CAP_MS, POLL_BACKOFF_STEP_MS * (1 + fails * fails))
        profiler |> map_set("busy", false) |> map_set("fails", fails) |> map_set("err", error_text ?? text_or_dash(answer.message ?? "no answer")) |> map_set("next_ms", now + wait)
    } else => {
        let doc = answer.data
        let deep_kept = if deep => { checks: doc.checks, tables: (doc.storage ?? #{}).tables ?? (),
                                      wal_bytes: (doc.storage ?? #{}).wal_bytes, indexes: (doc.storage ?? #{}).indexes, at: now }
                        else => profiler.deep
        let answered = profiler |> map_set("busy", false) |> map_set("fails", 0) |> map_set("err", ()) |> map_set("ok_ms", now) |> map_set("next_ms", 0)
                  |> map_set("doc", doc) |> map_set("deep", deep_kept) |> map_set("polls", profiler.polls + 1)
                  |> map_set("hist", server_ingest(profiler.hist, doc, now)) |> map_set("want_deep", if deep => false else => profiler.want_deep)
        if answered.open == true => rebuild_server_profiler_cache(answered) else => answered
    }
}

/// The page's controls, as steps of its state: `tag` one of `prof.goto`,
/// `prof.pause`, `prof.every`, `prof.range`, `prof.tab`, `prof.hover`,
/// `prof.sel`, `prof.sort`, `prof.kind`, `prof.filter`, `prof.log_level`,
/// `prof.log_q`, `prof.mark`, `prof.unmark`; `()` for any other.
share fn step_server_profiler(profiler, tag, argument) = match tag {
    "prof.goto" => if argument == () => profiler else => {
        let sort = argument.sort
        let with_tab = profiler |> map_set("tab", argument.tab ?? profiler.tab) |> map_set("hover", ())
        let with_sort = if sort == () => with_tab else => with_tab |> map_set("sort", sort) |> map_set("desc", sort != "name")
        let with_selection = if argument.sel == () => with_sort else => with_sort |> map_set("sel", argument.sel) |> map_set("filter", "") |> map_set("kind", 0)
        if argument.level == () => with_selection else => map_set(with_selection, "log_level", argument.level)
    },
    "prof.pause" => map_set(profiler, "paused", !(profiler.paused ?? false)),
    "prof.every" => map_set(profiler, "every", argument),
    "prof.range" => rebuild_server_profiler_cache(map_set(profiler, "range", argument)),
    "prof.tab" => map_set(profiler, "tab", argument),
    "prof.hover" => if argument == () => profiler else => map_set(profiler, "hover", if argument.action == "leave" => () else => chart_bin_at(argument.x, argument.w, SERVER_PROFILER_CHART_BINS)),
    "prof.sel" => map_set(profiler, "sel", if profiler.sel ?? () == argument => () else => argument),
    "prof.sort" => #{ ...profiler, "sort": argument, "desc": (if profiler.sort == argument => !profiler.desc else => argument != "name") },
    "prof.kind" => map_set(profiler, "kind", argument),
    "prof.filter" => map_set(profiler, "filter", argument ?? ""),
    "prof.log_level" => map_set(profiler, "log_level", argument),
    "prof.log_q" => map_set(profiler, "log_q", argument ?? ""),
    "prof.mark" => if profiler.doc == () => profiler else => map_set(profiler, "mark", { at: time.now_ms(), rows: route_counts_at_mark(profiler.doc) }),
    "prof.unmark" => map_set(profiler, "mark", ()),
    _ => ()
}

/// What a sidebar or a status bar says of the server: `(text, tone)` — its
/// p95 over the last minute, or its errors when there were any — or ()
/// before a poll.
share fn server_profiler_sidebar_status(profiler) = {
    let doc = profiler.doc
    if doc == () => () else => {
        let last_minute = (doc.requests ?? #{}).window_60s ?? #{}
        let error_count = num_of(last_minute.errors ?? 0)
        if error_count > 0.0 => (format_count(error_count) + (if error_count == 1.0 => " error" else => " errors"), "danger")
        else if num_of(last_minute.count ?? 0) == 0.0 => ("idle", "muted")
        else => (format_milliseconds(last_minute.p95), "muted")
    }
}

// ── the pieces ───────────────────────────────────────────────────────

/// A card: a title, things at its right (`extra`), and its body.
share fn profiler_card(key, title, extra, body) = column({ key: key, gap: 10, pad: 14, width: "fill", style: { bg: "raised", radius: 10, border: "hairline", border_width: 1 } }, [
    row({ key: key + ":h", gap: 10, align: "center" }, [text(key + ":t", title, { size: 13, weight: 650 }), spacer()] + extra), body])

/// A legend: `(label, colour)` each.
share fn profiler_legend(key, items) = row({ key: key, gap: 12, align: "center" }, map(enumerate(items), (index_and_item) => row({ key: key + ":" + to_string(index_and_item[0]), gap: 5, align: "center" }, [
    row({ key: key + ":" + to_string(index_and_item[0]) + ":sw", width: 10, height: 3, style: { bg: index_and_item[1][1], radius: 1 } }, []),
    text(key + ":" + to_string(index_and_item[0]) + ":l", index_and_item[1][0], { size: 11, color: "muted" })])))

/// A time axis's labels for a window of `range_seconds` seconds ending now.
share fn profiler_time_axis_labels(range_seconds) = {
    let label_for = (seconds) => if seconds >= 60 => "−" + to_string(seconds / 60) + "m" else => "−" + to_string(seconds) + "s"
    [label_for(range_seconds), label_for(range_seconds / 2), "now"]
}

// The moment a bin starts, as a readout's first line.
fn chart_bin_age_text(cache, bin_index) = {
    let bins = cache.req ?? []
    if bin_index == () || bin_index >= len(bins) => "" else => {
        let seconds_back = cache.end - bins[bin_index].t0
        if seconds_back <= 1 => "now" else => format_duration_seconds(seconds_back) + " ago"
    }
}

// What the client measures itself starts when the window opens: say so
// while that is less than the range shown.
fn history_since_note(profiler, key = "pv:since:mem") = {
    let history = profiler.hist
    let memory_points = history.mem
    let seconds_held = if len(memory_points) == 0 => 0 else => history.last_t - memory_points[0][HISTORY_POINT_SECONDS]
    if seconds_held >= SERVER_PROFILER_RANGES_SECONDS[profiler.range] => row({ key: key }, [])
    else => text(key, "since " + format_duration_seconds(seconds_held) + " ago", { size: 11, color: "muted" })
}

fn server_profiler_chart_width(profiler) = math.max(240.0, (profiler.win_w - 40.0 - 16.0) / 2.0 - 28.0)

fn server_profiler_time_chart(key, profiler, series, ylabel, readout, opts = #{}) = profiler_time_chart(key, server_profiler_chart_width(profiler), 150, SERVER_PROFILER_CHART_BINS, series, ylabel, profiler_time_axis_labels(SERVER_PROFILER_RANGES_SECONDS[profiler.range]),
    profiler.hover, readout, opts, "prof.hover")

/// A time chart on a canvas `width` × `height` of `bin_count` bins whose crosshair is at
/// bin `hover` (every chart of a page shares one), its pointer's moves
/// sent as `on_pointer` (`chart_bin_at` finds the bin): `options` fixes the
/// scale (`min`, `max`) and says what it shows (`label`, what VoiceOver
/// says: never its key).
share fn profiler_time_chart(key, width, height, bin_count, series, ylabel, xlabels, hover, readout, options = #{}, on_pointer = ()) = canvas(key, time_chart_ops({ w: width, h: height, n: bin_count, series: series, ylabel: ylabel,
    xlabels: xlabels, hover: hover, readout: readout, max: options.max, min: options.min }),
    { width: width, height: height, on_pointer: on_pointer, label: options.label ?? "Chart over time" })

fn server_profiler_overview_charts(profiler) = {
    let cache = profiler.cache
    let bins = cache.req ?? []
    let hover_bin = profiler.hover
    let value_at = (points, index) => if index == () || index >= len(points) => () else => points[index]
    let seconds_per_bin = to_float(max(1, SERVER_PROFILER_RANGES_SECONDS[profiler.range] / SERVER_PROFILER_CHART_BINS))
    let ok_rates = map(bins, (bin) => if bin.empty => () else => to_float(bin.n - bin.e) / seconds_per_bin)
    let error_rates = map(bins, (bin) => if bin.empty => () else => to_float(bin.e) / seconds_per_bin)
    let p50 = map(bins, (bin) => if bin.empty || bin.n == 0 => () else => bin.p50)
    let p95 = map(bins, (bin) => if bin.empty || bin.n == 0 => () else => bin.p95)
    let max_latency = map(bins, (bin) => if bin.empty || bin.n == 0 => () else => bin.max)
    // the scale follows p95: one slow outlier is a tick at the top, not a
    // chart squashed flat beneath it
    let p95_top = fold(p95, 0.0, (top_so_far, value) => if value == () => top_so_far else => math.max(top_so_far, num_of(value)))
    let latency_top = if p95_top <= 0.0 => () else => nice_max(p95_top * 1.5)
    let rss = cache.rss ?? []
    let values_held = cache.values ?? []
    let cpu = cache.cpu ?? []
    let hovered_bin = value_at(bins, hover_bin)
    let shown_number = (value) => if value == () => "–" else => fixed(value, 1)
    row({ key: "pv:charts", gap: 16 }, [
        column({ key: "pv:charts:l", gap: 16, width: "fill" }, [
            profiler_card("pv:c:tp", "Throughput", [profiler_legend("pv:lg:tp", [("ok", "accent"), ("errors", "danger")])],
                server_profiler_time_chart("pv:tp", profiler, [{ values: ok_rates, kind: "bars", color: "accent" }, { values: error_rates, kind: "bars", color: "danger", base: map(ok_rates, (value) => value ?? 0.0) }],
                    (value) => fixed(value, if value < 10.0 => 1 else => 0) + "/s",
                    if hovered_bin == () => [] else if hovered_bin.empty => [chart_bin_age_text(cache, hover_bin), "nothing recorded"] else => [chart_bin_age_text(cache, hover_bin), "requests " + format_count(hovered_bin.n), "errors " + format_count(hovered_bin.e), fixed(hovered_bin.rate, 2) + " a second"],
                    { label: "Throughput over time" })),
            profiler_card("pv:c:mem", "Memory", [history_since_note(profiler), profiler_legend("pv:lg:mem", [("resident", "accent"), ("values held", "warn")])],
                server_profiler_time_chart("pv:mem", profiler, [{ values: rss, kind: "area", color: "accent" }, { values: values_held, kind: "line", color: "warn" }],
                    (value) => fixed(value, 0) + " MB", if hover_bin == () => [] else if value_at(rss, hover_bin) == () => [chart_bin_age_text(cache, hover_bin), "no sample"] else => [chart_bin_age_text(cache, hover_bin), "resident " + shown_number(value_at(rss, hover_bin)) + " MB", "values " + shown_number(value_at(values_held, hover_bin)) + " MB"],
                    { label: "Memory over time" }))
        ]),
        column({ key: "pv:charts:r", gap: 16, width: "fill" }, [
            profiler_card("pv:c:lat", "Latency", [profiler_legend("pv:lg:lat", [("p50", "accent"), ("p95", "warn"), ("max", "muted")])],
                server_profiler_time_chart("pv:lat", profiler, [{ values: max_latency, kind: "line", color: "muted", width: 1 }, { values: p95, kind: "line", color: "warn" }, { values: p50, kind: "line", color: "accent" }],
                    format_milliseconds_axis_label, if hovered_bin == () => [] else if hovered_bin.empty || hovered_bin.n == 0 => [chart_bin_age_text(cache, hover_bin), "no requests"] else => [chart_bin_age_text(cache, hover_bin), "p50 " + format_milliseconds(hovered_bin.p50), "p95 " + format_milliseconds(hovered_bin.p95), "max " + format_milliseconds(hovered_bin.max)],
                    { max: latency_top, label: "Latency over time" })),
            profiler_card("pv:c:cpu", "CPU", [history_since_note(profiler, "pv:since:cpu"), profiler_legend("pv:lg:cpu", [("share of one core", "ok")])],
                server_profiler_time_chart("pv:cpu", profiler, [{ values: cpu, kind: "area", color: "ok" }], (value) => fixed(value, 0) + "%",
                    if hover_bin == () => [] else if value_at(cpu, hover_bin) == () => [chart_bin_age_text(cache, hover_bin), "no sample"] else => [chart_bin_age_text(cache, hover_bin), "cpu " + shown_number(value_at(cpu, hover_bin)) + "%"],
                    { label: "CPU over time" }))
        ])
    ])
}

fn server_profiler_tile_width(profiler) = math.max(140.0, (profiler.win_w - 40.0 - 36.0) / 4.0)

// A tile: a number, what it means, its line over the range; `message` the tab
// it leads to (a click, or Enter on it).
/// A tile `width` wide: a number, what it means, its line over the range;
/// `message` the message it sends (a click, or Enter on it).
share fn profiler_tile(width, key, label, value, unit, subtitle, spark, tone = "fg", message = (), zero = true) = column({ key: key, gap: 4, pad: (12, 14, 10, 14), width: "fill",
    msg: message, name: if message == () => () else => label + " " + value + " " + unit,
    style: { bg: "raised", radius: 10, border: "hairline", border_width: 1, hover: if message == () => #{} else => { border: "border" }, focus: { border: "accent", border_width: 1 } } }, [
    text(key + ":k", label, { size: 11, weight: 600, color: "muted" }),
    row({ key: key + ":v", gap: 4, align: "end" }, [text(key + ":n", value, { size: 22, weight: 650, color: tone }), text(key + ":u", unit, { size: 12, color: "muted" })]),
    text(key + ":s", subtitle, { size: 12, color: "muted", truncate: true }),
    canvas(key + ":sp", spark_area_ops(spark, width - 28.0, 28.0, if tone == "fg" => "accent" else => tone, zero), { width: width - 28.0, height: 28, decorative: true })])

fn profiler_goto_tab_message(tab, extra = #{}) = msg("prof.goto", map_set(extra, "tab", tab))

fn server_profiler_overview_tiles(profiler) = {
    let doc = profiler.doc
    let cache = profiler.cache
    let requests = doc.requests ?? #{}
    let process = doc.process ?? #{}
    let storage = doc.storage ?? #{}
    let app = doc.app ?? #{}
    let window_10s = requests.window_10s ?? #{}
    let window_60s = requests.window_60s ?? #{}
    let is_quiet_minute = num_of(window_60s.count ?? 0) == 0.0
    let bins = cache.req ?? []
    let rates = map(bins, (bin) => if bin.empty => () else => bin.rate)
    let p95s = map(bins, (bin) => if bin.empty || bin.n == 0 => () else => bin.p95)
    let error_counts = map(bins, (bin) => if bin.empty => () else => to_float(bin.e))
    let in_flight = requests.inflight ?? []
    let oldest = fold(in_flight, 0.0, (oldest_so_far, waiting) => math.max(oldest_so_far, num_of(waiting.ms)))
    let rss = cache.rss ?? []
    let rss_present = filter(rss, (megabytes) => megabytes != ())
    let rss_delta = if len(rss_present) < 2 => () else => rss_present[len(rss_present) - 1] - rss_present[0]
    let cpu = cache.cpu ?? []
    let cpu_now = { let present = filter(cpu, (sample) => sample != ()); last(present) }
    let cpu_avg = { let present = filter(cpu, (sample) => sample != ()); if len(present) == 0 => () else => fold(present, 0.0, (total, sample) => total + sample) / to_float(len(present)) }
    let errors_last_minute = num_of(window_60s.errors ?? 0)
    let restarts = profiler.hist.restarts
    let range_label = SERVER_PROFILER_RANGE_LABELS[profiler.range]
    column({ key: "pv:tiles", gap: 12 }, [
        row({ key: "pv:tiles:1", gap: 12 }, [
            profiler_tile(server_profiler_tile_width(profiler), "pv:t:rps", "Requests", fixed(num_of(window_10s.count ?? 0) / 10.0, 1), "/s", format_count(window_60s.count ?? 0) + " in the last minute", rates, "fg", profiler_goto_tab_message(1, { sort: "count" })),
            profiler_tile(server_profiler_tile_width(profiler), "pv:t:p95", "Latency p95", if is_quiet_minute => "–" else => format_milliseconds(window_60s.p95), "", if is_quiet_minute => "no requests in the last minute" else => "p50 " + format_milliseconds(window_60s.p50) + " · max " + format_milliseconds(window_60s.max), p95s, "fg", profiler_goto_tab_message(1, { sort: "ms_p95" })),
            profiler_tile(server_profiler_tile_width(profiler), "pv:t:err", "Errors", format_count(errors_last_minute), "/min", format_count(requests.errors_total ?? 0) + " since boot · " + format_count(requests.total ?? 0) + " requests", error_counts, if errors_last_minute > 0.0 => "danger" else => "fg", profiler_goto_tab_message(1, { sort: "errors" })),
            profiler_tile(server_profiler_tile_width(profiler), "pv:t:inf", "In flight", to_string(len(in_flight)), "", if len(in_flight) == 0 => "nothing waiting" else => "oldest " + format_milliseconds(oldest), [], if oldest > LONG_WAIT_MS => "warn" else => "fg")]),
        row({ key: "pv:tiles:2", gap: 12 }, [
            profiler_tile(server_profiler_tile_width(profiler), "pv:t:mem", "Memory", format_kilobytes_as_megabytes(process.rss_kb), "MB", if rss_delta == () => "resident" else => (if rss_delta >= 0.0 => "+" else => "") + fixed(rss_delta, 1) + " MB over " + range_label, rss, "fg", profiler_goto_tab_message(3), false),
            profiler_tile(server_profiler_tile_width(profiler), "pv:t:cpu", "CPU", if cpu_now == () => "–" else => fixed(cpu_now, 0), "%", if cpu_avg == () => "time " + show(process.cpu_time ?? "–") else => "average " + fixed(cpu_avg, 1) + "% · time " + show(process.cpu_time ?? "–"), cpu, "fg", profiler_goto_tab_message(3)),
            profiler_tile(server_profiler_tile_width(profiler), "pv:t:db", "Database", format_bytes(storage.bytes), "", str.to_upper(storage.journal ?? "") + (if profiler.deep.wal_bytes == () => "" else => " " + format_bytes(profiler.deep.wal_bytes)) + " · " + format_count(storage.freelist) + " free pages", [], "fg", profiler_goto_tab_message(4)),
            profiler_tile(server_profiler_tile_width(profiler), "pv:t:rt", "Runtime", format_duration_seconds(app.uptime_s), "up", "olang " + (app.olang ?? "?") + (if restarts > 0 => " · " + to_string(restarts) + " restart" + (if restarts == 1 => "" else => "s") + " seen" else => ""), [], "fg", profiler_goto_tab_message(5))])
    ])
}

/// A bar in a table cell: `fraction` of the way, in `tone`.
share fn profiler_fraction_bar(key, fraction, tone) = row({ key: key, height: 6, width: "fill", style: { bg: "hover", radius: 3 } }, [
    row({ key: key + ":f", height: 6, width: to_string(to_int(math.max(0.0, math.min(1.0, fraction)) * 100.0)) + "%", style: { bg: tone, radius: 3 } }, [])])

/// A line of a card that leads somewhere (`message`, its message).
share fn profiler_link_row(key, message, name, children, height = 26) = row({ key: key, msg: message, name: name, gap: 10, align: "center", height: height, pad: (0, 6, 0, 6),
    style: { radius: 5, hover: { bg: "hover" }, focus: { border: "accent", border_width: 1 } } }, children)

fn slowest_routes_card(profiler) = {
    let rows = take(filter(sort_request_rows((profiler.doc.requests ?? #{}).rows ?? [], "ms_p95", true), (route_row) => route_row.kind != "client"), SERVER_PROFILER_SLOWEST_SHOWN)
    let top_p95 = if len(rows) == 0 => 1.0 else => math.max(1.0, num_of(first(rows).ms_p95))
    profiler_card("pv:slow", "Slowest routes", [text("pv:slow:unit", "p95 · calls", { size: 11, color: "muted" })], column({ key: "pv:slow:list", gap: 2 },
        if len(rows) == 0 => [profiler_muted_line("pv:slow:none", "No requests yet")] else => map(enumerate(rows), (index_and_row) => {
            let route_row = index_and_row[1]
            let name = show(route_row.name)
            let row_key = "pv:slow:" + to_string(index_and_row[0])
            profiler_link_row(row_key, profiler_goto_tab_message(1, { sel: name }), name + ", p95 " + format_milliseconds(route_row.ms_p95), [
                text(row_key + ":n", name, { font: "mono", size: 12, width: 170, truncate: true }),
                profiler_fraction_bar(row_key + ":b", num_of(route_row.ms_p95) / top_p95, if num_of(route_row.ms_p95) > SLOW_REQUEST_MS => "danger" else => "warn"),
                text(row_key + ":v", format_milliseconds(route_row.ms_p95), { size: 12, font: "mono", width: 60, align: "end" }),
                text(row_key + ":c", "×" + format_count(route_row.count), { size: 12, font: "mono", width: 52, align: "end", color: "muted" })])
        })))
}

fn http_status_tone(status) = if status >= 500 => "danger" else if status >= 400 => "warn" else => "muted"

// The slowest single requests in the range.
fn slowest_requests_card(profiler) = {
    let slowest = profiler.cache.slow ?? []
    let top_ms = if len(slowest) == 0 => 1.0 else => math.max(1.0, slowest[0].ms)
    let time_zone = profiler.tz
    profiler_card("pv:sreq", "Slowest requests", [text("pv:sreq:unit", "last " + SERVER_PROFILER_RANGE_LABELS[profiler.range], { size: 11, color: "muted" })], column({ key: "pv:sreq:list", gap: 2 },
        if len(slowest) == 0 => [profiler_muted_line("pv:sreq:none", "No requests in the range")] else => map(enumerate(slowest), (index_and_sample) => {
            let sample = index_and_sample[1]
            let row_key = "pv:sreq:" + to_string(index_and_sample[0])
            profiler_link_row(row_key, profiler_goto_tab_message(1, { sel: sample.name }), sample.name + ", " + format_milliseconds(sample.ms), [
                text(row_key + ":t", clock_of(sample.at / 1000.0, time_zone), { font: "mono", size: 12, width: 64, color: "muted" }),
                text(row_key + ":n", sample.name, { font: "mono", size: 12, width: 150, truncate: true }),
                profiler_fraction_bar(row_key + ":b", sample.ms / top_ms, if sample.ms > SLOW_REQUEST_MS => "danger" else => "warn"),
                text(row_key + ":v", format_milliseconds(sample.ms), { size: 12, font: "mono", width: 60, align: "end" })])
        })))
}

// The requests as they happen, newest first.
fn recent_requests_card(profiler, only = (), n = 14) = {
    let cache = profiler.cache
    // one route's: every one kept in the range, not only the latest of all
    let all_samples = if only == () || cache.end == () => cache.recent ?? [] else => server_samples_in(profiler.hist, cache.end, cache.range, only)
    let shown_samples = take(all_samples, n)
    let time_zone = profiler.tz
    let key_prefix = if only == () => "pv:sx" else => "pv:rsx"
    let head_row = row({ key: key_prefix + ":hd", gap: 10, height: 22, pad: (0, 6, 0, 6), align: "center" }, filter([
        text(key_prefix + ":hd:t", "TIME", { size: 11, weight: 600, color: "muted", width: 64 }),
        if only != () => () else => text(key_prefix + ":hd:n", "ROUTE", { size: 11, weight: 600, color: "muted", width: "fill" }),
        text(key_prefix + ":hd:s", "STATUS", { size: 11, weight: 600, color: "muted", width: 52, align: "end" }),
        text(key_prefix + ":hd:ms", "TIME TAKEN", { size: 11, weight: 600, color: "muted", width: 80, align: "end" }),
        text(key_prefix + ":hd:r", "REQUEST", { size: 11, weight: 600, color: "muted", width: if only == () => 110 else => "fill", align: "end" })], (kept) => kept != ()))
    let sample_line = (index_and_sample) => {
        let sample = index_and_sample[1]
        let row_key = key_prefix + ":" + to_string(index_and_sample[0])
        let cells = filter([
            text(row_key + ":t", clock_of(sample.at / 1000.0, time_zone), { font: "mono", size: 12, width: 64, color: "muted" }),
            if only != () => () else => text(row_key + ":n", sample.name, { font: "mono", size: 12, width: "fill", truncate: true }),
            text(row_key + ":s", to_string(sample.status), { font: "mono", size: 12, width: 52, align: "end", color: http_status_tone(sample.status) }),
            text(row_key + ":ms", format_milliseconds(sample.ms), { font: "mono", size: 12, width: 80, align: "end", color: if sample.ms > 250.0 => "warn" else => "fg" }),
            text(row_key + ":r", if sample.rid == "" => "–" else => sample.rid, { font: "mono", size: 12, width: if only == () => 110 else => "fill", align: "end", color: "muted", truncate: true })], (kept) => kept != ())
        if only == () => profiler_link_row(row_key, profiler_goto_tab_message(1, { sel: sample.name }), sample.name + " " + to_string(sample.status) + " in " + format_milliseconds(sample.ms), cells, 24)
        else => row({ key: row_key, gap: 10, align: "center", height: 24, pad: (0, 6, 0, 6) }, cells)
    }
    profiler_card(key_prefix, if only == () => "Requests as they happen" else => "Recent calls", [text(key_prefix + ":unit", if len(all_samples) == 0 => "" else => format_count(len(all_samples)) + (if only == () && len(all_samples) >= SERVER_PROFILER_RECENT_KEPT => "+ " else => " ") + "in the range", { size: 11, color: "muted" })],
        column({ key: key_prefix + ":list", gap: 1 }, if len(shown_samples) == 0 => [profiler_muted_line(key_prefix + ":none", "No requests in the range")] else => [head_row] + map(enumerate(shown_samples), sample_line)))
}

fn request_failures_card(profiler, only = ()) = {
    let failures = reverse((profiler.doc.requests ?? #{}).failures ?? [])
    let shown_failures = take(if only == () => failures else => filter(failures, (failure) => show(failure.name) == only), 8)
    let time_zone = profiler.tz
    profiler_card(if only == () => "pv:fail" else => "pv:rfail", "Failures", [text(if only == () => "pv:fail:n" else => "pv:rfail:n", if len(shown_failures) == 0 => "" else => to_string(len(shown_failures)) + " kept", { size: 11, color: "muted" })],
        column({ key: if only == () => "pv:fail:list" else => "pv:rfail:list", gap: 8 },
        if len(shown_failures) == 0 => [profiler_muted_line(if only == () => "pv:fail:none" else => "pv:rfail:none", "No failures since the server started")] else => map(enumerate(shown_failures), (index_and_failure) => {
            let failure = index_and_failure[1]
            let row_key = (if only == () => "pv:fail:" else => "pv:rfail:") + to_string(index_and_failure[0])
            column({ key: row_key, gap: 2 }, [
                row({ key: row_key + ":h", gap: 8, align: "center" }, [
                    text(row_key + ":at", clock_of(iso_secs(failure.at), time_zone), { size: 12, font: "mono", color: "muted", width: 64 }),
                    text(row_key + ":s", show(failure.status), { size: 12, font: "mono", color: "danger", width: 32 }),
                    text(row_key + ":n", show(failure.name), { size: 12, font: "mono", truncate: true, width: "fill" }),
                    text(row_key + ":ms", format_milliseconds(failure.ms), { size: 11, color: "muted" }),
                    profiler_ghost_button(row_key + ":rid", show(failure.rid), msg("prof.rid", show(failure.rid)), { name: "Copy the request id " + show(failure.rid) })]),
                text(row_key + ":e", clip(show(failure.error ?? ""), 240), { size: 12, color: "muted", wrap: true, selectable: true })])
        })))
}

// The log's errors and warnings, newest first; the card leads to the log.
fn log_problems_card(profiler) = {
    let logs = profiler.doc.logs ?? #{}
    let lines = take(reverse(filter(logs.recent ?? [], (log_line) => log_line.level == "error" || log_line.level == "warn")), 6)
    let time_zone = profiler.tz
    profiler_card("pv:lp", "Errors and warnings in the log", [profiler_ghost_button("pv:lp:all", "Open the log", profiler_goto_tab_message(2, { level: 0 }), { name: "Open the log" })],
        column({ key: "pv:lp:list", gap: 2 }, if len(lines) == 0 => [profiler_muted_line("pv:lp:none", "None in the recent lines")] else => map(enumerate(lines), (index_and_line) => {
            let log_line = index_and_line[1]
            let row_key = "pv:lp:" + to_string(index_and_line[0])
            let level = log_line.level
            profiler_link_row(row_key, profiler_goto_tab_message(2, { level: if level == "error" => 1 else => 2 }), show(level) + " " + show(log_line.msg ?? ""), [
                text(row_key + ":t", clock_of(iso_secs(log_line.at), time_zone), { size: 12, font: "mono", color: "muted", width: 64 }),
                text(row_key + ":l", show(level), { size: 12, font: "mono", color: log_level_tone(level), width: 44 }),
                text(row_key + ":s", show(log_line.scope ?? ""), { size: 12, font: "mono", color: "muted", width: 64, truncate: true }),
                text(row_key + ":m", clip(show(log_line.msg ?? ""), 160), { size: 12, font: "mono", width: "fill", truncate: true })])
        })))
}

// What is waiting now: drawn only while something is.
fn requests_in_flight_card(profiler) = {
    let in_flight = (profiler.doc.requests ?? #{}).inflight ?? []
    if len(in_flight) == 0 => () else => profiler_card("pv:inf", "In flight", [text("pv:inf:n", to_string(len(in_flight)), { size: 12, color: "muted" })], column({ key: "pv:inf:list", gap: 2 },
        map(enumerate(take(reverse(col.sort_by(in_flight, (waiting) => num_of(waiting.ms))), 10)), (index_and_waiting) => {
            let row_key = "pv:inf:" + to_string(index_and_waiting[0])
            let name = show(index_and_waiting[1].name)
            profiler_link_row(row_key, profiler_goto_tab_message(1, { sel: name }), name + " waiting " + format_milliseconds(index_and_waiting[1].ms), [
                text(row_key + ":n", name, { size: 12, font: "mono", width: "fill", truncate: true }),
                text(row_key + ":r", show(index_and_waiting[1].rid ?? ""), { size: 12, font: "mono", color: "muted", width: 110, align: "end" }),
                text(row_key + ":ms", format_milliseconds(index_and_waiting[1].ms), { size: 12, font: "mono", width: 72, align: "end", color: if num_of(index_and_waiting[1].ms) > LONG_WAIT_MS => "warn" else => "fg" })])
        })))
}

fn server_profiler_overview_section(profiler) = {
    let has_samples = profiler.hist.has_samples == true
    column({ key: "pv:ov", gap: 16 }, filter([
        server_profiler_overview_tiles(profiler), requests_in_flight_card(profiler), server_profiler_overview_charts(profiler),
        if has_samples => row({ key: "pv:ov:3", gap: 16 }, [slowest_routes_card(profiler), slowest_requests_card(profiler)]) else => (),
        if has_samples => recent_requests_card(profiler) else => (),
        if has_samples => row({ key: "pv:ov:4", gap: 16 }, [request_failures_card(profiler), log_problems_card(profiler)])
        else => row({ key: "pv:ov:3", gap: 16 }, [slowest_routes_card(profiler), column({ key: "pv:ov:3r", gap: 16, width: "fill" }, [request_failures_card(profiler), log_problems_card(profiler)])])
    ], (node) => node != ()))
}

// ── requests ─────────────────────────────────────────────────────────

let SERVER_PROFILER_REQUEST_COLUMNS = [("name", "Route", "fill"), ("trend", "Trend", 84), ("kind", "Kind", 56), ("count", "Calls", 70), ("per_min", "/min", 56), ("errors", "Errors", 60),
               ("ms_mean", "Mean", 64), ("ms_p50", "p50", 64), ("ms_p95", "p95", 64), ("ms_max", "Max", 72)]
// beside a route's detail: what reads a route at a glance
let SERVER_PROFILER_NARROW_COLUMNS = ["name", "count", "errors", "ms_p50", "ms_p95"]

fn server_profiler_requests_section(profiler) = {
    let doc = profiler.doc
    let all_rows = (doc.requests ?? #{}).rows ?? []
    let kind = SERVER_PROFILER_REQUEST_KINDS[profiler.kind]
    let query = str.to_lower(str.trim(profiler.filter))
    let mark = profiler.mark
    let matching = filter(all_rows, (route_row) => (kind == "all" || route_row.kind == kind) && (query == "" || str.contains(str.to_lower(show(route_row.name)), query)))
    let shown = sort_request_rows(matching, profiler.sort, profiler.desc)
    let selected = profiler.sel
    let trends = profiler.cache.trends ?? #{}
    let columns = if selected == () => SERVER_PROFILER_REQUEST_COLUMNS else => filter(SERVER_PROFILER_REQUEST_COLUMNS, (column_spec) => contains(SERVER_PROFILER_NARROW_COLUMNS, column_spec[0]))
    let head = row({ key: "pv:rq:head", gap: 8, pad: (0, 10, 0, 10), height: 28, align: "center" }, map(columns, (column_spec) => {
        let (column_key, label, width) = (column_spec[0], column_spec[1], column_spec[2])
        let is_sorted = profiler.sort == column_key
        if column_key == "trend" => row({ key: "pv:rq:h:" + column_key, width: width }, [text("pv:rq:h:" + column_key + ":t", "TREND", { size: 11, weight: 600, color: "muted" })])
        else => row({ key: "pv:rq:h:" + column_key, msg: msg("prof.sort", column_key), width: width, height: 26, align: "center", justify: if column_key == "name" || column_key == "kind" => "start" else => "end", name: "Sort by " + label, style: { radius: 4, hover: { bg: "hover" }, focus: { border: "accent", border_width: 1 } } }, [
            text("pv:rq:h:" + column_key + ":t", label + (if is_sorted => (if profiler.desc => " ↓" else => " ↑") else => ""), { size: 11, weight: 600, color: if is_sorted => "fg" else => "muted" })])
    }) + (if mark == () => [] else => [text("pv:rq:h:mark", "SINCE MARK", { size: 11, weight: 600, color: "link", width: 96, align: "end" })]))
    let route_line = (route_row) => {
        let name = show(route_row.name)
        let row_key = "pv:rq:" + name
        let is_selected = selected == name
        let since_mark = if mark == () => () else => {
            let marked = map_get(mark.rows, name)
            let count_at_mark = if marked == () => 0 else => marked[MARK_ROW_COUNT]
            let errors_at_mark = if marked == () => 0 else => marked[MARK_ROW_ERRORS]
            format_count(num_of(route_row.count) - num_of(count_at_mark)) + (if num_of(route_row.errors) - num_of(errors_at_mark) > 0.0 => " · " + format_count(num_of(route_row.errors) - num_of(errors_at_mark)) + "×" else => "")
        }
        let num_cell = (key, width, shown_value, tone) => row({ key: row_key + ":c:" + key, width: width }, [text(row_key + ":" + key, shown_value, { size: 12, font: "mono", align: "end", width: "fill", color: if is_selected && tone != "danger" && tone != "warn" => "on_selection" else => tone })])
        let cell_of = (column_spec) => {
            let (column_key, width) = (column_spec[0], column_spec[2])
            if column_key == "name" => text(row_key + ":name", name, { size: 13, font: "mono", width: "fill", truncate: true, color: if is_selected => "on_selection" else => "fg" })
            else if column_key == "trend" => canvas(row_key + ":trend", spark_area_ops(map_get_or(trends, name, []), 84.0, 18.0, if is_selected => "on_selection" else => "accent"), { width: 84, height: 18, decorative: true })
            else if column_key == "kind" => text(row_key + ":kind", show(route_row.kind), { size: 12, color: if is_selected => "on_selection" else => "muted", width: width })
            else if column_key == "count" => num_cell("count", width, format_count(route_row.count), "fg")
            else if column_key == "per_min" => num_cell("pm", width, format_count(route_row.per_min), "muted")
            else if column_key == "errors" => num_cell("err", width, format_count(route_row.errors), if num_of(route_row.errors) > 0.0 => "danger" else => "muted")
            else if column_key == "ms_mean" => num_cell("mean", width, format_milliseconds(route_row.ms_mean), "fg")
            else if column_key == "ms_p50" => num_cell("p50", width, format_milliseconds(route_row.ms_p50), "fg")
            else if column_key == "ms_p95" => num_cell("p95", width, format_milliseconds(route_row.ms_p95), if num_of(route_row.ms_p95) > SLOW_REQUEST_MS => "warn" else => "fg")
            else => num_cell("max", width, format_milliseconds(route_row.ms_max), "muted")
        }
        row({ key: row_key, msg: msg("prof.sel", name), a11y_role: "row", name: name, gap: 8, pad: (0, 10, 0, 10), height: 30, align: "center",
               style: { bg: if is_selected => "selection" else => "raised", radius: 6, hover: { bg: if is_selected => "selection" else => "hover" }, focus: { border: "accent", border_width: 1 } } },
            map(columns, cell_of) + (if since_mark == () => [] else => [num_cell("since", 96, since_mark, "link")]))
    }
    let table = column({ key: "pv:rq:table", gap: 1, width: "fill" }, [head, separator({ key: "pv:rq:sep" })] +
        (if len(shown) == 0 => [profiler_muted_line("pv:rq:none", if len(all_rows) == 0 => "No requests yet" else => "Nothing matches")] else => map(shown, route_line)))
    let controls = row({ key: "pv:rq:ctl", gap: 10, align: "center" }, [
        row({ key: "pv:rq:fw", width: 260 }, [input("pv:rq:filter", profiler.filter, "prof.filter", { placeholder: "Filter routes", name: "Filter routes" })]),
        row({ key: "pv:rq:kw", width: 120 }, [select("pv:rq:kind", SERVER_PROFILER_REQUEST_KINDS, profiler.kind, "prof.kind", { name: "Kind" })]),
        text("pv:rq:count", to_string(len(shown)) + " of " + to_string(len(all_rows)) + " routes", { size: 12, color: "muted" }),
        spacer(),
        if mark == () => button("pv:rq:mark", "Mark", "prof.mark") else => row({ key: "pv:rq:marked", gap: 8, align: "center" }, [
            text("pv:rq:markt", "Since the mark, " + format_duration_seconds((time.now_ms() - mark.at) / 1000) + " ago", { size: 12, color: "link" }),
            button("pv:rq:unmark", "Clear mark", "prof.unmark")])])
    column({ key: "pv:rq", gap: 12 }, [controls, if selected == () => table else => row({ key: "pv:rq:split", gap: 16 }, [table, server_profiler_route_detail(profiler, selected)])])
}

fn server_profiler_route_detail(profiler, name) = {
    let rows = (profiler.doc.requests ?? #{}).rows ?? []
    let matching = filter(rows, (route_row) => show(route_row.name) == name)
    let route_row = if len(matching) == 0 => #{} else => first(matching)
    let cache = profiler.cache
    let end_s = cache.end
    let range_seconds = SERVER_PROFILER_RANGES_SECONDS[profiler.range]
    let bins = if end_s == () => [] else => server_route_bins(profiler.hist, name, end_s, range_seconds, SERVER_PROFILER_CHART_BINS)
    let calls = map(bins, (bin) => bin.rate)
    let error_rates = map(bins, (bin) => to_float(bin.errors) / to_float(max(1, range_seconds / SERVER_PROFILER_CHART_BINS)))
    let p50 = map(bins, (bin) => bin.p50)
    let p95 = map(bins, (bin) => bin.p95)
    let total = fold(bins, 0, (calls_so_far, bin) => calls_so_far + bin.calls)
    let timed_bins = len(filter(p95, (value) => value != ()))
    let timed = timed_bins > 0
    // a route called now and then: its latencies as points, not a line
    // drawn between calls minutes apart
    let latency_kind = if timed_bins * 2 < len(bins) => "dots" else => "line"
    let in_flight = filter((profiler.doc.requests ?? #{}).inflight ?? [], (waiting) => show(waiting.name) == name)
    let hover_bin = profiler.hover
    let hovered_bin = if hover_bin == () || hover_bin >= len(bins) => () else => bins[hover_bin]
    let chart_width = 420.0 - 28.0
    let range_label = SERVER_PROFILER_RANGE_LABELS[profiler.range]
    let chart = (key, series, ylabel, label, readout) => canvas(key, time_chart_ops({ w: chart_width, h: 120, n: SERVER_PROFILER_CHART_BINS, series: series, ylabel: ylabel, xlabels: profiler_time_axis_labels(range_seconds), hover: hover_bin, readout: readout }),
        { width: chart_width, height: 120, label: label, on_pointer: "prof.hover" })
    column({ key: "pv:route", gap: 16, width: 420 }, [
        profiler_card("pv:route:c", name, [profiler_ghost_button("pv:route:x", "Close", msg("prof.sel", name), { name: "Close the route" })], column({ key: "pv:route:b", gap: 12 }, [
            text("pv:route:kind", show(route_row.kind ?? "") + " · " + format_count(route_row.count) + " calls since the server started · " + format_count(total) + " in the last " + range_label,
                 { size: 12, color: "muted", wrap: true }),
            row({ key: "pv:route:q", gap: 18 }, map([("mean", "ms_mean"), ("p50", "ms_p50"), ("p95", "ms_p95"), ("max", "ms_max"), ("errors", "errors")], (label_and_field) =>
                column({ key: "pv:route:q:" + label_and_field[0], gap: 2 }, [text("pv:route:q:" + label_and_field[0] + ":l", label_and_field[0], { size: 11, color: "muted" }),
                    text("pv:route:q:" + label_and_field[0] + ":v", if label_and_field[0] == "errors" => format_count(map_get(route_row, label_and_field[1])) else => format_milliseconds(map_get(route_row, label_and_field[1])),
                         { size: 15, weight: 600, font: "mono", color: if label_and_field[0] == "errors" && num_of(map_get(route_row, label_and_field[1])) > 0.0 => "danger" else => "fg" })]))),
            if total == 0 => row({ key: "pv:route:nochart", height: 80, align: "center", justify: "center", style: { bg: "surface", radius: 8 } }, [
                text("pv:route:nochart:t", "No calls in the last " + range_label, { size: 12, color: "muted" })])
            else => column({ key: "pv:route:charts", gap: 6 }, filter([
                text("pv:route:ct", "Calls a second", { size: 11, weight: 600, color: "muted" }),
                chart("pv:route:chart", [{ values: calls, kind: "bars", color: "accent" }, { values: error_rates, kind: "bars", color: "danger", base: calls }],
                    (value) => fixed(value, if value < 10.0 => 1 else => 0) + "/s", "Calls a second for " + name,
                    if hovered_bin == () => [] else => [chart_bin_age_text(cache, hover_bin), "calls " + format_count(hovered_bin.calls), "errors " + format_count(hovered_bin.errors)]),
                if !timed => () else => text("pv:route:lt", "Latency", { size: 11, weight: 600, color: "muted" }),
                if !timed => () else => chart("pv:route:lat", [{ values: p95, kind: latency_kind, color: "warn" }, { values: p50, kind: latency_kind, color: "accent" }],
                    format_milliseconds_axis_label, "Latency of " + name,
                    if hovered_bin.p95 == () => [] else => [chart_bin_age_text(cache, hover_bin), "p50 " + format_milliseconds(hovered_bin.p50), "p95 " + format_milliseconds(hovered_bin.p95), "max " + format_milliseconds(hovered_bin.max)])
            ], (node) => node != ())),
            if len(in_flight) == 0 => text("pv:route:inf", "Nothing in flight", { size: 12, color: "muted" })
            else => text("pv:route:inf", to_string(len(in_flight)) + " in flight, oldest " + format_milliseconds(fold(in_flight, 0.0, (oldest_so_far, waiting) => math.max(oldest_so_far, num_of(waiting.ms)))), { size: 12, color: "warn" })])),
    ] + (if profiler.hist.has_samples == true => [recent_requests_card(profiler, name, 10)] else => []) + [request_failures_card(profiler, name)])
}

// ── logs ─────────────────────────────────────────────────────────────

fn log_level_tone(level) = if level == "error" => "danger" else if level == "warn" => "warn" else if level == "debug" => "muted" else => "link"

fn server_profiler_logs_section(profiler) = {
    let logs = profiler.doc.logs ?? #{}
    let counts = logs.counts ?? #{}
    let recent = logs.recent ?? []
    let level = SERVER_PROFILER_LOG_LEVELS[profiler.log_level]
    let query = str.to_lower(str.trim(profiler.log_q))
    let shown = filter(recent, (log_line) => (level == "all" || log_line.level == level)
        && (query == "" || str.contains(str.to_lower(show(log_line.msg)), query) || str.contains(str.to_lower(show(log_line.fields)), query) || str.contains(str.to_lower(show(log_line.scope)), query)))
    let level_counts = counts.levels ?? #{}
    let fields_text = (fields) => if fields == () => "" else => join(map(map_keys(fields), (name) => name + "=" + clip(show(map_get(fields, name)), 60)), "  ")
    column({ key: "pv:lg", gap: 12 }, [
        row({ key: "pv:lg:ctl", gap: 10, align: "center" }, [
            row({ key: "pv:lg:lw", width: 120 }, [select("pv:lg:level", SERVER_PROFILER_LOG_LEVELS, profiler.log_level, "prof.log_level", { name: "Level" })]),
            row({ key: "pv:lg:qw", width: 280 }, [input("pv:lg:q", profiler.log_q, "prof.log_q", { placeholder: "Search the log", name: "Search the log" })]),
            text("pv:lg:counts", join(map(map_keys(level_counts), (name) => name + " " + format_count(map_get(level_counts, name))), " · ") + " since boot", { size: 12, color: "muted" }),
            spacer(),
            text("pv:lg:n", to_string(len(shown)) + " of " + to_string(len(recent)) + " recent lines", { size: 12, color: "muted" })]),
        profiler_card("pv:lg:card", "Recent", [], column({ key: "pv:lg:list", gap: 2 }, if len(shown) == 0 => [profiler_muted_line("pv:lg:none", "No lines")] else =>
            map(enumerate(reverse(shown)), (index_and_line) => {
                let log_line = index_and_line[1]
                let row_key = "pv:lg:" + to_string(index_and_line[0])
                row({ key: row_key, gap: 10, pad: (3, 4, 3, 4), align: "start" }, [
                    text(row_key + ":t", clock_of(iso_secs(log_line.at), profiler.tz), { size: 12, font: "mono", color: "muted", width: 64 }),
                    text(row_key + ":l", show(log_line.level), { size: 12, font: "mono", color: log_level_tone(log_line.level), width: 44 }),
                    text(row_key + ":s", show(log_line.scope ?? ""), { size: 12, font: "mono", color: "muted", width: 72, truncate: true }),
                    column({ key: row_key + ":m", gap: 1, width: "fill" }, [
                        text(row_key + ":msg", show(log_line.msg ?? ""), { size: 12, font: "mono", wrap: true, selectable: true }),
                        if log_line.fields == () || len(map_keys(log_line.fields)) == 0 => row({ key: row_key + ":nf" }, [])
                        else => text(row_key + ":f", fields_text(log_line.fields), { size: 11, font: "mono", color: "muted", wrap: true, selectable: true })])])
            })))
    ])
}

// ── process, storage, checks ─────────────────────────────────────────

/// Facts as lines: `(name, value)` each.
share fn profiler_fact_lines(key, pairs) = column({ key: key, gap: 4 }, map(enumerate(pairs), (index_and_pair) => row({ key: key + ":" + to_string(index_and_pair[0]), gap: 12, height: 22, align: "center" }, [
    text(key + ":" + to_string(index_and_pair[0]) + ":k", index_and_pair[1][0], { size: 12, color: "muted", width: 120 }),
    text(key + ":" + to_string(index_and_pair[0]) + ":v", if index_and_pair[1][1] == () => "–" else => (if typeof(index_and_pair[1][1]) == "String" => index_and_pair[1][1] else => show(index_and_pair[1][1])), { size: 12, font: "mono", width: "fill", truncate: true, selectable: true })])))

fn server_profiler_process_section(profiler) = {
    let doc = profiler.doc
    let process = doc.process ?? #{}
    let app = doc.app ?? #{}
    let held = process.held
    let owners = if held == () => [] else => [("program", held.program), ("values", held.values), ("embedded", held.embedded), ("heap", held.heap)]
    let tasks_held = if held == () => [] else => take(reverse(col.sort_by(held.tasks ?? [], (held_task) => num_of(held_task.bytes))), 12)
    let top_bytes = fold(owners, 1.0, (so_far, owner) => math.max(so_far, num_of(owner[1])))
    let snapshot = doc.snapshot ?? #{}
    let bar_line = (key, label, bytes, scale) => row({ key: key, gap: 10, align: "center", height: 22 }, [
        text(key + ":l", label, { size: 12, font: "mono", width: 140, truncate: true }),
        profiler_fraction_bar(key + ":b", num_of(bytes) / scale, "accent"),
        text(key + ":v", format_bytes(bytes), { size: 12, font: "mono", width: 76, align: "end" })])
    column({ key: "pv:pr", gap: 16 }, [
        row({ key: "pv:pr:1", gap: 16 }, [
            profiler_card("pv:pr:facts", "Process", [], profiler_fact_lines("pv:pr:f", [("pid", process.pid), ("host", process.host), ("system", text_or_dash(process.os) + " " + text_or_dash(process.arch)),
                ("resident", format_kilobytes_as_megabytes(process.rss_kb) + " MB"), ("virtual", format_bytes(num_of(process.vsz_kb) * 1024.0)), ("cpu time", process.cpu_time),
                ("cpu since start", text_or_dash(process.cpu_pct) + "%"), ("threads", process.threads), ("measured by", process.source),
                ("up since", app.started_at), ("build", app.build), ("versions", "olang " + text_or_dash(app.olang) + " · shuttle " + text_or_dash(app.shuttle))])),
            profiler_card("pv:pr:mem", "Memory by owner", [text("pv:pr:mem:n", if held == () => "" else => format_bytes(fold(owners, 0.0, (so_far, owner) => so_far + num_of(owner[1]))) + " held", { size: 12, color: "muted" })],
                column({ key: "pv:pr:mem:b", gap: 2 }, if held == () => [profiler_muted_line("pv:pr:mem:none", "This server does not say")] else =>
                    map(owners, (owner) => bar_line("pv:pr:o:" + owner[0], owner[0], owner[1], top_bytes)) +
                    [text("pv:pr:mem:tl", "Tasks and workers", { size: 11, color: "muted" })] +
                    map(enumerate(tasks_held), (index_and_item) => bar_line("pv:pr:tk:" + to_string(index_and_item[0]), show(index_and_item[1].name), index_and_item[1].bytes, top_bytes))))]),
        row({ key: "pv:pr:2", gap: 16 }, [
            profiler_card("pv:pr:tasks", "Tasks", [text("pv:pr:tasks:n", to_string(len(process.tasks ?? [])), { size: 12, color: "muted" })],
                column({ key: "pv:pr:tasks:l", gap: 2 }, map(enumerate(take(process.tasks ?? [], 30)), (index_and_item) => row({ key: "pv:pr:t:" + to_string(index_and_item[0]), gap: 10, height: 22, align: "center" }, [
                    text("pv:pr:t:" + to_string(index_and_item[0]) + ":id", "#" + show(index_and_item[1].id), { size: 12, font: "mono", width: 48 }),
                    text("pv:pr:t:" + to_string(index_and_item[0]) + ":st", show(index_and_item[1].state), { size: 12, width: "fill", color: if index_and_item[1].state == "running" => "ok" else => "muted" }),
                    text("pv:pr:t:" + to_string(index_and_item[0]) + ":el", format_duration_seconds(num_of(index_and_item[1].elapsed_ms) / 1000.0), { size: 12, color: "muted" })])))),
            profiler_card("pv:pr:parked", "Parked threads", [text("pv:pr:parked:n", to_string(len(process.parked ?? [])), { size: 12, color: "muted" })],
                column({ key: "pv:pr:pk:l", gap: 2 }, map(enumerate(take(process.parked ?? [], 30)), (index_and_item) => row({ key: "pv:pr:pk:" + to_string(index_and_item[0]), gap: 10, height: 22, align: "center" }, [
                    text("pv:pr:pk:" + to_string(index_and_item[0]) + ":th", show(index_and_item[1].thread), { size: 12, font: "mono", width: 130, truncate: true }),
                    text("pv:pr:pk:" + to_string(index_and_item[0]) + ":on", show(index_and_item[1].on), { size: 12, color: "muted", width: "fill", truncate: true }),
                    text("pv:pr:pk:" + to_string(index_and_item[0]) + ":w", format_milliseconds(index_and_item[1].waited_ms), { size: 12, color: "muted" })]))))]),
        profiler_card("pv:pr:snap", "Snapshot", [], profiler_fact_lines("pv:pr:sn", [("data version", snapshot.version), ("builds", snapshot.builds), ("patches", snapshot.patches),
            ("slots held", snapshot.slots), ("ring", snapshot.ring), ("polls parked", snapshot.polls_parked),
            ("slots", if snapshot.held == () => () else => join(map_keys(snapshot.held), ", "))]))
    ])
}

fn text_or_dash(value) = if value == () => "–" else if typeof(value) == "String" => value else => show(value)

// A fact as a reader would say it: an object as its fields, a list as its
// items, yes and no, a dash for nothing.
fn fact_value_to_text(value) = {
    let type_name = typeof(value)
    if value == () => "–"
    else if type_name == "String" => (if value == "" => "–" else => value)
    else if type_name == "Bool" || type_name == "Boolean" => (if value == true => "yes" else => "no")
    else if type_name == "List" => (if len(value) == 0 => "none" else => join(map(value, fact_value_to_text), ", "))
    else if is_map_or_record(value) => (if len(map_keys(value)) == 0 => "–" else => join(map(sort(map_keys(value)), (key) => key + " " + fact_value_to_text(map_get(value, key))), " · "))
    else => show(value)
}

fn server_profiler_storage_section(profiler) = {
    let storage = profiler.doc.storage ?? #{}
    let deep = profiler.deep
    let tables = deep.tables
    let sorted_tables = if tables == () => [] else => reverse(col.sort_by(tables, (table) => if table.bytes == () => num_of(table.rows) else => num_of(table.bytes)))
    let top_bytes = fold(sorted_tables, 1.0, (top_so_far, table) => math.max(top_so_far, num_of(table.bytes)))
    let top_rows = fold(sorted_tables, 1.0, (top_so_far, table) => math.max(top_so_far, num_of(table.rows)))
    let next_deep = SERVER_PROFILER_POLLS_PER_DEEP_READ - profiler.polls % SERVER_PROFILER_POLLS_PER_DEEP_READ
    column({ key: "pv:st", gap: 16 }, [
        profiler_card("pv:st:facts", "Database", [], profiler_fact_lines("pv:st:f", [("path", storage.path), ("size", format_bytes(storage.bytes)), ("pages", format_count(storage.pages) + " × " + format_bytes(storage.page_size)),
            ("free pages", storage.freelist), ("journal", storage.journal), ("WAL", if deep.wal_bytes == () => () else => format_bytes(deep.wal_bytes)),
            ("indexes", deep.indexes), ("read in", format_milliseconds(storage.ms))])),
        profiler_card("pv:st:tables", "Tables", [text("pv:st:tables:n", if tables == () => "next deep read in " + to_string(next_deep) + " polls" else => to_string(len(sorted_tables)) + " tables", { size: 12, color: "muted" })],
            column({ key: "pv:st:tl", gap: 2 }, if tables == () => [profiler_muted_line("pv:st:none", "Read every tenth poll")] else => [
                row({ key: "pv:st:th", gap: 10, height: 22 }, [text("pv:st:th:n", "TABLE", { size: 11, weight: 600, color: "muted", width: 200 }), text("pv:st:th:r", "ROWS", { size: 11, weight: 600, color: "muted", width: "fill" }),
                    text("pv:st:th:b", "SIZE", { size: 11, weight: 600, color: "muted", width: 76, align: "end" })])] +
                map(enumerate(sorted_tables), (index_and_table) => {
                    let table = index_and_table[1]
                    let row_key = "pv:st:t:" + to_string(index_and_table[0])
                    row({ key: row_key, gap: 10, height: 24, align: "center" }, [
                        text(row_key + ":n", show(table.name), { size: 12, font: "mono", width: 200, truncate: true }),
                        row({ key: row_key + ":rw", gap: 8, width: "fill", align: "center" }, [
                            text(row_key + ":r", format_count(table.rows), { size: 12, font: "mono", width: 64, align: "end" }),
                            profiler_fraction_bar(row_key + ":b", if table.bytes == () => num_of(table.rows) / top_rows else => num_of(table.bytes) / top_bytes, "accent")]),
                        text(row_key + ":by", format_bytes(table.bytes), { size: 12, font: "mono", width: 76, align: "end", color: "muted" })])
                })))
    ])
}

fn server_profiler_checks_section(profiler) = {
    let checks = profiler.deep.checks
    if checks == () => profiler_muted_line("pv:ck:none", "The checks are read every tenth poll") else => {
        let boot = checks.boot ?? []
        let health = checks.health ?? #{}
        let failed = filter(boot, (boot_check) => boot_check.ok != true)
        let is_healthy = health.ok == true && len(failed) == 0
        let builtins = checks.builtins ?? #{}
        column({ key: "pv:ck", gap: 16 }, [
            row({ key: "pv:ck:sum", gap: 10, align: "center", pad: (12, 14, 12, 14), style: { bg: "raised", radius: 10, border: "hairline", border_width: 1 } }, [
                row({ key: "pv:ck:dot", width: 10, height: 10, style: { bg: if is_healthy => "ok" else => "danger", radius: 5 } }, []),
                text("pv:ck:t", if is_healthy => "Healthy" else => "Needs a look", { size: 15, weight: 650 }),
                text("pv:ck:s", to_string(len(boot)) + " boot checks · " + to_string(len(failed)) + " failed · data version " + text_or_dash(health.data_version), { size: 12, color: "muted" })]),
            row({ key: "pv:ck:2", gap: 16 }, [
                profiler_card("pv:ck:boot", "Boot self-check", [], column({ key: "pv:ck:bl", gap: 2 }, map(enumerate(boot), (index_and_check) => row({ key: "pv:ck:b:" + to_string(index_and_check[0]), gap: 10, height: 22, align: "center" }, [
                    text("pv:ck:b:" + to_string(index_and_check[0]) + ":ok", if index_and_check[1].ok == true => "✓" else => "×", { size: 13, color: if index_and_check[1].ok == true => "ok" else => "danger", width: 16 }),
                    text("pv:ck:b:" + to_string(index_and_check[0]) + ":n", show(index_and_check[1].name), { size: 12, font: "mono", width: "fill" }),
                    text("pv:ck:b:" + to_string(index_and_check[0]) + ":ms", format_milliseconds(index_and_check[1].ms), { size: 12, color: "muted" })])))),
                profiler_card("pv:ck:health", "Health", [], profiler_fact_lines("pv:ck:h", map(filter(sort(map_keys(health)), (name) => name != "self_check"), (name) => (str.replace(name, "_", " "), fact_value_to_text(map_get(health, name)))) +
                    map(sort(map_keys(builtins)), (name) => (name, fact_value_to_text(map_get(builtins, name))))))]),
            if len(checks.shapes ?? []) == 0 && len(checks.plan ?? []) == 0 => row({ key: "pv:ck:clean" }, [])
            else => profiler_card("pv:ck:drift", "Shapes and migrations", [], profiler_fact_lines("pv:ck:d", map(checks.shapes ?? [], (item) => ("shape", fact_value_to_text(item))) + map(checks.plan ?? [], (item) => ("plan", fact_value_to_text(item)))))
        ])
    }
}

// ── the window ───────────────────────────────────────────────────────

fn server_profiler_status_pill(profiler) = {
    let paused = profiler.paused
    let ok_ms = profiler.ok_ms
    let stale_seconds = if ok_ms == () => () else => (time.now_ms() - ok_ms) / 1000
    let (label, tone) = if paused => ("Paused", "muted")
        else if profiler.err != () => (if ok_ms == () => profiler.err else => "Stale " + format_duration_seconds(stale_seconds) + " · " + profiler.err, "danger")
        else if ok_ms == () => ("Connecting…", "muted")
        else => ("Live", "ok")
    profiler_status_pill("pv:status", label, tone)
}

/// The profiler's page (what goes in its window): the head (the app, its
/// state, the poll's pace, the range, pause, copy, export) over the tabs.
/// One section of the server's page alone (`tab`: 0 Overview, 1
/// Requests, 2 Logs, 3 Process, 4 Storage, 5 Checks), without the page's
/// head and tabs: for a host that lays its own sections out. The wait, or a failure and Try Again, before
/// the first read.
share fn server_profiler_section_view(profiler, tab) = {
    let doc = profiler.doc
    if doc == () => column({ key: "pv:wait", pad: 40, align: "center", gap: 10 }, [
            profiler_muted_line("pv:wait:t", profiler.err ?? "Reading the server's profile…"),
            if profiler.err == () => row({ key: "pv:wait:n" }, []) else => button("pv:wait:retry", "Try again", "prof.retry")])
    else if tab == 0 => server_profiler_overview_section(profiler) else if tab == 1 => server_profiler_requests_section(profiler) else if tab == 2 => server_profiler_logs_section(profiler)
    else if tab == 3 => server_profiler_process_section(profiler) else if tab == 4 => server_profiler_storage_section(profiler) else => server_profiler_checks_section(profiler)
}

/// The server page's head alone: its title, its state, the
/// poll's pace and the range, Pause, Copy Summary, Export. For a host that
/// lays the sections out itself.
share fn server_profiler_head_view(profiler) = {
    let doc = profiler.doc
    let app = (doc ?? #{}).app ?? #{}
    // the title and its state alone: the versions, pid and uptime are the
    // Runtime card's, and the state keeps its word
    row({ key: "pv:head", pad: (14, 20, 12, 20), gap: 12, align: "center", style: { bg: "bg" } }, [
        text("pv:title:t", app.title ?? "Profiler", { size: 16, weight: 700, truncate: true }),
        server_profiler_status_pill(profiler),
        spacer(),
        row({ key: "pv:ctl:ev", width: 88 }, [select("pv:every", SERVER_PROFILER_POLL_INTERVAL_LABELS, profiler.every, "prof.every", { name: "Poll every" })]),
        row({ key: "pv:ctl:rg", width: 100 }, [select("pv:range", SERVER_PROFILER_RANGE_LABELS, profiler.range, "prof.range", { name: "Range" })]),
        button("pv:pause", if profiler.paused => "Resume" else => "Pause", "prof.pause"),
        button("pv:copy", "Copy summary", "prof.copy", { disabled: doc == () }),
        button("pv:export", "Export…", "prof.export", { disabled: doc == () })])
}

share fn server_profiler_page_view(profiler) = {
    let tab = profiler.tab
    let panel = server_profiler_section_view(profiler, tab)
    column({ key: "pv:root", height: "fill", style: { bg: "surface" } }, [
            server_profiler_head_view(profiler),
            separator({ key: "pv:sep" }),
            column({ key: "pv:body", height: "fill", pad: (12, 20, 0, 20) }, [
                tabs("pv:tabs", SERVER_PROFILER_TAB_LABELS, tab, "prof.tab", scroll("pv:scroll:" + to_string(tab), column({ key: "pv:panel:" + to_string(tab), pad: (4, 0, 24, 0) }, [panel]), { height: "fill", name: SERVER_PROFILER_TAB_LABELS[tab] }), { name: "Sections" })])
        ])
}
