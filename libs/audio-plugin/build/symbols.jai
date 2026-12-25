// Whether a shared library that was just built has all that it calls. On Linux a linker makes one without a word when something it calls is in
// none of the libraries it's linked with, and only the host finds out. One that binds at once can't load it: "undefined symbol: tanf". One that
// binds at the first call crashes there. This reads the symbols that the library needs, and the ones that its libraries have. Nothing is loaded
// or run. On macOS and Windows the linkers refuse such a library.
//
// It's a help, and mustn't stop a build that's right. So it says nothing when it can't know which file the loader will take: if the library, or
// one of its libraries, names folders of its own (RPATH, RUNPATH), if LD_LIBRARY_PATH is set, if a library isn't found where the system keeps
// them, or if a file isn't as expected. If there are several files of one name, what any of them has counts. `check_symbols = false` in
// Plugin_Build turns it off, for a plugin that uses something of its host's.
//
// tests/build.jai has a plugin that this refuses.

#scope_module

#import "Basic";
#import "File";
#import "Hash_Table";
#import "String";

// What the library at `path` calls and nobody has, as text for its author, or "".
missing_symbols_problem :: (path: string) -> string {
    missing := missing_symbols(path);
    if !missing return "";
    names := join(..missing, ", ",, temp);
    return tprint("% calls %, and none of the libraries that it's linked with has %. A host can't load it, or crashes when it's called. Name the library that does where you declare what needs it. For tanf, expf and other mathematics of C that's: m :: #system_library,link_always \"libm\"; If the host has it, set check_symbols = false in Plugin_Build.", path_filename(path), names, ifx missing.count == 1 then "it" else "them");
}

// The symbols that the shared library at `path` needs, and that neither the libraries it names nor theirs have. Empty if there are none, or if
// that can't be told. `folders` is where the system keeps its libraries, besides those that ldconfig knows.
missing_symbols :: (path: string, folders: [] string = SYSTEM_FOLDERS, cache := "/etc/ld.so.cache") -> [] string {
    none: [] string;
    if Posix.getenv("LD_LIBRARY_PATH") return none;
    elf, ok := read_elf(path);
    if !ok || elf.has_own_folders return none;
    known, _ := read_entire_file(cache, log_errors = false,, temp);
    wanted: Table(string, bool);
    wanted.allocator = temp;
    for elf.needs table_set(*wanted, it, true);
    libraries: [..] string;
    libraries.allocator = temp;
    array_add(*libraries, "libc.so.6");        // every host has it already, whether or not the library names it
    for elf.libraries array_add_if_unique(*libraries, it);
    i := 0;
    while i < libraries.count {
        found := false;
        for library_paths(libraries[i], folders, known) {
            file, read := read_elf(it);
            if !read || file.machine != elf.machine continue;
            if file.has_own_folders return none;
            found = true;
            for file.has { w := table_find_pointer(*wanted, it); if w w.* = false; }
            for file.libraries array_add_if_unique(*libraries, it);
        }
        if !found return none;
        i += 1;
    }
    missing: [..] string;
    missing.allocator = temp;
    for elf.needs { w := table_find_pointer(*wanted, it); if w && w.* array_add(*missing, it); }
    return missing;
}

SYSTEM_FOLDERS :: string.["/lib64", "/usr/lib64", "/lib/x86_64-linux-gnu", "/usr/lib/x86_64-linux-gnu", "/lib/aarch64-linux-gnu", "/usr/lib/aarch64-linux-gnu", "/lib", "/usr/lib",
    "/usr/local/lib", "/usr/local/lib64", "/usr/local/lib/x86_64-linux-gnu", "/usr/local/lib/aarch64-linux-gnu"];

#scope_file

#if OS == .LINUX Posix :: #import "POSIX";
else             Posix :: struct { getenv :: (name: *u8) -> *u8 { return null; } }

// What a shared library says about itself. Everything is in temporary storage.
Elf :: struct {
    machine: u16;
    needs: [..] string;         // symbols that have to come from elsewhere
    has: [..] string;           // symbols that others may use
    libraries: [..] string;     // the files it names: "libc.so.6"
    has_own_folders: bool;      // it says where the loader is to look for them
}

// From the sections .dynsym and .dynamic of a 64-bit little-endian ELF file, as in elf(5).
read_elf :: (path: string) -> Elf, ok: bool {
    elf: Elf;
    elf.needs.allocator = temp;
    elf.has.allocator = temp;
    elf.libraries.allocator = temp;
    text, read := read_entire_file(path, log_errors = false,, temp);
    if !read || text.count < 64 || !begins_with(text, "\x7FELF\x02\x01") return elf, false;
    elf.machine = cast(u16) number(text, 18, 2);
    sections := number(text, 40, 8);
    size := number(text, 58, 2);
    count := number(text, 60, 2);
    if size < 64 || sections <= 0 || sections > text.count || size * count > text.count - sections return elf, false;
    found_symbols := false;
    for 0..count - 1 {
        at := sections + it * size;
        type := number(text, at + 4, 4);
        if type != 11 && type != 6 continue;        // SHT_DYNSYM, SHT_DYNAMIC
        bytes, ok := section(text, at);
        link := number(text, at + 40, 4);           // the section with its names
        if !ok || link >= count return elf, false;
        names, names_ok := section(text, sections + link * size);
        if !names_ok return elf, false;
        if type == 11 {
            found_symbols = true;
            for n: 1..bytes.count / 24 - 1 {        // the first is empty
                s := n * 24;
                bind := bytes[s + 4] >> 4;
                hidden := (bytes[s + 5] & 3) == 1 || (bytes[s + 5] & 3) == 2;
                name := name_at(names, number(bytes, s, 4));
                if !name || bind == 0 continue;     // STB_LOCAL
                if number(bytes, s + 6, 2) != 0 { if !hidden array_add(*elf.has, name); }
                else if bind == 1 array_add(*elf.needs, name);      // STB_GLOBAL. A weak one may be missing
            }
        } else {
            for n: 0..bytes.count / 16 - 1 {
                tag := number(bytes, n * 16, 8);
                if tag == 0 break;
                if tag == 1 array_add(*elf.libraries, name_at(names, number(bytes, n * 16 + 8, 8)));    // DT_NEEDED
                if tag == 15 || tag == 29 elf.has_own_folders = true;       // DT_RPATH, DT_RUNPATH
            }
        }
    }
    return elf, found_symbols;
}

section :: (text: string, at: int) -> string, ok: bool {
    start := number(text, at + 24, 8);
    size := number(text, at + 32, 8);
    if start < 0 || size < 0 || start > text.count || size > text.count - start return "", false;
    return slice(text, start, size), true;
}

number :: (text: string, at: int, bytes: int) -> int {
    n: u64;
    for 0..bytes - 1 n |= (cast(u64) text[at + it]) << cast(u64) (8 * it);
    return cast,no_check(int) n;
}

name_at :: (names: string, at: int) -> string {
    if at < 0 || at >= names.count return "";
    end := at;
    while end < names.count && names[end] end += 1;
    return slice(names, at, end - at);
}

// Every file of this name in the folders, and of those that ldconfig wrote into its cache, which has their whole paths, each ending with a 0.
library_paths :: (name: string, folders: [] string, cache: string) -> [] string {
    paths: [..] string;
    paths.allocator = temp;
    if !name || contains(name, "/") return paths;
    for folders { path := tprint("%/%", it, name); if file_exists(path) array_add(*paths, path); }
    ending := tprint("/%\0", name);
    rest := cache;
    while true {
        at := find_index_from_left(rest, ending);
        if at < 0 break;
        start := at;
        while start > 0 && rest[start - 1] start -= 1;
        path := slice(rest, start, at - start + ending.count - 1);
        if begins_with(path, "/") && file_exists(path) array_add_if_unique(*paths, path);
        rest = slice(rest, at + ending.count, rest.count - at - ending.count);
    }
    return paths;
}
