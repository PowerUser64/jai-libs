// Helpers shared by the bindings' maintainer scripts (`<lib>/tools/*.jai`). Consumers never run this.
// Load it with: #load "../../../tools/build_common.jai";
//
// Covers: naming the host platform, running tools with logging, downloading and verifying pinned source
// archives, and compiling plus archiving C sources with the host's compiler.
//
// build_new.jai gives the same scripts tools/build_common_new.jai in place of this file. A change to one belongs in the other
// too: tests/source/helpers.py checks that both offer the same names with the same parameters.
#import "Extensions/Environment";
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Process";
#import "Extensions/Http";
Io :: #import "Extensions/Io";
#import "Extensions/Archive";
#load "sha256.jai";

// The folder name under `lib/` for the host: linux-x64, linux-arm64, macos-arm64, macos-x64, windows-x64.
host_platform :: () -> string {
    #if OS == .LINUX && CPU == .X64        return "linux-x64";
    else #if OS == .LINUX && CPU == .ARM64 return "linux-arm64";
    else #if OS == .MACOS && CPU == .ARM64 return "macos-arm64";
    else #if OS == .MACOS && CPU == .X64   return "macos-x64";
    else #if OS == .WINDOWS && CPU == .X64 return "windows-x64";
    else { #assert false "unsupported host"; return ""; }
}

// True when the script was run with `-- force`.
wants_force :: () -> bool {
    for get_command_line_arguments() if it == "force" return true;
    return false;
}

// Fails the whole script with a message.
die :: (format: string, args: ..Any) {
    print("error: ");
    print(format, ..args);
    print("\n");
    exit(1);
}

// Runs a command, echoing it and its output. Dies when it fails unless `may_fail`. Returns the exit code.
run :: (args: ..string, cwd := "", may_fail := false) -> s32 {
    print("$");
    for args print(" %", it);
    print("\n");
    result, out, err := run_command(..args, working_directory = cwd, capture_and_return_output = true);
    if out.count print("%", out);
    if err.count print("%", err);
    ok := result.type == .EXITED && result.exit_code == 0;
    if !ok && !may_fail die("command failed: % (%)", args[0], result);
    return ifx ok then 0 else ifx result.type == .EXITED then result.exit_code else -1;
}

// ---- Downloads ---------------------------------------------------------------------------------------------

// JAI_LIBS_OFFLINE, set and not empty, promises no network, whatever its value, even "0"; set but empty is the same as
// unset. `build.jai ... offline` sets it for what it starts, and it can be set for a whole CI job. This file holds the only HTTP client in the repository. Anything else that reaches the
// network, such as a `git clone`, calls this first.
is_offline :: () -> bool { return environment_variable("JAI_LIBS_OFFLINE") != ""; }

die_if_offline :: (what: string, fix: string) {
    if is_offline() die("offline, so not %1, since JAI_LIBS_OFFLINE is set. %2", what, fix);
}

// Waits between tries when a download may be tried again, so three tries in all. See tests/submodule/download.jai.
DOWNLOAD_RETRY_WAITS_S :: int.[2, 8];

// How long a server may send nothing, before its answer or in the middle of the file. It isn't a limit on the whole download, so a
// large file on a slow line is fine. The new build gives curl the same. A variable only for the test.
download_silence_ms := 300_000;

// What a server says when one behind it didn't answer, which passes: bad gateway, service unavailable, gateway timeout.
is_passing_status :: (status: int) -> bool { return status == 502 || status == 503 || status == 504; }

// Downloads `url` to `dest`. Follows redirects, has no size limit, streams to disk. If no answer came, as a connection can be lost on
// the way, it's tried again, and so is an answer of 502, 503 or 504. Nothing else is: not another answer, not a certificate that
// doesn't check out, and not a file that broke off or stopped coming after its answer had begun.
download :: (url: string, dest: string) {
    die_if_offline(tprint("downloading %", url), tprint("With a network, run this again without it, or put that file at % yourself, in %.", dest, get_working_directory()));
    print("GET %\n", url);
    // To one side until it's all here, so that being killed can't leave part of a file under the name that later runs trust.
    part := copy_string(tprint("%.part", dest));
    for attempt: 0..DOWNLOAD_RETRY_WAITS_S.count {
        one: Download_Try;
        one.url = url;
        one.part = part;
        // In a scheduler of its own. Without one, `send` reads the whole body before it returns, an error page that never ends too.
        Io.io_run(try_download, *one);
        if !one.problem.count { replace_file(part, dest); return; }
        if !one.may_pass || attempt == DOWNLOAD_RETRY_WAITS_S.count die("GET %: %", url, one.problem);
        print("GET %: %, trying again in % s\n", url, one.problem, DOWNLOAD_RETRY_WAITS_S[attempt]);
        sleep_milliseconds(cast(s32) (DOWNLOAD_RETRY_WAITS_S[attempt] * 1000));
    }
}

Download_Try :: struct {
    url: string;
    part: string;       // where the file goes
    problem: string;    // "" if it's all there
    may_pass: bool;     // the problem may be gone the next time
}

try_download :: (one: *Download_Try) {
    client: Client;
    response: Client_Response;
    failure: Client_Error;
    Io.with_deadline(download_silence_ms, #code {
        response, failure = send(*client, .{method = .GET, url = one.url, timeout = 0});
    });
    if failure.kind != .NONE {
        one.problem = copy_string(error_text(failure));
        one.may_pass = failure.kind == .TRANSPORT || failure.kind == .TIMED_OUT;
        return;
    }
    defer close(*response);
    // The status is enough. What comes with it isn't waited for.
    if response.status != 200 {
        one.problem = copy_string(tprint("HTTP %", response.status));
        one.may_pass = is_passing_status(xx response.status);
        return;
    }
    make_directory_if_it_does_not_exist(path_strip_filename(one.part), recursive = true);
    file, opened := file_open(one.part, for_writing = true);
    if !opened { one.problem = copy_string(tprint("cannot write %", one.part)); return; }
    buffer: [64 * 1024] u8;
    while true {
        n: int;
        Io.with_deadline(download_silence_ms, #code {
            n, failure = read_some(*response, buffer);
        });
        if failure.kind != .NONE { one.problem = copy_string(error_text(failure)); break; }
        if n == 0 break;
        if !file_write(*file, buffer.data, n) { one.problem = copy_string(tprint("short write to %", one.part)); break; }
    }
    file_close(*file);
    if one.problem.count file_delete(one.part);
}

// Moves `from` over `to`. On Windows, a move can't replace a file.
replace_file :: (from: string, to: string) {
    if file_exists(to) && !file_delete(to) die("cannot replace %", to);
    if !file_move(from, to) die("cannot move % to %", from, to);
}

// Downloads (unless already cached), verifies SHA-256 and unpacks a .zip or .tar.gz into `dest`. Entries are
// written by hand because `extract()` is unsupported on Windows in jacket 0.44.0; hence the path checks.
// With `member`, only entries whose names start with it are written, without that prefix, and with `only_containing`, only
// those whose names hold that too. Returns the files written, relative to `dest`. With `hashes`, adds the SHA-256 of each as
// the checked archive holds it, whatever reached the disk.
fetch_and_unpack :: (url: string, sha256: string, cache_file: string, dest: string, member := "", only_containing := "", hashes: *[..] string = null) -> [] string {
    if !file_exists(cache_file) download(url, cache_file);
    bytes, ok := read_entire_file(cache_file);
    if !ok die("cannot read %", cache_file);
    actual := sha256_hex(cast([] u8) bytes);
    if actual != sha256 {
        if !is_offline() file_delete(cache_file);   // offline, it couldn't be got again
        die("sha256 mismatch for %: expected %, got %", url, sha256, actual);
    }
    written: [..] string;
    limits: Archive_Limits;
    limits.max_archive = 8 << 30; limits.max_entry = 4 << 30; limits.max_total = 16 << 30;
    format := ifx ends_with(url, ".zip") then Archive_Format.ZIP else .TAR_GZIP;
    archive, failure := read_archive(cast([] u8) bytes, format, limits);
    if failure.kind != .NONE die("archive %: %", url, failure);
    defer free_archive(*archive);
    for e, i: archive.entries {
        unsafe := begins_with(e.name, "/") || contains(e.name, ":") || contains(e.name, "\\");
        for part: split(e.name, "/") if part == ".." unsafe = true;
        if unsafe die("unsafe path in archive: %", e.name);
        name := e.name;
        if begins_with(name, "./") name = slice(name, 2, name.count - 2);
        if member {
            if !begins_with(name, member) continue;
            name = slice(name, member.count, name.count - member.count);
            if !name continue;
        }
        if only_containing && !contains(name, only_containing) continue;
        path := tprint("%/%", dest, name);
        if e.kind == .DIRECTORY { make_directory_if_it_does_not_exist(path, recursive = true); continue; }
        if e.kind != .FILE continue;
        make_directory_if_it_does_not_exist(path_strip_filename(path), recursive = true);
        entry, entry_failure := read_entry(*archive, i);
        if entry_failure.kind != .NONE die("entry %: %", e.name, entry_failure);
        if !write_entire_file(path, entry.bytes.data, entry.bytes.count) die("cannot write %, is the disk full?", path);
        if hashes array_add(hashes, sha256_hex(cast([] u8) entry.bytes));
        free_archive(*entry);
        array_add(*written, copy_string(name));
    }
    return written;
}

// ---- Prebuilt archives -------------------------------------------------------------------------------------------

// Where published archives live: release tag <lib>-<version> in this repository. Tag names and checksums are all that
// locate and check an archive, so nothing here depends on any commit's hash. Pass `-- base=<url>` to a fetch script to use a mirror.
PREBUILT_BASE :: "https://github.com/PowerUser64/jai-libs/releases/download";

// Installs this platform's compiled files from release tag `<lib>-<version>` into `dest`, if `marker` is not there yet or was
// installed from a different published archive. `dest/.prebuilt.sha256` records which one; an archive without that file
// was built here, and is kept. `sums_file` lists `<sha256>  <asset name>` lines; every download is checked against it.
// A platform without a line has not been published, and the error says what to do.
// The asset, `<lib>-<platform>.tar.gz` or `.zip` on Windows, is also the package a user downloads: `<lib>/` with the module's
// source. Only `member` (by default the platform's `<lib>/lib/<platform>/`) is unpacked here, as the rest is in this checkout.
// All the writing happens to one side, so a failure there leaves what was here. Then the files move in, `marker` last, after
// the record: killed during those few moves, the marker is gone, and the next run with a network replaces it all, though
// offline the older archive is lost by then. On Windows a move can't replace a file, so each is a delete and a move.
fetch_prebuilt :: (lib: string, version: string, sums_file: string, marker: string, dest: string, member := "", only_containing := "") {
    asset := tprint("%-%.%", lib, host_platform(), ifx OS == .WINDOWS then "zip" else "tar.gz");
    wanted := ifx member then member else tprint("%/lib/%/", lib, host_platform());
    stamp := tprint("%/.prebuilt.sha256", dest);
    sums, read_ok := read_entire_file(sums_file);
    want := "";
    if read_ok for line: split(sums, "\n") {
        fields := split(line, "  ");
        if fields.count == 2 && trim(fields[1]) == asset want = trim(fields[0]);
    }
    if file_exists(marker) {
        installed, has_stamp := read_entire_file(stamp, log_errors = false);
        if has_stamp { found, first := split_from_left(installed, #char "\n"); if found installed = first; }
        if !has_stamp || !want || trim(installed) == want { print("% is already installed\n", marker); return; }
        print("% is from an older published archive; replacing it\n", marker);
    }
    if !want die("no published archive for %: % has no entry for %. Build it instead: jaic tools/build_libs.jai -interp", host_platform(), sums_file, asset);
    base := PREBUILT_BASE;
    for get_command_line_arguments() if begins_with(it, "base=") base = slice(it, 5, it.count - 5);
    url := tprint("%/%-%/%", base, lib, version, asset);
    die_if_offline(tprint("downloading %", url), "With a network, run this again without it.");
    unpacked := tprint("%.unpacking", dest);
    if file_exists(unpacked) && !delete_directory_tree(unpacked) die("cannot clear %", unpacked);
    make_directory_if_it_does_not_exist(unpacked, recursive = true);
    hashes: [..] string;
    written := fetch_and_unpack(url, want, tprint("%/.%", unpacked, asset), unpacked, wanted, only_containing, *hashes);
    if !begins_with(marker, tprint("%/", dest)) die("% isn't in %", marker, dest);
    marker_name := slice(marker, dest.count + 1, marker.count - dest.count - 1);
    if !file_exists(tprint("%/%", unpacked, marker_name)) die("% did not contain %", asset, marker);
    // The asset's checksum, then each file's, which `tools/verify_fetched.jai` checks later on.
    b: String_Builder;
    print_to_builder(*b, "%\n", want);
    for written print_to_builder(*b, "%  %\n", hashes[it_index], it);
    stamp_aside := tprint("%/.stamp", unpacked);
    if !write_entire_file(stamp_aside, builder_to_string(*b)) die("cannot write %, is the disk full?", stamp_aside);

    if !make_directory_if_it_does_not_exist(path_strip_filename(marker), recursive = true) die("cannot make the folder of %", marker);
    if file_exists(marker) && !file_delete(marker) die("cannot replace %", marker);
    replace_file(stamp_aside, stamp);
    for written if it != marker_name {
        if !make_directory_if_it_does_not_exist(path_strip_filename(tprint("%/%", dest, it)), recursive = true) die("cannot make the folder of %", it);
        replace_file(tprint("%/%", unpacked, it), tprint("%/%", dest, it));
    }
    replace_file(tprint("%/%", unpacked, marker_name), marker);
    if !delete_directory_tree(unpacked) print("couldn't remove %; the next fetch clears it\n", unpacked);
    print("installed %\n", marker);
}

// ---- Compiling -----------------------------------------------------------------------------------------------

// Compiles each source to an object in `out_dir`, in parallel-free order, and returns the object paths.
// `flags` are passed to `cc`, or to `cl` on Windows. `.asm` goes to ml64 and `.S` goes to `cc`.
compile_c :: (sources: [] string, out_dir: string, flags: [] string) -> [] string {
    make_directory_if_it_does_not_exist(out_dir, recursive = true);
    objects: [..] string;
    for src: sources {
        base := path_strip_extension(path_filename(src));
        args: [..] string;
        #if OS == .WINDOWS {
            obj := tprint("%/%.obj", out_dir, base);
            if ends_with(src, ".asm") {
                array_add(*args, "ml64", "/nologo", "/c", tprint("/Fo%", obj), src);
            } else {
                array_add(*args, "cl", "/nologo", "/c", "/O2", "/MD", tprint("/Fo%", obj));
                array_add(*args, ..flags);
                array_add(*args, src);
            }
        } else {
            obj := tprint("%/%.o", out_dir, base);
            cc := "cc";
            // CI's publish workflow sets JAI_LIBS_CCACHE=1 to reuse objects from its last run (see publish-prebuilts.yml).
            if environment_variable("JAI_LIBS_CCACHE") == "1" array_add(*args, "ccache");
            #if OS == .MACOS  array_add(*args, cc, "-mmacosx-version-min=11.0"); else array_add(*args, cc);
            array_add(*args, "-c", "-O3", "-fPIC", "-o", obj);
            array_add(*args, ..flags);
            array_add(*args, src);
        }
        run(..args);
        array_add(*objects, obj);
    }
    return objects;
}

// Archives objects into `output` (`libX.a`, or `X.lib` on Windows), replacing what was there.
archive_objects :: (objects: [] string, output: string) {
    make_directory_if_it_does_not_exist(path_strip_filename(output), recursive = true);
    if file_exists(output) file_delete(output);
    args: [..] string;
    #if OS == .WINDOWS array_add(*args, "lib", "/nologo", tprint("/OUT:%", output));
    else array_add(*args, "ar", "rcs", output);
    array_add(*args, ..objects);
    #if OS == .LINUX if needs_popcount(objects) {
        compat := tprint("%compat_popcount.c", BUILD_COMMON_FOLDER);
        // -fno-builtin and no loop idioms: GCC could otherwise see what this computes, and make it a call of itself.
        array_add(*args, ..compile_c(.[compat], path_strip_filename(objects[0]), .["-fno-builtin", "-fno-tree-loop-distribute-patterns", "-O1"]));
    }
    run(..args);
}

// tools/, since a script that loads this file has another #filepath.
BUILD_COMMON_FOLDER :: #filepath;

// Whether any of these objects calls the procedure that tools/compat_popcount.c has.
needs_popcount :: (objects: [] string) -> bool {
    args: [..] string;
    array_add(*args, "nm", "-u");
    array_add(*args, ..objects);
    result, out, err := run_command(..args, capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 die("nm failed: %", err);
    return contains(out, "__popcountdi2");
}

// ---- Shared builds for compile-time use ------------------------------------------------------------------------

// The oldest glibc a published Linux `.so` may need. Ubuntu 22.04 has 2.35, and anything newer than the floor here stops
// the file loading on an older system, which shows up as "foreign procedure ... is not available here" in `#run`.
SHARED_GLIBC_FLOOR :: "2.28";

// Links `archive` whole into the shared library `output`, for `#run` on Linux. `libraries` are extra linker arguments,
// such as "-lm". Uses `zig cc` with a glibc floor of SHARED_GLIBC_FLOOR, since `cc` ties the file to this machine's glibc.
// Run the script with `-- local` to use `cc` anyway, for a file that stays on this machine; don't publish that one.
make_shared_library :: (archive: string, output: string, libraries: ..string) {
    #if OS != .LINUX die("this only makes Linux shared libraries");
    if !file_exists(archive) die("% isn't here. Build or fetch the archive first.", archive);
    local := false;
    for get_command_line_arguments() if it == "local" local = true;

    args: [..] string;
    if local {
        array_add(*args, "cc");
    } else {
        #if CPU == .X64 triple := "x86_64-linux-gnu"; else triple := "aarch64-linux-gnu";
        result := run_command("zig", "version", capture_and_return_output = true);
        if result.type != .EXITED || result.exit_code != 0 {
            die("`zig` isn't on PATH. It gives the .so a glibc % floor; run with `-- local` to use cc for this machine only.", SHARED_GLIBC_FLOOR);
        }
        array_add(*args, "zig", "cc", "-target", tprint("%.%", triple, SHARED_GLIBC_FLOOR));
    }
    array_add(*args, "-shared", "-o", output, "-Wl,--whole-archive", archive, "-Wl,--no-whole-archive");
    array_add(*args, ..libraries);
    array_add(*args, "-Wl,-z,noexecstack");
    if !local array_add(*args, "-s");   // zig adds debug info, ten times the size of blake3's code
    run(..args);

    // Check what was written, where objdump is here to do it.
    result, out := run_command("objdump", "-T", output, capture_and_return_output = true);
    if result.type == .EXITED && result.exit_code == 0 {
        newest := newest_glibc_version(out);
        print("wrote %, needing glibc %\n", output, ifx newest then newest else "(none)");
        if !local && newest && compare_versions(newest, SHARED_GLIBC_FLOOR) > 0 {
            die("% needs glibc %, newer than the floor %", output, newest, SHARED_GLIBC_FLOOR);
        }
    } else {
        print("wrote % (no objdump to check its glibc version)\n", output);
    }
    if local print("built with cc: this file needs this machine's glibc, so don't publish it\n");
}

// The highest `GLIBC_x.y[.z]` named in `objdump -T` output, or "".
newest_glibc_version :: (objdump_output: string) -> string {
    newest := "";
    rest := objdump_output;
    while true {
        found, _, after := split_from_left(rest, "GLIBC_");
        if !found break;
        end := 0;
        while end < after.count && (is_digit(after[end]) || after[end] == #char ".") end += 1;
        version := slice(after, 0, end);
        if version && (!newest || compare_versions(version, newest) > 0) newest = version;
        rest = slice(after, end, after.count - end);
    }
    return newest;
}

// Compares dotted version numbers: negative, zero or positive.
compare_versions :: (a: string, b: string) -> int {
    left := split(a, ".",, temp);
    right := split(b, ".",, temp);
    for 0..max(left.count, right.count) - 1 {
        x := ifx it < left.count then string_to_int(left[it]) else 0;
        y := ifx it < right.count then string_to_int(right[it]) else 0;
        if x != y return x - y;
    }
    return 0;
}

// ---- The official Jai compiler ----------------------------------------------------------------------------------

// Dies if a finished archive needs something from the C compiler's own runtime library, libgcc. A C compiler adds that when it links, but the
// official Jai compiler links with lld and doesn't. Asks the `cc` on this machine which names libgcc has, so it's for an archive of this machine's CPU.
check_needs_no_libgcc :: (archive: string) {
    names :: (args: ..string) -> [..] string {
        result, out, err := run_command(..args, capture_and_return_output = true);
        if result.type != .EXITED || result.exit_code != 0 die("% failed: %", args[0], err);
        list: [..] string;
        for line: split(out, "\n") {
            // `name type [value size]` with -P, and `file[member]:` before each member.
            found, name := split_from_left(line, " ");
            if found && name array_add(*list, name);
        }
        return list;
    }
    result, libgcc := run_command("cc", "-print-libgcc-file-name", capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 die("cc -print-libgcc-file-name failed");
    in_libgcc := names("nm", "-P", "--defined-only", trim(libgcc));
    if in_libgcc.count < 50 die("only % names in %", in_libgcc.count, trim(libgcc));
    in_archive := names("nm", "-P", "-g", "--defined-only", archive);
    missing: [..] string;
    for names("nm", "-P", "-u", archive) {
        if array_find(in_libgcc, it) && !array_find(in_archive, it) array_add_if_unique(*missing, it);
    }
    if missing.count {
        file_delete(archive); // so nothing goes on to use it
        die("% needs % from libgcc, which the official Jai compiler doesn't link", archive, missing);
    }
    print("nothing needed from libgcc\n");
}

// ---- Paths in what's compiled ----------------------------------------------------------------------------------

// A flag for a build that gives its compiler absolute paths, as CMake does, or "": build_new.jai's copy needs one. See the other file.
path_map_flag :: () -> string { return ""; }

// ---- Other libraries ------------------------------------------------------------------------------------------

// The archive of another library of this repository: kept if it's here, else downloaded, else built. A script's working folder is its library's.
provide_library :: (name: string) { run("jaic", "build.jai", "-interp", "--", "libs", name, cwd = "../.."); }

// The same, only ever built: by that library's own script, which does nothing when the archive is here.
build_library :: (name: string, options: ..string) {
    args: [..] string;
    array_add(*args, "jaic", "tools/build_libs.jai", "-interp", "--");
    array_add(*args, ..options);
    run(..args, cwd = tprint("../%", name));
}
