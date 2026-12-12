// Provides the host's merged archive at lib/<platform>/: libfaust plus every object of llvm-faust's archive.
// Maintainers and CI only; consumers use tools/fetch.jai or a copy of the archive.
//   jaic tools/build_libs.jai -interp            does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force   rebuilds
//
// This drives upstream's CMake, which Faust's build requires. Needs, by platform:
//   all        jaic and cmake on PATH, and ninja if you have it (otherwise make, or nmake on Windows)
//   Linux      g++ 11 (ubuntu-22.04's default), tar, xz, ar, nm, objcopy. See "gcc11=" for other compilers.
//   macOS      Xcode Command Line Tools, tar, xz
//   Windows    a Visual Studio developer prompt (cl, lib), and the system's tar.exe
//
// llvm-faust's archive is obtained by running that binding's own tools/build_libs.jai, which also needs what its
// README lists. Faust's LLVM backend uses LLVM's C++ API, so on Linux libfaust must be compiled against the libstdc++
// in that archive, GCC 11's, and its objects are then renamed to match (see README, "C++ runtime").
//
// Options, after `--`:
//   force             rebuild
//   work=<dir>        where to keep downloads, sources and build trees (default .build)
//   jobs=<n>          parallel compile jobs (default 4)
//   libstdcxx=<file>  passed to llvm-faust's build_libs when it has to make its archive
//   gcc11=<dir>       Linux, maintainer convenience: compile with `zig c++` for glibc 2.32 against the libstdc++ 11
//                     headers under <dir>/usr/include (an unpacked libstdc++-11-dev). Works on any Linux host.
//   platform=<plat>   with gcc11=: cross-build another Linux platform. Needs llvm-objcopy.
#load "../../../tools/build_common.jai";
#import "Hash_Table";

FAUST_VERSION :: "2.95.5";
FAUST_URL     :: "https://github.com/grame-cncm/faust/releases/download/2.95.5/faust-2.95.5.tar.gz";
FAUST_SHA256  :: "0ae56172af8b44199b7cecf4ac96fc613a6ead69b8e244bd524464e5e4a1b98e";

// The same pinned release llvm-faust merges, for LLVM's C++ headers. main() checks that llvm-faust still pins it.
LLVM_VERSION     :: "23.1.3";
LLVM_RELEASE     :: "23.1.3-1";
LLVM_BASE        :: "https://github.com/grame-cncm/faust/releases/download/llvm-23.1.3-1";
Upstream :: struct { platform: string; asset: string; sha256: string; }
LLVM_UPSTREAM :: Upstream.[
    .{ "linux-x64", "faust-llvm-23.1.3-1-linux-x86_64.tar.xz", "cb815c64ec335e65e2268f3d26406cd38541a701441271fce8f032d05f092c00" },
    .{ "linux-arm64", "faust-llvm-23.1.3-1-linux-aarch64.tar.xz", "6b2b7edcb5be77a602e232546f8da0596cd447a4449c06c21edfb34fd77f47ac" },
    .{ "macos-arm64", "faust-llvm-23.1.3-1-macos-arm64.tar.xz", "8f8e281dc0c91258c3b1c604b5d7f0de2eac2f24a307feabdb4331224300ed5d" },
    .{ "macos-x64", "faust-llvm-23.1.3-1-macos-x86_64.tar.xz", "b73cc0ffb1538611b228e045f29b660d8b2763feb9832226595932625fe062e1" },
    .{ "windows-x64", "faust-llvm-23.1.3-1-windows-x64.zip", "4a86e1bf46b7742e4300d70f0f1c7bdee84455ddfbdd5e4c82288e144cf6ef11" },
];

// Every symbol of libfaust gets this prefix on Linux, except the C API and LLVM's names, so its C++ classes (Node,
// Tree, Symbol...) and globals (gGlobal, gDst...) cannot collide with those of another library in the program.
PREFIX :: "lfaust_";

// Folders of Faust's libraries/ that hold .lib files nobody can import from a default install.
SKIPPED_LIBRARY_FOLDERS :: string.["old", "unsupported", "embedded", "tests", "docs", "doc", "scripts", "resources", "licenses", "modalmodels", "install", "arch", "formalisation"];

// Files of Faust's libraries/ that we don't pass on: presets of Yamaha's DX7, and the library made from them. They state no
// license. Nothing imports them, and building doesn't need them. `source_without` in jai-libs.toml leaves them out of the source
// archive too. The text is in each file, and the check after the build looks for it.
Left_Out_File :: struct { name: string; text: string; }
LEFT_OUT_FILES :: Left_Out_File.[
    .{ "dx7presets/brass.syx", "BRASS 1   " },
    .{ "dx7presets/dx7_brass.syx.lib", "dx7_BRASS1(freq" },
];

main :: () {
    root := tprint("%..", #filepath);
    set_working_directory(root);
    root = get_absolute_path(".");

    platform := option("platform=", host_platform());
    work := absolute(option("work=", ".build"));
    jobs := option("jobs=", "4");
    gcc11 := option("gcc11=", "");
    if gcc11 gcc11 = absolute(gcc11);

    is_linux := begins_with(platform, "linux");
    is_windows := begins_with(platform, "windows");
    if platform != host_platform() && !(is_linux && begins_with(host_platform(), "linux") && gcc11)
        die("platform= only works between Linux platforms, and needs gcc11=");
    if gcc11 && !is_linux die("gcc11= is for Linux hosts");

    output := tprint("lib/%/%", platform, ifx is_windows then "faust.lib" else "libfaust.a");
    if file_exists(output) && !wants_force() {
        print("% exists, nothing to do\n", output);
        return;
    }

    // ---- llvm-faust ----------------------------------------------------------------------------------------------
    llvm_binding := absolute("../llvm-faust");
    llvm_script, read_ok := read_entire_file(tprint("%/tools/build_libs.jai", llvm_binding));
    if !read_ok die("cannot read %/tools/build_libs.jai", llvm_binding);
    if !contains(llvm_script, tprint("VERSION :: \"%\";", LLVM_RELEASE))
        die("llvm-faust no longer pins LLVM %. Update LLVM_* in this script to match.", LLVM_RELEASE);

    // Its own script decides whether there is anything to do.
    llvm_args: [..] string;
    array_add(*llvm_args, "jaic", "tools/build_libs.jai", "-interp", "--", tprint("work=%", work), tprint("platform=%", platform));
    libstdcxx := option("libstdcxx=", "");
    if libstdcxx array_add(*llvm_args, tprint("libstdcxx=%", absolute(libstdcxx)));
    run(..llvm_args, cwd = llvm_binding);
    llvm_archive := tprint("%/lib/%/%", llvm_binding, platform, ifx is_windows then "llvm-faust.lib" else "libllvm-faust.a");
    if !file_exists(llvm_archive) die("% did not appear", llvm_archive);

    // LLVM's C++ headers. Present already when the script above made its archive here.
    up: Upstream;
    for LLVM_UPSTREAM if it.platform == platform up = it;
    if !up.asset die("unknown platform %", platform);
    llvm_tree := tprint("%/%/llvm", work, platform);
    if !file_exists(tprint("%/BUILDINFO.txt", llvm_tree)) {
        cache := tprint("%/%", work, up.asset);
        if !file_exists(cache) download(tprint("%/%", LLVM_BASE, up.asset), cache);
        verify_sha256(cache, up.sha256);
        unpack(cache, tprint("%/%", work, platform));
    }

    // ---- Faust's source -----------------------------------------------------------------------------------------
    source_cache := tprint("%/faust-%.tar.gz", work, FAUST_VERSION);
    source_parent := tprint("%/source-%", work, platform);
    source := tprint("%/faust-%", source_parent, FAUST_VERSION);
    if !file_exists(source_cache) download(FAUST_URL, source_cache);
    verify_sha256(source_cache, FAUST_SHA256);
    // Always fresh: the patch below and CMake's glob must both see exactly what this script says.
    remove_tree(source);
    unpack(source_cache, source_parent);
    leave_files_out(source);
    add_our_sources(source, root);

    // ---- Build ---------------------------------------------------------------------------------------------------
    libfaust := configure_and_build(source, tprint("%/build-%", work, platform), llvm_tree, platform, gcc11, jobs);
    check_files_are_left_out(libfaust);

    // ---- Merge ---------------------------------------------------------------------------------------------------
    make_directory_if_it_does_not_exist(tprint("lib/%", platform), recursive = true);
    if is_linux {
        map_file := tprint("%/%/faust_renames.map", work, platform);
        write_faust_map(map_file, libfaust, tprint("%/lib/%/cxx_runtime.map", llvm_binding, platform), source, root);
        renamed := tprint("%/%/libfaust-renamed.a", work, platform);
        rename_symbols(map_file, libfaust, renamed);
        // Beside the output, so that a check that fails leaves any earlier archive in place.
        merged := tprint("%/%/merged.a", work, platform);
        if file_exists(merged) file_delete(merged);
        merge_with_ar(merged, renamed, llvm_archive);
        file_delete(renamed);
        check_nothing_is_missing(merged);
        if file_exists(output) file_delete(output);
        if !file_move(merged, output) die("cannot move % to %", merged, output);
    } else if is_windows {
        if file_exists(output) file_delete(output);
        run("lib", "/nologo", tprint("/OUT:%", output), libfaust, llvm_archive);
    } else {
        if file_exists(output) file_delete(output);
        run("libtool", "-static", "-no_warning_for_no_symbols", "-o", output, libfaust, llvm_archive);
    }
    print("wrote %\n", output);
}

option :: (prefix: string, fallback: string) -> string {
    for get_command_line_arguments() if begins_with(it, prefix) return slice(it, prefix.count, it.count - prefix.count);
    return fallback;
}

absolute :: (path: string) -> string {
    if begins_with(path, "/") || (path.count > 1 && path[1] == #char ":") return path;
    // get_absolute_path is empty for a path that doesn't exist yet, such as .build on a clean checkout.
    return tprint("%/%", get_working_directory(), path);
}

verify_sha256 :: (path: string, want: string) {
    bytes, ok := read_entire_file(path);
    if !ok die("cannot read %", path);
    defer free(bytes);
    have := sha256_hex(cast([] u8) bytes);
    if have != want {
        if !is_offline() file_delete(path);
        die("sha256 mismatch for %: expected %, got %", path, want, have);
    }
}

unpack :: (archive: string, dest: string) {
    make_directory_if_it_does_not_exist(dest, recursive = true);
    #if OS == .WINDOWS {
        // Windows' own tar reads zip and gzip; the msys tar a bash step may put first on PATH does not take C: paths.
        run("C:\\Windows\\System32\\tar.exe", "-xf", archive, "-C", dest);
    } else {
        run("tar", "-xf", archive, "-C", dest);
    }
}

remove_tree :: (path: string) {
    if !is_directory(path) return;
    #if OS == .WINDOWS run("cmd", "/c", "rmdir", "/s", "/q", path);
    else run("/bin/rm", "-rf", path);
}

// Stops if one of them isn't there or has other text than before: then upstream changed it, and somebody has to look.
leave_files_out :: (source: string) {
    for LEFT_OUT_FILES {
        path := tprint("%/libraries/%", source, it.name);
        text, ok := read_entire_file(path);
        if !ok die("% isn't there any more: look at what upstream changed, and at LEFT_OUT_FILES", path);
        if !contains(text, it.text) die("% doesn't have the text \"%\" any more: look at LEFT_OUT_FILES", path, it.text);
        free(text);
        if !file_delete(path) die("cannot delete %", path);
    }
}

// The library files are in the archive as they are, so their text and names can be looked for.
check_files_are_left_out :: (archive: string) {
    bytes, ok := read_entire_file(archive);
    if !ok die("cannot read %", archive);
    defer free(bytes);
    if !contains(bytes, "stdfaust.lib") die("% doesn't have the names of Faust's libraries in it, so this check finds nothing", archive);
    for LEFT_OUT_FILES if contains(bytes, it.text) || contains(bytes, it.name) die("% has % in it, which has to be left out", archive, it.name);
}

// Adds to the unpacked source: the shim, the standard library as data, and the one upstream change, which is a
// fallback to that data when a file is not found on disk.
add_our_sources :: (source: string, root: string) {
    dir := tprint("%/compiler/jai_shim", source);
    make_directory_if_it_does_not_exist(dir, recursive = true);
    for string.["faust_jai.cpp", "faust_jai.h"] copy_or_die(tprint("%/tools/shim/%", root, it), tprint("%/%", dir, it));
    write_embedded_libraries(tprint("%/libraries", source), tprint("%/embedded_libraries.cpp", dir));

    reader := tprint("%/compiler/parser/sourcereader.cpp", source);
    text, ok := read_entire_file(reader);
    if !ok die("cannot read %", reader);
    MARK :: "            stringstream error;\n            error << \"ERROR : unable to open file \" << FAUSTfilename << endl;";
    NEW :: #string END
            // jai-bindings: the standard library is compiled in.
            if (const char* embedded = faustjai_embedded_library(FAUSTfilename)) {
                FAUST_scan_string(embedded);
                return parseLocal(FAUSTfilename);
            }

END;
    found, before, after := split_from_left(text, MARK);
    if !found die("% changed upstream: the place to patch is gone", reader);
    include :: "// Changed by jai-libs, 2026-12-05: the standard library is compiled in; see faustjai_embedded_library below.\n#include \"jai_shim/faust_jai.h\"\n";
    patched := join(include, before, NEW, MARK, after);
    if !write_entire_file(reader, patched) die("cannot write %", reader);
}

copy_or_die :: (from: string, to: string) {
    if !copy_file(from, to) die("cannot copy % to %", from, to);
}

// One byte array per .lib, because MSVC limits the length of a string literal.
write_embedded_libraries :: (libraries: string, output: string) {
    names: [..] string;
    visitor :: (info: *File_Visit_Info, names: *[..] string) {
        if !ends_with(info.short_name, ".lib") || info.is_directory return;
        array_add(names, copy_string(info.full_name));
    }
    visit_files(libraries, recursive = true, *names, visitor);
    relative: [..] string;
    for names {
        name := slice(it, libraries.count + 1, it.count - libraries.count - 1);
        skip := false;
        for folder: SKIPPED_LIBRARY_FOLDERS if begins_with(name, tprint("%/", folder)) skip = true;
        if !skip array_add(*relative, name);
    }
    if !relative.count die("no .lib files in %", libraries);

    b: String_Builder;
    append(*b, "// Generated by tools/build_libs.jai.\nstruct EmbeddedLibrary { const char* name; const unsigned char* data; };\n");
    total := 0;
    for name, index: relative {
        bytes, ok := read_entire_file(tprint("%/%", libraries, name));
        if !ok die("cannot read %", name);
        total += bytes.count;
        print_to_builder(*b, "static const unsigned char lib%[] = {", index);
        for i: 0..bytes.count - 1 {
            if i % 64 == 0 append(*b, "\n");
            print_to_builder(*b, "%,", bytes[i]);
        }
        append(*b, "0};\n");
    }
    append(*b, "extern const EmbeddedLibrary gFaustJaiLibraries[];\nconst EmbeddedLibrary gFaustJaiLibraries[] = {\n");
    for name, index: relative print_to_builder(*b, "{\"%\", lib%},\n", name, index);
    print_to_builder(*b, "};\nextern const int gFaustJaiLibraryCount;\nconst int gFaustJaiLibraryCount = %;\n", relative.count);
    if !write_entire_file(output, builder_to_string(*b)) die("cannot write %", output);
    print("embedding % libraries, % bytes\n", relative.count, total);
}

// Returns the path of the static libfaust.
configure_and_build :: (source: string, build: string, llvm_tree: string, platform: string, gcc11: string, jobs: string) -> string {
    // CMake reads a compiler's flags once, on first configure, and the unpacked sources' dates predate old objects.
    remove_tree(build);
    make_directory_if_it_does_not_exist(build, recursive = true);

    // Upstream's backend and target selections, as CMake cache scripts.
    backends := tprint("%/backends.cmake", build);
    backend_text: String_Builder;
    for string.["AS", "CODEBOX", "CMAJOR", "CSHARP", "DLANG", "FIR", "JAVA", "JSFX", "JULIA", "LINEN", "NNX", "OLDCPP", "RUST", "SDF3", "TEMPLATE", "VHDL", "WASM", "INTERP_COMP"]
        print_to_builder(*backend_text, "set ( %_BACKEND OFF CACHE STRING \"\" FORCE )\n", it);
    for string.["C", "CPP", "INTERP", "LLVM"]
        print_to_builder(*backend_text, "set ( %_BACKEND STATIC CACHE STRING \"\" FORCE )\n", it);
    write_entire_file(backends, builder_to_string(*backend_text));

    args: [..] string;
    array_add(*args, "cmake", "-S", tprint("%/build", source), "-B", build, "-C", backends);
    if have_tool("ninja", "--version") array_add(*args, "-G", "Ninja");
    else #if OS == .WINDOWS array_add(*args, "-G", "NMake Makefiles");
    array_add(*args,
        "-DCMAKE_BUILD_TYPE=Release",
        "-DINCLUDE_EXECUTABLE=OFF", "-DINCLUDE_STATIC=ON", "-DINCLUDE_DYNAMIC=OFF",
        "-DINCLUDE_OSC=OFF", "-DINCLUDE_HTTP=OFF", "-DINCLUDE_ITP=OFF", "-DINCLUDE_EMCC=OFF", "-DINCLUDE_WASM_GLUE=OFF",
        "-DINCLUDE_LLVM_STATIC_IN_ARCHIVE=OFF",
        // No /usr/share/faust and the like: a system install must not shadow the libraries of this version.
        "-DSELF_CONTAINED_LIBRARY=ON",
        // Answers instead of running llvm-config, which may not run here. llvm-faust's archive holds the libraries.
        tprint("-DLLVM_INCLUDE_DIRS=%/include", llvm_tree),
        tprint("-DLLVM_LIB_DIR=%/lib", llvm_tree),
        tprint("-DLLVM_PACKAGE_VERSION=%", LLVM_VERSION),
        "-DLLVM_LIBS=", "-DLLVM_LD_FLAGS=", "-DLLVM_SYS_LIBS=",
        "-DLLVM_DEFINITIONS=-D__STDC_CONSTANT_MACROS -D__STDC_FORMAT_MACROS -D__STDC_LIMIT_MACROS");
    #if OS == .MACOS array_add(*args, "-DCMAKE_OSX_DEPLOYMENT_TARGET=12.0");
    // Faust's Windows code picks narrow or wide calls by _MBCS. Visual Studio's generator defines it, but Ninja and NMake
    // don't, and the wide path doesn't compile. The rest is CMake's default, which this setting replaces.
    #if OS == .WINDOWS array_add(*args, "-DCMAKE_CXX_FLAGS=/DWIN32 /D_WINDOWS /GR /EHsc /D_MBCS");

    if gcc11 {
        triple := ifx platform == "linux-arm64" then "aarch64-linux-gnu" else "x86_64-linux-gnu";
        // zig emits debug info unless told otherwise, which is 15 times the size of the code here.
        // 2.32 is the floor libstdc++ 11's headers and llvm-faust's archive set anyway.
        common := tprint("-target %.2.32 -fno-sanitize=all -g0", triple);
        // Written as -I, not -isystem, or zig's libc would come first and <cstdlib>'s #include_next would find nothing.
        cxx := tprint("c++ % -nostdinc++ -I%/usr/include/c++/11 -I%/usr/include/%/c++/11 -I%/usr/include/c++/11/backward -w", common, gcc11, gcc11, triple, gcc11);
        array_add(*args,
            "-DCMAKE_C_COMPILER=zig", tprint("-DCMAKE_C_COMPILER_ARG1=cc %", common),
            "-DCMAKE_CXX_COMPILER=zig", tprint("-DCMAKE_CXX_COMPILER_ARG1=%", cxx),
            "-DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY");
        if platform != host_platform()
            array_add(*args, "-DCMAKE_SYSTEM_NAME=Linux", tprint("-DCMAKE_SYSTEM_PROCESSOR=%", ifx platform == "linux-arm64" then "aarch64" else "x86_64"));
    }
    run(..args);
    run("cmake", "--build", build, "--target", "staticlib", "--config", "Release", "--parallel", jobs);

    #if OS == .WINDOWS return tprint("%/build/lib/libfaust.lib", source);
    return tprint("%/build/lib/libfaust.a", source);
}

have_tool :: (tool: string, flag: string) -> bool {
    result := run_command(tool, flag, capture_and_return_output = true);
    return result.type == .EXITED && result.exit_code == 0;
}

// ---- Linux: renames ------------------------------------------------------------------------------------------------

// llvm-faust's table, so libfaust finds the C++ runtime embedded there, then PREFIX for libfaust's own names.
write_faust_map :: (map_path: string, libfaust: string, cxx_map_path: string, source: string, root: string) {
    table: Table(string, bool);
    defer deinit(*table);
    lines: String_Builder;

    cxx_map, ok := read_entire_file(cxx_map_path);
    if !ok die("cannot read %. Rebuild llvm-faust's archive: it comes with that file on Linux.", cxx_map_path);
    append(*lines, cxx_map);
    for line: split(cxx_map, "\n") {
        fields := split(line, " ");
        if fields.count == 2 table_add(*table, fields[0], true);
    }

    public: Table(string, bool);
    defer deinit(*public);
    for string.["dsp/libfaust-c.h", "dsp/llvm-dsp-c.h", "dsp/libfaust-signal-c.h", "dsp/libfaust-box-c.h", "dsp/interpreter-dsp-c.h"]
        add_api_names(*public, tprint("%/architecture/faust/%", source, it));
    add_api_names(*public, tprint("%/tools/shim/faust_jai.h", root), "faustjai_");

    add :: (name: string, table: *Table(string, bool), lines: *String_Builder) {
        if table_find_pointer(table, name) return;
        table_add(table, name, true);
        print_to_builder(lines, "% %0%\n", name, PREFIX, name);
    }
    for defined_globals(libfaust) {
        if table_find_pointer(*public, it) continue;
        if contains(it, "llvm") || contains(it, "LLVM") continue; // LLVM's own inline code and its statics stay shared
        add(it, *table, *lines);
        add_comdat_names(it, *table, *lines);
    }
    write_entire_file(map_path, builder_to_string(*lines));
    print("% lists % renames\n", map_path, table.count);
}

// The names following LIBFAUST_API (or `prefix`) in a header, up to the opening parenthesis.
add_api_names :: (table: *Table(string, bool), header: string, prefix := "") {
    text, ok := read_entire_file(header);
    if !ok die("cannot read %", header);
    for line: split(text, "\n") {
        if !prefix && !contains(line, "LIBFAUST_API") continue;
        if prefix && !contains(line, prefix) continue;
        found, before := split_from_left(line, "(");
        if !found continue;
        words := split(trim(before), " ");
        if !words.count continue;
        name := words[words.count - 1];
        while begins_with(name, "*") name = slice(name, 1, name.count - 1);
        if name && !table_find_pointer(table, name) table_add(table, name, true);
    }
}

// Constructors and destructors live in COMDAT groups named C5/D5. No symbol has that name so nm cannot list it, but a
// neighbour's group of the same name would replace ours and leave the renamed C1/C2 undefined. See llvm-faust's script.
add_comdat_names :: (name: string, table: *Table(string, bool), lines: *String_Builder) {
    for i: 0..name.count - 3 {
        c, digit, next := name[i], name[i + 1], name[i + 2];
        structor := (c == #char "C" && digit >= #char "1" && digit <= #char "3" && (next == #char "E" || next == #char "I"))
                 || (c == #char "D" && digit >= #char "0" && digit <= #char "2" && next == #char "E");
        if !structor continue;
        group := copy_string(name);
        group[i + 1] = #char "5";
        if table_find_pointer(table, group) continue;
        table_add(table, group, true);
        print_to_builder(lines, "% %0%\n", group, PREFIX, group);
    }
}

nm_symbols :: (archive: string, filter: string) -> string {
    result, out := run_command("nm", filter, "--format=posix", archive, capture_and_return_output = true);
    if result.exit_code != 0 || !out.count {
        result, out = run_command("llvm-nm", filter, "--format=posix", archive, capture_and_return_output = true);
        if result.exit_code != 0 die("nm failed on %", archive);
    }
    return out;
}

defined_globals :: (archive: string) -> [] string {
    names: [..] string;
    for line: split(nm_symbols(archive, "--defined-only"), "\n") {
        fields := split(line, " ");
        if fields.count < 2 continue;
        kind := fields[1];
        if kind.count != 1 continue;
        c := kind[0];
        if (c >= #char "B" && c <= #char "Z") || c == #char "w" || c == #char "v" || c == #char "u"
            array_add(*names, fields[0]);
    }
    return names;
}

rename_symbols :: (map: string, input: string, output: string) {
    arg := tprint("--redefine-syms=%", map);
    if run("objcopy", arg, input, output, may_fail = true) == 0 return;
    print("objcopy could not do this; trying llvm-objcopy\n");
    run("llvm-objcopy", arg, input, output);
}

// GNU ar's MRI script: `addlib` keeps every member, including same-named ones.
merge_with_ar :: (output: string, libfaust: string, llvm_archive: string) {
    path := tprint("%.mri", output);
    if !write_entire_file(path, tprint("create %\naddlib %\naddlib %\nsave\nend\n", output, libfaust, llvm_archive)) die("cannot write %", path);
    defer file_delete(path);
    run("sh", "-c", tprint("ar -M < '%'", path));
}

// Compiling with a newer libstdc++ than llvm-faust's embeds shows up here rather than at a consumer's link.
check_nothing_is_missing :: (archive: string) {
    defined: Table(string, bool);
    defer deinit(*defined);
    for line: split(nm_symbols(archive, "--defined-only"), "\n") {
        fields := split(line, " ");
        if fields.count >= 2 && fields[0] table_set(*defined, fields[0], true);
    }
    missing: [..] string;
    seen: Table(string, bool);
    defer deinit(*seen);
    for line: split(nm_symbols(archive, "--undefined-only"), "\n") {
        fields := split(line, " ");
        if fields.count < 2 || fields[1] != "U" continue;
        name := fields[0];
        if !begins_with(name, "_Z") && !begins_with(name, PREFIX) && !begins_with(name, "lfcxx_") continue;
        if table_find_pointer(*defined, name) || table_find_pointer(*seen, name) continue;
        table_add(*seen, name, true);
        array_add(*missing, name);
    }
    if !missing.count return;
    for missing { if it_index < 20 print("undefined: %\n", it); }
    die("% has % undefined C++ symbols. Was libfaust compiled against libstdc++ 11's headers? See README, \"C++ runtime\".", archive, missing.count);
}
