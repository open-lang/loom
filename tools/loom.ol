// loom — the command line: replay a recorded session, fuzz a program,
// sweep its sizes.
//
//   olang tools/loom.ol replay SESSION.lmr [--program MODULE[:NAME]] [--verify | --test [--out FILE] | --window]
//   olang tools/loom.ol fuzz --program MODULE[:NAME] [--rounds N] [--steps N] [--seed N]
//   olang tools/loom.ol sweep --program MODULE[:NAME] [--full]
//   olang tools/loom.ol bundle ENTRY [--name NAME] [--id ID] [--version V] [--icon SVG|PNG] [--out DIR]
//                                 [--target macos|linux] [--prefix DIR]
//
// MODULE is the `use` path of the module sharing the program (for
// example `examples.counter.app`); NAME is the shared name, `PROGRAM` by
// default. A recording made by a program whose spec names its `module`
// needs no --program. Run from the root of the project the program is
// in: each command writes a small script under .build/ that imports the
// program and runs it with olang (OLANG, or `olang` on the path), since
// olang loads modules by `use`.
//
//   replay   run the session headless and print its last model;
//            --verify fails unless every turn reaches the model it
//            recorded and the last frames match; --test prints (or writes
//            to --out) a test for it; --window plays it in real windows
//            at the pace it was recorded
//   fuzz     random sessions from the program's own vocabulary; a
//            failure is shrunk and printed as a test to paste
//   sweep    the program's first state at every size, scale, and theme,
//            the invariants checked (--full: a finer grid of sizes)
//   bundle   a macOS application: NAME.app with the olang runtime in
//            Contents/MacOS (signable: nothing appended to it), the
//            program, its modules, and Loom's fonts in
//            Contents/Resources/app.olb (`olang build --app --payload`),
//            an Info.plist (its document types too), the icon made from an
//            SVG or a PNG, the files it reads as files, a plain olang for
//            the programs it runs (olang.toml's [bundle]: see below). Signed ad hoc
//            or with LOOM_SIGN_IDENTITY (a Developer ID), with the hardened
//            runtime and the JIT entitlement olang's native tier needs either way;
//            notarized and stapled when LOOM_NOTARY_PROFILE names a
//            `notarytool store-credentials` profile. On Linux (or with
//            --target linux) a folder that is the application, for a
//            package to install at --prefix ("bundle, on Linux" below)
//
// To record: LOOM_RECORD=session.lmr olang examples/counter/main.ol

use cli

let COMMAND_LINE_SPEC = {
    name: "loom", about: "Loom's tools: replay a recorded session, fuzz a program, sweep its sizes",
    commands: [
        { name: "replay", about: "replay a recorded session",
           flags: [{ name: "program", help: "MODULE[:NAME] sharing the program" }, { name: "verify", type: "bool", help: "fail unless the replay reaches what was recorded" },
                     { name: "test", type: "bool", help: "print a test that replays the session" }, { name: "out", help: "write the test to this file" },
                     { name: "window", type: "bool", help: "play the session in real windows" }],
           args: [{ name: "session", required: true, help: "the .lmr file" }] },
        { name: "fuzz", about: "drive the program through random sessions",
           flags: [{ name: "program", required: true, help: "MODULE[:NAME]" }, { name: "rounds", help: "sessions (default 20)" },
                     { name: "steps", help: "actions a session (default 40)" }, { name: "seed", help: "the generator's seed (default 1)" }] },
        { name: "sweep", about: "check the program's first state at every size, scale, and theme",
           flags: [{ name: "program", required: true, help: "MODULE[:NAME]" }, { name: "full", type: "bool", help: "a finer grid of sizes" }] },
        { name: "bundle", about: "build a macOS application (.app), or on Linux the folder a package installs",
           flags: [{ name: "name", help: "the application's name (default: olang.toml's [bundle] name, else the package's)" }, { name: "id", help: "its bundle identifier (default: [bundle] id, else dev.loom.NAME)" },
                     { name: "version", help: "its version (default: the project's)" }, { name: "icon", help: "an SVG, or a square PNG (1024 px for the sharpest icon); default: [bundle] icon" },
                     { name: "out", help: "the directory to write NAME.app in (default: dist)" },
                     { name: "target", help: "macos or linux (default: this system's)" }, { name: "prefix", help: "Linux: where a package installs the application (default: /opt/NAME in lower case)" }],
           args: [{ name: "entry", required: true, help: "the program's main.ol" }] }
    ]
}

fn exit_with_error(message) = {
    println("loom: " + message)
    os.exit(2)
}

fn olang_command() = match os.get_env("OLANG") { Ok(configured) => if configured == "" => "olang" else => configured, Err(e) => "olang" }

// In this checkout the modules are `lib.*`; in a project that depends on
// Loom they are `loom.lib.*`.
fn loom_modules_path() = if fs.exists("lib/engine.ol") && fs.exists("lib/layout.ol") => "lib" else => "loom.lib"

fn split_program_name(program) = {
    if program == () || program == "" => exit_with_error("name the program with --program MODULE[:NAME]")
    let parts = str.split(program, ":")
    (parts[0], if len(parts) > 1 => parts[1] else => "PROGRAM")
}

fn write_and_run_script(name, body) = {
    let _d = fs.create_dir_all(".build")
    let path = ".build/loom-" + name + ".ol"
    match fs.write_file(path, body) { Ok(v) => (), Err(e) => exit_with_error("cannot write " + path + ": " + show(e)) }
    match os.exec([olang_command(), path]) {
        Err(e) => exit_with_error("cannot run olang: " + show(e)),
        Ok(result) => {
            print(result.stdout)
            print(result.stderr)
            result.code
        }
    }
}

fn recording_module(recording_path) = match fs.read_file(recording_path) {
    Err(e) => (),
    Ok(recording_text) => match json.parse(str.split(recording_text, "\n")[0]) { Ok(header) => header.module, Err(e) => () }
}

fn number_flag(arguments, flag_name, default_value) = if map_get(arguments, flag_name) == () => default_value else => match str.parse_int(map_get(arguments, flag_name)) { Ok(number) => number, Err(e) => exit_with_error("--" + flag_name + " takes a number") }

fn replay_command(arguments) = {
    let session = arguments.session
    if !fs.exists(session) => exit_with_error("no such recording: " + session)
    let program = arguments.program ?? recording_module(session)
    let (module, name) = split_program_name(program)
    let library = loom_modules_path()
    let session_literal = meta.lit(session)
    let script_head = "use " + module + " { " + name + " }\nuse " + library + ".replay { replay_file, verify_recording, replay_test_source, replay_in_windows, read_recording }\n"
    if arguments.test == true => {
        let body = "use " + library + ".replay { replay_test_source }\nprint(replay_test_source(" + session_literal + ", " + meta.lit(module) + ", " + meta.lit(name) + ", " + meta.lit(library) + "))\n"
        if arguments.out != () => {
            let _d = fs.create_dir_all(".build")
            let path = ".build/loom-replay-test.ol"
            let _w = fs.write_file(path, body)
            match os.exec([olang_command(), path]) {
                Ok(result) => { let _o = fs.write_file(arguments.out, result.stdout); println("wrote " + arguments.out); result.code },
                Err(e) => exit_with_error(show(e))
            }
        } else => write_and_run_script("replay-test", body)
    }
    else if arguments.verify == true => write_and_run_script("replay", script_head + "match verify_recording(" + name + ", " + session_literal + ") {\n    Ok(m) => println(\"replayed as recorded; the model:\\n\" + m),\n    Err(e) => { println(e); os.exit(1) }\n}\n")
    else if arguments.window == true => write_and_run_script("replay", script_head + "let _rt = replay_in_windows(" + name + ", read_recording(" + session_literal + "))\n")
    else => write_and_run_script("replay", script_head + "let r = replay_file(" + name + ", " + session_literal + ")\nprintln(show(map_get(map_get(r, \"rt\"), \"model\")))\n")
}

fn fuzz_command(arguments) = {
    let (module, name) = split_program_name(arguments.program)
    let options_text = "#{ \"rounds\": " + to_string(number_flag(arguments, "rounds", 20)) + ", \"steps\": " + to_string(number_flag(arguments, "steps", 40)) + ", \"seed\": " + to_string(number_flag(arguments, "seed", 1)) + " }"
    write_and_run_script("fuzz", "use " + module + " { " + name + " }\nuse " + loom_modules_path() + ".fuzz { fuzz }\nlet n = fuzz(" + name + ", " + options_text + ")\nprintln(\"fuzz: \" + to_string(n) + \" steps, no failure\")\n")
}

fn sweep_command(arguments) = {
    let (module, name) = split_program_name(arguments.program)
    let full_text = if arguments.full == true => "true" else => "false"
    write_and_run_script("sweep", "use " + module + " { " + name + " }\nuse " + loom_modules_path() + ".sweep { sweep_report }\nuse " + loom_modules_path() + ".test { drive }\n" +
        "let ps = sweep_report(" + name + ", [drive(" + name + ", #{ \"unanswered\": \"pending\" })], #{ \"full\": " + full_text + " })\n" +
        "if len(ps) == 0 => println(\"sweep: no problems\") else => {\n" +
        "    for p in take(ps, 40) { println(to_string(map_get(p, \"size\")[0]) + \"×\" + to_string(map_get(p, \"size\")[1]) + \" ×\" + to_string(map_get(p, \"scale\")) + \"  \" + map_get(p, \"kind\") + \": \" + map_get(p, \"detail\")) }\n" +
        "    println(\"sweep: \" + to_string(len(ps)) + \" problems\")\n    os.exit(1)\n}\n")
}

// ── bundle ───────────────────────────────────────────────────────────
//
// What the application is comes from the project's olang.toml, its
// `[bundle]` table (each flag given on the command line wins):
//
//   [bundle]
//   name = "My App"                       # the application's name
//   id = "com.example.myapp"              # its bundle identifier
//   icon = "assets/icon.svg"              # an SVG (drawn at every size) or a square PNG
//   category = "public.app-category.developer-tools"
//   copyright = "…"
//   resources = ["plugins", "README.md"]  # copied as files into Contents/Resources/<package>/
//   helper = true                         # Contents/Helpers/olang: the runtime as a plain olang
//   url_schemes = ["myapp"]               # CFBundleURLTypes: `open myapp://…` arrives as `loom.urls`
//   microphone = "Records your voice…"    # NSMicrophoneUsageDescription, and the audio-input entitlement (toad.mic)
//   [bundle.layers]                       # code layers (olang's docs/tooling.md "Code layers")
//   dir = "~/Library/Application Support/MyApp/Layers"   # OlangLayersDirectory
//   key = "update/layers.pub"             # the Ed25519 public key (base64), copied to Contents/Resources/layers.pub
//   [[bundle.documents]]                  # what it opens (Open With, its Dock icon)
//   name = "olang source"
//   extensions = ["ol"]                   # a type of its own, exported (`uti`, `conforms`)
//   uti = "dev.olang.source"
//   conforms = ["public.source-code", "public.plain-text"]
//   role = "Editor"                       # Editor or Viewer
//   rank = "Default"                      # Owner, Default, Alternate, None
//   [[bundle.documents]]
//   name = "Folder"
//   types = ["public.folder"]             # system types it takes
//   role = "Viewer"
//   rank = "Alternate"
//
// The helper: a program that runs olang (an IDE's language server, its
// runs) needs a plain olang; the runtime in Contents/MacOS runs the
// application whatever it is asked. A symbolic link to it from outside
// Contents/MacOS is olang itself (olang reads its program beside an
// executable only in Contents/MacOS), at no cost in size.
//
// Contents/Resources/<package>/bundle.json says what the application was
// built from: its version, the olang it carries, and each package's
// version and commit (its own and its path dependencies'). Its time is
// SOURCE_DATE_EPOCH's when that is set, so two builds of the same sources
// are the same bytes.
//
// Signed with the hardened runtime and olang's one entitlement
// (`com.apple.security.cs.allow-jit`), ad hoc too. The runtime's debug
// symbols (`<olang>.dSYM`, a release olang writes it) are kept beside the
// application as NAME.app.dSYM, never inside it: a crash report's native
// addresses are read back with them (`atos -o NAME.app.dSYM …`).
// LOOM_LAYERS_KEY names another public key file than [bundle.layers] key
// (a development key, for tests).

fn run_or_fail(command, command_arguments, what) = match os.exec([command] + command_arguments) {
    Err(e) => exit_with_error(what + ": cannot run " + command + ": " + show(e)),
    Ok(result) => if result.code != 0 => exit_with_error(what + " failed (" + command + " " + join(command_arguments, " ") + "):\n" + result.stdout + result.stderr) else => result.stdout
}

// A command's output, or "" when it fails.
fn command_output_or_empty(command, command_arguments) = match os.exec([command] + command_arguments) { Ok(result) => if result.code == 0 => str.trim(result.stdout) else => "", Err(e) => "" }

// The olang running this script, as a file: the runtime the application
// ships.
fn bundle_runtime_path() = {
    let olang_path = olang_command()
    if str.contains(olang_path, "/") => olang_path else => str.trim(run_or_fail("/usr/bin/which", [olang_path], "finding olang"))
}

// Text fit for a plist's <string>.
fn escape_plist_text(value) = str.replace(str.replace(str.replace(show(value), "&", "&amp;"), "<", "&lt;"), ">", "&gt;")

fn plist_string_array(strings) = "<array>" + join(map(strings, (x) => "<string>" + escape_plist_text(x) + "</string>"), "") + "</array>"

fn bundle_value_as_list(value) = if typeof(value) == "List" => value else if value == () => [] else => [value]

// A document type: CFBundleDocumentTypes' entry.
fn plist_document_type(document) = {
    let types = bundle_value_as_list(document.types) + (if document.uti != () => [document.uti] else => [])
    "    <dict>\n" +
        "      <key>CFBundleTypeName</key><string>" + escape_plist_text(document.name ?? "Document") + "</string>\n" +
        "      <key>CFBundleTypeRole</key><string>" + escape_plist_text(document.role ?? "Editor") + "</string>\n" +
        "      <key>LSHandlerRank</key><string>" + escape_plist_text(document.rank ?? "Default") + "</string>\n" +
        "      <key>LSItemContentTypes</key>" + plist_string_array(types) + "\n" +
        "    </dict>\n"
}

// A type the application declares (a document type with extensions of
// its own): UTExportedTypeDeclarations' entry.
fn plist_exported_type(document) = "    <dict>\n" +
    "      <key>UTTypeIdentifier</key><string>" + escape_plist_text(document.uti) + "</string>\n" +
    "      <key>UTTypeDescription</key><string>" + escape_plist_text(document.name ?? "Document") + "</string>\n" +
    "      <key>UTTypeConformsTo</key>" + plist_string_array(if document.conforms == () => ["public.data"] else => bundle_value_as_list(document.conforms)) + "\n" +
    "      <key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key>" + plist_string_array(bundle_value_as_list(document.extensions)) + "</dict>\n" +
    "    </dict>\n"

// The URL schemes it opens: CFBundleURLTypes' one entry.
fn plist_url_types(bundle_id, schemes) = if len(schemes) == 0 => "" else =>
    "  <key>CFBundleURLTypes</key>\n  <array>\n    <dict>\n" +
    "      <key>CFBundleURLName</key><string>" + escape_plist_text(bundle_id) + "</string>\n" +
    "      <key>CFBundleTypeRole</key><string>Viewer</string>\n" +
    "      <key>CFBundleURLSchemes</key>" + plist_string_array(schemes) + "\n" +
    "    </dict>\n  </array>\n"

fn bundle_info_plist(name, bundle_id, version, bundle) = {
    let documents = bundle_value_as_list(bundle.documents)
    let exported = filter(documents, (d) => d.uti != () && len(bundle_value_as_list(d.extensions)) > 0)
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n<plist version=\"1.0\">\n<dict>\n" +
    "  <key>CFBundleName</key><string>" + escape_plist_text(name) + "</string>\n" +
    "  <key>CFBundleDisplayName</key><string>" + escape_plist_text(name) + "</string>\n" +
    "  <key>CFBundleIdentifier</key><string>" + escape_plist_text(bundle_id) + "</string>\n" +
    "  <key>CFBundleExecutable</key><string>" + escape_plist_text(name) + "</string>\n" +
    "  <key>CFBundleIconFile</key><string>AppIcon</string>\n" +
    "  <key>CFBundlePackageType</key><string>APPL</string>\n" +
    "  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>\n" +
    "  <key>CFBundleShortVersionString</key><string>" + escape_plist_text(version) + "</string>\n" +
    "  <key>CFBundleVersion</key><string>" + escape_plist_text(version) + "</string>\n" +
    "  <key>LSMinimumSystemVersion</key><string>" + escape_plist_text(bundle.min_macos ?? "12.0") + "</string>\n" +
    (if bundle.category != () => "  <key>LSApplicationCategoryType</key><string>" + escape_plist_text(bundle.category) + "</string>\n" else => "") +
    (if bundle.copyright != () => "  <key>NSHumanReadableCopyright</key><string>" + escape_plist_text(bundle.copyright) + "</string>\n" else => "") +
    "  <key>NSHighResolutionCapable</key><true/>\n" +
    // why it wants the microphone (macOS shows the words when it first asks; without them an ask ends the app)
    (if bundle.microphone != () => "  <key>NSMicrophoneUsageDescription</key><string>" + escape_plist_text(bundle.microphone) + "</string>\n" else => "") +
    "  <key>NSSupportsAutomaticGraphicsSwitching</key><true/>\n" +
    (if len(documents) == 0 => "" else => "  <key>CFBundleDocumentTypes</key>\n  <array>\n" + join(map(documents, plist_document_type), "") + "  </array>\n") +
    (if len(exported) == 0 => "" else => "  <key>UTExportedTypeDeclarations</key>\n  <array>\n" + join(map(exported, plist_exported_type), "") + "  </array>\n") +
    plist_url_types(bundle_id, bundle_value_as_list(bundle.url_schemes)) +
    (if (bundle.layers ?? #{}).dir == () => "" else => "  <key>OlangLayersDirectory</key><string>" + escape_plist_text(bundle.layers.dir) + "</string>\n  <key>OlangLayersPublicKey</key><string>layers.pub</string>\n") +
    "</dict>\n</plist>\n"
}

let BUNDLE_ENTITLEMENTS_PLIST = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n<plist version=\"1.0\">\n<dict>\n  <key>com.apple.security.cs.allow-jit</key><true/>\n</dict>\n</plist>\n"

// An .icns from a square PNG or an SVG: the sizes macOS asks for, through
// sips (an SVG drawn at each size, sharp at 16) and iconutil.
fn write_bundle_icon(icon_path, resources) = {
    if !fs.exists(icon_path) => exit_with_error("no such icon: " + icon_path)
    let iconset = ".build/AppIcon.iconset"
    let _r = fs.remove_dir_all(iconset)
    let _c = fs.create_dir_all(iconset)
    for (size_name, pixels) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
        let _o = run_or_fail("/usr/bin/sips", ["-s", "format", "png", "-z", to_string(pixels), to_string(pixels), icon_path, "--out", iconset + "/icon_" + size_name + ".png"], "drawing the icon")
    }
    let _i = run_or_fail("/usr/bin/iconutil", ["-c", "icns", iconset, "-o", fs.join(resources, "AppIcon.icns")], "making the icon")
    ()
}

fn read_bundle_manifest() = match fs.read_file("olang.toml") {
    Ok(manifest_text) => unwrap_or(toml.parse(manifest_text), #{}),
    Err(e) => #{}
}

fn bundle_version_of(manifest) = (manifest.package ?? #{}).version ?? "1.0.0"

// What the application was built from: its packages (its own and its path
// dependencies, from olang.lock) with each one's version and commit.
fn bundle_build_stamp(manifest, version) = {
    let package_name = (manifest.package ?? #{}).name ?? "app"
    let lock = match fs.read_file("olang.lock") { Ok(toml_text) => unwrap_or(toml.parse(toml_text), #{}), Err(e) => #{} }
    let packages = lock.package ?? #{}
    let dependencies = map(sort(map_keys(packages)), (dependency_name) => {
        let source = map_get(packages, dependency_name).source ?? #{}
        (dependency_name, if source.kind == "path" => source.path else => ())
    })
    let package_stamp = (stamped_name, dir) => {
        let package_manifest = if dir == () => #{} else => match fs.read_file(fs.join(dir, "olang.toml")) { Ok(toml_text) => unwrap_or(toml.parse(toml_text), #{}), Err(e) => #{} }
        let commit = if dir == () => "" else => command_output_or_empty("/usr/bin/git", ["-C", dir, "rev-parse", "HEAD"])
        let branch = if dir == () => "" else => command_output_or_empty("/usr/bin/git", ["-C", dir, "rev-parse", "--abbrev-ref", "HEAD"])
        { name: stamped_name, version: (package_manifest.package ?? #{}).version, commit: if commit == "" => () else => commit, branch: if branch == "" => () else => branch }
    }
    { name: package_name, version: version, built: bundle_build_time_ms(), olang: str.trim(command_output_or_empty(bundle_runtime_path(), ["--version"])),
       packages: [package_stamp(package_name, ".")] + map(dependencies, (d) => package_stamp(d[0], d[1])) }
}

// When it was built: SOURCE_DATE_EPOCH (seconds) when set, so a build is
// reproducible, else now.
fn bundle_build_time_ms() = match os.get_env("SOURCE_DATE_EPOCH") {
    Ok(epoch_text) => match str.parse_int(str.trim(epoch_text)) { Ok(seconds) => seconds * 1000, Err(e) => exit_with_error("SOURCE_DATE_EPOCH is not a number of seconds: " + epoch_text) },
    Err(e) => time.now_ms()
}

// The layers' public key: LOOM_LAYERS_KEY's file, else [bundle.layers] key;
// 32 bytes in base64, checked before it is copied.
fn copy_bundle_layers_key(bundle, resources) = {
    let key_path = match os.get_env("LOOM_LAYERS_KEY") { Ok(given) => if given == "" => bundle.layers.key else => given, Err(e) => bundle.layers.key }
    if key_path == () => exit_with_error("[bundle.layers] needs key: the public key's file")
    let key_text = match fs.read_file(key_path) { Ok(file_text) => str.trim(file_text), Err(e) => exit_with_error("no layers key at " + show(key_path)) }
    let key_bytes = match base64.decode_bytes(key_text) { Ok(decoded) => decoded, Err(e) => exit_with_error(show(key_path) + " is not base64") }
    if len(key_bytes) != 32 => exit_with_error(show(key_path) + " is not a 32-byte Ed25519 public key")
    let _w = fs.write_file(fs.join(resources, "layers.pub"), key_text + "\n")
    key_path
}

// The runtime's debug symbols kept beside the application (never inside:
// they are not shipped), when the olang shipped has them.
fn keep_bundle_debug_symbols(app) = {
    let symbols_path = bundle_runtime_path() + ".dSYM"
    if !fs.exists(symbols_path) => return "no dSYM beside " + bundle_runtime_path()
    let kept_path = app + ".dSYM"
    let _r = fs.remove_dir_all(kept_path)
    let _c = run_or_fail("/bin/cp", ["-RL", symbols_path, kept_path], "keeping the dSYM")
    "its dSYM kept at " + kept_path
}

// ── bundle, on Linux ─────────────────────────────────────────────────
//
// A folder that is the application, from the same `[bundle]` table, for a
// package (an RPM, say) to install at
// `--prefix`:
//
//   <out>/<name in lower case>/
//     <Name>                the program (`olang build --app`: the runtime
//                           with the program, its modules and their assets)
//     olang                 a plain olang beside it (`helper = true`)
//     <resources>           the files it reads as files, at their own paths
//     bundle.json           what it was built from
//     share/applications/<id>.desktop              its launcher (Exec at --prefix)
//     share/icons/hicolor/scalable/apps/<id>.svg   its icon (a PNG: 256x256/apps/<id>.png)
//     share/mime/packages/<id>.xml                 the types it declares
//
// `share/` is the package's to put under /usr/share. With `helper` and a
// runtime that runs a program by the name it is started under,
// the folder holds the runtime once: `olang`, `<Name>.olb`
// the program, `<Name>` a link to `olang`. With an older runtime, or no
// `helper`, `<Name>` is the runtime with the program at its end: nothing
// is appended to `olang`, and nothing may strip `<Name>`. A document type with extensions of its own says its MIME
// type as `mime` (else application/x-<name>-<extension>); a system type
// is read from BUNDLE_MIME_OF_SYSTEM_TYPE. The menu bar is Loom's own,
// drawn in each window (lib/menubar.ol). Document ranks, URL schemes,
// code layers and signing are the Mac's and are left out.
//
// With --target linux on another system the folder is made with that
// system's runtime: its layout can be read, it does not run on Linux.

let BUNDLE_MIME_OF_SYSTEM_TYPE = #{
    "public.folder": "inode/directory",
    "public.plain-text": "text/plain",
    "public.source-code": "text/plain",
    "net.daringfireball.markdown": "text/markdown",
    "public.json": "application/json"
}

let BUNDLE_DESKTOP_CATEGORIES = #{
    "public.app-category.developer-tools": "Development;IDE;",
    "public.app-category.productivity": "Office;",
    "public.app-category.graphics-design": "Graphics;",
    "public.app-category.games": "Game;",
    "public.app-category.utilities": "Utility;"
}

fn linux_folder_name(name) = str.to_lower(str.replace(name, " ", ""))

// Whether a document type is the application's own (it names extensions).
fn declares_own_document_type(document) = len(bundle_value_as_list(document.extensions)) > 0

// The MIME type of a document type the application declares.
fn own_mime_type(folder_name, document) = document.mime ?? "application/x-" + folder_name + "-" + first(bundle_value_as_list(document.extensions))

// Every MIME type the application opens, each once, in the manifest's order.
fn opened_mime_types(folder_name, documents) = fold(documents, [], (mime_types, document) => {
    let own = if declares_own_document_type(document) => [own_mime_type(folder_name, document)] else => []
    let system = filter(map(bundle_value_as_list(document.types), (system_type) => map_get(BUNDLE_MIME_OF_SYSTEM_TYPE, system_type)), (mime) => mime != ())
    fold(own + system, mime_types, (seen, mime) => if contains(seen, mime) => seen else => seen + [mime])
})

// The launcher: the freedesktop.org desktop entry. A scheme the bundle
// declares (`url_schemes`) is a type the entry handles
// (`x-scheme-handler/<scheme>`: a link in that scheme starts the program
// with the address as an argument, so `Exec` takes addresses, `%U`, as
// well as files). `StartupWMClass` is the window's application id (the
// program's file name: olang's gui says it of every window on Linux,
// unless OLANG_APP_ID names another), by which a desktop ties a window
// to this entry.
fn desktop_entry(name, bundle_id, program_path, bundle, mime_types) = {
    let categories = map_get(BUNDLE_DESKTOP_CATEGORIES, bundle.category ?? "") ?? "Utility;"
    let scheme_types = map(bundle_value_as_list(bundle.url_schemes), (scheme) => "x-scheme-handler/" + show(scheme))
    let handled_types = mime_types + scheme_types
    "[Desktop Entry]\nType=Application\nName=" + name + "\n" +
        (if bundle.comment == () => "" else => "Comment=" + bundle.comment + "\n") +
        "Exec=" + program_path + " %U\nIcon=" + bundle_id + "\nTerminal=false\nCategories=" + categories + "\n" +
        (if len(handled_types) == 0 => "" else => "MimeType=" + join(handled_types, ";") + ";\n") +
        "StartupWMClass=" + fs.basename(program_path) + "\nStartupNotify=true\n"
}

// The types the application declares: shared-mime-info's package file.
fn mime_package_xml(folder_name, documents) = {
    let declared = filter(documents, declares_own_document_type)
    let mime_type_xml = (document) => "  <mime-type type=\"" + escape_plist_text(own_mime_type(folder_name, document)) + "\">\n" +
        "    <comment>" + escape_plist_text(document.name ?? "Document") + "</comment>\n" +
        (if str.starts_with(own_mime_type(folder_name, document), "text/") => "    <sub-class-of type=\"text/plain\"/>\n" else => "") +
        join(map(bundle_value_as_list(document.extensions), (extension) => "    <glob pattern=\"*." + escape_plist_text(extension) + "\"/>\n"), "") +
        "  </mime-type>\n"
    if len(declared) == 0 => () else =>
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<mime-info xmlns=\"http://www.freedesktop.org/standards/shared-mime-info\">\n" + join(map(declared, mime_type_xml), "") + "</mime-info>\n"
}

// The icon where the icon theme finds it by the application's id.
fn install_linux_icon(icon_path, share_dir, bundle_id) = {
    if !fs.exists(icon_path) => exit_with_error("no such icon: " + icon_path)
    let icon_is_svg = str.ends_with(str.to_lower(icon_path), ".svg")
    let icon_dir = fs.join(share_dir, if icon_is_svg => "icons/hicolor/scalable/apps" else => "icons/hicolor/256x256/apps")
    let _d = fs.create_dir_all(icon_dir)
    match fs.copy_file(icon_path, fs.join(icon_dir, bundle_id + (if icon_is_svg => ".svg" else => ".png"))) { Ok(v) => (), Err(e) => exit_with_error("copying the icon: " + show(e)) }
}

// The name a plain runtime has in an application's folder, and what a
// program beside it is called after the name it is started under.
let PLAIN_RUNTIME_NAME = "olang"
let PROGRAM_PAYLOAD_SUFFIX = ".olb"
// The probe's own name, program and word, and how long it may take.
let RUNTIME_PROBE_NAME = "LoomRuntimeProbe"
let RUNTIME_PROBE_WORD = "loom: started by name"
let RUNTIME_PROBE_TIMEOUT_MS = 20000

// Whether the runtime, started under another name through a link, runs
// the program `<name>.olb` beside it (on Linux). Tried
// for real in `application_dir`, where the runtime is put as `olang` and
// stays when the answer is yes: a probe program is built beside it, a
// link made to the runtime under the probe's name, and the link started.
// An older runtime answers as a plain olang (its version), so no.
fn runtime_runs_program_by_name(application_dir) = {
    let runtime_file = fs.join(application_dir, PLAIN_RUNTIME_NAME)
    match fs.copy_file(bundle_runtime_path(), runtime_file) { Ok(v) => (), Err(e) => exit_with_error("copying the runtime: " + show(e)) }
    let _x = run_or_fail("/bin/chmod", ["755", runtime_file], "marking the runtime executable")
    let probe_link = fs.join(application_dir, RUNTIME_PROBE_NAME)
    let probe_source = probe_link + ".ol"
    let probe_payload = probe_link + PROGRAM_PAYLOAD_SUFFIX
    let _w = fs.write_file(probe_source, "println(\"" + RUNTIME_PROBE_WORD + "\")\n")
    let built = os.exec([runtime_file, "build", probe_source, "--payload", probe_payload], { timeout_ms: RUNTIME_PROBE_TIMEOUT_MS })
    let linked = os.exec(["/bin/ln", "-s", PLAIN_RUNTIME_NAME, probe_link], { timeout_ms: RUNTIME_PROBE_TIMEOUT_MS })
    let answered = match os.exec([probe_link, "--version"], { timeout_ms: RUNTIME_PROBE_TIMEOUT_MS }) { Ok(ran) => str.contains(show(ran.stdout), RUNTIME_PROBE_WORD), Err(e) => false }
    for leftover in [probe_link, probe_source, probe_payload] { let _removed = fs.remove_file(leftover) }
    if !answered => { let _gone = fs.remove_file(runtime_file) }
    answered
}

fn build_linux_bundle(arguments) = {
    let manifest = read_bundle_manifest()
    let bundle = manifest.bundle ?? #{}
    let flag_or_bundle_value = (flag) => map_get(arguments, flag) ?? map_get(bundle, flag)
    let name = flag_or_bundle_value("name") ?? (manifest.package ?? #{}).name ?? "app"
    let folder_name = linux_folder_name(name)
    let entry = arguments.entry
    if !fs.exists(entry) => exit_with_error("no such program: " + entry)
    let bundle_id = flag_or_bundle_value("id") ?? "dev.loom." + str.to_lower(str.replace(name, " ", "-"))
    let version = arguments.version ?? bundle_version_of(manifest)
    let prefix = arguments.prefix ?? "/opt/" + folder_name
    if str.contains(prefix, " ") || !str.starts_with(prefix, "/") => exit_with_error("--prefix is an absolute path without spaces: " + prefix)
    let application_dir = fs.join(arguments.out ?? "dist", folder_name)
    let _r = fs.remove_dir_all(application_dir)
    let share_dir = fs.join(application_dir, "share")
    let _s = fs.create_dir_all(fs.join(share_dir, "applications"))
    // The program. With a plain olang wanted beside it (`helper`) and a
    // runtime that runs a program by the name it is started under, the
    // runtime is in the folder once: `olang`, the program beside it as
    // `<Name>.olb`, and `<Name>` a link to `olang`. Otherwise the program
    // is one file with the runtime in it (and `helper` copies a second).
    let program_file = fs.join(application_dir, name)
    let _made = fs.create_dir_all(application_dir)
    let runs_by_name = bundle.helper == true && runtime_runs_program_by_name(application_dir)
    if runs_by_name => {
        let _payload = run_or_fail(olang_command(), ["build", "--app", entry, "--payload", program_file + PROGRAM_PAYLOAD_SUFFIX], "building the program")
        let _link = run_or_fail("/bin/ln", ["-s", PLAIN_RUNTIME_NAME, program_file], "naming the program")
    } else => {
        let _p = run_or_fail(olang_command(), ["build", "--app", entry, "-o", program_file], "building the program")
    }
    // files the application reads as files (not modules), the paths kept
    for resource in bundle_value_as_list(bundle.resources) {
        if !fs.exists(resource) => exit_with_error("no such resource: " + resource)
        let destination = fs.join(application_dir, resource)
        let _pd = fs.create_dir_all(fs.dirname(destination))
        let _cp = run_or_fail("/bin/cp", ["-R", resource, destination], "copying " + resource)
    }
    let _st = fs.write_file(fs.join(application_dir, "bundle.json"), unwrap(json.stringify(bundle_build_stamp(manifest, version))))
    // a plain olang beside the application's, when the runtime is not there already: a copy
    if bundle.helper == true && !runs_by_name => {
        match fs.copy_file(bundle_runtime_path(), fs.join(application_dir, PLAIN_RUNTIME_NAME)) { Ok(v) => (), Err(e) => exit_with_error("copying the runtime: " + show(e)) }
        let _x = run_or_fail("/bin/chmod", ["755", fs.join(application_dir, PLAIN_RUNTIME_NAME)], "marking the runtime executable")
    }
    let documents = bundle_value_as_list(bundle.documents)
    let mime_types = opened_mime_types(folder_name, documents)
    let _w = fs.write_file(fs.join(share_dir, "applications/" + bundle_id + ".desktop"), desktop_entry(name, bundle_id, fs.join(prefix, name), bundle, mime_types))
    let mime_package = mime_package_xml(folder_name, documents)
    if mime_package != () => {
        let _md = fs.create_dir_all(fs.join(share_dir, "mime/packages"))
        let _mw = fs.write_file(fs.join(share_dir, "mime/packages/" + bundle_id + ".xml"), mime_package)
    }
    if flag_or_bundle_value("icon") != () => install_linux_icon(flag_or_bundle_value("icon"), share_dir, bundle_id)
    let foreign_runtime_note = if os.os_type() == "linux" => "" else => " (with this " + os.os_type() + " runtime: its layout only, it does not run on Linux)"
    println("built " + application_dir + " " + version + " for " + prefix + foreign_runtime_note)
    0
}

fn bundle_command(arguments) = {
    let target = arguments.target ?? os.os_type()
    if target == "linux" => return build_linux_bundle(arguments)
    if target != "macos" || os.os_type() != "macos" => exit_with_error("bundle makes a macOS application on a Mac and a Linux application folder on Linux (or with --target linux); the Windows package is not built yet")
    let manifest = read_bundle_manifest()
    let bundle = manifest.bundle ?? #{}
    let flag_or_bundle_value = (flag) => if map_get(arguments, flag) != () => map_get(arguments, flag) else => map_get(bundle, flag)
    let package_name = (manifest.package ?? #{}).name ?? "app"
    let name = if flag_or_bundle_value("name") != () => flag_or_bundle_value("name") else => package_name
    let entry = arguments.entry
    if !fs.exists(entry) => exit_with_error("no such program: " + entry)
    let bundle_id = if flag_or_bundle_value("id") != () => flag_or_bundle_value("id") else => "dev.loom." + str.to_lower(str.replace(name, " ", "-"))
    let version = arguments.version ?? bundle_version_of(manifest)
    let output_folder = arguments.out ?? "dist"
    let app = fs.join(output_folder, name + ".app")
    let _r = fs.remove_dir_all(app)
    let macos = fs.join(app, "Contents/MacOS")
    let resources = fs.join(app, "Contents/Resources")
    let _m = fs.create_dir_all(macos)
    let _s = fs.create_dir_all(resources)
    let _d = fs.create_dir_all(".build")
    // the runtime, as it is: a signature covers it whole
    let executable = fs.join(macos, name)
    match fs.copy_file(bundle_runtime_path(), executable) { Ok(v) => (), Err(e) => exit_with_error("copying the runtime: " + show(e)) }
    let _x = run_or_fail("/bin/chmod", ["755", executable], "marking the runtime executable")
    // the program, its modules, and the assets its packages declare
    let _p = run_or_fail(olang_command(), ["build", "--app", entry, "--payload", fs.join(resources, "app.olb")], "building the program")
    let _w = fs.write_file(fs.join(app, "Contents/Info.plist"), bundle_info_plist(name, bundle_id, version, bundle))
    if flag_or_bundle_value("icon") != () => write_bundle_icon(flag_or_bundle_value("icon"), resources)
    let layers = if (bundle.layers ?? #{}).dir == () => "" else => ", layers checked with " + copy_bundle_layers_key(bundle, resources)
    // files the application reads as files (not modules): its own folder
    // under Resources, the paths kept
    let own_resources = fs.join(resources, package_name)
    let _o = fs.create_dir_all(own_resources)
    for resource in bundle_value_as_list(bundle.resources) {
        if !fs.exists(resource) => exit_with_error("no such resource: " + resource)
        let destination = fs.join(own_resources, resource)
        let _pd = fs.create_dir_all(fs.dirname(destination))
        let _cp = run_or_fail("/bin/cp", ["-R", resource, destination], "copying " + resource)
    }
    let _st = fs.write_file(fs.join(own_resources, "bundle.json"), unwrap(json.stringify(bundle_build_stamp(manifest, version))))
    // a plain olang beside the application's (a link to the runtime)
    if bundle.helper == true => {
        let helpers = fs.join(app, "Contents/Helpers")
        let _h = fs.create_dir_all(helpers)
        let _l = run_or_fail("/bin/ln", ["-s", "../MacOS/" + name, fs.join(helpers, "olang")], "linking the helper")
    }
    // signing: a Developer ID (with the hardened runtime and the JIT
    // olang's native tier needs), or ad hoc
    // the hardened runtime and the JIT's entitlement either way, so an ad
    // hoc build runs as a Developer ID's does
    let identity = unwrap_or(os.get_env("LOOM_SIGN_IDENTITY"), "")
    let entitlements_path = ".build/entitlements.plist"
    // the microphone asked for: the hardened runtime lets it through only with its entitlement
    let _e = fs.write_file(entitlements_path, if bundle.microphone == () => BUNDLE_ENTITLEMENTS_PLIST else => str.replace(BUNDLE_ENTITLEMENTS_PLIST, "</dict>", "  <key>com.apple.security.device.audio-input</key><true/>\n</dict>"))
    let signed = if identity == "" => {
        let _a = run_or_fail("/usr/bin/codesign", ["--force", "--deep", "--options", "runtime", "--entitlements", entitlements_path, "--sign", "-", app], "signing (ad hoc)")
        "signed ad hoc, hardened (set LOOM_SIGN_IDENTITY to sign with a Developer ID)"
    } else => {
        let _a = run_or_fail("/usr/bin/codesign", ["--force", "--deep", "--options", "runtime", "--timestamp", "--entitlements", entitlements_path, "--sign", identity, app], "signing")
        "signed by " + identity + ", hardened"
    }
    let symbols_note = keep_bundle_debug_symbols(app)
    let _v = run_or_fail("/usr/bin/codesign", ["--verify", "--deep", "--strict", app], "verifying the signature")
    // notarizing, when the credentials are stored
    let profile = unwrap_or(os.get_env("LOOM_NOTARY_PROFILE"), "")
    let notarized = if profile == "" || identity == "" => "not notarized" else => {
        let zip_path = fs.join(".build", name + ".zip")
        let _z = run_or_fail("/usr/bin/ditto", ["-c", "-k", "--keepParent", app, zip_path], "zipping for the notary")
        let _n = run_or_fail("/usr/bin/xcrun", ["notarytool", "submit", zip_path, "--keychain-profile", profile, "--wait"], "notarizing")
        let _t = run_or_fail("/usr/bin/xcrun", ["stapler", "staple", app], "stapling")
        "notarized and stapled"
    }
    println("built " + app + " " + version + " — " + signed + ", " + notarized + layers + "; " + symbols_note)
    0
}

let parsed = cli.parse(COMMAND_LINE_SPEC, cli.args())
let exit_code = match parsed {
    Err(e) => { println("loom: " + e); println(cli.help(COMMAND_LINE_SPEC)); 2 },
    Ok(arguments) => if arguments.help == true => { println(cli.help(COMMAND_LINE_SPEC)); 0 } else => match arguments.command {
        "replay" => replay_command(arguments),
        "fuzz" => fuzz_command(arguments),
        "sweep" => sweep_command(arguments),
        "bundle" => bundle_command(arguments),
        _ => { println(cli.help(COMMAND_LINE_SPEC)); 2 }
    }
}
os.exit(exit_code)
