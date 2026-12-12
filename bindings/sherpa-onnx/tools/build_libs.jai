// Provides the prebuilt archive for the host by repackaging upstream's static release. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp            does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force   rebuilds
//
// Nothing is compiled from upstream source. k2-fsa publishes static archives of sherpa-onnx with a static onnxruntime
// for all five platforms, so this script downloads the pinned one, checks its SHA-256 and merges it:
//   Linux    `ld -r` pulls only what the C API reaches, plus the host's libstdc++.a, libgcc_eh.a and libgcc.a, into one
//            object; everything except the C API is then made local, so the C++ runtime inside cannot clash with any
//            other library in the program. Needs tar + bzip2, cc, ld, objcopy, ar and a g++ that knows its libstdc++.a.
//   macOS    `libtool -static`. The system libc++ is used at link time. Needs tar and Xcode Command Line Tools.
//   Windows  `lib.exe`, from upstream's static /MD build, leaving ONNX Runtime out: COFF archives can't hide symbols,
//            so a private copy is impossible, and programs link `bindings/onnxruntime`'s archive instead (see
//            c/link.jai and the README). The only name sherpa-onnx's own objects need from it is `OrtGetApiBase`.
//            Afterwards this provides that archive too, as `build.jai -- libs onnxruntime` would. Needs tar (ships
//            with Windows) and a Visual Studio prompt.
//
// Upstream only publishes .tar.bz2, which Extensions/Archive cannot read; that is why `tar` is needed here. Consumers
// never run this. See tools/fetch.jai for the prebuilt download.
//
// To cross-build for Linux from another machine, name the target and its tools:
//   jaic tools/build_libs.jai -interp -- force target=linux-arm64 libstdcxx=<path> libgcc_eh=<path> libgcc=<path>
//        "cc=zig cc -target aarch64-linux-gnu.2.28" ld=ld.lld objcopy=llvm-objcopy ar=llvm-ar
#load "../../../tools/build_common.jai";
#load "coff_archive.jai";

VERSION :: "2.0.3";
HEADER_SHA256 :: "1f738de63a206328253ff471edda96b011fa1bd6f2a028f82967a7761abc2edd";

Asset :: struct {
    platform: string;
    name: string;
    sha256: string;
}

ASSETS :: Asset.[
    .{ "linux-x64", "linux-x64-static-lib", "f927e695d29b8c7ea3fda97eed215204b210fd57f9faf990a93377bac098ad57" },
    .{ "linux-arm64", "linux-aarch64-static-lib", "11f9860fd4dc18af397a493ee9bcb88d18c6ba1b235fb3041ec1a3ef6522364b" },
    .{ "macos-arm64", "osx-arm64-static-lib", "c86468ad8f79b679550f0865cc1a67747f58b8cc8780623ed7d8367fd4b541a3" },
    .{ "macos-x64", "osx-x64-static-lib", "aa2669f175bc3b496788308e211e1bbb792ca7ba654f79db69bf20bef1d597a0" },
    .{ "windows-x64", "win-x64-static-MD-Release-lib", "4187678699067d486950717c1e667b2e9a59aef83106a0e8a12328ffb750adf2" },
];

// What goes in, from upstream's lib/ folder. Left out on purpose: portaudio (demo programs only) and the C++ API.
MEMBERS :: string.[
    "sherpa-onnx-core", "sherpa-onnx-fst", "sherpa-onnx-fstfar", "sherpa-onnx-kaldifst-core", "kaldi-decoder-core",
    "kaldi-hmm-gmm-core", "kaldi-native-fbank-core", "kaldi-native-io-core", "kissfft-float", "ssentencepiece_core",
    "utf8proc", "onnxruntime",
];

// Upstream's member that is ONNX Runtime. Left out on Windows, where `bindings/onnxruntime` provides it.
ONNXRUNTIME_MEMBER :: "onnxruntime";

C_API_MEMBER :: "sherpa-onnx-c-api";

main :: () {
    root := tprint("%..", #filepath);
    set_working_directory(root);

    platform := host_platform();
    if option("target") platform = option("target");
    windows := begins_with(platform, "windows");
    output := tprint("lib/%/%", platform, ifx windows then "sherpa-onnx.lib" else "libsherpa-onnx.a");
    if file_exists(output) && !wants_force() {
        print("% exists, nothing to do\n", output);
        return;
    }

    asset: Asset;
    for ASSETS if it.platform == platform asset = it;
    if !asset.name die("no upstream archive is known for %", platform);

    work := ".build";
    make_directory_if_it_does_not_exist(work, recursive = true);
    vendor_header(work);

    full_name := tprint("sherpa-onnx-v%-%", VERSION, asset.name);
    tarball := tprint("%.tar.bz2", full_name);
    cache := tprint("%/%", work, tarball);
    if !file_exists(cache) download(tprint("https://github.com/k2-fsa/sherpa-onnx/releases/download/v%/%", VERSION, tarball), cache);
    verify(cache, asset.sha256);

    unpacked := tprint("%/%/lib", work, full_name);
    if !file_exists(tprint("%/%", unpacked, library_file(C_API_MEMBER, windows))) untar(work, tarball);

    make_directory_if_it_does_not_exist(path_strip_filename(output), recursive = true);
    if file_exists(output) file_delete(output);

    if windows {
        args: [..] string;
        array_add(*args, "lib", "/NOLOGO", tprint("/OUT:%", output), tprint("%/%", unpacked, library_file(C_API_MEMBER, true)));
        for MEMBERS if it != ONNXRUNTIME_MEMBER array_add(*args, tprint("%/%", unpacked, library_file(it, true)));
        run(..args);
        check_no_onnxruntime(output);
    } else if begins_with(platform, "macos") {
        args: [..] string;
        array_add(*args, "libtool", "-static", "-no_warning_for_no_symbols", "-o", output, tprint("%/%", unpacked, library_file(C_API_MEMBER, false)));
        for MEMBERS array_add(*args, tprint("%/%", unpacked, library_file(it, false)));
        run(..args);
    } else {
        merge_linux(work, unpacked, output);
    }

    if !file_exists(output) die("% was not written", output);
    print("wrote %\n", output);

    // Building for the host only: the archive is needed to link anything, but not to write this one.
    if windows && platform == host_platform() provide_onnxruntime();
}

// ---- Windows --------------------------------------------------------------------------------------------------

// Fails if the archive defines any of ONNX Runtime, which would make the linker take some of it from here and the rest
// from `bindings/onnxruntime`.
check_no_onnxruntime :: (path: string) {
    names, error := coff_archive_symbols(path);
    if error die("%", error);
    for names if is_onnxruntime_symbol(it) die("% still defines %, from ONNX Runtime", path, it);
    if !array_find(names, "SherpaOnnxGetVersionStr") die("% doesn't define sherpa-onnx's C API", path);
    print("% defines % symbols, none of them ONNX Runtime's\n", path, names.count);
}

// `bindings/onnxruntime`'s archive, which programs link on Windows: kept if there, else downloaded, else built.
provide_onnxruntime :: () {
    run("jaic", "build.jai", "-interp", "--", "libs", "onnxruntime", cwd = "../..");
}

// `name=value` from the command line, or "".
option :: (name: string) -> string {
    prefix := tprint("%=", name);
    for get_command_line_arguments() if begins_with(it, prefix) return slice(it, prefix.count, it.count - prefix.count);
    return "";
}

library_file :: (name: string, windows: bool) -> string {
    return ifx windows then tprint("%.lib", name) else tprint("lib%.a", name);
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

// The header is committed; this restores it if someone deleted it to upgrade.
vendor_header :: (work: string) {
    path := "vendor/include/c-api.h";
    if file_exists(path) return;
    download(tprint("https://raw.githubusercontent.com/k2-fsa/sherpa-onnx/v%/sherpa-onnx/c-api/c-api.h", VERSION), path);
    verify(path, HEADER_SHA256);
}

// ---- Linux ----------------------------------------------------------------------------------------------------

merge_linux :: (work: string, unpacked: string, output: string) {
    runtime: [3] string;
    runtime[0] = compiler_file("libstdcxx", "libstdc++.a");
    runtime[1] = compiler_file("libgcc_eh", "libgcc_eh.a");
    runtime[2] = compiler_file("libgcc", "libgcc.a");

    // Every public name, one per line, as objcopy wants them.
    api := public_symbols("vendor/include/c-api.h");
    keep_file := tprint("%/keep-symbols.txt", work);
    keep: String_Builder;
    for api print_to_builder(*keep, "%\n", it);
    write_entire_file(keep_file, builder_to_string(*keep));
    print("% public symbols\n", api.count);

    // Forwarders for symbols modern glibc no longer lets you link.
    compat := tprint("%/compat_glibc.o", work);
    compile: [..] string;
    cc := option("cc");
    if !cc cc = "cc";
    for split(cc, " ") if it.count array_add(*compile, it);
    array_add(*compile, "-c", "-O2", "-fPIC", "-o", compat, "tools/compat_glibc.c");
    run(..compile);

    inputs: [..] string;
    array_add(*inputs, compat, tprint("%/%", unpacked, library_file(C_API_MEMBER, false)));
    for MEMBERS array_add(*inputs, tprint("%/%", unpacked, library_file(it, false)));
    for runtime array_add(*inputs, it);
    for inputs check_no_executable_stack(it);

    // One relocatable object holding what the C API reaches. COMDAT groups must be resolved now: left in place they
    // keep their signature's name, and a later link could discard our private copy in favor of someone else's.
    linker := option("ld");
    if !linker linker = "ld";
    merged := tprint("%/sherpa-onnx-merged.o", work);
    args: [..] string;
    array_add(*args, linker, "-r", "-o", merged, "--force-group-allocation");
    // ONNX Runtime's assembly files lack the .note.GNU-stack section that says they need no executable stack (39 of them on x64), and for want
    // of it `ld` marks the whole object as needing one. The official Jai compiler's linker refuses that. None of them needs it: code that does,
    // such as a C function passing a nested one, comes with a note that says so, and check_no_executable_stack below stops if an input has one.
    array_add(*args, "-z", "noexecstack");
    // GNU ld can drop unreachable sections here; lld refuses --gc-sections together with -r.
    if !contains(linker, "lld") array_add(*args, "--gc-sections");
    for api array_add(*args, "-u", it);
    array_add(*args, "-u", "__cxa_pure_virtual");
    array_add(*args, compat, tprint("%/%", unpacked, library_file(C_API_MEMBER, false)), "--start-group");
    for MEMBERS array_add(*args, tprint("%/%", unpacked, library_file(it, false)));
    for runtime array_add(*args, it);
    array_add(*args, "--end-group");
    run(..args);

    // objcopy cannot localize STB_GNU_UNIQUE, which libstdc++ uses for template statics, so demote those first.
    bytes, ok := read_entire_file(merged);
    if !ok die("cannot read %", merged);
    demoted := demote_unique_symbols(cast([] u8) bytes);
    print("% GNU_UNIQUE symbols made weak\n", demoted);
    if !write_entire_file(merged, bytes) die("cannot write %", merged);
    free(bytes);

    objcopy := option("objcopy");
    if !objcopy objcopy = "objcopy";
    private := tprint("%/sherpa-onnx-private.o", work);
    run(objcopy, "--strip-debug", tprint("--keep-global-symbols=%", keep_file), merged, private);

    // After objcopy, since that is the step that loses these symbols' weakness.
    bytes, ok = read_entire_file(private);
    if !ok die("cannot read %", private);
    print("% transactional memory references made weak\n", weaken_tm_references(cast([] u8) bytes));
    if !write_entire_file(private, bytes) die("cannot write %", private);
    free(bytes);

    check_exports(private, api);

    ar := option("ar");
    if !ar ar = "ar";
    run(ar, "rcs", output, private);
    check_no_executable_stack(output, note_required = true);
}

// A file the host's C++ compiler ships, or the path given on the command line.
compiler_file :: (option_name: string, file_name: string) -> string {
    given := option(option_name);
    if given return given;
    result, out, err := run_command("g++", tprint("-print-file-name=%", file_name), capture_and_return_output = true);
    path := trim(out);
    if result.type != .EXITED || result.exit_code != 0 || !contains(path, "/") die("g++ cannot find %: %", file_name, err);
    return copy_string(path);
}

// The names the header declares as functions, leaving out the HarmonyOS-only block.
public_symbols :: (header: string) -> [] string {
    text, ok := read_entire_file(header);
    if !ok die("cannot read %", header);
    start := find_index_from_left(text, "#ifdef __OHOS__");
    if start >= 0 {
        rest := slice(text, start, text.count - start);
        finish := find_index_from_left(rest, "#endif");
        if finish < 0 die("unterminated __OHOS__ block in %", header);
        text = tprint("%\n%", slice(text, 0, start), slice(rest, finish, rest.count - finish));
    }
    is_word :: (c: u8) -> bool {
        return (c >= #char "a" && c <= #char "z") || (c >= #char "A" && c <= #char "Z") || (c >= #char "0" && c <= #char "9") || c == #char "_";
    }
    names: [..] string;
    i := 0;
    while i < text.count {
        if !is_word(text[i]) {
            i += 1;
            continue;
        }
        begin := i;
        while i < text.count && is_word(text[i]) i += 1;
        if i >= text.count || text[i] != #char "(" continue;
        word := slice(text, begin, i - begin);
        if !begins_with(word, "Sherpa") continue;
        array_add_if_unique(*names, word);
    }
    if !names.count die("no functions found in %", header);
    return names;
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
        s := elf_section(b, xx i);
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

// libstdc++ declares libitm's symbols weak. They are still weak before objcopy runs on ubuntu-22.04 (binutils 2.38), and
// strong in the object it writes. The program using all bindings then failed with "undefined reference to _ITM_RU1",
// reported from the libstdc++ copy inside faust's archive, whose own references are the weak ones. So they go back.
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

// Fails if an object file, or one in an archive, says that it needs an executable stack. With `note_required`, also if it doesn't say.
check_no_executable_stack :: (path: string, note_required := false) {
    text, ok := read_entire_file(path);
    if !ok die("cannot read %", path);
    bytes := cast([] u8) text;
    defer free(text);
    if !begins_with(text, "!<arch>\n") {
        check_object_stack(path, bytes, note_required);
        return;
    }
    at := 8;
    while at + 60 <= bytes.count {
        size, parsed := string_to_int(trim(slice(text, at + 48, 10)));
        if !parsed || at + 60 + size > bytes.count die("% is a damaged archive", path);
        member := array_view(bytes, at + 60, size);
        if member.count > 64 && member[0] == 0x7f && member[1] == #char "E" check_object_stack(path, member, note_required);
        at += 60 + size + (size & 1);
    }
}

check_object_stack :: (path: string, b: [] u8, note_required: bool) {
    SHF_EXECINSTR :: 4;
    table := read_u64(b, 40);
    entry := read_u16(b, 58);
    count := cast(u64) read_u16(b, 60);
    if !count count = elf_section(b, 0).size;
    names_index := cast(u64) read_u16(b, 62);
    if names_index == 0xffff names_index = elf_section(b, 0).link;
    names := elf_section(b, names_index);
    for i: 0..cast(int) count - 1 {
        at := table + cast(u64) i * entry;
        if to_string(b.data + names.offset + read_u32(b, at)) != ".note.GNU-stack" continue;
        if read_u64(b, at + 8) & SHF_EXECINSTR die("an object in % needs an executable stack", path);
        return;
    }
    if note_required die("an object in % doesn't say whether it needs an executable stack", path);
}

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
        } else if begins_with(name, "Sherpa") {
            die("% is not defined by upstream's archive", name);
        } else if begins_with(name, "_ZN") || begins_with(name, "_ZS") || begins_with(name, "__cxx") || begins_with(name, "__gxx") || begins_with(name, "_Unwind") {
            array_add(*outside, name);
        }
    }
    if outside.count die("the object still needs % C++ runtime symbols, such as %", outside.count, outside[0]);
    if exported != api.count die("% public names, but % global definitions", api.count, exported);
    print("exports exactly the % public symbols; no outside C++ runtime needed\n", exported);
    free(bytes);
}
