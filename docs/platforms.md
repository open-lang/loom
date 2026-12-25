# Platforms

Loom is developed, used and verified on macOS.

Linux (arm64) was last tested in December 2026 on olang 1.2.2, headless in
an Ubuntu 24.04 container: the suite and the pseudo-terminal check passed
there. The benchmark gate last passed there in October 2026 (its Linux
baseline is `tools/bench_baseline.linux.json`). A real Linux window has
not been tried. Windows compiles and has not been run. VoiceOver is the
only screen reader tried.

What a window can do differs; `gui.platform()` says so at run time, so a
program checks rather than finds out:

| | macOS | Windows | Linux (Wayland) |
|---|---|---|---|
| the menu bar | the system's | drawn in the window | drawn in the window |
| a node's context menu (`context_menu`) | the system's (NSMenu), ⌃-click too | Loom's drawn action menu | Loom's drawn action menu |
| a drag into another of the program's windows | yes | yes | no: a Wayland window never learns where it is, so a drag stays in its window (`window_position`) |
| files dropped from another program | yes, where the pointer is | yes, at the pointer's last place in the window (`drop_position`) | no: winit has no Wayland drag and drop (`file_drop`) |
| the clipboard's picture (`clipboard_image`) | yes | no (an error that says so) | no (an error that says so) |
| the clipboard's text | yes | yes | Wayland's data-control protocol (wlroots, KDE), else X11's through XWayland |
| appearance, contrast, reduced motion and transparency, the accent, from the system and live (`system_settings`) | yes | no: off, and dark follows the window's theme | no: as Windows |
| input methods | yes | yes (not tried) | text-input-v3 (not tried) |
| the screen reader | VoiceOver | UI Automation (not tried) | AT-SPI (not tried) |
| the text-end chord in a field | ⌘↓ / ⌘↑ | ctrl+end / ctrl+home | ctrl+end / ctrl+home |
| ctrl with a key in a terminal (`terminal_view`) | the terminal's; ⌘'s are commands | the terminal's; ctrl+shift's and the text size's are commands | as Windows |
| no display | — | — | `gui.open` says so; `run` takes the terminal face |
