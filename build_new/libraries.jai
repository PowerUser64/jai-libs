// The libraries in this repository, what their jai-libs.toml files say, and where their archives go. The format is the one that the
// top of build.jai describes, which the old build reads too, so no key can be added while both are here.

Library :: struct {
    name: string;               // the folder's name
    folder: string;             // in the repository: bindings/<name>, libs/<name> or ports/<name>
    version: string;            // the release it's published as: tag <name>-<version>
    archive: string;            // file base name: lib<archive>.a, or <archive>.lib on Windows. "" when there's nothing to link
    run: [] string;             // examples that run with no arguments
    compile: [] string;         // examples that only compile here
    needs: [] string;           // other libraries that its module imports
    windows_needs: [] string;   // other libraries whose archives its programs link on Windows too
    tests_need: [] string;      // programs and build scripts in its folder, without .jai, that are built before its tests run: see built_first.jai
    example_folders: [..] Library;  // examples that are projects of their own, with a jai-libs.toml
}

LIBRARY_GROUPS :: string.["bindings", "libs", "ports"];
MANIFEST :: "jai-libs.toml";

#if OS == .LINUX && CPU == .X64        HOST :: "linux-x64";
else #if OS == .LINUX && CPU == .ARM64 HOST :: "linux-arm64";
else #if OS == .MACOS && CPU == .ARM64 HOST :: "macos-arm64";
else #if OS == .MACOS && CPU == .X64   HOST :: "macos-x64";
else #if OS == .WINDOWS && CPU == .X64 HOST :: "windows-x64";
else #assert false "no published archives exist for this OS and CPU";

// A library that build_new.jai must not touch: no build, no test, no example. Its tests delete folders under the home folder, and
// the user has paused it since they deleted real ones.
PAUSED :: string.["libs/shell"];

// Keys that only publishing reads.
PUBLISHING_KEYS :: string.["shared", "license", "source", "source_without", "license_files"];

repository: string;        // the absolute path of this repository, with forward slashes and none at the end
libraries: [..] Library;

// `here` is the folder of build_new.jai. Returns what's wrong with a manifest, or "".
find_libraries :: (here: string) -> problem: string {
    repository = with_plain_slashes(here);
    while repository.count > 1 && repository[repository.count-1] == #char "/" repository.count -= 1;
    owned_root = repository;
    for group: LIBRARY_GROUPS for name: folders_in(tprint("%/%", repository, group)) {
        folder := copy_string(tprint("%/%", group, name));
        l, there, problem := read_library(name, folder);
        if problem.count return problem;
        if !there continue;
        if !is_plain_name(name) return tprint("%: a library's folder is named with letters, digits, - and _", folder);
        for folders_in(tprint("%/%/examples", repository, folder)) {
            example, example_there, example_problem := read_library(it, copy_string(tprint("%/examples/%", folder, it)));
            if example_problem.count return example_problem;
            if example_there && !is_plain_name(it) return tprint("%: an example's folder is named with letters, digits, - and _", example.folder);
            if example_there array_add(*l.example_folders, example);
        }
        array_add(*libraries, l);
    }
    return "";
}

find_library :: (name: string) -> *Library {
    for * libraries if it.name == name return it;
    return null;
}

read_library :: (name: string, folder: string) -> library: Library, there: bool, problem: string {
    l: Library;
    path := tprint("%/%/%", repository, folder, MANIFEST);
    if !file_exists(path) return l, false, "";
    text, ok := read_entire_file(path);
    if !ok return l, true, tprint("%/% can't be read", folder, MANIFEST);
    problem: string;
    l, problem = parse_manifest(text);
    if problem.count return l, true, tprint("%/%: %", folder, MANIFEST, problem);
    l.name = name;
    l.folder = folder;
    return l, true, "";
}

parse_manifest :: (text: string) -> Library, problem: string {
    l: Library;
    for raw: lines_of(text) {
        line := trimmed(raw);
        if !line.count || line[0] == #char "#" continue;
        equals := find_byte(line, #char "=");
        if equals < 0 return l, tprint("expected key = value, got: %", line);
        key   := trimmed(cut(line, 0, equals));
        value := trimmed(without_comment(from(line, equals + 1)));
        values: [..] string;
        is_list := value.count > 0 && value[0] == #char "[";
        if is_list {
            if value[value.count-1] != #char "]" return l, tprint("unterminated list for %", key);
            for parts_of(trimmed(cut(value, 1, value.count - 2)), #char ",") {
                item, ok := unquoted(trimmed(it));
                if !ok return l, tprint("%: expected a quoted string, got %", key, it);
                array_add(*values, item);
            }
        } else {
            item, ok := unquoted(value);
            if !ok return l, tprint("%: expected a quoted string, got %", key, value);
            array_add(*values, item);
        }
        // Each becomes part of a path or a URL, so none may be more than it says: `run = ["../../x"]` once led the build to delete a file anywhere.
        for values {
            good := true;
            if key == "run" || key == "compile" || key == "tests_need" good = is_plain_path(it);   // it can be in a folder, such as orm_tracker/main
            else if key == "needs" || key == "windows_needs" good = is_plain_name(it);
            else if key == "archive" good = is_plain_name(it);
            else if key == "version" good = is_plain_path(it) && find_byte(it, #char "/") < 0;
            if !good return l, tprint("% can't be \"%\"", key, it);
        }
        if key == "archive" || key == "version" {
            if is_list return l, tprint("% takes one string", key);
            if key == "archive" l.archive = values[0];
            else                l.version = values[0];
        }
        else if key == "run"           l.run = values;
        else if key == "compile"       l.compile = values;
        else if key == "needs"         l.needs = values;
        else if key == "windows_needs" l.windows_needs = values;
        else if key == "tests_need"    l.tests_need = values;
        else if !has(PUBLISHING_KEYS, key) return l, tprint("unknown key %", key);
    }
    return l, "";
}

without_comment :: (value: string) -> string {
    in_quotes := false;
    for i: 0..value.count-1 {
        if value[i] == #char "\"" in_quotes = !in_quotes;
        if value[i] == #char "#" && !in_quotes return cut(value, 0, i);
    }
    return value;
}

unquoted :: (s: string) -> string, ok: bool {
    if s.count < 2 || s[0] != #char "\"" || s[s.count-1] != #char "\"" return "", false;
    return copy_string(cut(s, 1, s.count - 2)), true;
}

// "bindings/zstd" is "bindings" and "zstd".
group_and_name :: (library_folder: string) -> group: string, name: string, ok: bool {
    slash := find_byte(library_folder, #char "/");
    if slash < 0 return "", "", false;
    return cut(library_folder, 0, slash), from(library_folder, slash + 1), true;
}

// Letters, digits, - and _, so no path can hide in it, nor an option of a program.
is_plain_name :: (name: string) -> bool {
    if !name.count || name[0] == #char "-" return false;
    for i: 0..name.count-1 {
        c := name[i];
        plain := (c >= #char "a" && c <= #char "z") || (c >= #char "A" && c <= #char "Z") || (c >= #char "0" && c <= #char "9") || c == #char "-" || c == #char "_";
        if !plain return false;
    }
    return true;
}

// The library's folder, and those of the modules inside it at any depth, such as bindings/sqlite/orm and bindings/sqlite/orm/json. Not the raw module in c.
module_folders :: (l: Library) -> [..] string {
    folders: [..] string;
    array_add(*folders, l.folder);
    add_modules_inside(*folders, l.folder);
    return folders;
}

// What one of those is called by in results: sqlite, sqlite/orm or sqlite/orm/json.
name_of_module :: (l: Library, folder: string) -> string {
    if folder == l.folder return l.name;
    return copy_string(tprint("%/%", l.name, from(folder, l.folder.count + 1)));
}

NOT_FOR_MODULES :: string.["c", "lib", "vendor", "tests", "examples", "tools", "benches", "target"];

add_modules_inside :: (folders: *[..] string, folder: string) {
    for name: folders_in(from_anywhere(folder)) {
        if name[0] == #char "." continue;
        for NOT_FOR_MODULES if it == name continue name;
        inside := copy_string(tprint("%/%", folder, name));
        if file_exists(from_anywhere(tprint("%/module.jai", inside))) array_add(folders, inside);
        add_modules_inside(folders, inside);
    }
}

// A path in the repository as someone can use it from any folder.
from_anywhere :: (path: string) -> string { return tprint("%/%", repository, path); }

archive_file :: (l: Library) -> string {
    #if OS == .WINDOWS return tprint("%.lib", l.archive);
    else               return tprint("lib%.a", l.archive);
}

lib_folder :: (l: Library) -> string { return tprint("%/lib/%", l.folder, HOST); }

archive_path :: (l: Library) -> string { return tprint("%/%", lib_folder(l), archive_file(l)); }

archive_missing :: (l: Library) -> bool { return l.archive.count > 0 && !file_exists(from_anywhere(archive_path(l))); }

// Whose archives c/link.jai looks for: the library's own, and those of what it needs. On Windows that can be more.
linked_with :: (l: Library, on_windows: bool) -> [..] string {
    names: [..] string;
    array_add(*names, l.name);
    if on_windows array_add(*names, ..l.windows_needs);
    return with_needs(names);
}

// Those of the named libraries whose archive isn't here.
without_archive :: (names: [] string) -> [..] string {
    missing: [..] string;
    for names { l := find_library(it); if l && archive_missing(l) array_add(*missing, it); }
    return missing;
}

needs_archives :: (names: [] string) -> string {
    return tprint("it needs archives that aren't here: %. Run: <your Jai compiler> \"%/build_new.jai\" - libs %", joined(names, ", "), repository, joined(names, " "));
}

// The named libraries, what they need, what those need, and so on.
with_needs :: (names: [] string) -> [..] string {
    all: [..] string;
    for names add_once(*all, it);
    i := 0;
    while i < all.count {
        l := find_library(all[i]);
        if l for l.needs add_once(*all, it);
        i += 1;
    }
    return all;
}

// The example folder of a library that `in=<name>` asks for. Only those with a jai-libs.toml of their own are one.
example_folder_called :: (l: Library, name: string) -> *Library, problem: string {
    names: [..] string;
    for * l.example_folders {
        if it.name == name return it, "";
        array_add(*names, it.name);
    }
    if !names.count return null, tprint("% has no example folders of their own, so `in=%` can't be one", l.name, name);
    return null, tprint("% has no example folder called %. It has %", l.name, name, joined(names, ", "));
}

// For somebody who said nothing after a lone "-". That's also what it looks like from here when the command is from before this build, as the instructions in packages that are out have it:
// what follows `-interp --` goes to the program, and not to what runs as it's compiled.
nothing_asked :: (here: string) -> string {
    return tprint("nothing was asked for. Did your instructions say `jaic build.jai -interp -- libs <library>`? It's started without -interp now, and with one dash:\n    jaic \"%/build_new.jai\" - libs <library>", here);
}

// Libraries whose own code starts a compiler, so this can't build them yet.
BUILT_WITH_A_COMPILER :: string.["libs/audio-plugin"];

// The libraries that a command is for, when these were named, or why it's refused. `libs` takes any number, and none means all that aren't paused. Everything else takes one.
which_libraries :: (command: string, names: [] string) -> these: [..] Library, refusal: string {
    these: [..] Library;
    if command == "libs" && !names.count {
        for libraries if !has(PAUSED, it.folder) array_add(*these, it);
        return these, ifx these.count then "" else "there are no libraries here";
    }
    if command == "integration" || command == "demo" return these, ifx names.count then tprint("`%` uses every library, so it takes no name", command) else "";
    if !names.count return these, tprint("`%` needs the name of a library", command);
    if names.count > 1 && command != "libs"
        return these, tprint("one library a run, and this names %: %. Run it once for each: the compiler keeps the memory of every program until it ends", names.count, joined(names, ", "));
    for names {
        l := find_library(it);
        if !l return these, tprint("no library is called %", it);
        if has(PAUSED, l.folder) return these, tprint("% is paused by the user, and this build doesn't touch it", l.name);
        if has(BUILT_WITH_A_COMPILER, l.folder) && command != "libs"
            return these, tprint("`% %` can't run here yet: its plugins are built by scripts that start the compiler. The old build does it", command, l.name);
        array_add(*these, l);
    }
    return these, "";
}
