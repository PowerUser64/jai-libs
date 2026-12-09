// Native build helpers shared by the ggml, whisper and llama build scripts. Maintainers and CI only; consumers never run
// this. Load it after tools/build_common.jai:
//     #load "../../../tools/build_common.jai";
//     #load "../../ggml/tools/native.jai";
//
// Covers: command-line options, compiling many sources at once, and the two ways the archives keep their C++ inside:
//   Linux  `ld -r` joins the objects with libstdc++, libgcc_eh and libgcc into one relocatable object, then every symbol
//          except the library's C API is made local, so nothing C++ can clash with another library in the program.
//   macOS  `ld -r` with an exported-symbols list, which makes every other symbol local. The system libc++ is underneath.
// Windows has neither (COFF archives can't hide symbols); there the objects go into a `.lib` over the /MD runtime.
#import "Sort";
Environment :: #import "Extensions/Environment";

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

// The platform being built for: `target=<platform>` or the host.
target_platform :: () -> string {
    t := option("target");
    if t return t;
    return host_platform();
}

// The C++ compiler used when the command line names none. A build script can change it for particular sources.
default_cxx := "c++";

// A tool from the command line (`cc=zig cc -target ...`), split into words, or the default.
tool_words :: (name: string, fallback: string) -> [..] string {
    words: [..] string;
    for split(option_or(name, fallback), " ") if it.count array_add(*words, copy_string(it));
    return words;
}

write_or_die :: (path: string, text: string) {
    make_directory_if_it_does_not_exist(path_strip_filename(path), recursive = true);
    if !write_entire_file(path, text) die("cannot write %", path);
}

copy_or_die :: (from: string, to: string) {
    make_directory_if_it_does_not_exist(path_strip_filename(to), recursive = true);
    if !copy_file(from, to) die("cannot copy % to %", from, to);
}

// ---- Compiling --------------------------------------------------------------------------------------------------

Compile_Job :: struct {
    source: string;
    object: string;
    args: [] string;   // the whole command line
}

// A compile command for `source`, by file type: `c_flags` for .c, `cxx_flags` for .cpp, both after `common`.
// On Windows, `cl` takes `/Fo`; elsewhere `-o`.
compile_job :: (source: string, object: string, windows: bool, common: [] string, c_flags: [] string, cxx_flags: [] string) -> Compile_Job {
    args: [..] string;
    is_cpp := ends_with(source, ".cpp") || ends_with(source, ".cc") || ends_with(source, ".cxx");
    is_objc := ends_with(source, ".m");
    if windows {
        array_add(*args, "cl");
    } else {
        // CI's publish workflow sets JAI_LIBS_CCACHE=1 to reuse objects from its last run (see publish-prebuilts.yml).
        if Environment.environment_variable("JAI_LIBS_CCACHE") == "1" array_add(*args, "ccache");
        array_add(*args, ..tool_words(ifx is_cpp then "cxx" else "cc", ifx is_cpp then default_cxx else "cc"));
    }
    array_add(*args, ..common);
    if is_cpp array_add(*args, ..cxx_flags);
    else if !is_objc array_add(*args, ..c_flags);
    if windows array_add(*args, tprint("/Fo%", object));
    else array_add(*args, "-o", object);
    array_add(*args, source);
    return .{source, object, args};
}

// Runs the jobs, `jobs=N` at a time (default 4), skipping any whose object is newer than its source when `reuse` is
// set. Dies if any fails.
run_jobs :: (jobs: [] Compile_Job, reuse := false) {
    parallel := 4;
    if option("jobs") parallel = max(1, string_to_int(option("jobs")));
    todo: [..] int;
    for jobs {
        make_directory_if_it_does_not_exist(path_strip_filename(it.object), recursive = true);
        if reuse && file_exists(it.object) continue;
        array_add(*todo, it_index);
    }

    // Each Process stays where it was started: the library finds its state by address.
    Running :: struct { process: Process; index: int; }
    running: [..] *Running;
    next := 0;
    failures := 0;
    while next < todo.count || running.count {
        while next < todo.count && running.count < parallel {
            r := New(Running);
            r.index = todo[next];
            print("[%/%] %\n", next + 1, todo.count, jobs[r.index].source);
            if !create_process(*r.process, ..jobs[r.index].args) die("cannot start %", jobs[r.index].args[0]);
            array_add(*running, r);
            next += 1;
        }
        // Waits for the oldest; the others keep going meanwhile. Output goes straight to ours.
        r := running[0];
        array_ordered_remove_by_index(*running, 0);
        ok, result := get_process_result(*r.process);
        deinit(*r.process);
        index := r.index;
        free(r);
        if !ok || result.type != .EXITED || result.exit_code != 0 {
            print("error: compiling % failed (%)\n", jobs[index].source, result);
            for jobs[index].args print("% ", it);
            print("\n");
            failures += 1;
        }
    }
    if failures die("% sources failed to compile", failures);
}

// ---- Merging, Linux -------------------------------------------------------------------------------------------

// A file the host's GCC ships, such as libstdc++.a.
compiler_file :: (file_name: string) -> string {
    result, out, err := run_command("g++", tprint("-print-file-name=%", file_name), capture_and_return_output = true);
    path := trim(out);
    if result.type != .EXITED || result.exit_code != 0 || !contains(path, "/") die("g++ cannot find %: %. Pass runtime=<archives> instead.", file_name, err);
    return copy_string(path);
}

// The C++ runtime archives to merge on Linux: `runtime=a,b,c`, or GCC's.
linux_runtime :: () -> [..] string {
    runtime: [..] string;
    given := option("runtime");
    if given {
        for split(given, ",") if it.count array_add(*runtime, copy_string(it));
    } else {
        array_add(*runtime, compiler_file("libstdc++.a"), compiler_file("libgcc_eh.a"), compiler_file("libgcc.a"));
    }
    return runtime;
}

// Joins `objects` (and `archives`, only what they need) into one relocatable object at `output`, keeping global only
// the defined symbols `keep` accepts. Undefined references `may_need` accepts stay, for another archive to provide;
// any other strong reference to the C++ runtime is an error, as it would need a runtime from outside.
// Returns the names kept global.
merge_linux :: (objects: [] string, archives: [] string, output: string, work: string,
                keep: (name: string) -> bool, may_need: (name: string) -> bool) -> [] string {
    joined := tprint("%.all.o", output);
    args: [..] string;
    // COMDAT groups must be resolved now: left in place they keep their signature's name, and a later link could
    // discard our private copy in favor of someone else's. No --gc-sections: with binutils 2.38 (Ubuntu 22.04) it
    // breaks the unwind tables of `ld -r` output (see bindings/taglib/tools/build_libs.jai).
    array_add(*args, option_or("ld", "ld"), "-r", "-o", joined, "--force-group-allocation", "-z", "noexecstack");
    array_add(*args, ..objects);
    if archives.count {
        array_add(*args, "--start-group");
        array_add(*args, ..archives);
        array_add(*args, "--end-group");
    }
    run(..args);

    // objcopy cannot localize STB_GNU_UNIQUE, which libstdc++ uses for template statics, so demote those first.
    bytes, ok := read_entire_file(joined);
    if !ok die("cannot read %", joined);
    print("% GNU_UNIQUE symbols made weak\n", demote_unique_symbols(cast([] u8) bytes));
    write_or_die(joined, bytes);
    kept: [..] string;
    for elf_symbols(cast([] u8) bytes) {
        if it.binding == STB_LOCAL || !it.defined continue;
        if keep(it.name) array_add_if_unique(*kept, copy_string(it.name));
    }
    free(bytes);
    if !kept.count die("nothing to keep global in %", joined);
    quick_sort(kept, compare);
    keep_file := tprint("%.keep.txt", output);
    builder: String_Builder;
    for kept print_to_builder(*builder, "%\n", it);
    write_or_die(keep_file, builder_to_string(*builder));

    run(option_or("objcopy", "objcopy"), "--strip-debug", tprint("--keep-global-symbols=%", keep_file), joined, output);
    file_delete(joined);

    // After objcopy, since objcopy in binutils 2.38 turns weak undefined symbols into strong ones.
    bytes, ok = read_entire_file(output);
    if !ok die("cannot read %", output);
    print("% transactional-memory references made weak again\n", weaken_tm_references(cast([] u8) bytes));
    // binutils 2.38 can mark the merged object's stack note executable; programs would then get an executable stack.
    if clear_executable_stack(cast([] u8) bytes) print("stack note made non-executable\n");
    write_or_die(output, bytes);

    // Check: exactly `kept` is defined globally, and nothing C++ is needed from outside.
    exported := 0;
    outside: [..] string;
    for elf_symbols(cast([] u8) bytes) {
        if it.binding == STB_LOCAL continue;
        if it.defined {
            exported += 1;
            if !array_find(kept, it.name) die("% is still global in %", it.name, output);
        } else if it.binding == STB_GLOBAL && !may_need(it.name) && is_cxx_runtime_name(it.name) {
            array_add(*outside, copy_string(it.name));
        }
    }
    free(bytes);
    if outside.count die("% still needs % C++ runtime symbols from outside, such as %", output, outside.count, outside[0]);
    if exported != kept.count die("% names to keep, but % global definitions", kept.count, exported);
    print("% exports % symbols; no outside C++ runtime needed\n", output, exported);
    return kept;
}

// What glibc itself provides, though named like the C++ runtime.
FROM_LIBC :: string.["__cxa_atexit", "__cxa_finalize", "__cxa_thread_atexit_impl"];

is_cxx_runtime_name :: (name: string) -> bool {
    if begins_with(name, "_Z") return true;
    if begins_with(name, "__cxa") return !array_find(FROM_LIBC, name);
    return begins_with(name, "__cxx") || begins_with(name, "__gxx") || begins_with(name, "_Unwind");
}

// ---- Merging, macOS -------------------------------------------------------------------------------------------

// Defined external symbols of Mach-O objects, from `nm -g -U -m`, which marks each one. A hidden symbol is listed too, as a
// "private external"; it's already out of reach of other objects, and `ld -exported_symbols_list` refuses to export one.
macos_defined_symbols :: (objects: [] string) -> [..] string {
    names: [..] string;
    args: [..] string;
    array_add(*args, "nm", "-g", "-U", "-m");
    array_add(*args, ..objects);
    result, out, err := run_command(..args, capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 die("nm failed: %", err);
    for line: split(out, "\n") {
        words := split(trim(line), " ");
        for word, index: words {
            if word != "external" continue;
            if index > 0 && words[index - 1] == "private" break;
            if index + 1 < words.count array_add_if_unique(*names, copy_string(words[index + 1]));
            break;
        }
    }
    return names;
}

// Joins `objects` into one object in which only the defined symbols `keep` accepts stay external. `keep` sees names
// without Mach-O's leading underscore. Returns the names kept, without it.
merge_macos :: (objects: [] string, output: string, arch: string, keep: (name: string) -> bool) -> [] string {
    kept: [..] string;
    for macos_defined_symbols(objects) {
        if !begins_with(it, "_") continue;
        name := slice(it, 1, it.count - 1);
        if keep(name) array_add_if_unique(*kept, name);
    }
    if !kept.count die("nothing to keep external for %", output);
    quick_sort(kept, compare);
    builder: String_Builder;
    for kept print_to_builder(*builder, "_%\n", it);
    list := tprint("%.exports.txt", output);
    write_or_die(list, builder_to_string(*builder));
    args: [..] string;
    array_add(*args, "ld", "-r", "-arch", arch, "-o", output, "-exported_symbols_list", list);
    array_add(*args, ..objects);
    run(..args);

    // Check what is left external.
    left := macos_defined_symbols(.[output]);
    for left {
        if !begins_with(it, "_") || !array_find(kept, slice(it, 1, it.count - 1)) die("% is still external in %", it, output);
    }
    print("% exports % symbols\n", output, left.count);
    return kept;
}

// ---- ELF ----------------------------------------------------------------------------------------------------

Elf_Section :: struct {
    type: u32;
    offset: u64;
    size: u64;
    link: u32;
}

Elf_Symbol :: struct {
    name: string;   // a view into the file's bytes
    binding: u8;
    defined: bool;
    offset: u64;    // of the symbol's entry in the file
}

SHT_SYMTAB :: 2;
ELF_SYM_SIZE :: 24;
STB_LOCAL :: 0;
STB_GLOBAL :: 1;
STB_WEAK :: 2;
STB_GNU_UNIQUE :: 10;

read_u16 :: (b: [] u8, at: u64) -> u16 { return (cast(*u16) (b.data + at)).*; }
read_u32 :: (b: [] u8, at: u64) -> u32 { return (cast(*u32) (b.data + at)).*; }
read_u64 :: (b: [] u8, at: u64) -> u64 { return (cast(*u64) (b.data + at)).*; }

// Assumes a little-endian ELF64 object, which is all these scripts make.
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

elf_section_count :: (b: [] u8) -> u64 {
    // A count of 0 means it did not fit, and section 0's size holds it. Merging C++ objects gets there.
    count := cast(u64) read_u16(b, 60);
    if !count count = elf_section(b, 0).size;
    return count;
}

elf_symtab :: (b: [] u8) -> Elf_Section {
    if b.count < 64 || b[0] != 0x7f || b[1] != #char "E" || b[4] != 2 || b[5] != 1 die("not a little-endian ELF64 object");
    for i: 0..cast(int) elf_section_count(b) - 1 {
        s := elf_section(b, cast(u64) i);
        if s.type == SHT_SYMTAB return s;
    }
    die("no symbol table");
    return .{};
}

// Every symbol but the null one. The names are views into `b`.
elf_symbols :: (b: [] u8) -> [..] Elf_Symbol {
    symtab := elf_symtab(b);
    names := elf_section(b, symtab.link);
    result: [..] Elf_Symbol;
    at := symtab.offset + ELF_SYM_SIZE;
    end := symtab.offset + symtab.size;
    while at < end {
        defer at += ELF_SYM_SIZE;
        s: Elf_Symbol;
        s.name = to_string(b.data + names.offset + read_u32(b, at));
        s.binding = b[at + 4] >> 4;
        s.defined = read_u16(b, at + 6) != 0;
        s.offset = at;
        array_add(*result, s);
    }
    return result;
}

demote_unique_symbols :: (b: [] u8) -> int {
    changed := 0;
    for elf_symbols(b) {
        if it.binding != STB_GNU_UNIQUE continue;
        b[it.offset + 4] = (STB_WEAK << 4) | (b[it.offset + 4] & 0xf);
        changed += 1;
    }
    return changed;
}

// libstdc++ declares libitm's symbols weak, and objcopy (binutils 2.38, on ubuntu-22.04) writes them back strong, which
// broke the program using every binding once already (see bindings/sherpa-onnx/tools/build_libs.jai). So they go back.
weaken_tm_references :: (b: [] u8) -> int {
    changed := 0;
    for elf_symbols(b) {
        if it.binding != STB_GLOBAL || it.defined continue;
        if begins_with(it.name, "_ITM_") || begins_with(it.name, "_ZGTt") {
            b[it.offset + 4] = (STB_WEAK << 4) | (b[it.offset + 4] & 0xf);
            changed += 1;
        }
    }
    return changed;
}

// Clears SHF_EXECINSTR on .note.GNU-stack, which decides whether programs get an executable stack, and dies if there's
// no such section. Returns whether it changed anything.
clear_executable_stack :: (b: [] u8) -> bool {
    SHF_EXECINSTR :: 4;
    count := elf_section_count(b);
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

// ---- COFF (Windows) -------------------------------------------------------------------------------------------

// Defined external symbols of COFF objects, from `llvm-nm --defined-only --extern-only`.
coff_defined_symbols :: (objects: [] string) -> [..] string {
    names: [..] string;
    args: [..] string;
    array_add(*args, option_or("nm", "llvm-nm"), "--defined-only", "--extern-only", "--format=just-symbols");
    array_add(*args, ..objects);
    result, out, err := run_command(..args, capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 die("llvm-nm failed: %. It comes with LLVM, which the Windows runners have; pass nm=<path> if it isn't on PATH.", err);
    for line: split(out, "\n") {
        name := trim(line);
        if !name || ends_with(name, ":") continue;
        array_add_if_unique(*names, copy_string(name));
    }
    return names;
}

// ---- Sharing ggml, Linux --------------------------------------------------------------------------------------

// The object inside the ggml binding's Linux archive, unpacked into `work`, for the whisper and llama archives to carry
// a copy of. GNU ld resolves an archive's references only against what comes after it on the link line, and Jacket's
// order of archives isn't one a binding can choose. With ggml's object inside each archive that needs it, ld finds ggml
// in the same archive, whatever the order. ld pulls a member only to define a symbol still undefined, and every copy
// defines the same symbols, so a program gets exactly one ggml however many archives carry it.
// The copies must be the very object in ../ggml/lib: tests/linking.jai in each binding checks that.
ggml_linux_object :: (platform: string, work: string) -> string {
    archive := tprint("../ggml/lib/%/libggml.a", platform);
    if !file_exists(archive) die("% isn't here: build or fetch the ggml binding's archive first (see ../ggml/README.md)", archive);
    dir := tprint("%/ggml-object-%", work, platform);
    if file_exists(dir) delete_directory(dir);
    make_directory_if_it_does_not_exist(dir, recursive = true);
    absolute := tprint("%/%", get_working_directory(), archive);
    run(option_or("ar", "ar"), "x", absolute, cwd = dir);
    object := tprint("%/ggml-%.o", dir, platform);
    if !file_exists(object) die("% has no member ggml-%.o", archive, platform);
    return object;
}
