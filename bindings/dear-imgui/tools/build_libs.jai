// Builds the prebuilt archive for the host and writes it to lib/<platform>/. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp            does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force   rebuilds
//
// Compiles Dear ImGui's five source files, dear_bindings' C API for them, and tools/imgui_shim.cpp. Nothing but a C++11 compiler is needed.
//   Linux    cc (with C++ support), ld, objcopy, nm, ar.
//   macOS    Xcode Command Line Tools.
//   Windows  A Visual Studio prompt (cl, lib). Built with /MD.
//
// Without exceptions, RTTI and thread-safe statics, Dear ImGui needs no C++ runtime, only the C library. On Linux and macOS everything is merged into one
// object in which only the C API stays global, so other copies of Dear ImGui or stb_truetype in the program can't clash with it. COFF has no such
// step: on Windows, a program can't also link Jacket's own `ImGui` module, whose C++ names are the same.
//
// vendor/include/imconfig.h is the configuration, in place of upstream's.
//
// To cross-build for Linux, put a `cc` and `ar` for the target first on PATH, name the target and its other tools:
//   jaic tools/build_libs.jai -interp -- force target=linux-arm64 ld=ld.lld objcopy=llvm-objcopy nm=llvm-nm
#load "../../../tools/build_common.jai";

VERSION :: "1.93.1";
URL     :: "https://github.com/ocornut/imgui/archive/refs/tags/v1.93.1-docking.tar.gz";
SHA256  :: "055a0b9023905e7ad9c0852706a7b19ca4cc8a34e56f4b25732edb9d8efda961";

// dear_bindings' output for that version, as its project publishes it.
BINDINGS_URL    :: "https://github.com/dearimgui/dear_bindings/releases/download/DearBindings_v0.29_ImGui_v1.93.1-docking/DearBindings_v0.29_ImGui_v1.93.1-docking.zip";
BINDINGS_SHA256 :: "0daed86aa2f7cedda90e034682a8e1a9c157857147dbba52ade13ae660118409";

SOURCES :: string.["imgui.cpp", "imgui_demo.cpp", "imgui_draw.cpp", "imgui_tables.cpp", "imgui_widgets.cpp"];
C_API :: "dcimgui_nodefaultargfunctions";

// Variables in imgui_draw.cpp that two threads with a context each would share.
Change :: struct { from: string; to: string; }
CHANGES :: Change.[
    // The decompressor that unpacks the built-in font.
    .{ "static unsigned char *stb__barrier_out_e, *stb__barrier_out_b;", "static IMGUI_SHIM_THREAD unsigned char *stb__barrier_out_e, *stb__barrier_out_b;" },
    .{ "static const unsigned char *stb__barrier_in_b;",                 "static IMGUI_SHIM_THREAD const unsigned char *stb__barrier_in_b;" },
    .{ "static unsigned char *stb__dout;",                              "static IMGUI_SHIM_THREAD unsigned char *stb__dout;" },
    // Written with the same values on each call. tools/imgui_shim.cpp makes the first call before there are threads.
    .{ "    static ImFontLoader loader;\n    loader.Name = \"stb_truetype\";", "    static ImFontLoader loader;\n    if (loader.Name) return &loader;\n    loader.Name = \"stb_truetype\";" },
];

main :: () {
    set_working_directory(tprint("%..", #filepath));

    platform := host_platform();
    if option("target") platform = option("target");
    windows := begins_with(platform, "windows");
    macos := begins_with(platform, "macos");

    output := tprint("lib/%/%", platform, ifx windows then "dear-imgui.lib" else "libdear-imgui.a");
    if file_exists(output) && !wants_force() { print("% exists, nothing to do\n", output); return; }

    work := ".build";
    upstream := tprint("%/imgui-%-docking", work, VERSION);
    bindings := tprint("%/dear_bindings", work);
    fetch_and_unpack(URL, SHA256, tprint("%/imgui-%-docking.tar.gz", work, VERSION), work);
    fetch_and_unpack(BINDINGS_URL, BINDINGS_SHA256, tprint("%/dear_bindings.zip", work), bindings);

    copy_or_die(tprint("%/%.h", bindings, C_API), tprint("vendor/include/%.h", C_API));
    make_directory_if_it_does_not_exist("vendor/licenses", recursive = true);
    copy_or_die(tprint("%/LICENSE.txt", upstream), "vendor/licenses/imgui-LICENSE");
    copy_or_die(tprint("%/LICENSE.txt", bindings), "vendor/licenses/dear_bindings-LICENSE");

    // A folder with the files that are compiled, changed where needed. tools/oracle/ compiles the same folder.
    source := tprint("%/source", work);
    make_directory_if_it_does_not_exist(source, recursive = true);
    for string.["imgui.h", "imgui_internal.h", "imstb_rectpack.h", "imstb_textedit.h", "imstb_truetype.h"] copy_or_die(tprint("%/%", upstream, it), tprint("%/%", source, it));
    for SOURCES if it != "imgui_draw.cpp" copy_or_die(tprint("%/%", upstream, it), tprint("%/%", source, it));
    write_draw_source(tprint("%/imgui_draw.cpp", upstream), tprint("%/imgui_draw.cpp", source));
    for string.["imconfig.h", "imgui_shim.h", tprint("%.h", C_API)] copy_or_die(tprint("vendor/include/%", it), tprint("%/%", source, it));
    copy_or_die(tprint("%/%.cpp", bindings, C_API), tprint("%/%.cpp", source, C_API));
    copy_or_die("tools/imgui_shim.cpp", tprint("%/imgui_shim.cpp", source));

    sources: [..] string;
    for SOURCES array_add(*sources, tprint("%/%", source, it));
    array_add(*sources, tprint("%/%.cpp", source, C_API), tprint("%/imgui_shim.cpp", source));

    flags: [..] string;
    if windows {
        for string.["/EHs-c-", "/GR-", "/D_HAS_EXCEPTIONS=0", "/Zc:threadSafeInit-", "/utf-8", "/fp:precise", "/W0", "/D_CRT_SECURE_NO_WARNINGS"] array_add(*flags, it);
        array_add(*flags, tprint("/I%", source));
    } else {
        // -ffp-contract=off: no fused multiply-add, so that arm64 places things as x64 does.
        // -ftls-model=initial-exec: the current context is read without a call of __tls_get_addr, which the official Jai compiler's link lacks. It's 40 bytes of each thread's static storage.
        for string.["-std=c++11", "-fno-exceptions", "-fno-rtti", "-fno-threadsafe-statics", "-ffp-contract=off", "-w"] array_add(*flags, it);
        if !macos array_add(*flags, "-ftls-model=initial-exec");
        array_add(*flags, tprint("-I%", source));
    }

    objects_dir := tprint("%/obj-%", work, platform);
    objects := compile_c(sources, objects_dir, flags);

    if windows {
        archive_objects(objects, output);
    } else {
        api := public_symbols(string.[tprint("vendor/include/%.h", C_API), "vendor/include/imgui_shim.h"]);
        keep := tprint("%/keep-%.txt", work, platform);
        builder: String_Builder;
        for api print_to_builder(*builder, "%\n", ifx macos then tprint("_%", it) else it);
        write_entire_file(keep, builder_to_string(*builder));
        print("% public symbols\n", api.count);
        merged := tprint("%/dear-imgui-%.o", work, platform);
        if macos merge_macos(objects, keep, merged);
        else merge_linux(objects, keep, merged, work, platform);
        check_exports(merged, api, macos);
        if !macos check_glibc_symbols(merged);
        archive_objects(.[merged], output);
        // The official Jai compiler doesn't link the C compiler's own runtime library.
        if platform == "linux-x64" check_needs_no_libgcc(output);
    }

    if !file_exists(output) die("% was not written", output);
    print("wrote %\n", output);
}

// `name=value` from the command line, or "".
option :: (name: string) -> string {
    prefix := tprint("%=", name);
    for get_command_line_arguments() if begins_with(it, prefix) return slice(it, prefix.count, it.count - prefix.count);
    return "";
}

option_or :: (name: string, fallback: string) -> string {
    value := option(name);
    return ifx value then value else fallback;
}

copy_or_die :: (from: string, to: string) {
    if !copy_file(from, to) die("cannot copy % to %", from, to);
}

write_draw_source :: (from: string, to: string) {
    text, ok := read_entire_file(from);
    if !ok die("cannot read %", from);
    for CHANGES {
        parts := split(text, it.from);
        if parts.count != 2 die("% has this % times, not once: %", from, parts.count - 1, it.from);
        text = tprint("%1%2%3", parts[0], it.to, parts[1]);
    }
    if !write_entire_file(to, text) die("cannot write %", to);
}

// Every function the headers declare that this configuration has: `CIMGUI_API type name(`, outside the part for obsolete names.
public_symbols :: (headers: [] string) -> [] string {
    names: [..] string;
    for header: headers {
        text, ok := read_entire_file(header);
        if !ok die("cannot read %", header);
        // Nesting depth of #if, and the depth at which an #ifndef IMGUI_DISABLE_OBSOLETE_FUNCTIONS began.
        depth := 0;
        skipping := -1;
        for line: split(text, "\n") {
            t := trim(line);
            if begins_with(t, "#if") {
                depth += 1;
                if skipping < 0 && begins_with(t, "#ifndef IMGUI_DISABLE_OBSOLETE_FUNCTIONS") skipping = depth;
            } else if begins_with(t, "#else") && skipping == depth {
                skipping = -1;
            } else if begins_with(t, "#endif") {
                if skipping == depth skipping = -1;
                depth -= 1;
            }
            if skipping >= 0 || !begins_with(t, "CIMGUI_API ") continue;
            open_at := find_index_from_left(t, "(");
            if open_at < 0 continue;
            begin := open_at;
            while begin > 0 && t[begin - 1] != #char " " && t[begin - 1] != #char "*" begin -= 1;
            name := slice(t, begin, open_at - begin);
            if name != "ImStrv_FromCharStr" array_add_if_unique(*names, name); // for IMGUI_HAS_IMSTR, another branch of Dear ImGui
        }
    }
    if names.count < 600 die("only found % functions", names.count);
    return names;
}

merge_linux :: (objects: [] string, keep: string, merged: string, work: string, platform: string) {
    // COMDAT groups must be resolved now: left in place they keep their signature's name, and a later link could
    // discard our private copy in favor of someone else's.
    joined := tprint("%/dear-imgui-%-all.o", work, platform);
    args: [..] string;
    array_add(*args, option_or("ld", "ld"), "-r", "-o", joined, "--force-group-allocation");
    array_add(*args, ..objects);
    run(..args);
    // glibc 2.38's headers send C++'s sscanf to __isoc23_sscanf, which older systems lack (Ubuntu 22.04 has 2.35). It differs from __isoc99_sscanf only in
    // reading 0b numbers with %i, which Dear ImGui uses only for numbers that it wrote into its settings itself. What's typed into a field it reads with %d, %u, %X or %f.
    // check_glibc_symbols fails for any other such name.
    run(option_or("objcopy", "objcopy"), "--strip-debug", tprint("--keep-global-symbols=%", keep), "--redefine-sym=__isoc23_sscanf=__isoc99_sscanf", joined, merged);
}

// Fails if the object needs glibc symbols newer than the oldest supported systems have, such as C23's __isoc23_strtol, as git2's build does.
check_glibc_symbols :: (path: string) {
    tool := option_or("nm", "nm");
    result, out, err := run_command(tool, "-u", path, capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 die("% failed: %", tool, err);
    for line: split(out, "\n") {
        name := trim(line);
        if begins_with(name, "U ") name = trim(slice(name, 2, name.count - 2));
        if begins_with(name, "__isoc23_") die("% needs % from glibc 2.38 or newer: map it in merge_linux, or build on an older system", path, name);
    }
    print("no __isoc23_ symbols needed\n");
}

// Everything not listed becomes local when `ld -r` is given a list.
merge_macos :: (objects: [] string, keep: string, merged: string) {
    args: [..] string;
    array_add(*args, "ld", "-r", "-o", merged, "-exported_symbols_list", keep);
    array_add(*args, ..objects);
    run(..args);
}

// Fails unless the object defines exactly the public names and needs nothing from a C++ runtime, and starts no programs.
check_exports :: (path: string, api: [] string, macos: bool) {
    tool := option_or("nm", "nm");
    result, out, err := run_command(tool, "-g", path, capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 die("% failed: %", tool, err);
    defined: [..] string;
    for line: split(out, "\n") {
        fields: [..] string;
        for split(line, " ") if it.count array_add(*fields, it);
        if fields.count < 2 continue;
        name := fields[fields.count - 1];
        if macos && begins_with(name, "_") name = slice(name, 1, name.count - 1);
        if fields.count >= 3 {
            if !array_find(api, name) die("% is still global in %", name, path);
            array_add(*defined, name);
        } else {
            for string.["_Z", "__cxa_pure", "__cxa_guard", "__gxx", "_Unwind", "__tls_get_addr", "fork", "exec", "system", "popen"] if begins_with(name, it) die("% needs %", path, name);
        }
    }
    for api if !array_find(defined, it) die("% isn't in %", it, path);
    print("exports exactly the % public symbols. No C++ runtime needed\n", defined.count);
}
