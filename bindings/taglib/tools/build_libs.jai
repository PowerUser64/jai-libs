// Builds the prebuilt archive for the host and writes it to lib/<platform>/. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp            does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force   rebuilds
//
// This replaces TagLib's CMake build: the sources are listed from the release tarball and compiled here, with the two
// configuration headers CMake would generate written by this script. Nothing but a C++17 compiler is needed. No CMake,
// and no zlib: TagLib then can't read the rare ID3v2 frames compressed with zlib, and reads everything else.
// The stream that all reading and writing goes through is ours, tools/edit_stream.h. It and the check before a save,
// tools/layout_check.h, are tested here as well.
//   Linux    c++ (GCC, whose libstdc++.a, libgcc_eh.a and libgcc.a go into the archive), ld, objcopy, ar.
//   macOS    Xcode Command Line Tools. Programs link the system libc++.
//   Windows  A Visual Studio prompt (cl, lib). Built with /MD, so programs need the Visual C++ runtime.
//
// TagLib's tracker formats (MOD, S3M, IT, XM) are left out: two of their headers are LGPL-2.1 only, where everything
// else offers LGPL-2.1 or MPL-1.1. See the README.
//
// On Linux, TagLib, the shim and the C++ runtime are merged into one relocatable object in which only the shim's C API
// stays global, so the runtime inside can't clash with another C++ library in the same program. On macOS the same step
// hides everything but the C API, with the system libc++ underneath. COFF has no such step, so on Windows the archive
// is plain objects over the /MD CRT; TagLib's names are all in its own C++ namespace.
//
// To cross-build for Linux, name the target and its tools, and the C++ runtime archives to merge, comma-separated:
//   jaic tools/build_libs.jai -interp -- force target=linux-arm64 "cxx=zig c++ -target aarch64-linux-gnu.2.28"
//        ld=ld.lld objcopy=llvm-objcopy ar=llvm-ar runtime=<libc++.a>,<libc++abi.a>,<libunwind.a>
// `jobs=N` sets how many compilers run at once (default 8).
#load "../../../tools/build_common.jai";
#import "Sort";

VERSION :: "2.3.2";
URL     :: "https://github.com/taglib/taglib/releases/download/v2.3.2/taglib-2.3.2.tar.gz";
SHA256  :: "3ca2d8afaa7f1cf7f6ed10e511ebc368bfacd6dcaa3dbfa690b89e502e8963dc";

// Header-only, needed while compiling TagLib's tstring.cpp and nowhere else. The release tarball bundles the same
// commit; it is fetched on its own so that the pin is explicit here.
UTFCPP_VERSION :: "4.2.0";
UTFCPP_URL     :: "https://github.com/nemtrif/utfcpp/archive/refs/tags/v4.2.0.tar.gz";
UTFCPP_SHA256  :: "54a8e96ea835a7359e8e53d03e30e9833d51350cc4615ff53f8449ef19ee46ab";

// Folders under taglib/ that are not compiled. See the top of this file.
LEFT_OUT :: string.["mod", "it", "s3m", "xm"];

// The folders TagLib's CMakeLists.txt puts on the include path, less LEFT_OUT.
INCLUDE_DIRS :: string.[
    "", "toolkit", "mpeg", "mpeg/id3v1", "mpeg/id3v2", "mpeg/id3v2/frames", "ogg", "ogg/flac", "ogg/vorbis",
    "ogg/speex", "ogg/opus", "flac", "ape", "mpc", "wavpack", "trueaudio", "riff", "riff/aiff", "riff/wav", "asf", "mp4",
    "dsf", "dsdiff", "shorten", "matroska", "matroska/ebml",
];

// What CMake writes into taglib_config.h with every format on except the tracker formats.
TAGLIB_CONFIG_H :: #string END
/* taglib_config.h, written by tools/build_libs.jai in place of CMake. */
#ifndef TAGLIB_TAGLIB_CONFIG_H
#define TAGLIB_TAGLIB_CONFIG_H
#define TAGLIB_WITH_APE 1
#define TAGLIB_WITH_ASF 1
#define TAGLIB_WITH_DSF 1
#define TAGLIB_WITH_MATROSKA 1
#define TAGLIB_WITH_MP4 1
#define TAGLIB_WITH_RIFF 1
#define TAGLIB_WITH_SHORTEN 1
#define TAGLIB_WITH_TRUEAUDIO 1
#define TAGLIB_WITH_VORBIS 1
#endif
END

main :: () {
    root := tprint("%..", #filepath);
    set_working_directory(root);

    platform := host_platform();
    if option("target") platform = option("target");
    windows := begins_with(platform, "windows");
    macos := begins_with(platform, "macos");

    output := tprint("lib/%/%", platform, ifx windows then "taglib.lib" else "libtaglib.a");
    if file_exists(output) && !wants_force() {
        print("% exists, nothing to do\n", output);
        return;
    }

    work := ".build";
    source := tprint("%/taglib-%", work, VERSION);
    utfcpp := tprint("%/utfcpp-%", work, UTFCPP_VERSION);
    fetch_and_unpack(URL, SHA256, tprint("%/taglib-%.tar.gz", work, VERSION), work);
    fetch_and_unpack(UTFCPP_URL, UTFCPP_SHA256, tprint("%/utfcpp-%.tar.gz", work, UTFCPP_VERSION), work);
    copy_licenses(source, utfcpp);

    // What CMake would put in config.h. Only the byte-swap and strdup checks matter here.
    generated := tprint("%/config-%", work, platform);
    make_directory_if_it_does_not_exist(generated, recursive = true);
    config := ifx windows then "#define HAVE_MSC_BYTESWAP 1\n#define HAVE_ISO_STRDUP 1\n" else "#define HAVE_GCC_BYTESWAP 1\n";
    write_or_die(tprint("%/config.h", generated), tprint("/* config.h, written by tools/build_libs.jai in place of CMake. */\n#ifndef TAGLIB_CONFIG_H\n#define TAGLIB_CONFIG_H\n%#endif\n", config));
    write_or_die(tprint("%/taglib_config.h", generated), TAGLIB_CONFIG_H);

    d := ifx windows then "/D" else "-D";
    i := ifx windows then "/I" else "-I";
    flags: [..] string;
    for string.["NDEBUG", "HAVE_CONFIG_H", "TAGLIB_STATIC"] array_add(*flags, tprint("%1%2", d, it));
    array_add(*flags, tprint("%1%2", i, generated));
    for INCLUDE_DIRS array_add(*flags, ifx it then tprint("%1%2/taglib/%3", i, source, it) else tprint("%1%2/taglib", i, source));
    array_add(*flags, tprint("%1%2/source", i, utfcpp));
    array_add(*flags, tprint("%1vendor/include", i));
    // /EHs, not /EHsc: with `c`, MSVC assumes extern "C" functions never throw and drops the shim's try/catch around
    // them, so a TagLib exception would escape into Jai. /O1 and /Zc:inline keep the .lib small: every object carries
    // its own copies of the STL templates it uses, and at /O2 without /Zc:inline the archive came to 29 MB.
    if windows {
        for string.["/nologo", "/c", "/O1", "/Zc:inline", "/MD", "/std:c++17", "/EHs", "/GR", "/utf-8", "/W0", "/DNOMINMAX",
                    "/D_CRT_SECURE_NO_WARNINGS"]
            array_add(*flags, it);
    } else {
        for string.["-c", "-std=c++17", "-O2", "-fPIC", "-ffunction-sections", "-fdata-sections", "-w"] array_add(*flags, it);
        if macos array_add(*flags, "-mmacosx-version-min=11.0");
    }

    sources := taglib_sources(source);
    array_add(*sources, "tools/taglib_shim.cpp");
    print("% sources\n", sources.count);

    objects_dir := tprint("%/obj-%", work, platform);
    objects := compile_all(sources, objects_dir, flags, windows);
    if !option("target") test_writing(objects, objects_dir, flags, windows);

    if windows {
        archive_objects(objects, output);
    } else {
        api := public_symbols("vendor/include/taglib_shim.h");
        keep := tprint("%/keep-%.txt", work, platform);
        builder: String_Builder;
        for api print_to_builder(*builder, "%\n", ifx macos then tprint("_%", it) else it);
        write_or_die(keep, builder_to_string(*builder));
        print("% public symbols\n", api.count);
        merged := tprint("%/taglib-%.o", work, platform);
        if macos merge_macos(objects, keep, merged);
        else merge_linux(objects, keep, merged, api, work, platform);
        make_directory_if_it_does_not_exist(tprint("lib/%", platform), recursive = true);
        if file_exists(output) file_delete(output);
        run(option_or("ar", "ar"), "rcs", output, merged);
        if !macos && !option("target") check_linked_program(output, work);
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

write_or_die :: (path: string, text: string) {
    if !write_entire_file(path, text) die("cannot write %", path);
}

// The license texts, into vendor/licenses/, so that they're committed with the archives.
copy_licenses :: (source: string, utfcpp: string) {
    make_directory_if_it_does_not_exist("vendor/licenses", recursive = true);
    copy_or_die :: (from: string, to: string) {
        if !copy_file(from, to) die("cannot copy % to %", from, to);
    }
    copy_or_die(tprint("%/COPYING.LGPL", source), "vendor/licenses/TagLib-COPYING.LGPL");
    copy_or_die(tprint("%/COPYING.MPL", source), "vendor/licenses/TagLib-COPYING.MPL");
    copy_or_die(tprint("%/LICENSE", utfcpp), "vendor/licenses/utfcpp-LICENSE");
}

// Every .cpp under taglib/, less the LEFT_OUT folders, in a fixed order.
taglib_sources :: (source: string) -> [..] string {
    base := tprint("%/taglib", source);
    sources: [..] string;
    for file: file_list(base, recursive = true) {
        path := replace(file, "\\", "/");
        if !ends_with(path, ".cpp") continue;
        relative := slice(path, base.count + 1, path.count - base.count - 1);
        top := relative;
        slash := find_index_from_left(relative, "/");
        if slash >= 0 top = slice(relative, 0, slash);
        if array_find(LEFT_OUT, top) continue;
        array_add(*sources, tprint("%/%", base, relative));
    }
    quick_sort(sources, compare);
    if sources.count < 120 die("only found % TagLib sources in %", sources.count, base);
    return sources;
}

// Compiles every source to an object, several at a time, and returns the object paths. Base names are unique in
// TagLib, which this checks, so the objects can share one folder.
compile_all :: (sources: [] string, out_dir: string, flags: [] string, windows: bool) -> [] string {
    make_directory_if_it_does_not_exist(out_dir, recursive = true);
    compiler: [..] string;
    if windows array_add(*compiler, "cl");
    else for split(option_or("cxx", "c++"), " ") if it.count array_add(*compiler, it);

    jobs := 8;
    if option("jobs") jobs = max(1, string_to_int(option("jobs")));

    objects: [..] string;
    commands: [..] [] string;
    for src: sources {
        object := tprint("%/%.%", out_dir, path_strip_extension(path_filename(src)), ifx windows then "obj" else "o");
        if array_find(objects, object) die("two sources compile to %", object);
        array_add(*objects, object);
        args: [..] string;
        array_add(*args, ..compiler);
        array_add(*args, ..flags);
        // taglib_shim.cpp has a corrected one under the old name.
        if ends_with(src, "/ebmlutils.cpp") array_add(*args, ifx windows then "/DrenderVINT=renderVINT_of_taglib" else "-DrenderVINT=renderVINT_of_taglib");
        if windows array_add(*args, tprint("/Fo%", object));
        else array_add(*args, "-o", object);
        array_add(*args, src);
        array_add(*commands, args);
    }

    // Each Process stays where it was started: the library finds its state by address.
    Running :: struct { process: Process; index: int; }
    running: [..] *Running;
    next := 0;
    failures := 0;
    while next < commands.count || running.count {
        while next < commands.count && running.count < jobs {
            r := New(Running);
            r.index = next;
            print("[%/%] %\n", next + 1, commands.count, sources[next]);
            if !create_process(*r.process, ..commands[next]) die("cannot start %", commands[next][0]);
            array_add(*running, r);
            next += 1;
        }
        // Waits for the oldest; the others keep going meanwhile.
        r := running[0];
        array_ordered_remove_by_index(*running, 0);
        ok, result := get_process_result(*r.process);
        deinit(*r.process);
        index := r.index;
        free(r);
        if !ok || result.type != .EXITED || result.exit_code != 0 {
            print("error: compiling % failed (%)\n", sources[index], result);
            failures += 1;
        }
    }
    if failures die("% sources failed to compile", failures);
    return objects;
}

// Builds and runs the tests of what writes to people's files: the stream, and the check before it does.
test_writing :: (objects: [] string, objects_dir: string, flags: [] string, windows: bool) {
    for name: string.["edit_stream_test", "layout_check_test"] {
        program := tprint("%/%%", objects_dir, name, ifx windows then ".exe" else "");
        test_object := tprint("%/%.%", objects_dir, name, ifx windows then "obj" else "o");
        args: [..] string;
        if windows array_add(*args, "cl");
        else for split(option_or("cxx", "c++"), " ") if it.count array_add(*args, it);
        linking: [..] string;
        array_add(*linking, args[0]);
        array_add(*args, ..flags);
        if windows array_add(*args, tprint("/Fo%", test_object));
        else array_add(*args, "-o", test_object);
        array_add(*args, tprint("tools/%.cpp", name));
        run(..args);

        if windows array_add(*linking, "/nologo", tprint("/Fe%", program));
        else array_add(*linking, "-o", program);
        array_add(*linking, test_object);
        for objects array_add(*linking, it); // With the shim, which has a function that TagLib's objects need
        run(..linking);
        run(program, ifx name == "edit_stream_test" then objects_dir else "tests/files.jai");
    }
}

// Every function vendor/include/taglib_shim.h declares: the names before `(` that start with taglib_shim_.
public_symbols :: (header: string) -> [] string {
    text, ok := read_entire_file(header);
    if !ok die("cannot read %", header);
    is_word :: (c: u8) -> bool {
        return (c >= #char "a" && c <= #char "z") || (c >= #char "A" && c <= #char "Z") || (c >= #char "0" && c <= #char "9") || c == #char "_";
    }
    names: [..] string;
    i := 0;
    while i < text.count {
        if !is_word(text[i]) { i += 1; continue; }
        begin := i;
        while i < text.count && is_word(text[i]) i += 1;
        if i >= text.count || text[i] != #char "(" continue;
        word := slice(text, begin, i - begin);
        if begins_with(word, "taglib_shim_") array_add_if_unique(*names, word);
    }
    if names.count < 30 die("only found % functions in %", names.count, header);
    return names;
}

// ---- Linux ----------------------------------------------------------------------------------------------------

merge_linux :: (objects: [] string, keep: string, merged: string, api: [] string, work: string, platform: string) {
    runtime: [..] string;
    given := option("runtime");
    if given {
        for split(given, ",") if it.count array_add(*runtime, it);
    } else {
        array_add(*runtime, compiler_file("libstdc++.a"), compiler_file("libgcc_eh.a"), compiler_file("libgcc.a"));
    }

    // One relocatable object holding what the C API reaches. COMDAT groups must be resolved now: left in place they
    // keep their signature's name, and a later link could discard our private copy in favor of someone else's.
    linker := option_or("ld", "ld");
    joined := tprint("%/taglib-%-all.o", work, platform);
    args: [..] string;
    array_add(*args, linker, "-r", "-o", joined, "--force-group-allocation");
    // No --gc-sections: binutils 2.38, on the Ubuntu 22.04 runners that build the published archives, leaves
    // R_X86_64_NONE relocations in .eh_frame for what it drops, and the final link then builds no .eh_frame_hdr
    // table. That broke C++ exceptions in other libraries of the same program, faust's among them.
    for api array_add(*args, "-u", it);
    array_add(*args, ..objects);
    array_add(*args, "--start-group");
    array_add(*args, ..runtime);
    array_add(*args, "--end-group");
    run(..args);

    // objcopy cannot localize STB_GNU_UNIQUE, which libstdc++ uses for template statics, so demote those first.
    bytes, ok := read_entire_file(joined);
    if !ok die("cannot read %", joined);
    print("% GNU_UNIQUE symbols made weak\n", demote_unique_symbols(cast([] u8) bytes));
    write_or_die(joined, bytes);
    free(bytes);

    run(option_or("objcopy", "objcopy"), "--strip-debug", tprint("--keep-global-symbols=%", keep), joined, merged);

    // After objcopy, since that is the step that loses these symbols' weakness.
    bytes, ok = read_entire_file(merged);
    if !ok die("cannot read %", merged);
    print("% transactional memory references made weak\n", weaken_tm_references(cast([] u8) bytes));
    write_or_die(merged, bytes);
    free(bytes);

    check_exports(merged, api);
}

// Links a small C program against the archive and runs it: the linker must accept the archive's unwind tables, which
// it reports only as a warning, and a C++ exception must be caught inside it. Without the table that warning means,
// exceptions in other C++ libraries of the same program stopped working.
check_linked_program :: (archive: string, work: string) {
    source := tprint("%/check_archive.c", work);
    program := tprint("%/check_archive", work);
    write_or_die(source, "#include <stdio.h>\nint taglib_shim_runtime_check(void);\nint main(void) { int ok = taglib_shim_runtime_check(); printf(\"runtime check %d\\n\", ok); return ok == 1 ? 0 : 1; }\n");
    result, out, err := run_command("cc", source, archive, "-lm", "-lpthread", "-o", program, capture_and_return_output = true);
    print("%1%2", out, err);
    if result.type != .EXITED || result.exit_code != 0 die("cannot link a program against %", archive);
    if contains(out, "eh_frame") || contains(err, "eh_frame") die("the linker rejected the unwind tables in %", archive);
    run(program);
    print("a linked program catches C++ exceptions inside the archive\n");
}

// A file the host's GCC ships.
compiler_file :: (file_name: string) -> string {
    result, out, err := run_command("g++", tprint("-print-file-name=%", file_name), capture_and_return_output = true);
    path := trim(out);
    if result.type != .EXITED || result.exit_code != 0 || !contains(path, "/") die("g++ cannot find %: %. Pass runtime=<archives> instead.", file_name, err);
    return copy_string(path);
}

// ---- macOS ----------------------------------------------------------------------------------------------------

// Everything not listed becomes local when `ld -r` is given a list. The C++ runtime stays the system's libc++.
merge_macos :: (objects: [] string, keep: string, merged: string) {
    args: [..] string;
    array_add(*args, "ld", "-r", "-o", merged, "-exported_symbols_list", keep);
    array_add(*args, ..objects);
    if run(..args, may_fail = true) == 0 return;
    print("warning: ld -r with an export list failed, so TagLib's C++ names stay global\n");
    args.count = 0;
    array_add(*args, "ld", "-r", "-o", merged);
    array_add(*args, ..objects);
    run(..args);
}

// ---- ELF ------------------------------------------------------------------------------------------------------

Elf_Section :: struct {
    type: u32;
    offset: u64;
    size: u64;
    link: u32;
}

SHT_SYMTAB :: 2;
ELF_SYM_SIZE :: 24;

read_u16 :: (b: [] u8, at: u64) -> u16 { return (cast(*u16) (b.data + at)).*; }
read_u32 :: (b: [] u8, at: u64) -> u32 { return (cast(*u32) (b.data + at)).*; }
read_u64 :: (b: [] u8, at: u64) -> u64 { return (cast(*u64) (b.data + at)).*; }

// Assumes a little-endian ELF64 object, which is all this script makes.
elf_section :: (b: [] u8, index: u64) -> Elf_Section {
    table := read_u64(b, 40);
    entry := read_u16(b, 58);
    at := table + index * entry;
    s: Elf_Section;
    s.type = read_u32(b, at + 4);
    s.offset = read_u64(b, at + 24);
    s.size = read_u64(b, at + 32);
    s.link = read_u32(b, at + 40);
    return s;
}

elf_symtab :: (b: [] u8) -> Elf_Section {
    if b.count < 64 || b[0] != 0x7f || b[1] != #char "E" || b[4] != 2 || b[5] != 1 die("not a little-endian ELF64 object");
    // A count of 0 means it did not fit, and section 0's size holds it. Merging C++ objects gets there.
    count := cast(u64) read_u16(b, 60);
    if !count count = elf_section(b, 0).size;
    for i: 0..cast(int) count - 1 {
        s := elf_section(b, cast(u64) i);
        if s.type == SHT_SYMTAB return s;
    }
    die("no symbol table");
    return .{};
}

demote_unique_symbols :: (b: [] u8) -> int {
    STB_WEAK :: 2;
    STB_GNU_UNIQUE :: 10;
    symtab := elf_symtab(b);
    changed := 0;
    at := symtab.offset;
    end := symtab.offset + symtab.size;
    while at < end {
        info := b[at + 4];
        if info >> 4 == STB_GNU_UNIQUE {
            b[at + 4] = (STB_WEAK << 4) | (info & 0xf);
            changed += 1;
        }
        at += ELF_SYM_SIZE;
    }
    return changed;
}

// libstdc++ declares libitm's symbols weak, and objcopy (binutils 2.38, on ubuntu-22.04) writes them back strong, which
// broke the program using every binding once already (see bindings/sherpa-onnx/tools/build_libs.jai). So they go back.
weaken_tm_references :: (b: [] u8) -> int {
    STB_GLOBAL :: 1;
    STB_WEAK :: 2;
    symtab := elf_symtab(b);
    names := elf_section(b, symtab.link);
    changed := 0;
    at := symtab.offset;
    end := symtab.offset + symtab.size;
    while at < end {
        defer at += ELF_SYM_SIZE;
        info := b[at + 4];
        if info >> 4 != STB_GLOBAL || read_u16(b, at + 6) != 0 continue;
        name := to_string(b.data + names.offset + read_u32(b, at));
        if begins_with(name, "_ITM_") || begins_with(name, "_ZGTt") {
            b[at + 4] = (STB_WEAK << 4) | (info & 0xf);
            changed += 1;
        }
    }
    return changed;
}

// What glibc itself provides, though named like the C++ runtime.
FROM_LIBC :: string.["__cxa_atexit", "__cxa_finalize", "__cxa_thread_atexit_impl"];

// Fails unless the object defines exactly the public names, and needs nothing C++ from outside.
check_exports :: (path: string, api: [] string) {
    bytes, ok := read_entire_file(path);
    if !ok die("cannot read %", path);
    b := cast([] u8) bytes;
    symtab := elf_symtab(b);
    names := elf_section(b, symtab.link);
    exported := 0;
    outside: [..] string;
    at := symtab.offset;
    end := symtab.offset + symtab.size;
    while at < end {
        defer at += ELF_SYM_SIZE;
        if b[at + 4] >> 4 == 0 continue;
        name := to_string(b.data + names.offset + read_u32(b, at));
        defined := read_u16(b, at + 6) != 0;
        if defined {
            exported += 1;
            if !array_find(api, name) die("% is still global in %", name, path);
        } else if begins_with(name, "taglib_shim_") {
            die("% is declared but not defined", name);
        } else if b[at + 4] >> 4 == 1 && (begins_with(name, "_Z") || (begins_with(name, "__cxa") && !array_find(FROM_LIBC, name)) || begins_with(name, "__cxx") || begins_with(name, "__gxx") || begins_with(name, "_Unwind")) {
            array_add(*outside, name); // A strong reference; weak ones, such as libitm's, may stay unresolved.
        }
    }
    if outside.count die("the object still needs % C++ runtime symbols, such as %", outside.count, outside[0]);
    if exported != api.count die("% public names, but % global definitions", api.count, exported);
    print("exports exactly the % public symbols; no outside C++ runtime needed\n", exported);
    free(bytes);
}
