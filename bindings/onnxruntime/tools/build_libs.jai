// Provides the prebuilt archive for the host by repackaging a static build of ONNX Runtime. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp            does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force   rebuilds
//
// Nothing is compiled from ONNX Runtime's source. The bits are csukuangfj/onnxruntime-libs' static builds of ONNX Runtime
// 1.28.2, the same files sherpa-onnx 2.0.3 links (see `bindings/sherpa-onnx`), pinned by SHA-256 below. They are CPU only,
// with no XNNPACK. This script adds `tools/entry.c`, which exports ONNX Runtime's one C entry point under a name of its
// own, `OrtJaiGetApiBase`, and merges:
//   Linux    `ld -r` pulls what the entry point reaches, plus the host's libstdc++.a, libgcc_eh.a and libgcc.a, into one
//            object, and then every symbol except `OrtJaiGetApiBase` is made local, so neither ONNX Runtime nor the C++
//            runtime inside can clash with anything else in the program, including sherpa-onnx's own ONNX Runtime.
//            Needs cc, ld, objcopy, ar and a g++ that knows its libstdc++.a.
//   macOS    `ld -r` with `-exported_symbol _OrtJaiGetApiBase`, which makes every other symbol local in the one object it
//            writes; then `libtool -static`. The system libc++ is used at link time. Needs Xcode Command Line Tools.
//   Windows  `lib.exe`, from the static /MD build, unchanged, plus `entry.obj`. COFF archives can't hide symbols, so
//            ONNX Runtime stays global there. sherpa-onnx's Windows archive leaves its own out and links this one, so a
//            program has one copy; see the README. Needs tar (ships with Windows) and a Visual Studio prompt.
//
// Consumers never run this. See tools/fetch.jai for the prebuilt download.
//
// To cross-build for Linux from another machine, name the target and its tools:
//   jaic tools/build_libs.jai -interp -- force target=linux-arm64 libstdcxx=<path> libgcc_eh=<path> libgcc=<path>
//        "cc=zig cc -target aarch64-linux-gnu.2.28" ld=ld.lld objcopy=llvm-objcopy ar=llvm-ar
#load "../../../tools/build_common.jai";

VERSION :: "1.28.2";
BASE_URL :: "https://github.com/csukuangfj/onnxruntime-libs/releases/download/v1.28.2";
ENTRY :: "OrtJaiGetApiBase";

Asset :: struct {
    platform: string;
    file: string;
    sha256: string;
}

ASSETS :: Asset.[
    .{ "linux-x64", "onnxruntime-linux-x64-static_lib-1.28.2-glibc2_17.zip", "2dada92465b40a16fb5011956d93eaf90e3091cf621a953e5371a5e6a687794e" },
    .{ "linux-arm64", "onnxruntime-linux-aarch64-static_lib-1.28.2-glibc2_17.zip", "fba13fa68dbc9305512869bfa74f53a15e7af983c44ba8a9cbecbce5c21b33b3" },
    .{ "macos-arm64", "onnxruntime-osx-arm64-static_lib-1.28.2.zip", "bf6e35dc9440d2899c3d21f52b1045fb99176a6ae822281b7245c5418cc338ab" },
    .{ "macos-x64", "onnxruntime-osx-x86_64-static_lib-1.28.2.zip", "cf879fe1fae47078d84fea4d8d4f8d5e38da813c9c3890dd5cc2ff28524c71c8" },
    .{ "windows-x64", "onnxruntime-win-x64-static_lib-MD-Release-1.28.2.tar.bz2", "6fdf64a246ff8c46a303f84b7514e94eda63ae8fefa94491b157f9c14449dbaa" },
];

// The C headers the binding is generated from, copied into vendor/include/ when missing.
HEADERS :: string.[
    "onnxruntime_c_api.h", "onnxruntime_ep_c_api.h", "onnxruntime_error_code.h", "cpu_provider_factory.h",
    "onnxruntime_session_options_config_keys.h", "onnxruntime_run_options_config_keys.h",
];

main :: () {
    root := tprint("%..", #filepath);
    set_working_directory(root);

    platform := host_platform();
    if option("target") platform = option("target");
    windows := begins_with(platform, "windows");
    output := tprint("lib/%/%", platform, ifx windows then "onnxruntime.lib" else "libonnxruntime.a");
    if file_exists(output) && !wants_force() {
        print("% exists, nothing to do\n", output);
        return;
    }

    asset: Asset;
    for ASSETS if it.platform == platform asset = it;
    if !asset.file die("no ONNX Runtime build is known for %", platform);

    work := ".build";
    make_directory_if_it_does_not_exist(work, recursive = true);
    cache := tprint("%/%", work, asset.file);
    folder := asset.file;
    if ends_with(folder, ".zip") folder = slice(folder, 0, folder.count - ".zip".count);
    else folder = slice(folder, 0, folder.count - ".tar.bz2".count);
    unpacked := tprint("%/%", work, folder);

    if ends_with(asset.file, ".zip") {
        if !file_exists(tprint("%/lib/libonnxruntime.a", unpacked)) fetch_and_unpack(tprint("%/%", BASE_URL, asset.file), asset.sha256, cache, work);
    } else {
        if !file_exists(cache) download(tprint("%/%", BASE_URL, asset.file), cache);
        verify(cache, asset.sha256);
        if !file_exists(tprint("%/lib/onnxruntime.lib", unpacked)) untar(work, asset.file);
    }
    vendor_headers(tprint("%/include", unpacked));

    make_directory_if_it_does_not_exist(path_strip_filename(output), recursive = true);
    if file_exists(output) file_delete(output);

    if windows {
        entry := tprint("%/entry.obj", work);
        run("cl", "/nologo", "/c", "/O2", "/MD", "/Ivendor/include", tprint("/Fo%", entry), "tools/entry.c");
        run("lib", "/NOLOGO", tprint("/OUT:%", output), entry, tprint("%/lib/onnxruntime.lib", unpacked));
    } else if begins_with(platform, "macos") {
        merge_macos(work, platform, tprint("%/lib/libonnxruntime.a", unpacked), output);
    } else {
        merge_linux(work, tprint("%/lib/libonnxruntime.a", unpacked), output);
    }

    if !file_exists(output) die("% was not written", output);
    print("wrote %\n", output);
    // The unpacked build is 80 MB to 1 GB; keep only the download, which is checked again on reuse.
    delete_directory(unpacked);
}

// `name=value` from the command line, or "".
option :: (name: string) -> string {
    prefix := tprint("%=", name);
    for get_command_line_arguments() if begins_with(it, prefix) return slice(it, prefix.count, it.count - prefix.count);
    return "";
}

verify :: (path: string, sha256: string) {
    bytes, ok := read_entire_file(path);
    if !ok die("cannot read %", path);
    actual := sha256_hex(cast([] u8) bytes);
    free(bytes);
    if actual != sha256 {
        if !is_offline() file_delete(path);
        die("sha256 mismatch for %: expected %, got %", path, sha256, actual);
    }
}

// The file name is relative to `work`: Windows drive letters upset some tar builds.
untar :: (work: string, file_name: string) {
    #if OS == .WINDOWS {
        // Prefer the bsdtar that ships with Windows, which needs no separate bzip2.
        Environment :: #import "Extensions/Environment";
        system_root := Environment.environment_variable("SystemRoot");
        tool := ifx system_root then tprint("%\\System32\\tar.exe", system_root) else "tar";
        run(tool, "-xjf", file_name, cwd = work);
    } else {
        run("tar", "-xjf", file_name, cwd = work);
    }
}

// The headers are committed; this restores any that were deleted to upgrade.
vendor_headers :: (include: string) {
    for HEADERS {
        path := tprint("vendor/include/%", it);
        if file_exists(path) continue;
        make_directory_if_it_does_not_exist("vendor/include", recursive = true);
        if !copy_file(tprint("%/%", include, it), path) die("cannot copy % from %", it, include);
    }
}

// `cc` from the command line, split into words, or the default.
c_compiler :: (fallback: string) -> [..] string {
    words: [..] string;
    cc := option("cc");
    if !cc cc = fallback;
    for split(cc, " ") if it.count array_add(*words, it);
    return words;
}

// ---- macOS ----------------------------------------------------------------------------------------------------

merge_macos :: (work: string, platform: string, archive: string, output: string) {
    arch := ifx platform == "macos-arm64" then "arm64" else "x86_64";
    entry := tprint("%/entry.o", work);
    compile := c_compiler("cc");
    array_add(*compile, "-arch", arch, "-mmacosx-version-min=11.0", "-c", "-O2", "-Ivendor/include", "-o", entry, "tools/entry.c");
    run(..compile);

    // One object holding what the entry point reaches. Symbols not exported become local, so this copy of ONNX Runtime
    // is private, however many others the program links.
    merged := tprint("%/onnxruntime-merged.o", work);
    run("ld", "-r", "-arch", arch, "-o", merged, "-exported_symbol", tprint("_%", ENTRY), entry, archive);

    // Check what is left global: only the entry point may be defined.
    result, out, err, _ := run_command("nm", "-g", "-U", merged, capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 die("nm failed: %", err);
    defined := 0;
    for line: split(out, "\n") {
        fields := split(trim(line), " ");
        if fields.count < 3 continue;
        name := fields[fields.count - 1];
        if name != tprint("_%", ENTRY) die("% is still global in %", name, merged);
        defined += 1;
    }
    if defined != 1 die("% global definitions in %, expected only _%", defined, merged, ENTRY);
    // And ONNX Runtime really is inside, as a local definition, rather than left for the final link to find elsewhere.
    result, out, err, _ = run_command("nm", "-u", merged, capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 die("nm failed: %", err);
    for line: split(out, "\n") if trim(line) == "_OrtGetApiBase" || begins_with(trim(line), "__ZN11onnxruntime") die("% still needs % from outside", merged, trim(line));
    print("exports only _%, with ONNX Runtime inside\n", ENTRY);

    run("libtool", "-static", "-no_warning_for_no_symbols", "-o", output, merged);
}

// ---- Linux ----------------------------------------------------------------------------------------------------

merge_linux :: (work: string, archive: string, output: string) {
    runtime: [3] string;
    runtime[0] = compiler_file("libstdcxx", "libstdc++.a");
    runtime[1] = compiler_file("libgcc_eh", "libgcc_eh.a");
    runtime[2] = compiler_file("libgcc", "libgcc.a");

    keep_file := tprint("%/keep-symbols.txt", work);
    write_entire_file(keep_file, tprint("%\n", ENTRY));

    // The entry point, and forwarders for symbols modern glibc no longer lets you link.
    entry := tprint("%/entry.o", work);
    compat := tprint("%/compat_glibc.o", work);
    compile_one :: (source: string, object: string) {
        compile := c_compiler("cc");
        array_add(*compile, "-c", "-O2", "-fPIC", "-Ivendor/include", "-o", object, source);
        run(..compile);
    }
    compile_one("tools/entry.c", entry);
    compile_one("tools/compat_glibc.c", compat);

    // One relocatable object holding what the entry point reaches. COMDAT groups must be resolved now: left in place
    // they keep their signature's name, and a later link could discard our private copy in favor of someone else's.
    // No --gc-sections: with binutils 2.38 (Ubuntu 22.04) it breaks the unwind tables of `ld -r` output.
    linker := option("ld");
    if !linker linker = "ld";
    merged := tprint("%/onnxruntime-merged.o", work);
    args: [..] string;
    // Some of ONNX Runtime's assembly objects have no .note.GNU-stack, which would make every program's stack executable.
    array_add(*args, linker, "-r", "-o", merged, "--force-group-allocation", "-z", "noexecstack");
    array_add(*args, "-u", ENTRY, "-u", "__cxa_pure_virtual");
    array_add(*args, entry, compat, "--start-group", archive);
    for runtime array_add(*args, it);
    array_add(*args, "--end-group");
    run(..args);

    // objcopy cannot localize STB_GNU_UNIQUE, which libstdc++ uses for template statics, so demote those first. And
    // the C++ and transactional-memory names this object refers to weakly but nobody defines, such as the TLS init
    // function of re2::hooks::context, get private names: they mean "absent, so 0", but under their own names another
    // archive's strong reference to the same name makes the final link fail. sherpa-onnx's linux-arm64 archive has
    // exactly that reference.
    bytes, ok := read_entire_file(merged);
    if !ok die("cannot read %", merged);
    demoted := demote_unique_symbols(cast([] u8) bytes);
    print("% GNU_UNIQUE symbols made weak\n", demoted);
    if !write_entire_file(merged, bytes) die("cannot write %", merged);
    renames: String_Builder;
    renamed := 0;
    for weak_undefined_names(cast([] u8) bytes) {
        if !begins_with(it, "_Z") && !begins_with(it, "_ITM_") continue;
        print_to_builder(*renames, "% %%\n", it, WEAK_PREFIX, it);
        renamed += 1;
    }
    print("% weak references to absent C++ symbols made private\n", renamed);
    renames_file := tprint("%/renames.txt", work);
    write_entire_file(renames_file, builder_to_string(*renames));
    free(bytes);

    objcopy := option("objcopy");
    if !objcopy objcopy = "objcopy";
    private := tprint("%/onnxruntime-private.o", work);
    run(objcopy, "--strip-debug", tprint("--keep-global-symbols=%", keep_file), tprint("--redefine-syms=%", renames_file), merged, private);
    file_delete(merged);

    // After objcopy, since objcopy in binutils 2.38 (Ubuntu 22.04) turns weak undefined symbols into strong ones.
    bytes, ok = read_entire_file(private);
    if !ok die("cannot read %", private);
    print("% references made weak again\n", weaken_references(cast([] u8) bytes));
    // binutils 2.38 marks the merged object's stack note executable even with -z noexecstack, so it is cleared here.
    if clear_executable_stack(cast([] u8) bytes) print("stack note made non-executable\n");
    if !write_entire_file(private, bytes) die("cannot write %", private);
    free(bytes);

    check_exports(private);

    ar := option("ar");
    if !ar ar = "ar";
    run(ar, "rcs", output, private);
    file_delete(private);
}

// A file the host's C++ compiler ships, or the path given on the command line.
compiler_file :: (option_name: string, file_name: string) -> string {
    given := option(option_name);
    if given return given;
    result, out, err, _ := run_command("g++", tprint("-print-file-name=%", file_name), capture_and_return_output = true);
    path := trim(out);
    if result.type != .EXITED || result.exit_code != 0 || !contains(path, "/") die("g++ cannot find %: %", file_name, err);
    return copy_string(path);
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

read_u16 :: (b: [] u8, at: u64) -> u16 {
    return (cast(*u16) (b.data + at)).*;
}

read_u32 :: (b: [] u8, at: u64) -> u32 {
    return (cast(*u32) (b.data + at)).*;
}

read_u64 :: (b: [] u8, at: u64) -> u64 {
    return (cast(*u64) (b.data + at)).*;
}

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

// The prefix for weak references to absent symbols, which keeps them out of reach of other archives' references.
WEAK_PREFIX :: "OrtJaiWeak.";

// Names of undefined symbols this object refers to weakly.
weak_undefined_names :: (b: [] u8) -> [..] string {
    STB_WEAK :: 2;
    symtab := elf_symtab(b);
    names := elf_section(b, symtab.link);
    result: [..] string;
    at := symtab.offset;
    end := symtab.offset + symtab.size;
    while at < end {
        defer at += ELF_SYM_SIZE;
        if b[at + 4] >> 4 != STB_WEAK || read_u16(b, at + 6) != 0 continue;
        name := to_string(b.data + names.offset + read_u32(b, at));
        if name array_add(*result, copy_string(name));
    }
    return result;
}

// libstdc++ declares libitm's symbols weak, and the renamed references above are weak too. objcopy in binutils 2.38 makes
// them strong in the object it writes, which then fails to link, so they go back.
weaken_references :: (b: [] u8) -> int {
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
        if begins_with(name, WEAK_PREFIX) || begins_with(name, "_ITM_") || begins_with(name, "_ZGTt") {
            b[at + 4] = (STB_WEAK << 4) | (info & 0xf);
            changed += 1;
        }
    }
    return changed;
}

// Clears SHF_EXECINSTR on .note.GNU-stack, which is what decides whether programs get an executable stack, and dies if
// there's no such section. Returns whether it changed anything.
clear_executable_stack :: (b: [] u8) -> bool {
    SHF_EXECINSTR :: 4;
    count := cast(u64) read_u16(b, 60);
    if !count count = elf_section(b, 0).size;
    names_index := cast(u64) read_u16(b, 62);
    if names_index == 0xffff names_index = elf_section(b, 0).link;
    names := elf_section(b, names_index);
    table := read_u64(b, 40);
    entry := read_u16(b, 58);
    for i: 0..cast(int) count - 1 {
        at := table + cast(u64) i * entry;
        name := to_string(b.data + names.offset + read_u32(b, at));
        if name != ".note.GNU-stack" continue;
        flags := read_u64(b, at + 8);
        if !(flags & SHF_EXECINSTR) return false;
        (cast(*u64) (b.data + at + 8)).* = flags & ~cast(u64) SHF_EXECINSTR;
        return true;
    }
    die("no .note.GNU-stack section, so programs would get an executable stack");
    return false;
}

// Fails unless the object defines only the entry point, and needs nothing C++ from outside.
check_exports :: (path: string) {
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
            if name != ENTRY die("% is still global in %", name, path);
        } else if begins_with(name, WEAK_PREFIX) {
            if b[at + 4] >> 4 != 2 die("% should be a weak reference", name);
        } else if begins_with(name, "_ZN") || begins_with(name, "_ZS") || begins_with(name, "__cxx") || begins_with(name, "__gxx") || begins_with(name, "_Unwind") || begins_with(name, "Ort") {
            array_add(*outside, copy_string(name));
        }
    }
    if outside.count die("the object still needs % C++ or ONNX Runtime symbols from outside, such as %", outside.count, outside[0]);
    if exported != 1 die("% global definitions, expected only %", exported, ENTRY);
    print("exports only %; no outside C++ runtime needed\n", ENTRY);
    free(bytes);
}
