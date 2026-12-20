//! icons — a small set of line icons drawn as canvas operations, so they
//! are the same on every machine and in every theme (no icon font, no
//! emoji): the disclosure chevrons, a folder, documents, a close mark,
//! a dot, the problem marks, a magnifier. Each is drawn on a 16-unit grid
//! and scaled to the box asked for; strokes keep their width.
//!
//!     icon("nav:i", "folder", #{ "size": 16, "color": "accent" })
//!     icon_ops("chevron.right", x, y, 16, "muted")   // into a canvas or a placed row
//!
//! The names: `chevron.right`, `chevron.left`, `chevron.down`, `folder`, `doc`,
//! `doc.text`, `doc.code`, `doc.config`, `doc.notebook` (prose over
//! code: a notebook), `xmark`, `dot`, `xmark.circle`,
//! `checkmark.circle`, `warning`, `info`, `magnifier`, `sidebar`,
//! `package` (a project), `eye`, `line.3.horizontal.decrease` (a
//! filter), `arrow.up`, `arrow.down`, `plus.square`, `chart.bar` (a
//! chart made of a table), `branch` (a repository's branch), `olang` (olang's
//! mark), `book` (an open book), and `letter.<L>` (a
//! letter in a rounded square: a symbol's kind). An unknown name draws
//! nothing.

/// Every icon's name.
share let ICON_NAMES = ["chevron.right", "chevron.left", "chevron.down", "chevron.up", "folder", "doc", "doc.text", "doc.code", "doc.config", "doc.notebook", "xmark", "dot",
                        "xmark.circle", "checkmark.circle", "warning", "info", "magnifier", "sidebar", "package", "clock",
                        "panel.minimize", "panel.maximize", "panel.restore", "stop", "ellipsis", "arrow.clockwise", "tray.down", "trash",
                        "doc.on.doc", "arrow.up.left.and.arrow.down.right", "eye.slash", "eye", "line.3.horizontal.decrease", "arrow.up", "arrow.down", "plus.square", "chart.bar", "branch", "text.wrap", "olang",
                        "speaker", "speaker.slash", "panel.bottom", "doc.plus", "folder.plus", "locate", "rows.expand", "rows.collapse", "book"]

// The grid every icon is drawn on, a line's width on it, and the prefix
// of a letter icon's name (`letter.F`).
let ICON_GRID = 16.0
let ICON_STROKE_WIDTH = 1.25
let ICON_LETTER_PREFIX = "letter."

// A file's extension says its icon.
let NOTEBOOK_EXTENSION = "olmd"
let CODE_EXTENSIONS = ["ol", "rs", "go", "py", "js", "ts", "c", "h", "zig", "sh", "swift"]
let TEXT_EXTENSIONS = ["md", "txt", "rst"]
let CONFIG_EXTENSIONS = ["toml", "json", "yaml", "yml", "lock", "ini", "cfg"]

// A point of the 16-unit grid placed in the box at (x, y) of size `side`.
fn icon_grid_point(x, y, side, grid_x, grid_y) = (x + grid_x * side / ICON_GRID, y + grid_y * side / ICON_GRID)

fn icon_stroke_path(x, y, side, points, color, stroke_width, close = false) = { op: "path", points: map(points, (point) => icon_grid_point(x, y, side, point[0], point[1])), stroke: color, width: stroke_width, close: close }

fn icon_filled_path(x, y, side, points, color) = { op: "path", points: map(points, (point) => icon_grid_point(x, y, side, point[0], point[1])), fill: color, close: true }

fn icon_line(x, y, side, start, finish, color, stroke_width) = { op: "line", x1: x + start[0] * side / ICON_GRID, y1: y + start[1] * side / ICON_GRID, x2: x + finish[0] * side / ICON_GRID, y2: y + finish[1] * side / ICON_GRID, color: color, width: stroke_width }

fn icon_circle(x, y, side, center_x, center_y, radius, color, filled, stroke_width = 1.2) = if filled => { op: "circle", cx: x + center_x * side / ICON_GRID, cy: y + center_y * side / ICON_GRID, r: radius * side / ICON_GRID, fill: color }
    else => { op: "circle", cx: x + center_x * side / ICON_GRID, cy: y + center_y * side / ICON_GRID, r: radius * side / ICON_GRID, stroke: color, width: stroke_width }

// A page with its corner folded.
fn icon_folded_page(x, y, side, color, stroke_width) = [
    icon_stroke_path(x, y, side, [(3.5, 1.5), (9.5, 1.5), (12.5, 4.5), (12.5, 14.5), (3.5, 14.5)], color, stroke_width, true),
    icon_stroke_path(x, y, side, [(9.5, 1.5), (9.5, 4.5), (12.5, 4.5)], color, stroke_width)
]

/// Icon `name`'s canvas operations in the box at `(left, top)`, `size` square,
/// drawn in `color` (a token or a colour).
share fn icon_ops(name, left, top, size = 16, color = "muted") = {
    let x = to_float(left)
    let y = to_float(top)
    let side = to_float(size)
    let stroke_width = max(1.0, ICON_STROKE_WIDTH * side / ICON_GRID)
    match name {
        "chevron.right" => [icon_stroke_path(x, y, side, [(6.25, 4.0), (10.25, 8.0), (6.25, 12.0)], color, stroke_width * 1.15)],
        // a window with its bottom panel: the frame, the panel's edge
        "panel.bottom" => [{ op: "rect", x: x + 2.25 * side / ICON_GRID, y: y + 2.75 * side / ICON_GRID, w: 11.5 * side / ICON_GRID, h: 10.5 * side / ICON_GRID, radius: 2.0 * side / ICON_GRID, stroke: color, width: stroke_width },
                           icon_line(x, y, side, (2.5, 9.75), (13.5, 9.75), color, stroke_width)],
        "speaker" => [icon_filled_path(x, y, side, [(1.5, 6.0), (4.0, 6.0), (7.5, 3.0), (7.5, 13.0), (4.0, 10.0), (1.5, 10.0)], color),
                      icon_stroke_path(x, y, side, [(9.43, 5.7), (10.22, 6.73), (10.5, 8.0), (10.22, 9.27), (9.43, 10.3)], color, stroke_width),
                      icon_stroke_path(x, y, side, [(11.04, 3.79), (12.48, 5.68), (13.0, 8.0), (12.48, 10.32), (11.04, 12.21)], color, stroke_width)],
        "speaker.slash" => [icon_filled_path(x, y, side, [(1.5, 6.0), (4.0, 6.0), (7.5, 3.0), (7.5, 13.0), (4.0, 10.0), (1.5, 10.0)], color),
                            icon_line(x, y, side, (10.5, 6.0), (14.5, 10.0), color, stroke_width), icon_line(x, y, side, (14.5, 6.0), (10.5, 10.0), color, stroke_width)],
        "chevron.left" => [icon_stroke_path(x, y, side, [(9.75, 4.0), (5.75, 8.0), (9.75, 12.0)], color, stroke_width * 1.15)],
        "chevron.down" => [icon_stroke_path(x, y, side, [(4.0, 6.25), (8.0, 10.25), (12.0, 6.25)], color, stroke_width * 1.15)],
        "chevron.up" => [icon_stroke_path(x, y, side, [(4.0, 9.75), (8.0, 5.75), (12.0, 9.75)], color, stroke_width * 1.15)],
        "folder" => [
            // the tab, then the body over it: a filled folder, as a sidebar shows one
            icon_filled_path(x, y, side, [(1.5, 4.0), (1.9, 3.0), (2.6, 2.6), (6.0, 2.6), (6.8, 3.0), (7.6, 4.2), (13.4, 4.2), (14.1, 4.6), (14.5, 5.4), (14.5, 6.0), (1.5, 6.0)], color),
            icon_filled_path(x, y, side, [(1.5, 6.6), (14.5, 6.6), (14.5, 12.4), (14.1, 13.1), (13.4, 13.5), (2.6, 13.5), (1.9, 13.1), (1.5, 12.4)], color)
        ],
        "doc" => icon_folded_page(x, y, side, color, stroke_width),
        // a page with a plus at its foot: a new file
        "doc.plus" => [icon_stroke_path(x, y, side, [(8.5, 14.5), (3.5, 14.5), (3.5, 1.5), (9.0, 1.5), (12.0, 4.5), (12.0, 8.5)], color, stroke_width),
                       icon_line(x, y, side, (12.0, 9.75), (12.0, 14.75), color, stroke_width), icon_line(x, y, side, (9.5, 12.25), (14.5, 12.25), color, stroke_width)],
        // a folder's outline with a plus at its corner: a new folder
        "folder.plus" => [icon_stroke_path(x, y, side, [(8.5, 13.0), (1.5, 13.0), (1.5, 3.0), (6.0, 3.0), (7.5, 4.6), (14.5, 4.6), (14.5, 8.5)], color, stroke_width),
                          icon_line(x, y, side, (12.0, 9.75), (12.0, 14.75), color, stroke_width), icon_line(x, y, side, (9.5, 12.25), (14.5, 12.25), color, stroke_width)],
        // a crosshair: the file shown, found
        "locate" => [icon_circle(x, y, side, 8.0, 8.0, 4.4, color, false, stroke_width), icon_circle(x, y, side, 8.0, 8.0, 1.3, color, true),
                     icon_line(x, y, side, (8.0, 0.8), (8.0, 3.4), color, stroke_width), icon_line(x, y, side, (8.0, 12.6), (8.0, 15.2), color, stroke_width),
                     icon_line(x, y, side, (0.8, 8.0), (3.4, 8.0), color, stroke_width), icon_line(x, y, side, (12.6, 8.0), (15.2, 8.0), color, stroke_width)],
        // chevrons apart: every folder opened; together: every one closed
        // (a rule through the middle: chevrons going from it, or to it)
        "rows.expand" => [icon_line(x, y, side, (2.5, 8.0), (13.5, 8.0), color, stroke_width), icon_stroke_path(x, y, side, [(5.25, 5.0), (8.0, 2.25), (10.75, 5.0)], color, stroke_width),
                          icon_stroke_path(x, y, side, [(5.25, 11.0), (8.0, 13.75), (10.75, 11.0)], color, stroke_width)],
        "rows.collapse" => [icon_line(x, y, side, (2.5, 8.0), (13.5, 8.0), color, stroke_width), icon_stroke_path(x, y, side, [(5.25, 2.25), (8.0, 5.0), (10.75, 2.25)], color, stroke_width),
                            icon_stroke_path(x, y, side, [(5.25, 13.75), (8.0, 11.0), (10.75, 13.75)], color, stroke_width)],
        "doc.text" => icon_folded_page(x, y, side, color, stroke_width) + [icon_line(x, y, side, (5.5, 7.5), (10.5, 7.5), color, stroke_width), icon_line(x, y, side, (5.5, 10.0), (10.5, 10.0), color, stroke_width),
                                                    icon_line(x, y, side, (5.5, 12.5), (8.5, 12.5), color, stroke_width)],
        "doc.code" => icon_folded_page(x, y, side, color, stroke_width) + [icon_stroke_path(x, y, side, [(6.6, 8.0), (5.2, 9.75), (6.6, 11.5)], color, stroke_width), icon_stroke_path(x, y, side, [(9.4, 8.0), (10.8, 9.75), (9.4, 11.5)], color, stroke_width)],
        "doc.config" => icon_folded_page(x, y, side, color, stroke_width) + [icon_circle(x, y, side, 8.0, 9.75, 2.0, color, false, stroke_width), icon_line(x, y, side, (8.0, 6.6), (8.0, 7.4), color, stroke_width),
                                                      icon_line(x, y, side, (8.0, 12.1), (8.0, 12.9), color, stroke_width)],
        // a notebook: lines of prose over a cell's brackets
        "doc.notebook" => icon_folded_page(x, y, side, color, stroke_width) + [icon_line(x, y, side, (5.5, 6.5), (10.5, 6.5), color, stroke_width), icon_line(x, y, side, (5.5, 8.75), (9.0, 8.75), color, stroke_width),
                                                        icon_stroke_path(x, y, side, [(6.6, 10.6), (5.4, 11.9), (6.6, 13.2)], color, stroke_width), icon_stroke_path(x, y, side, [(9.4, 10.6), (10.6, 11.9), (9.4, 13.2)], color, stroke_width)],
        "xmark" => [icon_line(x, y, side, (4.75, 4.75), (11.25, 11.25), color, stroke_width), icon_line(x, y, side, (11.25, 4.75), (4.75, 11.25), color, stroke_width)],
        "dot" => [icon_circle(x, y, side, 8.0, 8.0, 3.5, color, true)],
        // a branch: a line down from one commit, another forking off it
        // olang's mark: a ring with a bar through it (branding/mark.svg),
        // its weight the mark's own, not a line icon's
        "olang" => [icon_circle(x, y, side, 8.0, 8.0, 5.25, color, false, 2.1 * side / ICON_GRID),
                    { op: "rect", x: x + 1.06 * side / ICON_GRID, y: y + 7.19 * side / ICON_GRID, w: 13.88 * side / ICON_GRID, h: 1.62 * side / ICON_GRID,
                       radius: 0.81 * side / ICON_GRID, fill: color }],
        "branch" => [icon_circle(x, y, side, 4.5, 3.5, 1.8, color, false, stroke_width), icon_circle(x, y, side, 4.5, 12.5, 1.8, color, false, stroke_width), icon_circle(x, y, side, 11.5, 5.0, 1.8, color, false, stroke_width),
                     icon_line(x, y, side, (4.5, 5.3), (4.5, 10.7), color, stroke_width), icon_stroke_path(x, y, side, [(11.5, 6.8), (11.5, 8.0), (4.6, 10.6)], color, stroke_width)],
        "xmark.circle" => [icon_circle(x, y, side, 8.0, 8.0, 6.25, color, false, stroke_width), icon_line(x, y, side, (5.9, 5.9), (10.1, 10.1), color, stroke_width), icon_line(x, y, side, (10.1, 5.9), (5.9, 10.1), color, stroke_width)],
        "warning" => [icon_stroke_path(x, y, side, [(8.0, 1.9), (14.6, 13.6), (1.4, 13.6)], color, stroke_width, true), icon_line(x, y, side, (8.0, 6.0), (8.0, 9.6), color, stroke_width),
                      icon_circle(x, y, side, 8.0, 11.7, 0.85, color, true)],
        "info" => [icon_circle(x, y, side, 8.0, 8.0, 6.25, color, false, stroke_width), icon_line(x, y, side, (8.0, 7.2), (8.0, 11.4), color, stroke_width), icon_circle(x, y, side, 8.0, 5.0, 0.85, color, true)],
        "package" => [icon_stroke_path(x, y, side, [(8.0, 1.8), (14.0, 5.0), (14.0, 11.2), (8.0, 14.4), (2.0, 11.2), (2.0, 5.0)], color, stroke_width, true),
                      icon_stroke_path(x, y, side, [(2.0, 5.0), (8.0, 8.2), (14.0, 5.0)], color, stroke_width), icon_line(x, y, side, (8.0, 8.2), (8.0, 14.4), color, stroke_width)],
        "checkmark.circle" => [icon_circle(x, y, side, 8.0, 8.0, 6.25, color, false, stroke_width), icon_stroke_path(x, y, side, [(5.2, 8.3), (7.2, 10.2), (10.9, 6.1)], color, stroke_width)],
        "clock" => [icon_circle(x, y, side, 8.0, 8.0, 6.25, color, false, stroke_width), icon_stroke_path(x, y, side, [(8.0, 4.6), (8.0, 8.0), (10.6, 9.6)], color, stroke_width)],
        // an open book: two pages from its spine
        "book" => [icon_stroke_path(x, y, side, [(8.0, 4.6), (5.6, 3.3), (2.2, 3.3), (2.2, 12.0), (5.6, 12.0), (8.0, 13.2)], color, stroke_width),
                   icon_stroke_path(x, y, side, [(8.0, 4.6), (10.4, 3.3), (13.8, 3.3), (13.8, 12.0), (10.4, 12.0), (8.0, 13.2)], color, stroke_width),
                   icon_line(x, y, side, (8.0, 4.6), (8.0, 13.2), color, stroke_width)],
        "magnifier" => [icon_circle(x, y, side, 6.9, 6.9, 4.4, color, false, stroke_width), icon_line(x, y, side, (10.1, 10.1), (14.0, 14.0), color, stroke_width * 1.2)],
        "sidebar" => [{ op: "rect", x: x + 1.5 * side / ICON_GRID, y: y + 2.5 * side / ICON_GRID, w: 13.0 * side / ICON_GRID, h: 11.0 * side / ICON_GRID, radius: 2.0 * side / ICON_GRID, stroke: color, width: stroke_width },
                      icon_line(x, y, side, (6.0, 2.5), (6.0, 13.5), color, stroke_width)],
        // a panel's window controls: down to its header, up to fill, back
        "panel.minimize" => [icon_line(x, y, side, (3.5, 11.5), (12.5, 11.5), color, stroke_width * 1.1)],
        "panel.maximize" => [icon_stroke_path(x, y, side, [(9.25, 2.75), (13.25, 2.75), (13.25, 6.75)], color, stroke_width), icon_line(x, y, side, (13.0, 3.0), (9.0, 7.0), color, stroke_width),
                             icon_stroke_path(x, y, side, [(6.75, 13.25), (2.75, 13.25), (2.75, 9.25)], color, stroke_width), icon_line(x, y, side, (3.0, 13.0), (7.0, 9.0), color, stroke_width)],
        "panel.restore" => [icon_stroke_path(x, y, side, [(13.25, 6.75), (9.25, 6.75), (9.25, 2.75)], color, stroke_width), icon_line(x, y, side, (9.5, 6.5), (13.5, 2.5), color, stroke_width),
                            icon_stroke_path(x, y, side, [(2.75, 9.25), (6.75, 9.25), (6.75, 13.25)], color, stroke_width), icon_line(x, y, side, (6.5, 9.5), (2.5, 13.5), color, stroke_width)],
        // a run's stop: a rounded square, filled
        "stop" => [{ op: "rect", x: x + 4.0 * side / ICON_GRID, y: y + 4.0 * side / ICON_GRID, w: 8.0 * side / ICON_GRID, h: 8.0 * side / ICON_GRID, radius: 1.5 * side / ICON_GRID, fill: color }],
        // more of something: three dots
        "ellipsis" => [icon_circle(x, y, side, 3.5, 8.0, 1.25, color, true), icon_circle(x, y, side, 8.0, 8.0, 1.25, color, true), icon_circle(x, y, side, 12.5, 8.0, 1.25, color, true)],
        // again: an open circle with its arrowhead
        "arrow.clockwise" => [icon_stroke_path(x, y, side, [(12.6, 9.2), (11.9, 11.3), (10.4, 12.8), (8.3, 13.5), (6.1, 13.1), (4.3, 11.8), (3.2, 9.9), (3.0, 7.7), (3.8, 5.6), (5.4, 4.0), (7.5, 3.3), (9.7, 3.6), (11.6, 4.8)], color, stroke_width),
                              icon_stroke_path(x, y, side, [(12.4, 1.9), (12.0, 5.2), (8.8, 4.7)], color, stroke_width)],
        // kept to a file: an arrow down into a tray
        "tray.down" => [icon_line(x, y, side, (8.0, 1.8), (8.0, 9.6), color, stroke_width), icon_stroke_path(x, y, side, [(4.8, 6.6), (8.0, 9.8), (11.2, 6.6)], color, stroke_width),
                        icon_stroke_path(x, y, side, [(1.8, 9.5), (1.8, 13.8), (14.2, 13.8), (14.2, 9.5)], color, stroke_width)],
        // cleared: a bin
        "trash" => [icon_line(x, y, side, (2.5, 4.2), (13.5, 4.2), color, stroke_width), icon_stroke_path(x, y, side, [(6.0, 4.0), (6.4, 2.2), (9.6, 2.2), (10.0, 4.0)], color, stroke_width),
                    icon_stroke_path(x, y, side, [(3.9, 4.4), (4.7, 14.0), (11.3, 14.0), (12.1, 4.4)], color, stroke_width), icon_line(x, y, side, (6.6, 6.8), (6.8, 11.6), color, stroke_width),
                    icon_line(x, y, side, (9.4, 6.8), (9.2, 11.6), color, stroke_width)],
        // copy: one sheet over another
        "doc.on.doc" => [{ op: "rect", x: x + 5.2 * side / ICON_GRID, y: y + 1.8 * side / ICON_GRID, w: 9.0 * side / ICON_GRID, h: 10.0 * side / ICON_GRID, radius: 1.8 * side / ICON_GRID, stroke: color, width: stroke_width },
                         icon_stroke_path(x, y, side, [(3.4, 4.6), (1.8, 4.6), (1.8, 14.2), (10.4, 14.2), (10.4, 12.6)], color, stroke_width)],
        // shown large: two corners drawn out
        "arrow.up.left.and.arrow.down.right" => [icon_stroke_path(x, y, side, [(2.2, 6.6), (2.2, 2.2), (6.6, 2.2)], color, stroke_width), icon_line(x, y, side, (2.4, 2.4), (6.6, 6.6), color, stroke_width),
                                                 icon_stroke_path(x, y, side, [(13.8, 9.4), (13.8, 13.8), (9.4, 13.8)], color, stroke_width), icon_line(x, y, side, (13.6, 13.6), (9.4, 9.4), color, stroke_width)],
        // folded away: a line under a chevron's lid
        "eye.slash" => [icon_stroke_path(x, y, side, [(1.6, 8.0), (4.6, 4.8), (8.0, 3.8), (11.4, 4.8), (14.4, 8.0), (11.4, 11.2), (8.0, 12.2), (4.6, 11.2), (1.6, 8.0)], color, stroke_width),
                        icon_line(x, y, side, (2.8, 13.6), (13.2, 2.4), color, stroke_width)],
        "eye" => [icon_stroke_path(x, y, side, [(1.6, 8.0), (4.6, 4.8), (8.0, 3.8), (11.4, 4.8), (14.4, 8.0), (11.4, 11.2), (8.0, 12.2), (4.6, 11.2), (1.6, 8.0)], color, stroke_width),
                  icon_circle(x, y, side, 8.0, 8.0, 2.2, color, false, stroke_width)],
        // a filter: three lines, each shorter
        "line.3.horizontal.decrease" => [icon_line(x, y, side, (2.5, 4.5), (13.5, 4.5), color, stroke_width * 1.1), icon_line(x, y, side, (4.5, 8.0), (11.5, 8.0), color, stroke_width * 1.1),
                                         icon_line(x, y, side, (6.5, 11.5), (9.5, 11.5), color, stroke_width * 1.1)],
        "text.wrap" => [icon_line(x, y, side, (2.5, 4.0), (13.5, 4.0), color, stroke_width),
                        icon_stroke_path(x, y, side, [(2.5, 8.0), (11.0, 8.0), (12.7, 8.6), (13.5, 10.0), (12.7, 11.4), (11.0, 12.0), (7.6, 12.0)], color, stroke_width),
                        icon_stroke_path(x, y, side, [(9.4, 10.2), (7.6, 12.0), (9.4, 13.8)], color, stroke_width),
                        icon_line(x, y, side, (2.5, 12.0), (5.0, 12.0), color, stroke_width)],
        "arrow.up" => [icon_line(x, y, side, (8.0, 13.0), (8.0, 3.5), color, stroke_width), icon_stroke_path(x, y, side, [(4.5, 7.0), (8.0, 3.5), (11.5, 7.0)], color, stroke_width)],
        "arrow.down" => [icon_line(x, y, side, (8.0, 3.0), (8.0, 12.5), color, stroke_width), icon_stroke_path(x, y, side, [(4.5, 9.0), (8.0, 12.5), (11.5, 9.0)], color, stroke_width)],
        // a cell added: a square with a plus
        "plus.square" => [{ op: "rect", x: x + 2.0 * side / ICON_GRID, y: y + 2.0 * side / ICON_GRID, w: 12.0 * side / ICON_GRID, h: 12.0 * side / ICON_GRID, radius: 2.5 * side / ICON_GRID, stroke: color, width: stroke_width },
                          icon_line(x, y, side, (8.0, 5.0), (8.0, 11.0), color, stroke_width), icon_line(x, y, side, (5.0, 8.0), (11.0, 8.0), color, stroke_width)],
        // a chart: three bars on a baseline
        "chart.bar" => [icon_line(x, y, side, (2.5, 13.5), (13.5, 13.5), color, stroke_width),
                        { op: "rect", x: x + 3.5 * side / ICON_GRID, y: y + 8.0 * side / ICON_GRID, w: 2.4 * side / ICON_GRID, h: 4.0 * side / ICON_GRID, radius: 0.6 * side / ICON_GRID, stroke: color, width: stroke_width },
                        { op: "rect", x: x + 6.8 * side / ICON_GRID, y: y + 3.5 * side / ICON_GRID, w: 2.4 * side / ICON_GRID, h: 8.5 * side / ICON_GRID, radius: 0.6 * side / ICON_GRID, stroke: color, width: stroke_width },
                        { op: "rect", x: x + 10.1 * side / ICON_GRID, y: y + 6.0 * side / ICON_GRID, w: 2.4 * side / ICON_GRID, h: 6.0 * side / ICON_GRID, radius: 0.6 * side / ICON_GRID, stroke: color, width: stroke_width }],
        _ => if str.starts_with(name, ICON_LETTER_PREFIX) => {
            // a symbol's kind: its letter in a rounded square (letter.F)
            let letter = str.substring(name, str.length(ICON_LETTER_PREFIX), str.length(name))
            [{ op: "rect", x: x + 1.5 * side / ICON_GRID, y: y + 1.5 * side / ICON_GRID, w: 13.0 * side / ICON_GRID, h: 13.0 * side / ICON_GRID, radius: 3.5 * side / ICON_GRID, stroke: color, width: stroke_width * 0.9 },
             { op: "text", x: x + 8.0 * side / ICON_GRID, y: y + 2.6 * side / ICON_GRID, text: letter, size: 9.5 * side / ICON_GRID, weight: 700, align: "center", color: color }]
        } else => []
    }
}

/// An icon as a node: a decorative canvas `size` square (default 16) in
/// `color` (default `"muted"`). `props`: `size`, `color`, `label` (said
/// to a screen reader; without it the icon is decorative).
share fn icon(key, name, props = #{}) = {
    let size = props.size ?? 16
    let label = props.label
    // a canvas node (lib/view.ol's shape; built here, as view.ol uses this module)
    { role: "canvas", key: key, children: [],
       props: { ops: icon_ops(name, 0, 0, size, props.color ?? "muted"), width: size, height: size, label: label, decorative: label == () } }
}

/// The icon for a file by its name: code, text, configuration, or a page.
share fn icon_for_file(name) = {
    let lowered = str.to_lower(name)
    let ext = match str.last_index_of(lowered, ".") { () => "", dot_index => str.substring(lowered, dot_index + 1, str.length(lowered)) }
    if ext == NOTEBOOK_EXTENSION => "doc.notebook"
    else if contains(CODE_EXTENSIONS, ext) => "doc.code"
    else if contains(TEXT_EXTENSIONS, ext) => "doc.text"
    else if contains(CONFIG_EXTENSIONS, ext) || str.starts_with(lowered, ".") => "doc.config"
    else => "doc"
}

test "every icon draws, and an unknown one draws nothing" {
    for n in ICON_NAMES { assert(len(icon_ops(n, 0, 0, 16, "fg")) > 0) }
    assert_eq(icon_ops("nope", 0, 0), [])
    assert_eq(icon_ops("letter.F", 0, 0)[1].text, "F")
    // scaled: the chevron's first point at 32 is twice its point at 16
    let a = icon_ops("chevron.right", 0, 0, 16)[0].points[0]
    let b = icon_ops("chevron.right", 0, 0, 32)[0].points[0]
    assert_eq(b[0], a[0] * 2.0)
    assert_eq(icon_for_file("auth.ol"), "doc.code")
    assert_eq(icon_for_file("README.md"), "doc.text")
    assert_eq(icon_for_file("olang.toml"), "doc.config")
    assert_eq(icon_for_file("sales.olmd"), "doc.notebook")
}
