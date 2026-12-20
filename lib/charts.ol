//! charts — a profiler's drawings and numbers, shared by every Loom
//! program that watches a running thing: a time chart as a canvas's operations (axes on
//! a nice scale, stacked bars, lines and areas that break where the data
//! has a gap, and a crosshair at the same moment on every chart with
//! each series' value in a box beside it), a sparkline with its area, and
//! numbers as people read them (counts, milliseconds, bytes, durations,
//! how long ago, the time of day).
//!
//!   time_chart_ops(#{ w, h, n, series, min, max, ylabel, xlabels, hover, readout })
//!
//! `series`: `#{ values, color, kind: "bars" | "line" | "area" | "dots", width,
//! base }` — `values` one per bin (`()` is a gap); a bar series' `base`
//! stacks it on another's values; an area is its colour, faint, under its
//! line. `min` and `max` fix the scale (a value above it is drawn at the
//! top with a tick: clipped, not lost). `ylabel(v)` spells an axis value;
//! `hover` is a bin index or `()`; `readout` the box's lines. A label the
//! one beside it already says (a range of no length, a scale of nothing
//! rounded) is drawn once.

// What a formatter answers for no value.
let NOTHING_TEXT = "–"
let ONE_MILLION = 1000000.0
let ONE_THOUSAND = 1000.0
// A count from here up is written in thousands (12.5k).
let COUNT_IN_THOUSANDS_FROM = 10000.0
let MILLISECONDS_A_SECOND = 1000.0
// Milliseconds from here up read as a duration (2 min).
let MILLISECONDS_AS_DURATION_FROM = 90000.0
// Milliseconds from here up keep one decimal of a second, not two.
let MILLISECONDS_ONE_DECIMAL_FROM = 10000.0
// An axis label under this many milliseconds keeps a decimal when it has one.
let AXIS_LABEL_DECIMAL_BELOW = 100.0
let BYTES_A_KILOBYTE = 1024.0
let BYTES_A_MEGABYTE = 1048576.0
let BYTES_A_GIGABYTE = 1073741824.0
let KILOBYTES_A_MEGABYTE = 1024.0
// Over 100 MB (in kilobytes) the megabytes lose their decimal.
let KILOBYTES_WHOLE_MEGABYTES_OVER = 102400.0
let SECONDS_A_MINUTE = 60.0
let SECONDS_AN_HOUR = 3600.0
let SECONDS_A_DAY = 86400.0
// A duration reads in seconds under 90 s, in minutes under 90 min, in
// hours under two days.
let DURATION_IN_SECONDS_BELOW = 90.0
let DURATION_IN_MINUTES_BELOW = 5400.0
let DURATION_IN_HOURS_BELOW = 172800.0
// Under this many seconds ago is "just now".
let JUST_NOW_BELOW_SECONDS = 5.0
// The room a scale leaves over the values it spans.
let NICE_RANGE_HEADROOM = 1.2
// The same units as whole numbers, for the clock's integer arithmetic.
let CLOCK_SECONDS_A_MINUTE = 60
let CLOCK_SECONDS_AN_HOUR = 3600
let CLOCK_SECONDS_A_DAY = 86400
// The length of the `+hh:mm` a timestamp ends with.
let ZONE_OFFSET_LENGTH = 6
// Where a chart's grid lines sit between the bottom and the top of its scale.
let TIME_CHART_GRID_FRACTIONS = [0.0, 0.5, 1.0]
// The readout box beside the crosshair: its width, a line's height, and
// its distance from the crosshair.
let READOUT_BOX_WIDTH = 148.0
let READOUT_LINE_HEIGHT = 15.0
let READOUT_BOX_GAP = 10.0
// The least a sparkline's scale may span, so a flat line divides by something.
let SPARK_SMALLEST_SPAN = 0.000001

/// A float, or 0.0 for anything that is not a number.
share fn num_of(value) -> Float = if typeof(value) == "Int" => to_float(value) else if typeof(value) == "Float" => value else => 0.0

/// `value` with `decimals` decimals.
share fn fixed(value, decimals) = str.fixed(num_of(value), decimals)

/// A count: 950, 9.5k, 1.2M; `–` for nothing.
share fn format_count(value) = {
    if value == () => NOTHING_TEXT else => {
        let number = num_of(value)
        let magnitude = math.abs(number)
        if magnitude >= ONE_MILLION => fixed(number / ONE_MILLION, 1) + "M"
        else if magnitude >= COUNT_IN_THOUSANDS_FROM => fixed(number / ONE_THOUSAND, 1) + "k"
        else if number == math.floor(number) => to_string(to_int(number))
        else => fixed(number, 1)
    }
}

/// Milliseconds: 12 ms, 1.24 s, 12.5 s.
share fn format_milliseconds(value) = {
    if value == () => NOTHING_TEXT else => {
        let milliseconds = num_of(value)
        if milliseconds >= MILLISECONDS_AS_DURATION_FROM => format_duration_seconds(milliseconds / MILLISECONDS_A_SECOND)
        else if milliseconds >= MILLISECONDS_ONE_DECIMAL_FROM => fixed(milliseconds / MILLISECONDS_A_SECOND, 1) + " s"
        else if milliseconds >= MILLISECONDS_A_SECOND => fixed(milliseconds / MILLISECONDS_A_SECOND, 2) + " s"
        else if milliseconds > 0.0 && milliseconds < 1.0 => fixed(milliseconds, 2) + " ms"
        // the server times in whole milliseconds: 0 is under one
        else if milliseconds <= 0.0 => "<1 ms"
        else => to_string(math.round(milliseconds)) + " ms"
    }
}

/// An axis label for milliseconds: 250ms, 1.5s.
share fn format_milliseconds_axis_label(value) = {
    let milliseconds = num_of(value)
    if milliseconds >= MILLISECONDS_A_SECOND => fixed(milliseconds / MILLISECONDS_A_SECOND, if milliseconds >= MILLISECONDS_ONE_DECIMAL_FROM => 0 else => 1) + "s"
    else if milliseconds < AXIS_LABEL_DECIMAL_BELOW && math.abs(milliseconds - math.round(milliseconds)) > 0.01 => fixed(milliseconds, 1) + "ms"
    else => to_string(math.round(milliseconds)) + "ms"
}

/// Bytes: 512 B, 12 KB, 3.4 MB, 1.25 GB.
share fn format_bytes(value) = {
    if value == () => NOTHING_TEXT else => {
        let byte_count = num_of(value)
        if byte_count >= BYTES_A_GIGABYTE => fixed(byte_count / BYTES_A_GIGABYTE, 2) + " GB"
        else if byte_count >= BYTES_A_MEGABYTE => fixed(byte_count / BYTES_A_MEGABYTE, 1) + " MB"
        else if byte_count >= BYTES_A_KILOBYTE => fixed(byte_count / BYTES_A_KILOBYTE, 0) + " KB"
        else => to_string(to_int(byte_count)) + " B"
    }
}

/// Kilobytes as megabytes, without the unit: 167, 12.4.
share fn format_kilobytes_as_megabytes(kilobytes) = if kilobytes == () => NOTHING_TEXT else => fixed(num_of(kilobytes) / KILOBYTES_A_MEGABYTE, if num_of(kilobytes) > KILOBYTES_WHOLE_MEGABYTES_OVER => 0 else => 1)

/// Seconds as the shortest honest unit: 45 s, 12 min, 3.5 h, 2.1 d.
share fn format_duration_seconds(duration) = {
    if duration == () => NOTHING_TEXT else => {
        let seconds = num_of(duration)
        if seconds < DURATION_IN_SECONDS_BELOW => to_string(math.round(seconds)) + " s"
        else if seconds < DURATION_IN_MINUTES_BELOW => to_string(math.round(seconds / SECONDS_A_MINUTE)) + " min"
        else if seconds < DURATION_IN_HOURS_BELOW => fixed(seconds / SECONDS_AN_HOUR, 1) + " h"
        else => fixed(seconds / SECONDS_A_DAY, 1) + " d"
    }
}

/// A percentage of `part` in `whole`: 42%.
share fn format_percent_of_whole(part, whole) = if num_of(whole) <= 0.0 => NOTHING_TEXT else => to_string(math.round(100.0 * num_of(part) / num_of(whole))) + "%"

/// A nice round number at or above `at_least` for an axis's top: 1, 2, 2.5, 5, 10 × 10ⁿ.
share fn nice_max(at_least) = {
    let value = num_of(at_least)
    if value <= 0.0 => 1.0 else => {
        let power_of_ten = math.pow(10.0, math.floor(math.log10(value)))
        let leading = value / power_of_ten
        (if leading <= 1.0 => 1.0 else if leading <= 2.0 => 2.0 else if leading <= 2.5 => 2.5 else if leading <= 5.0 => 5.0 else => 10.0) * power_of_ten
    }
}

/// A scale for values from `low` to `high` that need not start at zero:
/// `(bottom, top)` on round numbers, with the middle grid line round too.
share fn nice_range(low, high) = {
    let lowest = num_of(low)
    let highest = num_of(high)
    if highest <= lowest => (math.max(0.0, lowest - 1.0), lowest + 1.0) else => {
        let step = nice_max((highest - lowest) * NICE_RANGE_HEADROOM / 2.0)
        let bottom = math.max(0.0, math.floor(lowest / step) * step)
        let top = bottom + 2.0 * step
        if top >= highest => (bottom, top) else => (bottom, bottom + 2.0 * nice_max((highest - bottom) / 2.0))
    }
}

/// How long ago `seconds_ago` seconds was: just now, 40 s ago, 5 min ago, 3 h ago, 2 d ago.
share fn format_seconds_ago(seconds_ago) = {
    let seconds = num_of(seconds_ago)
    if seconds < JUST_NOW_BELOW_SECONDS => "just now"
    else if seconds < SECONDS_A_MINUTE => to_string(to_int(seconds)) + " s ago"
    else if seconds < SECONDS_AN_HOUR => to_string(to_int(seconds / SECONDS_A_MINUTE)) + " min ago"
    else if seconds < SECONDS_A_DAY => to_string(to_int(seconds / SECONDS_AN_HOUR)) + " h ago"
    else => to_string(to_int(seconds / SECONDS_A_DAY)) + " d ago"
}

/// Unix seconds of an ISO-8601 stamp (`2026-10-04T20:18:08.5+00:00`,
/// `…Z`, or a bare day), or () when it does not read (olang's
/// `dates.timestamp`, which keeps the offset).
share fn iso_secs(iso_stamp) = if typeof(iso_stamp) != "String" => () else => match dates.timestamp_s(iso_stamp) { Ok(seconds) => seconds, Err(reason) => () }

fn pad_to_two_digits(number) = if number < 10 => "0" + to_string(number) else => to_string(number)

/// The time of day `unix_seconds` reads in a zone `zone_minutes_east` minutes east of UTC:
/// `14:03:22`.
share fn clock_of(unix_seconds, zone_minutes_east) = {
    if unix_seconds == () => "" else => {
        let second_of_day = ((to_int(num_of(unix_seconds)) + zone_minutes_east * CLOCK_SECONDS_A_MINUTE) % CLOCK_SECONDS_A_DAY + CLOCK_SECONDS_A_DAY) % CLOCK_SECONDS_A_DAY
        pad_to_two_digits(second_of_day / CLOCK_SECONDS_AN_HOUR) + ":" + pad_to_two_digits(second_of_day % CLOCK_SECONDS_AN_HOUR / CLOCK_SECONDS_A_MINUTE) + ":" +
            pad_to_two_digits(second_of_day % CLOCK_SECONDS_A_MINUTE)
    }
}

/// `content` on one line (newlines become spaces), cut to `character_limit` characters
/// with an ellipsis.
share fn clip(content, character_limit) = {
    let raw = if typeof(content) == "String" => content else => show(content)
    let one_line = str.join(filter(str.split(str.replace(str.replace(raw, "\r", ""), "\n", " "), " "), (word) => word != ""), " ")
    if str.length(one_line) <= character_limit => one_line else => str.substring(one_line, 0, max(0, character_limit - 1)) + "…"
}

/// The local zone's offset from UTC, in minutes east (`clock_of`'s `zone_minutes_east`).
share fn local_tz() = {
    let stamp = dates.now()
    let stamp_length = str.length(stamp)
    if stamp_length < ZONE_OFFSET_LENGTH => 0 else => {
        let offset = str.substring(stamp, stamp_length - ZONE_OFFSET_LENGTH, stamp_length)
        let sign = if str.starts_with(offset, "-") => -1 else => 1
        let hours = unwrap_or(str.parse_int(str.substring(offset, 1, 3)), 0)
        let minutes = unwrap_or(str.parse_int(str.substring(offset, 4, 6)), 0)
        if str.substring(offset, 3, 4) != ":" => 0 else => sign * (hours * 60 + minutes)
    }
}

share let TIME_CHART_LEFT_MARGIN = 44.0
share let TIME_CHART_RIGHT_MARGIN = 8.0
share let TIME_CHART_TOP_MARGIN = 8.0
share let TIME_CHART_BOTTOM_MARGIN = 18.0

/// The bin under `x` (canvas pixels) in a chart `width` wide of `bin_count` bins, or ().
share fn chart_bin_at(x, width, bin_count) = {
    let inner_width = num_of(width) - TIME_CHART_LEFT_MARGIN - TIME_CHART_RIGHT_MARGIN
    if bin_count <= 0 || inner_width <= 0.0 || x < TIME_CHART_LEFT_MARGIN || x > num_of(width) - TIME_CHART_RIGHT_MARGIN => ()
    else => min(bin_count - 1, max(0, to_int((x - TIME_CHART_LEFT_MARGIN) / inner_width * to_float(bin_count))))
}

fn time_chart_series_max(series: [Any]) -> Float = {
    let mut largest = 0.0
    for one_series in series {
        let base = one_series.base
        for (index, value) in enumerate(one_series.values) {
            if value != () => { largest = math.max(largest, num_of(value) + (if base == () => 0.0 else => num_of(base[index]))) }
        }
    }
    largest
}

// Whether the x label at `index` is drawn: of labels that say the same in a
// row (a range of no length: 0.2 s, 0.2 s, 0.2 s), one — the first when
// they begin the axis, the last when they end it, else the first.
fn is_time_chart_x_label_drawn(labels: [Any], index: Int) -> Bool = {
    let label_count = len(labels)
    let mut run_start = index
    while run_start > 0 && labels[run_start - 1] == labels[index] { run_start = run_start - 1 }
    let mut run_end = index
    while run_end < label_count - 1 && labels[run_end + 1] == labels[index] { run_end = run_end + 1 }
    if run_start == run_end => true else if run_start == 0 => index == 0 else if run_end == label_count - 1 => index == label_count - 1 else => index == run_start
}

/// The operations of a chart (see the module's comment): its drawing,
/// and the crosshair over it.
share fn time_chart_ops(spec) = time_chart_base_ops(spec) + time_chart_cross_ops(spec)

/// The top of a chart's scale: `max`, else a nice number over its data.
share fn time_chart_top(spec) = if spec.max != () => num_of(spec.max) else => nice_max(time_chart_series_max(spec.series ?? []))

// The scale a chart draws on: `(width, height, bin_count, scale_bottom,
// scale_top, inner_width, inner_height, bin_width)`.
fn time_chart_scale(spec) = {
    let width = num_of(spec.w)
    let height = num_of(spec.h)
    let bin_count = spec.n
    let top = time_chart_top(spec)
    let scale_bottom = if spec.min != () => num_of(spec.min) else => 0.0
    let scale_top = if top <= scale_bottom => scale_bottom + 1.0 else => top
    let inner_width = math.max(1.0, width - TIME_CHART_LEFT_MARGIN - TIME_CHART_RIGHT_MARGIN)
    let inner_height = math.max(1.0, height - TIME_CHART_TOP_MARGIN - TIME_CHART_BOTTOM_MARGIN)
    (width, height, bin_count, scale_bottom, scale_top, inner_width, inner_height, inner_width / to_float(max(1, bin_count)))
}

/// A chart's drawing without the crosshair: what changes with the data,
/// not with the pointer (a page draws it once and the crosshair over it).
share fn time_chart_base_ops(spec) = {
    let width = num_of(spec.w)
    let height = num_of(spec.h)
    let bin_count = spec.n
    let series = spec.series ?? []
    let top = if spec.max != () => num_of(spec.max) else => nice_max(time_chart_series_max(series))
    let scale_bottom = if spec.min != () => num_of(spec.min) else => 0.0
    let scale_top = if top <= scale_bottom => scale_bottom + 1.0 else => top
    let ylabel = spec.ylabel ?? ((v) => to_string(to_int(v)))
    let inner_width = math.max(1.0, width - TIME_CHART_LEFT_MARGIN - TIME_CHART_RIGHT_MARGIN)
    let inner_height = math.max(1.0, height - TIME_CHART_TOP_MARGIN - TIME_CHART_BOTTOM_MARGIN)
    let bin_width = inner_width / to_float(max(1, bin_count))
    let bin_center_x = (i) => TIME_CHART_LEFT_MARGIN + (to_float(i) + 0.5) * bin_width
    let y_of = (v) => TIME_CHART_TOP_MARGIN + inner_height - math.min(1.0, math.max(0.0, (num_of(v) - scale_bottom) / (scale_top - scale_bottom))) * inner_height
    // the grid and the axis labels; a label the one under it already says
    // (a small scale rounded by its format: 0, 0, 1) is not said twice
    let y_labels = map(TIME_CHART_GRID_FRACTIONS, (fraction) => ylabel(scale_bottom + (scale_top - scale_bottom) * fraction))
    let grid = fold(enumerate(TIME_CHART_GRID_FRACTIONS), [], (grid_so_far, index_and_fraction) => {
        let line_y = y_of(scale_bottom + (scale_top - scale_bottom) * index_and_fraction[1])
        let said = index_and_fraction[0] > 0 && y_labels[index_and_fraction[0]] == y_labels[index_and_fraction[0] - 1]
        grid_so_far + [{ op: "line", x1: TIME_CHART_LEFT_MARGIN, y1: line_y, x2: TIME_CHART_LEFT_MARGIN + inner_width, y2: line_y, color: "hairline", width: 1 }] +
            (if said => [] else => [{ op: "text", x: TIME_CHART_LEFT_MARGIN - 6.0, y: line_y - 7.0, text: y_labels[index_and_fraction[0]], size: 10, align: "end", color: "muted" }])
    })
    let x_label_texts = spec.xlabels ?? []
    let label_count = len(x_label_texts)
    let xlabels = filter(map(enumerate(x_label_texts), (index_and_label) => if !is_time_chart_x_label_drawn(x_label_texts, index_and_label[0]) => () else => {
        let fraction_across = if label_count <= 1 => 0.5 else => to_float(index_and_label[0]) / to_float(label_count - 1)
        { op: "text", x: TIME_CHART_LEFT_MARGIN + fraction_across * inner_width, y: height - 14.0, text: index_and_label[1], size: 10, color: "muted",
           align: if index_and_label[0] == 0 => "start" else if index_and_label[0] == label_count - 1 => "end" else => "center" }
    }), (o) => o != ())
    let marks = fold(series, [], (marks_so_far, one_series) => {
        let series_values = one_series.values
        let color = one_series.color ?? "accent"
        let kind = one_series.kind ?? "line"
        let base = one_series.base
        if kind == "dots" => marks_so_far + filter(map(enumerate(series_values), (index_and_value) => if index_and_value[1] == () => () else =>
            { op: "circle", cx: bin_center_x(index_and_value[0]), cy: y_of(index_and_value[1]), r: 2.5, fill: color }), (o) => o != ())
        else if kind == "bars" => marks_so_far + filter(map(enumerate(series_values), (index_and_value) => {
            let (index, value) = (index_and_value[0], index_and_value[1])
            let base_value = if base == () => 0.0 else => num_of(base[index])
            if value == () || num_of(value) <= 0.0 => () else => {
                let bar_top = y_of(base_value + num_of(value))
                let bar_bottom = y_of(base_value)
                { op: "rect", x: TIME_CHART_LEFT_MARGIN + to_float(index) * bin_width + 0.5, y: bar_top, w: math.max(1.0, bin_width - 1.0), h: math.max(1.0, bar_bottom - bar_top), fill: color }
            }
        }), (o) => o != ())
        else => {
            // runs of values between gaps, each a path
            let mut runs = []
            let mut current_run = []
            for (i, value) in enumerate(series_values) {
                if value == () => { if len(current_run) > 0 => { runs = runs + [current_run]; current_run = [] } }
                else => { current_run = current_run + [(bin_center_x(i), y_of(value))] }
            }
            if len(current_run) > 0 => { runs = runs + [current_run] }
            // a value over the scale: a tick at the top where it left
            let over_ticks = filter(map(enumerate(series_values), (index_and_value) => if index_and_value[1] == () || num_of(index_and_value[1]) <= scale_top => () else =>
                { op: "line", x1: bin_center_x(index_and_value[0]) - 3.0, y1: TIME_CHART_TOP_MARGIN + 1.0, x2: bin_center_x(index_and_value[0]) + 3.0, y2: TIME_CHART_TOP_MARGIN + 1.0, color: color, width: 2 }), (o) => o != ())
            marks_so_far + over_ticks + fold(runs, [], (paths_so_far, run_points) => {
                let area = if kind == "area" && len(run_points) > 1 => [{ op: "path", points: run_points + [(run_points[len(run_points) - 1][0], TIME_CHART_TOP_MARGIN + inner_height), (run_points[0][0], TIME_CHART_TOP_MARGIN + inner_height)], close: true,
                                                                   fill: one_series.fill ?? color + "/14" }] else => []
                let line = if len(run_points) == 1 => [{ op: "circle", cx: run_points[0][0], cy: run_points[0][1], r: 1.5, fill: color }]
                           else => [{ op: "path", points: run_points, stroke: color, width: one_series.width ?? 1.5 }]
                paths_so_far + area + line
            })
        }
    })
    grid + xlabels + marks
}

/// The crosshair at `hover` with each series' value and the readout's
/// box: what changes as the pointer moves.
share fn time_chart_cross_ops(spec) = {
    let (width, height, bin_count, scale_bottom, scale_top, inner_width, inner_height, bin_width) = time_chart_scale(spec)
    let series = spec.series ?? []
    let bin_center_x = (i) => TIME_CHART_LEFT_MARGIN + (to_float(i) + 0.5) * bin_width
    let y_of = (v) => TIME_CHART_TOP_MARGIN + inner_height - math.min(1.0, math.max(0.0, (num_of(v) - scale_bottom) / (scale_top - scale_bottom))) * inner_height
    let hover = spec.hover
    let cross = if hover == () || hover < 0 || hover >= bin_count => [] else => {
        let hover_x = bin_center_x(hover)
        let dots = fold(series, [], (dots_so_far, one_series) => {
            let value = one_series.values[hover]
            if one_series.kind ?? "line" == "bars" || value == () => dots_so_far
            else => dots_so_far + [{ op: "circle", cx: hover_x, cy: y_of(value), r: 3, fill: one_series.color ?? "accent", stroke: "bg", width: 1.5 }]
        })
        let lines = spec.readout ?? []
        let box_width = READOUT_BOX_WIDTH
        let box_height = 8.0 + READOUT_LINE_HEIGHT * to_float(len(lines))
        let box_x = if hover_x + READOUT_BOX_GAP + box_width > width - TIME_CHART_RIGHT_MARGIN => hover_x - READOUT_BOX_GAP - box_width else => hover_x + READOUT_BOX_GAP
        let box = if len(lines) == 0 => [] else => [{ op: "rect", x: box_x, y: TIME_CHART_TOP_MARGIN + 2.0, w: box_width, h: box_height, radius: 6, fill: "raised", stroke: "border", width: 1 }] +
            map(enumerate(lines), (index_and_line) => { op: "text", x: box_x + 8.0, y: TIME_CHART_TOP_MARGIN + 6.0 + READOUT_LINE_HEIGHT * to_float(index_and_line[0]), text: index_and_line[1], size: 11,
                color: if index_and_line[0] == 0 => "muted" else => "fg" })
        [{ op: "line", x1: hover_x, y1: TIME_CHART_TOP_MARGIN, x2: hover_x, y2: TIME_CHART_TOP_MARGIN + inner_height, color: "border", width: 1 }] + dots + box
    }
    cross
}


/// A sparkline's operations: one line (and its area) over `values`, from
/// zero, or (`zero` false) over the range the values span — a slow climb
/// of memory shows as a climb.
share fn spark_area_ops(values, width, height, color, zero = true) = {
    let present_values = filter(values, (v) => v != ())
    let value_count = len(values)
    if value_count < 2 || len(present_values) == 0 => [] else => {
        let highest = fold(present_values, 0.0, (highest_so_far, v) => math.max(highest_so_far, num_of(v)))
        let (bottom, top) = if zero => (0.0, math.max(SPARK_SMALLEST_SPAN, highest))
                            else => nice_range(fold(present_values, highest, (lowest_so_far, v) => math.min(lowest_so_far, num_of(v))), highest)
        let span = math.max(SPARK_SMALLEST_SPAN, top - bottom)
        let line_points = filter(map(enumerate(values), (index_and_value) => if index_and_value[1] == () => ()
            else => (to_float(index_and_value[0]) / to_float(value_count - 1) * width, height - 1.0 - (num_of(index_and_value[1]) - bottom) / span * (height - 2.0))), (p) => p != ())
        if len(line_points) < 2 => [] else => [{ op: "path", points: line_points + [(line_points[len(line_points) - 1][0], height), (line_points[0][0], height)], close: true, fill: color + "/14" },
                                        { op: "path", points: line_points, stroke: color, width: 1.5 }]
    }
}

test "the bin under the pointer" {
    assert_eq(chart_bin_at(44.0, 444.0, 10), 0)
    assert_eq(chart_bin_at(435.0, 444.0, 10), 9)
    assert_eq(chart_bin_at(10.0, 444.0, 10), ())
}

test "a gap breaks a line into two paths" {
    let ops = time_chart_ops({ w: 300, h: 120, n: 5, series: [{ values: [1, 2, (), 3, 4], kind: "line" }] })
    assert_eq(len(filter(ops, (o) => o.op == "path")), 2)
}

test "a scale that does not start at zero places values within it" {
    let ops = time_chart_ops({ w: 300, h: 120, n: 2, min: 400.0, max: 420.0, series: [{ values: [400.0, 420.0], kind: "line" }] })
    let path = filter(ops, (o) => o.op == "path")[0]
    let pts = path.points
    assert_eq(pts[0][1], TIME_CHART_TOP_MARGIN + (120.0 - TIME_CHART_TOP_MARGIN - TIME_CHART_BOTTOM_MARGIN))
    assert_eq(pts[1][1], TIME_CHART_TOP_MARGIN)
}

test "a value over a fixed scale is marked at the top" {
    let ops = time_chart_ops({ w: 300, h: 120, n: 3, max: 10.0, series: [{ values: [1.0, 50.0, 2.0], kind: "line", color: "warn" }] })
    assert_eq(len(filter(ops, (o) => o.op == "line" && o.color == "warn")), 1)
}

test "counts, milliseconds, bytes, durations" {
    assert_eq(format_count(950), "950")
    assert_eq(format_count(12500), "12.5k")
    assert_eq(format_count(2400000), "2.4M")
    assert_eq(format_milliseconds(12), "12 ms")
    assert_eq(format_milliseconds(1240), "1.24 s")
    assert_eq(format_milliseconds(0.42), "0.42 ms")
    assert_eq(format_milliseconds(0), "<1 ms")
    assert_eq(format_milliseconds_axis_label(12.5), "12.5ms")
    assert_eq(format_milliseconds_axis_label(25.0), "25ms")
    assert_eq(clock_of(iso_secs("2026-10-05T02:32:11.9+00:00"), -300), "21:32:11")
    assert_eq(nice_range(405.0, 410.0), (405.0, 415.0))
    assert_eq(nice_range(0.0, 7.0), (0.0, 10.0))
    assert_eq(format_bytes(3565158), "3.4 MB")
    assert_eq(format_duration_seconds(45), "45 s")
    assert_eq(clip("a\n\n- [x] b", 40), "a - [x] b")
    assert_eq(format_duration_seconds(720), "12 min")
    assert_eq(nice_max(37), 50.0)
    assert_eq(nice_max(0), 1.0)
    assert_eq(clip("abcdef", 4), "abc…")
    assert_eq(iso_secs("1970-01-02T00:00:00+00:00"), 86400)
    assert_eq(iso_secs("2026-10-04T20:18:08.507558+00:00") - iso_secs("2026-10-04T15:18:08.507505-05:00"), 0)
}
