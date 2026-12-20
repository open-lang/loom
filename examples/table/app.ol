//! table — a million rows, sortable, scrolled by wheel and keys: only the
//! rows on screen are laid out or asked for (SPEC L2's done-when).
use lib.view { window, column, row, heading, text, table_view }
use lib.commands { command }

share let ROWS = 1000000

share let COLUMNS = [
    { title: "Order", width: 120 },
    { title: "Customer", width: "fill:2" },
    { title: "Region", width: "fill" },
    { title: "Total", width: 120, align: "end" }
]

let REGIONS = ["North", "South", "East", "West", "Central"]
let NAMES = ["Ada", "Grace", "Alan", "Katherine", "Edsger", "Barbara", "Frances", "Margaret", "Dennis", "Ken"]

// The row shown at position `i` under the sort: ascending by order
// number, or descending.
fn order_at(m, i) = if m.desc => ROWS - 1 - i else => i

fn cell_of(n, j) = if j == 0 => "#" + to_string(100000 + n)
    else if j == 1 => NAMES[n % 10] + " " + to_string(n % 97)
    else if j == 2 => REGIONS[(n / 7) % 5]
    else => to_string((n * 37) % 100000 / 100) + "." + to_string(10 + (n * 13) % 90)

share fn init(args) = ({ at: 0, desc: false }, [])

share fn update(m, msg) = match msg.tag {
    "select" => (map_set(m, "at", msg.arg), []),
    "sort" => (if msg.arg == 0 => map_set(m, "desc", !m.desc) else => m, []),
    _ => (m, [])
}

share fn view(m) = window("main", { title: "Orders", size: (720, 520), min: (480, 320) },
    column({ pad: 20, gap: 12 }, [
        heading(1, "Orders"),
        text("count", to_string(ROWS) + " orders · order " + cell_of(order_at(m, m.at), 0) + " selected", { muted: true }),
        table_view("orders", COLUMNS, { count: ROWS, cell: (i, j) => cell_of(order_at(m, i), j) },
                   m.at, "select", { name: "Orders", on_sort: "sort", sort: (0, if m.desc => "desc" else => "asc") })
    ]))

share let PROGRAM = { name: "Orders", module: "examples.table.app", rtl: true, faces: ["window", "terminal"], init: init, update: update, view: view, handles: ["select", "sort"] }
