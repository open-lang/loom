#!/usr/bin/env python3
"""pty_check — Loom's examples in the terminal face, in a real
pseudo-terminal (Heddle's tty backend underneath).

    python3 tools/pty_check.py            (from the repository root)
    OLANG=../../olang/target/release/olang python3 tools/pty_check.py

Each scenario runs an example with `--terminal` under a pty of 100x30,
sends keys, reads what it drew, and checks that the terminal was given
back: the alternate screen left, the cursor shown, and the pty's line
discipline back to cooked (ICANON and ECHO on) — after ctrl+c and after
a SIGTERM. Exit 1 on any failure.
"""
import fcntl, os, pty, select, signal, struct, sys, termios, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OLANG = os.environ.get("OLANG", "olang")
results = []


REC = os.path.join(ROOT, ".build", "pty-check.hdl")


def final_screen():
    import json
    screen = ""
    if os.path.exists(REC):
        for line in open(REC, encoding="utf-8"):
            row = json.loads(line)
            if "end" in row:
                screen = row.get("screen") or ""
    return screen


def spawn(argv, cols=100, rows=30):
    os.makedirs(os.path.dirname(REC), exist_ok=True)
    if os.path.exists(REC):
        os.remove(REC)
    pid, fd = pty.fork()
    if pid == 0:
        os.chdir(ROOT)
        env = dict(os.environ, TERM="xterm-256color", LOOM_FACE="terminal", HEDDLE_RECORD=REC)
        os.execvpe(argv[0], argv, env)
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
    return pid, fd


def read_for(fd, seconds):
    out = b""
    end = time.time() + seconds
    while time.time() < end:
        r, _, _ = select.select([fd], [], [], 0.05)
        if r:
            try:
                chunk = os.read(fd, 65536)
            except OSError:
                break
            if not chunk:
                break
            out += chunk
    return out


def cooked(fd):
    try:
        attrs = termios.tcgetattr(fd)
    except termios.error:
        return None
    lflag = attrs[3]
    return bool(lflag & termios.ICANON) and bool(lflag & termios.ECHO)


def wait(pid, seconds=6):
    end = time.time() + seconds
    while time.time() < end:
        done, status = os.waitpid(pid, os.WNOHANG)
        if done:
            return status
        time.sleep(0.05)
    os.kill(pid, signal.SIGKILL)
    os.waitpid(pid, 0)
    return None


def check(name, ok, detail=""):
    results.append(ok)
    print(("  ok   " if ok else "  FAIL ") + name + (("  — " + detail) if detail else ""))


def scenario(name, example, keys, ending, expect_text):
    pid, fd = spawn([OLANG, os.path.join("examples", example, "main.ol"), "--terminal"])
    seen = read_for(fd, 6.0)
    raw_while_running = cooked(fd) is False
    for k in keys:
        os.write(fd, k)
        seen += read_for(fd, 0.5)
    if ending == "term":
        os.kill(pid, signal.SIGTERM)
    else:
        os.write(fd, ending)
    seen += read_for(fd, 1.5)
    status = wait(pid)
    back = cooked(fd)
    text = seen.decode("utf-8", "replace")
    # what was on the screen at the end, as Heddle painted it (the bytes
    # carry only the cells that changed)
    screen = final_screen()
    drew = all(t in screen for t in expect_text)
    left_alt = b"\x1b[?1049l" in seen
    shown = seen.rfind(b"\x1b[?25h") >= max(seen.rfind(b"\x1b[?25l"), 0)
    check(name, raw_while_running and drew and left_alt and shown and back is not False and status is not None,
          f"raw while running {raw_while_running}, drew {drew}, screen given back {left_alt}, cursor shown {shown}, cooked after {back}, exit {status}"
          + ("" if drew else "\n" + screen))
    os.close(fd)
    return text


CTRL_C = b"\x03"
print("pty_check — Loom's terminal face in a real pseudo-terminal")
scenario("counter: = = - then ctrl+c", "counter", [b"=", b"=", b"-"], CTRL_C, ["The count is 1."])
scenario("counter: SIGTERM gives the terminal back", "counter", [b"="], "term", [])
scenario("form: type a name, tab on, ctrl+c", "form", [b"Ada", b"\t"], CTRL_C, ["Profile", "Ada"])
scenario("gallery: open the menu, escape, ctrl+c", "gallery", [b"\t", b"\t", b"\r", b"\x1b"], CTRL_C, ["Gallery", "Rename"])
scenario("workspace: the build tab, ctrl+c", "workspace", [b"\t", b"\x1b[C"], CTRL_C, ["Stop", "build started"])
scenario("table: a million rows, down, ctrl+c", "table", [b"\x1b[B", b"\x1b[B"], CTRL_C, ["Orders", "#100002"])
failed = results.count(False)
print(f"{len(results) - failed} of {len(results)} ok")
sys.exit(1 if failed else 0)
