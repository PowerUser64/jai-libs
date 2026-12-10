// Builds the prebuilt archive for the host and writes it to lib/<platform>/: SQLite, and the vec1 vector-search
// extension beside it, in one archive. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp                    does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force           rebuilds
//   jaic tools/build_libs.jai -interp -- force zig=<p>   cross-builds lib/<p>/ with `zig cc` (not windows-x64),
//                                                        giving Linux archives a glibc 2.28 floor
// Needs a C compiler on PATH (cc and ar, or cl and lib from a Visual Studio prompt on Windows), or zig for `zig=`.
//
// vec1's objects sit in the archive unused until a program imports `sqlite/vector` and calls `vector_search_enable`, so a
// program that doesn't links none of it.
#load "../../../tools/build_common.jai";

VERSION :: "3.54.1";
URL     :: "https://www.sqlite.org/2026/sqlite-amalgamation-3540100.zip";
SHA256  :: "0a9c8e34352dad46006aa82836d5383bff9dc6bc9ce5a60553c05aa30e6ad1f9";
FOLDER  :: "sqlite-amalgamation-3540100";

// vec1 isn't in the amalgamation. This is trunk rather than the copy tagged 3.54.1, which lacks memory-safety fixes:
// the file at this commit of SQLite's GitHub mirror, checked against its hash. Re-pin it when upgrading SQLite.
VEC1_VERSION :: "0.8";
VEC1_COMMIT  :: "2e92e83d024a93c4d430b7fadce45d13c2817a41";
VEC1_SHA256  :: "2cf27a0d333f7b14d17e914f140943987f808bda9d93d788bf6f6dfe484349cf";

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

// vec1's options, also in the README.
VEC1_OPTIONS :: string.[
    "NDEBUG",                                       // vec1's assert()s are for its developers
    "__STRICT_ANSI__",                              // Otherwise its profiling timer runs `rdtscp` unconditionally on
                                                    // x64 GCC and Clang, which kills the program on a CPU without it
    "VEC1_STATIC",                                  // Built into SQLite, not as a loadable extension
    "sqlite3_extension_init=sqlite3_vec1_init",     // Every extension's entry point has the generic name
];

// One thing to compile, with its own flags.
Unit :: struct {
    source: string;
    flags: [..] string;
    optimize := "";     // Overrides -O3 where compile_c allows: sqlite3.c uses -O2, like SQLite's own builds.
}

main :: () {
    root := tprint("%..", #filepath);
    set_working_directory(root);

    zig_platform := "";
    for get_command_line_arguments() if begins_with(it, "zig=") zig_platform = slice(it, 4, it.count - 4);
    platform := ifx zig_platform then zig_platform else host_platform();

    name := ifx platform == "windows-x64" then "sqlite3.lib" else "libsqlite3.a";
    output := tprint("lib/%/%", platform, name);
    if file_exists(output) && !wants_force() { print("% exists, nothing to do\n", output); return; }

    work := ".build";
    fetch_and_unpack(URL, SHA256, tprint("%/sqlite-%.zip", work, VERSION), work);
    amalgamation := tprint("%/%", work, FOLDER);
    vec1_folder := tprint("%/vec1-%", work, slice(VEC1_COMMIT, 0, 7));
    fetch_file(tprint("https://raw.githubusercontent.com/sqlite/sqlite/%/ext/vec1/vec1.c", VEC1_COMMIT), VEC1_SHA256, tprint("%/vec1.c", vec1_folder));

    units := make_units(platform, amalgamation, vec1_folder, windows = zig_platform == "" && OS == .WINDOWS);
    if zig_platform {
        build_with_zig(units, tprint("%/obj-%", work, platform), platform, output);
    } else {
        objects: [..] string;
        for units array_add(*objects, ..compile_c(.[it.source], tprint("%/obj", work), it.flags));
        archive_objects(objects, output);
    }

    make_directory_if_it_does_not_exist("vendor/include", recursive = true);
    copy_file(tprint("%/sqlite3.h", amalgamation), "vendor/include/sqlite3.h");
    print("wrote %\n", output);
}

// sqlite3.c, then vec1: on x64 one object without AVX2 and one with it, which the first picks at run time, and on arm64
// one object, as NEON is always there.
make_units :: (platform: string, amalgamation: string, vec1_folder: string, windows: bool) -> [] Unit {
    units: [..] Unit;

    sqlite: Unit;
    sqlite.source = tprint("%/sqlite3.c", amalgamation);
    add_defines(*sqlite, OPTIONS, windows);
    if !windows {
        add_defines(*sqlite, UNIX_OPTIONS, windows);
        if begins_with(platform, "linux") add_defines(*sqlite, LINUX_OPTIONS, windows);
        sqlite.optimize = "-O2";
    }
    array_add(*units, sqlite);

    if ends_with(platform, "x64") {
        array_add(*units, vec1_unit("vec1_scalar.c", "SCALAR", amalgamation, vec1_folder, windows));
        avx2 := vec1_unit("vec1_avx2.c", "AVX2", amalgamation, vec1_folder, windows);
        if windows array_add(*avx2.flags, "/arch:AVX2");
        else       array_add(*avx2.flags, "-mavx2", "-mfma");
        array_add(*units, avx2);
    } else {
        array_add(*units, vec1_unit("vec1_arm64.c", "", amalgamation, vec1_folder, windows));
    }
    for * units if it.optimize array_add(*it.flags, it.optimize);    // After compile_c's -O3, so it wins.
    return units;
}

vec1_unit :: (wrapper: string, simd: string, amalgamation: string, vec1_folder: string, windows: bool) -> Unit {
    unit: Unit;
    unit.source = tprint("tools/vec1/%", wrapper);
    add_defines(*unit, VEC1_OPTIONS, windows);
    if simd add_defines(*unit, .[tprint("VEC1SIMD=%", simd)], windows);
    flag := ifx windows then "/I" else "-I";
    array_add(*unit.flags, tprint("%1%2", flag, amalgamation));    // vec1.c includes sqlite3.h,
    array_add(*unit.flags, tprint("%1%2", flag, vec1_folder));     // and the wrapper includes vec1.c.
    return unit;
}

add_defines :: (unit: *Unit, options: [] string, windows: bool) {
    for options array_add(*unit.flags, tprint("%1%2", ifx windows then "/D" else "-D", it));
}

// Downloads one file, unless it's already there, and checks its SHA-256.
fetch_file :: (url: string, sha256: string, dest: string) {
    if !file_exists(dest) download(url, dest);
    bytes, ok := read_entire_file(dest);
    if !ok die("cannot read %", dest);
    actual := sha256_hex(cast([] u8) bytes);
    if actual != sha256 {
        if !is_offline() file_delete(dest);
        die("sha256 mismatch for %: expected %, got %", url, sha256, actual);
    }
}

// A maintainer convenience; CI uses compile_c above and never needs zig.
build_with_zig :: (units: [] Unit, out_dir: string, platform: string, output: string) {
    target := "";
    if platform == {
        case "linux-x64";   target = "x86_64-linux-gnu.2.28";
        case "linux-arm64"; target = "aarch64-linux-gnu.2.28";
        case "macos-arm64"; target = "aarch64-macos.11.0";
        case "macos-x64";   target = "x86_64-macos.11.0";
        case; die("zig= has no target for % (Windows archives must come from MSVC)", platform);
    }
    make_directory_if_it_does_not_exist(out_dir, recursive = true);
    objects: [..] string;
    for units {
        object := tprint("%/%.o", out_dir, path_strip_extension(path_filename(it.source)));
        args: [..] string;
        array_add(*args, "zig", "cc", "-target", target, "-c", "-O3", "-fPIC", "-fno-sanitize=undefined", "-g0", "-o", object);
        array_add(*args, ..it.flags);
        array_add(*args, it.source);
        run(..args);
        array_add(*objects, object);
    }

    make_directory_if_it_does_not_exist(path_strip_filename(output), recursive = true);
    if file_exists(output) file_delete(output);
    format := ifx begins_with(platform, "macos") then "--format=darwin" else "--format=gnu";
    args: [..] string;
    array_add(*args, "zig", "ar", format, "rcs", output);
    array_add(*args, ..objects);
    run(..args);
}
