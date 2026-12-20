//! A time chart's axes (lib/charts.ol): a range of no length or one
//! point says each label once — the same seconds three times along the
//! bottom, or 0 twice up the side, are drawn as one — while an ordinary
//! range draws every label where it always has.
use lib.charts { time_chart_base_ops, time_chart_ops }

fn text_labels(operations) = map(filter(operations, (o) => o.op == "text"), (o) => o.text)
fn line_count(operations) = len(filter(operations, (o) => o.op == "line"))
fn chart_spec(series, x_labels, y_label) = { w: 400.0, h: 120.0, n: len(series[0].values), series: series, xlabels: x_labels, ylabel: y_label }

test "an ordinary range: three labels each way, as before" {
    let operations = time_chart_base_ops(chart_spec([{ values: [1.0, 4.0, 9.0, 3.0], kind: "line" }], ["0 s", "1.5 s", "3.0 s"], (v) => str.fixed(v, 0)))
    assert_eq(text_labels(operations), ["0", "5", "10", "0 s", "1.5 s", "3.0 s"])
    assert_eq(line_count(operations), 3)
    let x_axis_labels = filter(operations, (o) => o.op == "text" && str.ends_with(o.text, " s"))
    assert_eq(map(x_axis_labels, (o) => o.align), ["start", "center", "end"])
}

test "a range of no length: the moment said once, at the axis's start" {
    let operations = time_chart_base_ops(chart_spec([{ values: [5.0], kind: "bars" }], ["0.2 s", "0.2 s", "0.2 s"], (v) => str.fixed(v, 0)))
    let x_axis_labels = filter(operations, (o) => o.op == "text" && str.ends_with(o.text, " s"))
    assert_eq(len(x_axis_labels), 1)
    assert_eq(x_axis_labels[0].align, "start")
}

test "labels that repeat at the end keep the end's; in the middle, the first" {
    let at = (labels) => map(filter(time_chart_base_ops(chart_spec([{ values: [1.0, 2.0], kind: "line" }], labels, (v) => str.fixed(v, 0))),
                               (o) => o.op == "text" && str.ends_with(o.text, "s")), (o) => (o.text, o.align))
    assert_eq(at(["0 s", "1 s", "1 s"]), [("0 s", "start"), ("1 s", "end")])
    assert_eq(at(["0 s", "0 s", "1 s"]), [("0 s", "start"), ("1 s", "end")])
    assert_eq(at(["0 s", "1 s", "1 s", "2 s"]), [("0 s", "start"), ("1 s", "center"), ("2 s", "end")])
}

test "a scale of nothing: the grid drawn, each value said once" {
    // every value zero, a percentage rounded to whole numbers: 0%, 0%, 1% before
    let operations = time_chart_base_ops(chart_spec([{ values: [0.0, 0.0], kind: "area" }], [], (v) => str.fixed(v, 0) + "%"))
    assert_eq(text_labels(operations), ["0%", "1%"])
    assert_eq(line_count(operations), 3)
    // a count: 0, 0, 1 → 0, 1
    let count_operations = time_chart_ops(chart_spec([{ values: [(), ()], kind: "line" }], [], (v) => to_string(to_int(v))))
    assert_eq(text_labels(count_operations), ["0", "1"])
}
