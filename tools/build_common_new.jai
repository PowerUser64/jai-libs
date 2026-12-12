// What tools/build_common.jai is to the old build, for build_new.jai: the same helpers for the same scripts, bindings/*/tools/build_libs.jai and make_shared.jai.
//
// The scripts serve both builds, and all say #load "../../../tools/build_common.jai". build_new.jai runs them in a copy of their library, where this file has that name:
// see build_new/source.jai. When the old build goes, this one takes the name for good. Until then, a change to one belongs in the other too: tests/source/helpers.py checks
// that both offer the same names with the same parameters, and that what's from "Shared with" on is the same text.
//
// What differs: no module that only Jacket has, so no HTTP client and no reader of archives. The system's curl downloads and its tar unpacks, as archive_tool.jai has them do, and
// on Linux `unzip` unpacks a .zip. And nothing here starts a Jai compiler: build_new.jai has provided the other libraries before a script runs.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Process";
#load "sha256.jai";
Fetching :: #import,file "../build_new/archive_tool.jai";   // how it starts curl and tar, and what it tries again. Its `main` isn't this program's

environment_variable :: (name: string) -> string { return Fetching.environment(name); }

// ---- Downloads ---------------------------------------------------------------------------------------------

// JAI_LIBS_OFFLINE, set to anything but nothing, promises no network.
is_offline :: () -> bool { return environment_variable("JAI_LIBS_OFFLINE") != ""; }

die_if_offline :: (what: string, fix: string) {
    if is_offline() die("offline, so not %1, since JAI_LIBS_OFFLINE is set. %2", what, fix);
}

// Downloads `url` to `dest`. What's tried again, get_with_curl in archive_tool.jai decides, for the published archives too.
download :: (url: string, dest: string) {
    die_if_offline(tprint("downloading %", url), "With a network, run this again without it.");
    folder := path_strip_filename(dest);
    if folder make_directory_if_it_does_not_exist(folder, recursive = true);
    // To one side until it's all here.
    part := copy_string(tprint("%.part", dest));
    Fetching.get_with_curl(url, part, only_https = true);
    if !file_exists(part) die("GET %: nothing was written", url);
    if file_exists(dest) && !file_delete(dest) die("cannot replace %", dest);
    if !file_move(part, dest) die("cannot move % to %", part, dest);
    // For build_new.jai, which keeps what was downloaded for the next time: one absolute path a line.
    list := tprint("%../%", BUILD_COMMON_FOLDER, DOWNLOADED);
    so_far := "";
    if file_exists(list) so_far = read_entire_file(list);
    path := ifx begins_with(dest, "/") || contains(dest, ":") then dest else tprint("%/%", get_working_directory(), dest);
    if !write_entire_file(list, tprint("%1%2\n", so_far, path)) die("cannot write %", list);
}

DOWNLOADED :: "downloaded.txt";

// Downloads (unless already cached), verifies SHA-256 and unpacks a .zip or .tar.gz into `dest`. Files and folders only, and each is as new as the unpacking is: upstream's times
// would have `make` think that some things are made already. Links are left out, as Windows can't make them.
fetch_and_unpack :: (url: string, sha256: string, cache_file: string, dest: string) {
    if !file_exists(cache_file) download(url, cache_file);
    bytes, ok := read_entire_file(cache_file);
    if !ok die("cannot read %", cache_file);
    actual := sha256_hex(cast([] u8) bytes);
    free(bytes);
    if actual != sha256 {
        if !is_offline() file_delete(cache_file);   // offline, it couldn't be got again
        die("sha256 mismatch for %: expected %, got %", url, sha256, actual);
    }
    make_directory_if_it_does_not_exist(dest, recursive = true);
    #if OS == .LINUX if ends_with(url, ".zip") {
        result, names, err := run_command("unzip", "-Z1", cache_file, capture_and_return_output = true);
        if result.type != .EXITED || result.exit_code != 0 die("`unzip` can't read %, or isn't on PATH: %", cache_file, err);
        for split(names, "\n") check_path_in_archive(it);
        run("unzip", "-q", "-o", "-DD", cache_file, "-d", dest);
        return;
    }
    here := get_working_directory();
    names := split(Fetching.run_tar(here, "-tf", cache_file), "\n");
    details := split(Fetching.run_tar(here, "-tvf", cache_file), "\n");
    if names.count != details.count die("% lists % entries one way and % another", cache_file, names.count, details.count);
    links: String_Builder;
    for names {
        check_path_in_archive(it);
        detail := details[it_index];
        if !detail || (detail[0] != #char "l" && detail[0] != #char "h") continue;
        // In the list of what's left out, it wouldn't match.
        if contains(it, "\\") die("% holds a link with a name that can't be left out: %", cache_file, it);
        print_to_builder(*links, "%\n", trim_right(it, "\r"));
    }
    left_out := tprint("%.links", cache_file);
    if !write_entire_file(left_out, builder_to_string(*links)) die("cannot write %", left_out);
    Fetching.run_tar(here, "-x", "-m", "--no-same-owner", "--no-same-permissions", "-X", left_out, "-f", cache_file, "-C", dest);
}

// tar prints a byte of a letter that isn't ASCII as \350, and a backslash that's in a name as two.
check_path_in_archive :: (name: string) {
    unsafe := begins_with(name, "/") || contains(name, ":");
    i := 0;
    while i < name.count {
        if name[i] != #char "\\" { i += 1; continue; }
        is_byte := i + 3 < name.count && (name[i+1] == #char "2" || name[i+1] == #char "3");
        if is_byte for 2..3 if name[i+it] < #char "0" || name[i+it] > #char "7" is_byte = false;
        if !is_byte { unsafe = true; break; }
        i += 4;
    }
    for part: split(name, "/") if part == ".." unsafe = true;
    if unsafe die("unsafe path in archive: %", name);
}

// ---- Paths in what's compiled ----------------------------------------------------------------------------------

// A flag for a build that gives its compiler absolute paths, as CMake does, or "". Objects can hold them (__FILE__), and a path in this copy has a name in it that's another each time.
// With the flag, GCC and Clang write the path that the file has in the repository, so the archive comes out the same each time, and the same as the old build's. Not with ccache, which makes the paths
// relative itself (CCACHE_BASEDIR) and would find nothing again with a flag that's always new. MSVC has no such flag.
path_map_flag :: () -> string {
    #if OS == .WINDOWS return "";
    else {
        if environment_variable("JAI_LIBS_CCACHE") == "1" return "";
        top := tprint("%..", BUILD_COMMON_FOLDER);
        original, ok := read_entire_file(tprint("%/%", top, ORIGINAL));
        if !ok die("% isn't here, and build_new.jai writes it", ORIGINAL);
        return tprint("-ffile-prefix-map=%=%", get_absolute_path(top), original);
    }
}

ORIGINAL :: "original.txt";   // the path of the repository that this is a copy of

// ---- Other libraries ------------------------------------------------------------------------------------------

// build_new.jai has provided what the library needs, so this only looks.
provide_library :: (name: string) {
    folder := tprint("../%/lib/%", name, host_platform());
    if !file_exists(folder) die("% isn't here, and the build should have provided it: does jai-libs.toml say that this library needs %?", folder, name);
}

// The same. A script that uses this says so in a line for build_new.jai: see BUILT_FIRST in build_new/source.jai.
build_library :: (name: string, options: ..string) { provide_library(name); }

// ---- Shared with tools/build_common.jai -------------------------------------------------------------------------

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
