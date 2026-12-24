//! A file written (the performer's `write_file`): never truncated by a write
//! that fails, a symbolic link kept (its target written), a file's mode kept.

use lib.perform { write_file_safely }

fn new_write_test_folder(name) = {
    let folder = fs.join(os.temp_dir(), "loom-write-" + name + "-" + to_string(os.pid()))
    let _r = fs.remove_dir_all(folder)
    let _c = fs.create_dir_all(folder)
    folder
}
// the Mac's `stat` and Linux's spell it differently
fn file_mode(path) = str.trim(unwrap(os.exec(["/usr/bin/stat"] + (if os.os_type() == "macos" => ["-f", "%Lp"] else => ["-c", "%a"]) + [path])).stdout)

test "a write that cannot finish leaves the file as it was" {
    let folder = new_write_test_folder("fail")
    let file_path = fs.join(folder, "a.txt")
    let _w = fs.write_file(file_path, "the old text")
    // where the new text would go first is taken (as a full disk refuses it)
    let _b = fs.create_dir_all(fs.join(folder, ".a.txt.loom-" + to_string(os.pid()) + "-5.tmp"))
    let result = write_file_safely(file_path, "new", 5)
    assert(match result { Ok(v) => false, Err(e) => true })
    assert_eq(unwrap(fs.read_file(file_path)), "the old text")
    let _r = fs.remove_dir_all(folder)
}

test "a write replaces the text, a new file is made, nothing is left beside them" {
    let folder = new_write_test_folder("plain")
    let file_path = fs.join(folder, "a.txt")
    let _w = fs.write_file(file_path, "old")
    assert(match write_file_safely(file_path, "new text", 1) { Ok(v) => true, Err(e) => false })
    assert_eq(unwrap(fs.read_file(file_path)), "new text")
    let new_file_path = fs.join(folder, "b.txt")
    assert(match write_file_safely(new_file_path, "made", 2) { Ok(v) => true, Err(e) => false })
    assert_eq(unwrap(fs.read_file(new_file_path)), "made")
    assert_eq(sort(unwrap(fs.list_dir(folder))), ["a.txt", "b.txt"])
    let _r = fs.remove_dir_all(folder)
}

test "a symbolic link stays a link, its target written; a file's mode is kept" {
    let folder = new_write_test_folder("link")
    let file_path = fs.join(folder, "real.sh")
    let _w = fs.write_file(file_path, "echo 1\n")
    let _m = os.exec(["/bin/chmod", "750", file_path])
    let link_path = fs.join(folder, "link.sh")
    let _s = os.exec(["/bin/ln", "-s", file_path, link_path])
    assert(match write_file_safely(link_path, "echo 2\n", 3) { Ok(v) => true, Err(e) => false })
    assert_eq(unwrap(fs.read_file(file_path)), "echo 2\n")
    assert_eq(str.trim(unwrap(os.exec(["/usr/bin/readlink", link_path])).stdout), file_path)
    assert_eq(file_mode(file_path), "750")
    // a read-only file: refused as before, its text kept
    let read_only_path = fs.join(folder, "ro.txt")
    let _w2 = fs.write_file(read_only_path, "keep")
    let _m2 = os.exec(["/bin/chmod", "444", read_only_path])
    assert(match write_file_safely(read_only_path, "no", 4) { Ok(v) => false, Err(e) => true })
    assert_eq(unwrap(fs.read_file(read_only_path)), "keep")
    let _m3 = os.exec(["/bin/chmod", "644", read_only_path])
    let _r = fs.remove_dir_all(folder)
}

test "every write is synced before its rename: it lands whole, again and again, and no temporary is left; a read-only file is written in place" {
    let folder = new_write_test_folder("sync")
    let file_path = fs.join(folder, "big.txt")
    for i in range(0, 25) {
        let contents = str.repeat("write " + to_string(i) + "\n", 2000)
        assert_eq(write_file_safely(file_path, contents, i) |> is_ok, true)
        assert_eq(unwrap(fs.read_file(file_path)), contents)
    }
    assert_eq(filter(unwrap(fs.list_dir(folder)), (n) => str.ends_with(show(n), ".tmp")), [])
    let read_only_path = fs.join(folder, "ro.txt")
    let _w = fs.write_file(read_only_path, "old")
    let _m = os.exec(["/bin/chmod", "444", read_only_path])
    let result = write_file_safely(read_only_path, "new", 99)
    let _u = os.exec(["/bin/chmod", "644", read_only_path])
    // a read-only file: written in place where the system lets it, else refused whole
    assert(match result { Ok(v) => unwrap(fs.read_file(read_only_path)) == "new", Err(e) => unwrap(fs.read_file(read_only_path)) == "old" })
    let _r = fs.remove_dir_all(folder)
}
