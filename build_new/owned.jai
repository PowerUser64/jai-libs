// The only code in the build that creates, writes, renames or deletes anything. tests/build/writes.py fails if another file of the build calls something that does.
//
// On 2026-12-10 a wrong deletion cost this project's user real files. A guard on one procedure isn't enough, as a path that was put together elsewhere can come from a
// manifest, an archive or a folder's listing. So nothing here takes a path. It takes a place, one of a fixed list that the build owns, in this repository or in one
// of its libraries, and a name inside it, which is checked:
//
//   - a library is a folder of this repository with a plain name and a jai-libs.toml, and the repository holds build_new.jai;
//   - a name from a manifest or an archive is plain at every step: letters, digits and . _ + - with no "." or "..". A name that a listing gave is one step;
//   - the way down, from the repository to the place and on to the name, is opened a folder at a time, and a link is never a folder;
//   - the home folder isn't in a place that's cleared.
//
// A link swapped in on the way can't redirect any of it. On Linux and macOS each call names something in a folder that's open already (openat and
// its kin: owned_posix.jai), so it acts in that folder wherever that is now, and a link is removed or replaced itself. On Windows there's no such call that's documented for
// this, so each folder on the way is held open so that nobody can rename or delete it, until the work in it is done (owned_windows.jai).
//
// Some programs write for the build at a path: the compiler, curl, tar, and the tests. They get a folder that was made just before, with a name that can't be guessed, and the build holds it
// open while they work (hold_folder). On Linux the compiler, curl and tar are given the path of the open folder itself, /proc/<this process>/fd/<number>, and on Windows a held folder can't be renamed or
// deleted, so what they write goes there whatever becomes of the name. Macs have neither. There, and for a folder inside the one that's held, a process that can already change this repository
// could put a link in its place first, and they would write where that leads, over a file with the same name. The build looks afterwards, and says so if it finds one. Processes that a test leaves running
// are the ones to expect, so they're ended after each test. One that makes a session of its own gets away, and so does what an example leaves running.

#load "generated_files.jai";

Place :: enum {
    LIB;                // lib/<platform>: what's published, or was built here
    LIB_BEFORE_BUILD;   // lib/<platform>.before-build: the old build's
    LIB_AFTER_BUILD;    // lib/<platform>.after-build: the old build's
    LIB_LOCK;           // lib/<platform>.lock: shared with the old build
    LIB_STALE_LOCK;     // lib/<platform>.lock.stale-<process>: a lock taken over
    UNPACKING;          // lib/<platform>.unpacking-<token>: a download
    EXAMPLE_FILES;      // examples: audio-plugin's compiled Faust programs, in folders called faust/lib. The rest there is in git
    RUN;                // .build/r-<token>: the programs of one run, and its tests' files. In the library, or in the repository when that can't be written
    RESULTS;            // .build/results, in the repository itself
    DOWNLOADS;          // .build/downloads: the sources that were downloaded for a build from source, for the next one
    FROM_SOURCE;        // the library itself, for the headers, licenses and test texts that its tools/build_libs.jai takes from the sources: see is_from_source
    GENERATED;          // the library itself, for the files that its tools/generate.jai writes and nothing else: see is_generated
    OUTSIDE;            // jai-libs-r-<token> in the system's folder for temporary files, not in the repository: where README programs run, as a reader's would. See find_outside_root
}

Owned :: struct {
    library: string;    // its folder in the repository, such as bindings/zstd. "" for RESULTS, and for a RUN in the repository's own .build
    place: Place;
    token: string;      // the process of a stale lock, or the token of an unpacking or a run
}

Doing :: enum { WRITE; CLEAR; }

// ---- What may be asked for. These decide, and touch nothing. ----

// Where a place is in its library. "" for a token that it can't have.
place_path :: (o: Owned) -> string {
    numbered := o.place == .LIB_STALE_LOCK;
    random   := o.place == .UNPACKING || o.place == .RUN || o.place == .OUTSIDE;
    if numbered && whole_number(o.token) <= 0 return "";
    if random && !is_token(o.token) return "";
    if !numbered && !random && o.token.count return "";
    if o.place == {
        case .LIB;              return tprint("lib/%", HOST);
        case .LIB_BEFORE_BUILD; return tprint("lib/%.before-build", HOST);
        case .LIB_AFTER_BUILD;  return tprint("lib/%.after-build", HOST);
        case .LIB_LOCK;         return tprint("lib/%.lock", HOST);
        case .LIB_STALE_LOCK;   return tprint("lib/%.lock.stale-%", HOST, o.token);
        case .UNPACKING;        return tprint("lib/%.unpacking-%", HOST, o.token);
        case .EXAMPLE_FILES;    return "examples";
        case .RUN;              return tprint(".build/r-%", o.token);
        case .RESULTS;          return ".build/results";
        case .DOWNLOADS;        return ".build/downloads";
        case .FROM_SOURCE;      return ".";
        case .GENERATED;        return ".";
        case .OUTSIDE;          return tprint("jai-libs-r-%", o.token);
    }
    return "";
}

// Why a request can't be right, or "". `name` is inside the place, or "" for the place itself.
request_problem :: (o: Owned, doing: Doing, name: string) -> string {
    where := place_path(o);
    if !where.count return "that isn't one of the build's places";
    if o.place == .RESULTS || o.place == .OUTSIDE {
        if o.library.count return ifx o.place == .RESULTS then "the results aren't in a library" else "what's outside the repository isn't in a library";
    } else if o.place != .RUN || o.library.count {
        group, library, two_parts := group_and_name(o.library);
        if !two_parts || !has(LIBRARY_GROUPS, group) || !is_plain_name(library) return tprint("\"%\" isn't a library's folder", o.library);
    }
    if doing == .CLEAR {
        if name.count return "only a whole place is cleared";
        if o.place == .RESULTS || o.place == .EXAMPLE_FILES || o.place == .GENERATED || o.place == .FROM_SOURCE return tprint("% isn't the build's to clear", where);
        return "";
    }
    if !name.count return "";
    if !is_plain_path(name) return tprint("\"%\" isn't a plain name", name);
    if o.place == .GENERATED && !may_be_generated(name) return tprint("% isn't a file that a generator writes", name);
    if o.place == .FROM_SOURCE && !is_from_source(name) return tprint("% isn't a file that comes from a library's sources", name);
    if o.place == .EXAMPLE_FILES && name != STAMP && name != BUILT_RECORD && !holds(tprint("/%", name), tprint("/faust/lib/%", HOST)) return tprint("examples/% isn't the build's", name);
    return "";
}

// What a build from source may write in a library, beside its archive. What's committed there can be got back from git, but an edit that isn't committed is lost, as it is with the old build.
// source.jai writes only what differs, and names each file that it wrote.
is_from_source :: (name: string) -> bool { return begins(name, "vendor/") || begins(name, "tests/corpus/"); }

// Letters, digits and . _ + - at every step, none of which begins with "-" or is "." or "..".
is_plain_path :: (path: string) -> bool {
    if !path.count || path[path.count-1] == #char "/" return false;
    for parts_of(path, #char "/") {
        if !it.count || it == "." || it == ".." || it[0] == #char "-" return false;
        for i: 0..it.count-1 {
            c := it[i];
            plain := (c >= #char "a" && c <= #char "z") || (c >= #char "A" && c <= #char "Z") || (c >= #char "0" && c <= #char "9")
                || c == #char "." || c == #char "_" || c == #char "-" || c == #char "+";
            if !plain return false;
        }
        // Windows drops a dot at the end of a name.
        if it[it.count-1] == #char "." return false;
    }
    return true;
}

// A name as a listing gives it: anything, but one step down. Tests make files with any name.
is_one_step :: (name: string) -> bool {
    if !name.count || name == "." || name == ".." return false;
    for i: 0..name.count-1 {
        if name[i] == #char "/" || name[i] == 0 return false;
        #if OS == .WINDOWS if name[i] == #char "\\" || name[i] == #char ":" return false;
    }
    return true;
}

TOKEN_LENGTH :: 16;

is_token :: (s: string) -> bool {
    if s.count != TOKEN_LENGTH return false;
    for i: 0..s.count-1 if !((s[i] >= #char "0" && s[i] <= #char "9") || (s[i] >= #char "a" && s[i] <= #char "f")) return false;
    return true;
}

// Whether the folder `kept` is the folder `target` or in it. Both are real paths.
is_in :: (kept: string, target: string) -> bool { return kept == target || begins(kept, tprint("%/", target)); }

// ---- What the rest of the build does with its places. Each returns what went wrong, or "". ----

owned :: (library: string, place: Place, token := "") -> Owned {
    o: Owned;
    o.library = library;
    o.place = place;
    o.token = token;
    return o;
}

// A path to read from, or to give to a program that the build starts. Never for a call that changes something.
path_of :: (o: Owned, name := "") -> string {
    where := ifx o.library.count then tprint("%/%", o.library, place_path(o)) else place_path(o);
    root := root_of(o);
    if !name.count return copy_string(tprint("%/%", root, where));
    return copy_string(tprint("%/%/%", root, where, name));
}

// The places of one kind in a library that others have left, such as the runs that were killed.
tokens_of :: (library: string, place: Place) -> [..] string {
    tokens: [..] string;
    sample := owned(library, place, ifx place == .LIB_STALE_LOCK then "1" else "0000000000000000");
    if request_problem(sample, .CLEAR, "").count return tokens;
    parent, last, problem := open_parent(sample, make = false);
    defer close_way(*parent);
    if problem.count return tokens;
    prefix := cut(last, 0, last.count - sample.token.count);
    for names_in(top(*parent)) if begins(it, prefix) {
        token := from(it, prefix.count);
        if place_path(owned(library, place, token)).count array_add(*tokens, copy_string(token));
    }
    return tokens;
}

// Makes a place, with the folders that it's in. With `new`, it must not be there already, which is what a lock needs; `taken` says that it was.
make_place :: (o: Owned, new: bool) -> problem: string, taken: bool {
    problem := request_problem(o, .WRITE, "");
    if problem.count return problem, false;
    parent, last, way_problem := open_parent(o, make = true);
    defer close_way(*parent);
    if way_problem.count return way_problem, false;
    made := make_in(top(*parent), last);
    if made == .MADE return "", false;
    if made == .THERE {
        if new return tprint("% is there already", path_of(o)), true;
        there := kind_in(top(*parent), last);
        if there == .FOLDER return "", false;
        if there == .LINK return tprint("% is a link, so nothing is written there", path_of(o)), true;
        return tprint("% is there, and isn't a folder", path_of(o)), true;
    }
    return tprint("can't make the folder %", path_of(o)), false;
}

// Makes a folder in a place, and those that it's in.
make_folders :: (o: Owned, name: string) -> problem: string {
    way, problem := open_inside_place(o, name, make = true);
    close_way(*way);
    return problem;
}

// Writes a whole file: to a new one beside it, which then takes its place. So nobody sees half of it, and a link that's there is replaced, and not written through.
write_file :: (o: Owned, name: string, text: string) -> problem: string {
    if o.place == .GENERATED return BY_REPLACING;
    if o.place == .FROM_SOURCE return "what comes from a library's sources is only replaced: see replace_from_source";
    problem := write_file_at(o, name, text);
    return problem;
}

BY_REPLACING :: "a library's generated files are only replaced: see replace_generated";

// Copies a file from anywhere into this run's folder, with the folders that it's in there. Nothing may have that name yet.
copy_into_run :: (run: Owned, name: string, source: string) -> problem: string {
    if run.place != .RUN return "files are only copied into a run's folder";
    way, problem := open_inside_place(run, folder_of(name), make = true, whole_name = name);
    defer close_way(*way);
    if problem.count return problem;
    new_name, copied := copy_new_in(top(*way), source);
    if copied && rename_in(top(*way), new_name, top(*way), file_name_of(name), replace = false) return "";
    if new_name.count remove_file_in(top(*way), new_name);
    return tprint("can't copy % to %, is the disk full?", source, path_of(run, name));
}

// A new file in this run's folder that has no name any more, open for writing and reading: it's gone when it's closed. For what a program prints that others, such as tests, mustn't be able to change. They
// find every file that has a path.
#if OS != .WINDOWS {
file_without_name :: (run: Owned) -> descriptor: s32, problem: string {
    if run.place != .RUN return -1, "files without a name are only made in a run's folder";
    way, problem := open_inside_place(run, "", make = false);
    defer close_way(*way);
    if problem.count return -1, problem;
    file := new_without_name_in(top(*way));
    return file, ifx file < 0 then tprint("can't make a file in %", path_of(run)) else "";
}
}

// Makes a link in this run's folder, to a file that a program is to find under another name. Windows needs a permission for links, and none of them.
#if OS != .WINDOWS {
link_into_run :: (run: Owned, name: string, target: string) -> problem: string {
    if run.place != .RUN return "links are only made in a run's folder";
    way, problem := open_inside_place(run, folder_of(name), make = true, whole_name = name);
    defer close_way(*way);
    if problem.count return problem;
    if link_in(top(*way), file_name_of(name), target) return "";
    return tprint("can't make the link %", path_of(run, name));
}
}

// Replaces a file that a library's generator writes. It must be there already, and be a generated one: a generator can't make a file that was written by hand its own.
// Only the raw module may be missing, as it is in a new binding.
replace_generated :: (library: string, name: string, text: string) -> problem: string {
    o := owned(library, .GENERATED);
    problem := request_problem(o, .WRITE, name);
    if problem.count return problem;
    path := tprint("%/%/%", owned_root, library, name);
    if !file_exists(tprint("%/%/tools/generate.jai", owned_root, library)) return tprint("% has no generator, so % was written by hand", library, path);
    if kind_of(o, name) != .NOTHING || name != RAW_MODULE {
        if kind_of(o, name) != .FILE return tprint("% isn't there, or isn't a file", path);
        old, ok := read_entire_file(path);
        if !ok return tprint("can't read %", path);
        if !is_generated(name, old) return tprint("% doesn't say that it's generated, so it may have been written by hand", path);
    }
    problem = write_file_at(o, name, text);
    return problem;
}

// Writes a file that a library has from its sources, with the folders that it's in. Only the copy in this run's folder is ever put there.
replace_from_source :: (library: string, name: string, run: Owned, run_name: string) -> problem: string {
    if run.place != .RUN return "such a file comes from a run's folder";
    text, ok := read_entire_file(path_of(run, run_name));
    if !ok return tprint("can't read %", path_of(run, run_name));
    o := owned(library, .FROM_SOURCE);
    way, problem := open_inside_place(o, folder_of(name), make = true, whole_name = name);
    close_way(*way);
    if problem.count return problem;
    problem = write_file_at(o, name, text);
    return problem;
}

// Moves a file, or a folder, from one place to another. What's there already stays, and is a problem, unless it's a file to be replaced.
move_file :: (from_place: Owned, from_name: string, to_place: Owned, to_name: string, replace := false) -> problem: string {
    if from_place.place == .GENERATED || to_place.place == .GENERATED return BY_REPLACING;
    if from_place.place == .FROM_SOURCE || to_place.place == .FROM_SOURCE return "what comes from a library's sources is only replaced: see replace_from_source";
    a, a_problem := open_inside_place(from_place, folder_of(from_name), make = false, whole_name = from_name);
    defer close_way(*a);
    if a_problem.count return a_problem;
    b, b_problem := open_inside_place(to_place, folder_of(to_name), make = true, whole_name = to_name);
    defer close_way(*b);
    if b_problem.count return b_problem;
    there := kind_in(top(*b), file_name_of(to_name));
    if there != .NOTHING && !(replace && there == .FILE) return tprint("% is in the way", path_of(to_place, to_name));
    if !rename_in(top(*a), file_name_of(from_name), top(*b), file_name_of(to_name), replace) return tprint("can't move % to %", path_of(from_place, from_name), path_of(to_place, to_name));
    return "";
}

// Renames a whole place. Nothing may be where it goes.
move_place :: (from_place: Owned, to_place: Owned) -> problem: string {
    for Owned.[from_place, to_place] {
        problem := request_problem(it, .CLEAR, "");
        if problem.count return problem;
    }
    a, a_last, a_problem := open_parent(from_place, make = false);
    defer close_way(*a);
    if a_problem.count return a_problem;
    b, b_last, b_problem := open_parent(to_place, make = false);
    defer close_way(*b);
    if b_problem.count return b_problem;
    if kind_in(top(*a), a_last) != .FOLDER return tprint("% isn't a folder", path_of(from_place));
    if kind_in(top(*b), b_last) != .NOTHING return tprint("% is in the way", path_of(to_place));
    if !rename_in(top(*a), a_last, top(*b), b_last, replace = false) return tprint("can't move % to %", path_of(from_place), path_of(to_place));
    return "";
}

// What's at a name in a place, without following a link.
kind_of :: (o: Owned, name := "") -> Kind {
    if !name.count {
        parent, last, problem := open_parent(o, make = false);
        defer close_way(*parent);
        if problem.count return ifx parent.nothing_there then .NOTHING else .UNKNOWN;
        return kind_in(top(*parent), last);
    }
    way, problem := open_inside_place(o, folder_of(name), make = false, whole_name = name);
    defer close_way(*way);
    if problem.count return ifx way.nothing_there then .NOTHING else .UNKNOWN;
    return kind_in(top(*way), file_name_of(name));
}

// Deletes a place and everything in it. It's no problem when it isn't there.
clear_place :: (o: Owned) -> problem: string {
    parent, last, problem := open_to_clear(o);
    defer close_way(*parent);
    if problem.count || parent.nothing_there return problem;
    inside, opened := open_in(top(*parent), last);
    if opened == .NOTHING return "";
    if opened != .FOLDER return tprint("% is a link, or isn't a folder, so it stays", path_of(o));
    problem = clear_folder(*inside, path_of(o), .[], "");
    close_folder(*inside);
    if problem.count return problem;
    if !remove_folder_in(top(*parent), last) return tprint("can't delete the folder %", path_of(o));
    return "";
}

// Deletes what's in a library's lib/<platform> and isn't listed, and the folders that this leaves empty, saying what goes. `listed` are paths in it.
delete_unlisted :: (library: string, listed: [] string) -> problem: string {
    o := owned(library, .LIB);
    parent, last, problem := open_to_clear(o);
    defer close_way(*parent);
    if problem.count || parent.nothing_there return problem;
    inside, opened := open_in(top(*parent), last);
    if opened == .NOTHING return "";
    if opened != .FOLDER return tprint("% is a link, or isn't a folder, so it stays", path_of(o));
    defer close_folder(*inside);
    return clear_folder(*inside, path_of(o), listed, "");
}

// ---- A folder for another program to write in ----

Held_Folder :: struct { way: Way; path: string; }   // the path to give it

// Holds a folder in a place open. Release it when the program is done, and then look whether it's still there.
hold_folder :: (o: Owned, name := "") -> Held_Folder, problem: string {
    h: Held_Folder;
    problem: string;
    h.way, problem = open_inside_place(o, name, make = false);
    if problem.count { close_way(*h.way); return h, problem; }
    h.path = path_of(o, name);
    #if OS == .LINUX {
        open_one := copy_string(tprint("/proc/%/fd/%", this_process(), top(*h.way).descriptor));
        if link_at(open_one) == .LINK h.path = open_one;   // without /proc, the folder's own path
    }
    return h, "";
}

release_folder :: (h: *Held_Folder) { close_way(*h.way); }

// ---- One run at a time ----

RUN_LOCK :: "run.lock";      // a file in .build, which stays there

Got :: enum { CAN_NOT; TAKEN; HELD; }

// Locks the .build of a library, or of the repository for "", for as long as this process lives: the system lets go of it when the process ends, however it does. So nothing is ever left to take over,
// from another container or machine either. CAN_NOT comes with the reason, such as a library that can't be written.
lock_run :: (library: string) -> lock: Lock_Handle, got: Got, problem: string {
    none: Lock_Handle;
    way, last, problem := open_parent(owned(library, .RUN, "0000000000000000"), make = true);
    defer close_way(*way);
    if problem.count return none, .CAN_NOT, problem;
    // A run that has just been killed can have a process that's still ending.
    for attempt: 1..15 {
        lock, got := lock_in(top(*way), RUN_LOCK);
        if got == .HELD return lock, .HELD, "";
        if got == .CAN_NOT return none, .CAN_NOT, tprint("can't lock %/%", top(*way).path, RUN_LOCK);
        sleep_milliseconds(200);
    }
    return none, .TAKEN, tprint("another run of this build is working in %", top(*way).path);
}

// A new name that nobody can guess, for a place of one run.
new_token :: () -> string, ok: bool {
    bytes: [TOKEN_LENGTH / 2] u8;
    if !random_bytes(bytes) return "", false;
    b: String_Builder;
    DIGITS :: "0123456789abcdef";
    for bytes { append(*b, DIGITS[it >> 4]); append(*b, DIGITS[it & 15]); }
    return builder_to_string(*b), true;
}

#if OS == .WINDOWS HOME_VARIABLES :: string.["USERPROFILE", "HOME"];
else               HOME_VARIABLES :: string.["HOME"];

// Folders that are open, each in the one before. The last is where the work is.
Way :: struct { folders: [..] Open_Folder; nothing_there: bool; }

// This repository. Only tests/build/owned.jai has it somewhere else, in a folder that it made.
owned_root: string;

// The system's folder for temporary files, once find_outside_root has found it.
outside_root: string;

// Where OUTSIDE is: TMPDIR, or /tmp, and on Windows TEMP or TMP, as the real path. Not one in the repository.
find_outside_root :: () -> problem: string {
    if outside_root.count return "";
    folder := "";
    #if OS == .WINDOWS {
        for string.["TEMP", "TMP"] if !folder.count folder = environment(it);
        if !folder.count return "neither TEMP nor TMP says where temporary files go";
    } else {
        folder = environment("TMPDIR");
        if !folder.count folder = "/tmp";
    }
    real, found := resolved_path(folder);
    if !found return tprint("the folder for temporary files, %, can't be found", folder);
    repository_itself, repository_found := resolved_path(owned_root);
    if !repository_found return tprint("the real path of % can't be found", owned_root);
    if is_in(real, repository_itself) return tprint("the folder for temporary files, %, is in the repository", real);
    outside_root = copy_string(real);
    return "";
}

root_of :: (o: Owned) -> string { return ifx o.place == .OUTSIDE then outside_root else owned_root; }

#scope_file

write_file_at :: (o: Owned, name: string, text: string) -> problem: string {
    way, problem := open_inside_place(o, folder_of(name), make = false, whole_name = name);
    defer close_way(*way);
    if problem.count return problem;
    new_name, written := write_new_in(top(*way), text);
    if !written {
        if new_name.count remove_file_in(top(*way), new_name);
        return tprint("can't write %, is the disk full?", path_of(o, name));
    }
    if !rename_in(top(*way), new_name, top(*way), file_name_of(name), replace = true) {
        remove_file_in(top(*way), new_name);
        return tprint("can't replace %", path_of(o, name));
    }
    return "";
}

top :: (way: *Way) -> *Open_Folder { return *way.folders[way.folders.count-1]; }

close_way :: (way: *Way) {
    while way.folders.count {
        close_folder(*way.folders[way.folders.count-1]);
        way.folders.count -= 1;
    }
}

// Opens the folder that a place is in, from the repository down.
open_parent :: (o: Owned, make: bool) -> way: Way, last: string, problem: string {
    way: Way;
    problem := request_problem(o, .WRITE, "");
    if problem.count return way, "", problem;
    base := root_of(o);
    if !base.count return way, "", ifx o.place == .OUTSIDE then "no folder for temporary files was found" else "there's no repository";
    root, opened := open_root(base);
    if !opened return way, "", tprint("can't open %", base);
    array_add(*way.folders, root);
    if o.place != .OUTSIDE && kind_in(top(*way), "build_new.jai") != .FILE return way, "", tprint("% isn't this repository", owned_root);
    if o.library.count {
        problem = go_down(*way, o.library, make = false);
        if problem.count return way, "", problem;
        if kind_in(top(*way), MANIFEST) != .FILE return way, "", tprint("% has no %", o.library, MANIFEST);
    }
    where := place_path(o);
    problem = go_down(*way, folder_of(where), make);
    return way, file_name_of(where), problem;
}

// Opens a folder in a place. `whole_name` is what's checked, when the folder is only part of a name.
open_inside_place :: (o: Owned, folder: string, make: bool, whole_name := "") -> way: Way, problem: string {
    way: Way;
    problem := request_problem(o, .WRITE, ifx whole_name.count then whole_name else folder);
    if problem.count return way, problem;
    last: string;
    way, last, problem = open_parent(o, make = false);
    if !problem.count problem = go_down(*way, last, make = false);
    if !problem.count problem = go_down(*way, folder, make);
    return way, problem;
}

// `path` is plain, or "" for nowhere further.
go_down :: (way: *Way, path: string, make: bool) -> problem: string {
    if !path.count return "";
    for parts_of(path, #char "/") {
        next, kind := open_in(top(way), it);
        if kind == .NOTHING && make {
            if make_in(top(way), it) == .FAILED return tprint("can't make the folder %/%", top(way).path, it);
            next, kind = open_in(top(way), it);
        }
        if kind == .FOLDER { array_add(*way.folders, next); continue; }
        if kind == .NOTHING { way.nothing_there = true; return tprint("%/% isn't there", top(way).path, it); }
        if kind == .LINK return tprint("%/% is a link, so nothing is written or deleted there", top(way).path, it);
        if kind == .FILE return tprint("%/% isn't a folder", top(way).path, it);
        return tprint("there's no telling what %/% is, so nothing is written or deleted there", top(way).path, it);
    }
    return "";
}

// As [open_parent], for a place that's to be cleared: not one that the home folder is in. `nothing_there` is no problem then.
open_to_clear :: (o: Owned) -> way: Way, last: string, problem: string {
    way: Way;
    last: string;
    problem := request_problem(o, .CLEAR, "");
    if problem.count return way, "", problem;
    way, last, problem = open_parent(o, make = false);
    if way.nothing_there return way, last, "";
    if problem.count return way, last, problem;
    root, found := resolved_path(root_of(o));
    if !found return way, last, tprint("the real path of % can't be found, so nothing is deleted there", root_of(o));
    where := ifx o.library.count then tprint("%/%", o.library, place_path(o)) else place_path(o);
    for HOME_VARIABLES {
        home := environment(it);
        if !home.count || link_at(home) == .NOTHING_THERE continue;   // a home that isn't there is nothing to keep
        kept, kept_found := resolved_path(home);
        if !kept_found return way, last, tprint("the real path of the home folder % can't be found, so nothing is deleted", home);
        if is_in(kept, tprint("%/%", root, where)) return way, last, tprint("the home folder is in %, so it stays", path_of(o));
    }
    return way, last, "";
}

// Deletes what's in an open folder, but for what's listed and the folders that hold something listed. `below` is where the folder is in the one that was cleared first, and
// `path` is for messages only.
clear_folder :: (folder: *Open_Folder, path: string, listed: [] string, below: string) -> problem: string {
    first_problem := "";
    // A test can leave a folder that nobody may write or look into.
    if !listed.count allow_all(folder);
    for names_in(folder) {
        if !is_one_step(it) { if !first_problem.count first_problem = tprint("% lists something called \"%\"", path, it); continue; }
        name := ifx below.count then tprint("%/%", below, it) else it;
        if has(listed, name) continue;
        inside, kind := open_in(folder, it);
        if kind == .UNKNOWN && !listed.count && allow_all_in(folder, it) inside, kind = open_in(folder, it);
        if kind == .FOLDER {
            problem := clear_folder(*inside, copy_string(tprint("%/%", path, it)), listed, copy_string(name));
            close_folder(*inside);
            if problem.count { if !first_problem.count first_problem = problem; continue; }
            holds_listed := false;
            for listed if begins(it, tprint("%/", name)) holds_listed = true;
            if holds_listed continue;
            if !remove_folder_in(folder, it) && !first_problem.count first_problem = tprint("can't delete the folder %/%", path, it);
            continue;
        }
        if kind == .NOTHING continue;   // gone since it was listed
        if listed.count print("note  removing %/%, which the stopped build left\n", path, it);
        // A file, or a link, which goes itself.
        if !remove_file_in(folder, it) && !first_problem.count first_problem = tprint("can't delete %/%", path, it);
    }
    return first_problem;
}
