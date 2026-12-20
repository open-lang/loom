//! server_profile — a Shuttle server's profile, kept by the client: what one hour of its
//! `/profile.json` documents said, at one-second resolution. Pure:
//! `server_ingest(history, document, wall_ms)` answers the new history; the readers answer
//! the bins a chart draws.
//!
//! Time is the client's wall clock in whole seconds. The server's
//! per-second buckets are stamped in its own monotonic seconds, which
//! start again at a restart, so each server run (an epoch: its meter's
//! start and its boot stamp) gets one offset onto the wall clock, fixed
//! at the first document of that run: overlapping polls land on the same
//! seconds (the second still filling is replaced, never added twice),
//! and a restart starts a new segment instead of running time backwards.
//!
//! What the server does not keep, the client does: resident memory and
//! the runtime's memory by owner each poll, the cpu share from the
//! deltas of the process's cpu time (the server's `cpu_pct` is since the
//! process started), and each route's calls and errors per poll, from
//! the deltas of its counts. Where the server sends its last requests one
//! by one (`requests.recent`, from a newer Shuttle), each is kept too: the
//! stream, the slowest requests, and each route's latency over time.

share let SERVER_HISTORY_KEEP_SECONDS = 3600
share let SERVER_HISTORY_KEEP_SAMPLES = 4000

let SECONDS_A_DAY = 86400.0
let KB_A_MB = 1024.0
let BYTES_A_MB = 1048576.0
// The seconds kept past the hour before the old ones are dropped together.
let SECONDS_PRUNE_SLACK = 120
// Two documents nearer than this (seconds) give no cpu share.
let CPU_SHARE_LEAST_SECONDS = 0.2

// Every point of a series (`mem`, `cpu`, a route's) starts with its wall second.
let POINT_SECOND = 0
// A route's point: `(second, calls, errors)` since the document before.
let ROUTE_POINT_CALLS = 1
let ROUTE_POINT_ERRORS = 2
// `prev_cpu`: `(cpu seconds, wall seconds)` at the last document.
let PREVIOUS_CPU_SECONDS = 0
let PREVIOUS_CPU_WALL = 1
// `prev_rows`, by route: `(count, errors)` at the last document.
let PREVIOUS_ROW_COUNT = 0
let PREVIOUS_ROW_ERRORS = 1

/// An empty history.
share fn new_server_history() = { epoch: (), offset: 0, secs: #{}, mem: [], cpu: [], routes: #{}, prev_rows: #{},
                         prev_cpu: (), polls: 0, restarts: 0, last_t: (), samples: [], sample_t: (), has_samples: false }

fn float_or_zero(given) = if typeof(given) == "Int" => to_float(given) else if typeof(given) == "Float" => given else => 0.0
fn int_or_zero(given) = if typeof(given) == "Int" => given else if typeof(given) == "Float" => to_int(given) else => 0

/// Seconds of cpu time from `ps`'s `[[dd-]hh:]mm:ss[.ss]`.
share fn server_cpu_seconds(cpu_time_text) = {
    if typeof(cpu_time_text) != "String" || cpu_time_text == "" => () else => {
        let dash = str.index_of(cpu_time_text, "-")
        let days = if dash == () => 0.0 else => float_or_zero(unwrap_or(str.parse_int(str.substring(cpu_time_text, 0, dash)), 0))
        let rest = if dash == () => cpu_time_text else => str.substring(cpu_time_text, dash + 1, str.length(cpu_time_text))
        let parts = str.split(rest, ":")
        let numbers = map(parts, (p) => unwrap_or(str.parse_float(p), 0.0))
        let seconds = fold(numbers, 0.0, (total, part) => total * 60.0 + part)
        days * SECONDS_A_DAY + seconds
    }
}

fn points_since_cutoff(points, cutoff) = {
    let point_count = len(points)
    if point_count == 0 || int_or_zero(points[0][POINT_SECOND]) >= cutoff => points else => filter(points, (p) => int_or_zero(p[POINT_SECOND]) >= cutoff)
}

/// The history after document `document` arrived at `wall_ms`.
share fn server_ingest(history, document, wall_ms) = {
    let wall_s = to_int(wall_ms / 1000)
    let requests = document.requests ?? #{}
    let app = document.app ?? #{}
    let process_info = document.process ?? #{}
    let server_now = to_int(float_or_zero(requests.now ?? 0) / 1000.0)
    let epoch = show(requests.started) + "|" + show(app.started_at)
    let fresh = history.epoch != epoch
    let offset = if fresh => wall_s - server_now else => history.offset
    let cutoff = wall_s - SERVER_HISTORY_KEEP_SECONDS
    // the per-second buckets, on the wall clock
    let mut secs = history.secs
    for bucket in requests.buckets ?? [] {
        let wall_second = int_or_zero(bucket.t) + offset
        if wall_second >= cutoff => { secs = map_set(secs, to_string(wall_second), bucket) }
    }
    if map_len(secs) > SERVER_HISTORY_KEEP_SECONDS + SECONDS_PRUNE_SLACK => { secs = fold(map_keys(secs), secs, (kept, second_key) => if unwrap_or(str.parse_int(second_key), 0) < cutoff => map_remove(kept, second_key) else => kept) }
    // memory: resident, and what the runtime holds by owner
    let held = process_info.held
    let held_ok = held != () && typeof(held.values) != "Unit"
    let mem_point = (wall_s, float_or_zero(process_info.rss_kb ?? 0) / KB_A_MB,
                     if held_ok => float_or_zero(held.program ?? 0) / BYTES_A_MB else => (),
                     if held_ok => float_or_zero(held.values ?? 0) / BYTES_A_MB else => (),
                     if held_ok => float_or_zero(held.heap ?? 0) / BYTES_A_MB else => ())
    let mem = points_since_cutoff(history.mem + (if process_info.rss_kb == () => [] else => [mem_point]), cutoff)
    // cpu: the share of one core since the last document
    let cpu_seconds = server_cpu_seconds(process_info.cpu_time)
    let previous_cpu = history.prev_cpu
    let cpu_point = if cpu_seconds == () || previous_cpu == () || fresh => () else => {
        let elapsed = float_or_zero(wall_ms) / 1000.0 - previous_cpu[PREVIOUS_CPU_WALL]
        if elapsed <= CPU_SHARE_LEAST_SECONDS => () else => (wall_s, math.max(0.0, (cpu_seconds - previous_cpu[PREVIOUS_CPU_SECONDS]) / elapsed * 100.0))
    }
    let cpu = points_since_cutoff(history.cpu + (if cpu_point == () => [] else => [cpu_point]), cutoff)
    // each route's calls and errors since the last document
    let rows = requests.rows ?? []
    let prev_rows = if fresh => #{} else => history.prev_rows
    let mut routes = history.routes
    let mut seen = #{}
    for row in rows {
        let name = show(row.name)
        let total_calls = int_or_zero(row.count)
        let total_errors = int_or_zero(row.errors)
        seen = map_set(seen, name, (total_calls, total_errors))
        let previous = map_get(prev_rows, name)
        let (new_calls, new_errors) = if previous == () => (if fresh => (0, 0) else => (total_calls, total_errors)) else => (max(0, total_calls - previous[PREVIOUS_ROW_COUNT]), max(0, total_errors - previous[PREVIOUS_ROW_ERRORS]))
        if new_calls > 0 || new_errors > 0 => {
            routes = map_set(routes, name, points_since_cutoff(map_get_or(routes, name, []) + [(wall_s, new_calls, new_errors)], cutoff))
        }
    }
    // the requests one by one, each once: those after the last one kept
    let recent = requests.recent
    let since = if fresh => () else => history.sample_t
    let got = if typeof(recent) != "List" => [] else => filter(recent, (request) => since == () || float_or_zero(request.t) > since)
    let fresh_samples = map(got, (request) => { at: float_or_zero(request.t) + to_float(offset) * 1000.0, name: show(request.name), ms: float_or_zero(request.ms),
                                         status: int_or_zero(request.status ?? 200), rid: show(request.rid ?? ""), e: request.e == true })
    let all_samples = history.samples + fresh_samples
    let samples = filter(if len(all_samples) > SERVER_HISTORY_KEEP_SAMPLES => skip(all_samples, len(all_samples) - SERVER_HISTORY_KEEP_SAMPLES) else => all_samples, (sample) => sample.at >= to_float(cutoff) * 1000.0)
    let sample_t = if len(got) == 0 => since else => float_or_zero(last(got).t)
    history |> map_set("epoch", epoch) |> map_set("offset", offset) |> map_set("secs", secs) |> map_set("mem", mem) |> map_set("cpu", cpu)
      |> map_set("samples", samples) |> map_set("sample_t", sample_t) |> map_set("has_samples", history.has_samples || typeof(recent) == "List")
      |> map_set("routes", routes) |> map_set("prev_rows", seen) |> map_set("prev_cpu", if cpu_seconds == () => () else => (cpu_seconds, float_or_zero(wall_ms) / 1000.0))
      |> map_set("polls", history.polls + 1) |> map_set("restarts", history.restarts + (if fresh && history.epoch != () => 1 else => 0))
      |> map_set("last_t", wall_s)
}

/// The `percentile`-th percentile (0–100) of the numbers `numbers`.
share fn server_percentile(numbers, percentile) = {
    if len(numbers) == 0 => 0.0 else => {
        let ordered = sort(map(numbers, float_or_zero))
        ordered[min(len(ordered) - 1, to_int(to_float(len(ordered)) * percentile / 100.0))]
    }
}

/// The request bins over the `range_s` seconds ending at `end_s`, in
/// `bin_count` bins: `#{ t0, n, e, rate, p50, p95, max, empty }` each, where
/// `rate` is requests a second and `empty` says the server said nothing
/// for any second of it (a gap, drawn as one).
share fn server_request_bins(history, end_s, range_s, bin_count) = {
    let size = max(1, range_s / bin_count)
    let start = end_s - size * bin_count + 1
    let secs = history.secs
    map(range(0, bin_count), (bin_index) => {
        let t0 = start + bin_index * size
        let mut total = 0
        let mut failed = 0
        let mut longest = 0.0
        let mut latencies = []
        let mut any = false
        for second in range(t0, t0 + size) {
            let bucket = map_get(secs, to_string(second))
            if bucket != () => {
                any = true
                total = total + int_or_zero(bucket.n)
                failed = failed + int_or_zero(bucket.e)
                longest = math.max(longest, float_or_zero(bucket.max))
                latencies = latencies + (bucket.q ?? [])
            }
        }
        { t0: t0, n: total, e: failed, rate: to_float(total) / to_float(size), p50: server_percentile(latencies, 50.0), p95: server_percentile(latencies, 95.0), max: longest, empty: !any }
    })
}

/// A route's calls and errors in the same bins, and — from the requests
/// kept one by one — its latency in each (`p50`, `p95`, `max`, () where
/// none was kept). Where the route's requests are kept one by one, they
/// count its calls too (they reach back before the first poll); else the
/// deltas of its count do.
share fn server_route_bins(history, name, end_s, range_s, bin_count) = {
    let size = max(1, range_s / bin_count)
    let start = end_s - size * bin_count + 1
    let points = map_get_or(history.routes, name, [])
    let mut calls = map(range(0, bin_count), (i) => 0)
    let mut failures = map(range(0, bin_count), (i) => 0)
    let mut latencies = map(range(0, bin_count), (i) => [])
    for point in points {
        let bin_index = (int_or_zero(point[POINT_SECOND]) - start) / size
        if int_or_zero(point[POINT_SECOND]) >= start && bin_index >= 0 && bin_index < bin_count => {
            calls = col.set(calls, bin_index, calls[bin_index] + point[ROUTE_POINT_CALLS])
            failures = col.set(failures, bin_index, failures[bin_index] + point[ROUTE_POINT_ERRORS])
        }
    }
    let mut sampled_calls = map(range(0, bin_count), (i) => 0)
    let mut sampled_failures = map(range(0, bin_count), (i) => 0)
    let mut sampled = false
    for sample in history.samples ?? [] {
        if sample.name == name => {
            sampled = true
            let second = to_int(sample.at / 1000.0)
            let bin_index = (second - start) / size
            if second >= start && bin_index >= 0 && bin_index < bin_count => {
                latencies = col.set(latencies, bin_index, latencies[bin_index] + [sample.ms])
                sampled_calls = col.set(sampled_calls, bin_index, sampled_calls[bin_index] + 1)
                sampled_failures = col.set(sampled_failures, bin_index, sampled_failures[bin_index] + (if sample.e == true => 1 else => 0))
            }
        }
    }
    if sampled => { calls = sampled_calls; failures = sampled_failures }
    map(range(0, bin_count), (bin_index) => { t0: start + bin_index * size, calls: calls[bin_index], errors: failures[bin_index], rate: to_float(calls[bin_index]) / to_float(size),
        p50: if len(latencies[bin_index]) == 0 => () else => server_percentile(latencies[bin_index], 50.0), p95: if len(latencies[bin_index]) == 0 => () else => server_percentile(latencies[bin_index], 95.0),
        max: if len(latencies[bin_index]) == 0 => () else => fold(latencies[bin_index], 0.0, (a, v) => math.max(a, v)) })
}

/// Each route's calls a second over the window, by name: the requests
/// table's trend column.
share fn server_route_trends(history, end_s, range_s, bin_count) = {
    let size = max(1, range_s / bin_count)
    let start = end_s - size * bin_count + 1
    // from the requests kept one by one, where there are any
    let mut from_samples = #{}
    for sample in history.samples ?? [] {
        let second = to_int(sample.at / 1000.0)
        let bin_index = (second - start) / size
        let name = sample.name
        let rates = map_get_or(from_samples, name, map(range(0, bin_count), (j) => 0.0))
        from_samples = map_set(from_samples, name, if second >= start && bin_index >= 0 && bin_index < bin_count => col.set(rates, bin_index, rates[bin_index] + 1.0 / to_float(size)) else => rates)
    }
    fold(map_keys(history.routes), from_samples, (trends, name) => if map_has_key(trends, name) => trends else => {
        let mut calls = map(range(0, bin_count), (i) => 0.0)
        let mut any = false
        for point in map_get(history.routes, name) {
            let bin_index = (int_or_zero(point[POINT_SECOND]) - start) / size
            if int_or_zero(point[POINT_SECOND]) >= start && bin_index >= 0 && bin_index < bin_count => { calls = col.set(calls, bin_index, calls[bin_index] + to_float(point[ROUTE_POINT_CALLS]) / to_float(size)); any = true }
        }
        if any => map_set(trends, name, calls) else => trends
    })
}

/// The requests kept one by one in the window ending at `end_s`, newest
/// first (`name` narrows them to one route).
share fn server_samples_in(history, end_s, range_s, name = ()) = {
    let earliest_ms = to_float(end_s - range_s + 1) * 1000.0
    reverse(filter(history.samples ?? [], (x) => x.at >= earliest_ms && (name == () || x.name == name)))
}

/// The `slowest_count` slowest of `samples`, slowest first.
share fn server_slowest(samples, slowest_count) = take(reverse(col.sort_by(samples, (x) => x.ms)), slowest_count)

/// A point series (`mem` or `cpu`) over the window, each bin its last
/// point's value at field index `field_index` (or () for a gap).
share fn server_point_bins(points, field_index, end_s, range_s, bin_count) = {
    let size = max(1, range_s / bin_count)
    let start = end_s - size * bin_count + 1
    let mut bins = map(range(0, bin_count), (i) => ())
    for point in points {
        let second = int_or_zero(point[POINT_SECOND])
        if second >= start && second <= end_s => {
            let bin_index = (second - start) / size
            if bin_index >= 0 && bin_index < bin_count => { bins = col.set(bins, bin_index, point[field_index]) }
        }
    }
    bins
}

/// The window's totals: requests, errors, and the latency quantiles of
/// every sample in it.
share fn server_window_stats(history, end_s, range_s) = {
    let secs = history.secs
    let mut total = 0
    let mut failed = 0
    let mut latencies = []
    let mut longest = 0.0
    for second in range(end_s - range_s + 1, end_s + 1) {
        let bucket = map_get(secs, to_string(second))
        if bucket != () => { total = total + int_or_zero(bucket.n); failed = failed + int_or_zero(bucket.e); latencies = latencies + (bucket.q ?? []); longest = math.max(longest, float_or_zero(bucket.max)) }
    }
    { n: total, e: failed, rate: to_float(total) / to_float(max(1, range_s)), p50: server_percentile(latencies, 50.0), p95: server_percentile(latencies, 95.0), p99: server_percentile(latencies, 99.0), max: longest }
}

fn new_request_bucket(second, total, failed, latencies) = { t: second, n: total, e: failed, sum: fold(latencies, 0, (a, x) => a + x), max: fold(latencies, 0, (a, x) => max(a, x)), q: latencies }

test "overlapping documents land on the same seconds" {
    let d1 = { requests: { now: 100500, started: 1, buckets: [new_request_bucket(99, 2, 0, [3, 5]), new_request_bucket(100, 1, 0, [4])], rows: [{ name: "a", count: 3, errors: 0 }] },
                app: { started_at: "x" }, process: { rss_kb: 102400, cpu_time: "0:10.00" } }
    let h1 = server_ingest(new_server_history(), d1, 5000500)
    // a second later: second 100 grew, 101 is new
    let d2 = { requests: { now: 101500, started: 1, buckets: [new_request_bucket(99, 2, 0, [3, 5]), new_request_bucket(100, 3, 1, [4, 6, 9]), new_request_bucket(101, 1, 0, [2])],
                               rows: [{ name: "a", count: 7, errors: 1 }] },
                app: { started_at: "x" }, process: { rss_kb: 104448, cpu_time: "0:10.50" } }
    let h2 = server_ingest(h1, d2, 5001500)
    let w = server_window_stats(h2, 5001, 10)
    assert_eq(w.n, 6)
    assert_eq(w.e, 1)
    // the route's calls since the first document, and a cpu share of half a core
    assert_eq(h2.routes.a, [(5001, 4, 1)])
    assert_eq(len(h2.cpu), 1)
    assert(math.abs(h2.cpu[0][1] - 50.0) < 0.01)
}

test "a restart starts a new segment, not negative deltas" {
    let d1 = { requests: { now: 500000, started: 1, buckets: [], rows: [{ name: "a", count: 90, errors: 0 }] }, app: { started_at: "x" }, process: #{} }
    let d2 = { requests: { now: 2000, started: 7, buckets: [new_request_bucket(2, 1, 0, [1])], rows: [{ name: "a", count: 1, errors: 0 }] }, app: { started_at: "y" }, process: #{} }
    let h = server_ingest(server_ingest(new_server_history(), d1, 9000000), d2, 9002000)
    assert_eq(h.restarts, 1)
    assert_eq(h.routes.a ?? [], [])
    assert_eq(server_window_stats(h, 9002, 5).n, 1)
}

test "cpu time reads every ps spelling" {
    assert_eq(server_cpu_seconds("0:58.47"), 58.47)
    assert_eq(server_cpu_seconds("01:02:03"), 3723.0)
    assert_eq(server_cpu_seconds("2-00:00:01"), 172801.0)
}

test "bins cover the window and say where the server said nothing" {
    let h = map_set(new_server_history(), "secs", #{ "100": new_request_bucket(0, 4, 1, [10, 20, 30, 40]) })
    let bins = server_request_bins(h, 101, 4, 2)
    assert_eq(len(bins), 2)
    assert_eq(bins[0].empty, true)
    assert_eq(bins[1].n, 4)
    assert_eq(bins[1].rate, 2.0)
}

test "the requests one by one are kept once, on the wall clock, and read per route" {
    let one = (t, name, ms) => { t: t, name: name, ms: ms, status: 200, rid: "r" + to_string(t), e: false }
    let d1 = { requests: { now: 100500, started: 1, buckets: [], rows: [], recent: [one(99000, "a", 4), one(100200, "b", 9)] }, app: { started_at: "x" }, process: #{} }
    let d2 = { requests: { now: 101500, started: 1, buckets: [], rows: [], recent: [one(99000, "a", 4), one(100200, "b", 9), one(101100, "a", 30)] }, app: { started_at: "x" }, process: #{} }
    let h = server_ingest(server_ingest(new_server_history(), d1, 5000500), d2, 5001500)
    assert_eq(map(h.samples, (x) => x.name), ["a", "b", "a"])
    assert_eq(h.has_samples, true)
    // server second 101 is wall second 5001
    assert_eq(to_int(h.samples[2].at / 1000.0), 5001)
    assert_eq(map(server_samples_in(h, 5001, 10, "a"), (x) => x.ms), [30.0, 4.0])
    assert_eq(server_slowest(h.samples, 1)[0].ms, 30.0)
    let rb = server_route_bins(h, "a", 5001, 4, 4)
    assert_eq(rb[3].max, 30.0)
    assert_eq(rb[0].p95, ())
    // the calls counted from the requests themselves
    assert_eq(map(rb, (b) => b.calls), [0, 1, 0, 1])
    assert_eq(server_route_trends(h, 5001, 4, 4).a, [0.0, 1.0, 0.0, 1.0])
}

test "a server without the requests one by one says so" {
    let d = { requests: { now: 1000, started: 1, buckets: [], rows: [] }, app: #{}, process: #{} }
    assert_eq(server_ingest(new_server_history(), d, 1000000).has_samples, false)
}
