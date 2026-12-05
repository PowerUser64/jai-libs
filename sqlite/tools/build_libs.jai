// Builds the prebuilt archive for the host and writes it to sqlite/lib/<platform>/. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp                    does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force           rebuilds
//   jaic tools/build_libs.jai -interp -- force zig=<p>   cross-builds lib/<p>/ with `zig cc` (not windows-x64),
//                                                        giving Linux archives a glibc 2.28 floor
// Needs a C compiler on PATH (cc and ar, or cl and lib from a Visual Studio prompt on Windows), or zig for `zig=`.
#load "../../tools/build_common.jai";

VERSION :: "3.54.1";
URL     :: "https://www.sqlite.org/2026/sqlite-amalgamation-3540100.zip";
SHA256  :: "0a9c8e34352dad46006aa82836d5383bff9dc6bc9ce5a60553c05aa30e6ad1f9";
FOLDER  :: "sqlite-amalgamation-3540100";

// Compile-time options for every platform. Listed in the README; keep the two in step.
OPTIONS :: string.[
    "SQLITE_THREADSAFE=1",            // serialized: a connection may be shared between threads
    "SQLITE_OMIT_LOAD_EXTENSION",     // no dlopen, so nothing beyond libc and libm is needed
    "SQLITE_ENABLE_FTS5",
    "SQLITE_ENABLE_MATH_FUNCTIONS",
    "SQLITE_DQS=0",                   // "x" is always an identifier, never a mistyped string
    "SQLITE_DEFAULT_WAL_SYNCHRONOUS=1",
    "SQLITE_ENABLE_API_ARMOR",        // a closed connection gives SQLITE_MISUSE rather than a crash
];
// JSON functions are built in since SQLite 3.38, so they need no option.

UNIX_OPTIONS  :: string.["HAVE_USLEEP=1", "HAVE_LOCALTIME_R=1", "HAVE_GMTIME_R=1"];
LINUX_OPTIONS :: string.["HAVE_FDATASYNC=1"];

main :: () {
    root := tprint("%..", #filepath);
    set_working_directory(root);

    zig_platform := "";
    for get_command_line_arguments() if begins_with(it, "zig=") zig_platform = slice(it, 4, it.count - 4);
    platform := ifx zig_platform then zig_platform else host_platform();

    name := ifx platform == "windows-x64" then "sqlite3.lib" else "libsqlite3.a";
    output := tprint("sqlite/lib/%/%", platform, name);
    if file_exists(output) && !wants_force() { print("% exists, nothing to do\n", output); return; }

    work := ".build";
    fetch_and_unpack(URL, SHA256, tprint("%/sqlite-%.zip", work, VERSION), work);
    source := tprint("%/%/sqlite3.c", work, FOLDER);

    if zig_platform {
        build_with_zig(source, tprint("%/obj-%", work, platform), platform, output);
    } else {
        flags: [..] string;
        #if OS == .WINDOWS {
            for OPTIONS array_add(*flags, tprint("/D%", it));
        } else {
            add_defines(*flags, platform);
            array_add(*flags, "-O2");    // After compile_c's -O3, as SQLite's own builds use: smaller, and as fast.
        }
        sources := string.[source];
        objects := compile_c(sources, tprint("%/obj", work), flags);
        archive_objects(objects, output);
    }

    make_directory_if_it_does_not_exist("vendor/include", recursive = true);
    copy_file(tprint("%/%/sqlite3.h", work, FOLDER), "vendor/include/sqlite3.h");
    print("wrote %\n", output);
}

add_defines :: (flags: *[..] string, platform: string) {
    for OPTIONS array_add(flags, tprint("-D%", it));
    for UNIX_OPTIONS array_add(flags, tprint("-D%", it));
    if begins_with(platform, "linux") for LINUX_OPTIONS array_add(flags, tprint("-D%", it));
}

// A maintainer convenience; CI uses compile_c above and never needs zig. One object, so one command each way.
build_with_zig :: (source: string, out_dir: string, platform: string, output: string) {
    target := "";
    if platform == {
        case "linux-x64";   target = "x86_64-linux-gnu.2.28";
        case "linux-arm64"; target = "aarch64-linux-gnu.2.28";
        case "macos-arm64"; target = "aarch64-macos.11.0";
        case "macos-x64";   target = "x86_64-macos.11.0";
        case; die("zig= has no target for % (Windows archives must come from MSVC)", platform);
    }
    make_directory_if_it_does_not_exist(out_dir, recursive = true);
    object := tprint("%/sqlite3.o", out_dir);
    args: [..] string;
    array_add(*args, "zig", "cc", "-target", target, "-c", "-O2", "-fPIC", "-fno-sanitize=undefined", "-g0", "-o", object);
    add_defines(*args, platform);
    array_add(*args, source);
    run(..args);

    make_directory_if_it_does_not_exist(path_strip_filename(output), recursive = true);
    if file_exists(output) file_delete(output);
    format := ifx begins_with(platform, "macos") then "--format=darwin" else "--format=gnu";
    run("zig", "ar", format, "rcs", output, object);
}
