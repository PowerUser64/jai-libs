// Tests build_new/owned.jai, the only code in the build that changes the disk:
//
//     jaic tests/build/owned.jai                    what may be asked for: touches nothing
//     jaic tests/build/owned.jai - real <folder>    also writes, moves and deletes, inside a new folder that it makes in <folder>, which must be a temporary one. What must survive
//                                                   there is a folder of its own too, with a file in it
//
// It works at compile time, as the build does, and the compile fails if a check does.
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#if OS == .WINDOWS #import "Process";
#load "../../build_new/text.jai";
#load "../../build_new/disk.jai";
#load "../../build_new/libraries.jai";
#load "../../build_new/packages.jai";
#load "../../build_new/owned.jai";
#if OS == .WINDOWS #load "../../build_new/owned_windows.jai";
else               #load "../../build_new/owned_posix.jai";
#load "../../build_new/install.jai";
#load "../../build_new/lock.jai";

#run {
    set_build_options_dc(.{do_output = false});
    requests();
    names();
    groups();
    manifests();
    words := get_build_options().compile_time_command_line;
    if words.count == 2 && words[0] == "real" really(words[1]);
    else if words.count check(false, "the words are: real <folder>");
    print("DONE owned: % checks, % failed\n", checks, failures);
    if failures compiler_report("checks failed");
}

checks, failures: int;

check :: (ok: bool, what: string, args: ..Any) {
    checks += 1;
    if ok return;
    failures += 1;
    print("FAIL ");
    print(what, ..args);
    print("\n");
}

TOKEN :: "0123456789abcdef";

token_for :: (place: Place) -> string {
    if place == .LIB_STALE_LOCK || place == .BUILD_STALE_LOCK return "7";
    if place == .UNPACKING || place == .RUN return TOKEN;
    return "";
}

// Every place, so that a new or changed one has to be looked at here.
EXPECTED :: string.[
    "LIB", "lib/#", "LIB_BEFORE_BUILD", "lib/#.before-build", "LIB_AFTER_BUILD", "lib/#.after-build", "LIB_LOCK", "lib/#.lock", "LIB_STALE_LOCK", "lib/#.lock.stale-7",
    "UNPACKING", "lib/#.unpacking-0123456789abcdef", "EXAMPLE_FILES", "examples", "BUILD_LOCK", ".build/new-build.lock", "BUILD_STALE_LOCK", ".build/new-build.lock.stale-7",
    "RUN", ".build/r-0123456789abcdef", "RESULTS", ".build/results",
];

with_host :: (s: string) -> string {
    at := find(s, "#");
    return ifx at < 0 then s else tprint("%1%2%3", cut(s, 0, at), HOST, from(s, at + 1));
}

requests :: () {
    info := type_info(Place);
    check(info.names.count * 2 == EXPECTED.count, "every place is expected");
    for info.names {
        place := cast(Place) info.values[it_index];
        library := ifx place == .RESULTS then "" else "bindings/a";
        o := owned(library, place, token_for(place));
        want := "";
        i := 0;
        while i < EXPECTED.count { if EXPECTED[i] == it want = with_host(EXPECTED[i+1]); i += 2; }
        check(place_path(o) == want, "% is %, not %", it, want, place_path(o));
        check(request_problem(o, .WRITE, "") == "", "% may be made", it);
        clears := place != .RESULTS && place != .EXAMPLE_FILES;
        check((request_problem(o, .CLEAR, "") == "") == clears, "% may be cleared: %", it, clears);
        check(request_problem(o, .CLEAR, "a").count > 0, "% isn't cleared in part", it);

        for string.["", "/", ".", "..", "bindings", "bindings/", "bindings/..", "bindings/.", "bindings/a/", "bindings/a/..", "bindings/a/../..", "../repo/bindings/a", "bindings//a", "/bindings/a",
                    "people/someone", "tests/build", ".build/a", "bindings/a b", "bindings/a\\b", "bindings/C:", "bindings/~", "bindings/*", "Bindings/a", "bindings/a/examples/b", "bindings/a.b"]
            if place != .RESULTS for doing: Doing.[.WRITE, .CLEAR] check(request_problem(owned(it, place, token_for(place)), doing, "").count > 0, "the library \"%\" isn't one", it);
        if place == .RESULTS check(request_problem(owned("bindings/a", place), .WRITE, "").count > 0, "the results aren't in a library");
    }
    for string.["", "0", "-1", "x", "7/..", "..", "../7", " 7", "7 "] for place: Place.[.LIB_STALE_LOCK, .BUILD_STALE_LOCK] check(request_problem(owned("bindings/a", place, it), .CLEAR, "").count > 0, "a stale lock of process \"%\"", it);
    for string.["", "7", "..", "0123456789abcde", "0123456789abcdef0", "0123456789abcdeF", "0123456789abcde/", "../../../../../a", "0123456789abcd.."]
        for place: Place.[.UNPACKING, .RUN] check(request_problem(owned("bindings/a", place, it), .CLEAR, "").count > 0, "a run called \"%\"", it);
    for place: Place.[.LIB, .LIB_LOCK, .BUILD_LOCK, .EXAMPLE_FILES] check(request_problem(owned("bindings/a", place, "7"), .WRITE, "").count > 0, "% has no token", place);
    check(request_problem(owned("bindings/a", cast(Place) 99), .CLEAR, "").count > 0, "a place that isn't one");

    // In examples, only compiled Faust programs, for this platform, and their record.
    examples := owned("libs/audio-plugin", .EXAMPLE_FILES);
    check(request_problem(examples, .WRITE, tprint("faust_reverb/faust/lib/%/libreverb_faust.a", HOST)) == "" && request_problem(examples, .WRITE, STAMP) == "", "what's fetched into examples");
    for string.["gain/gain.jai", "faust_reverb/faust/reverb.dsp", "faust_reverb/faust/lib/another/x.a", "x"] check(request_problem(examples, .WRITE, it).count > 0, "examples/% is in git", it);
}

BAD_NAMES :: string.["", "/", "/a", "a/", "..", ".", "a/..", "../a", "a/../b", "a/./b", "a//b", "./a", "-a", "a/-b", "a b", "a\\b", "C:/a", "C:a", "a*", "a?", "a[b", "a\nb", "a\0b", "~/a", "$HOME", "a|b", "a -> b", "é", "a.", "a/b./c", "a\tb", "../../../../kept.txt"];

names :: () {
    run := owned("bindings/a", .RUN, TOKEN);
    for BAD_NAMES {
        check(!is_plain_path(it), "\"%\" isn't plain", it);
        if it.count check(request_problem(run, .WRITE, it).count > 0, "nothing is written at \"%\"", it);
    }
    for string.["a", "a/b", "a.b", ".a", "libx++.a", "a_b-c/d.1/..e", "a/b/c/d"] check(is_plain_path(it) && request_problem(run, .WRITE, it) == "", "\"%\" is plain", it);
    for string.["", ".", "..", "a/b", "/", "a\0b", "../a"] check(!is_one_step(it), "\"%\" isn't one step", it);
    for string.["a", "a b", "-rf", "..a", "a\nb", "é", "..."] check(is_one_step(it), "\"%\" is one step", it);
    #if OS == .WINDOWS for string.["a\\b", "C:", "a:b"] check(!is_one_step(it), "\"%\" isn't one step", it);

    for string.["/a/b", "/a/b/c", "/a/b/c/d"] check(is_in(it, "/a/b"), "% is in /a/b", it);
    for string.["/a", "/a/bc", "/", "/a/c/b", ""] check(!is_in(it, "/a/b"), "% isn't in /a/b", it);
    check(same_owner(5, "m", 5, "m") && !same_owner(5, "m", 6, "m") && !same_owner(5, "m", 5, "n"), "a lock's owner is its process and its machine");
}

// A signal to the wrong group would reach this build, or every process that the user has.
groups :: () {
    for string.["", "0", "1", "-1", "-5", " ", "x", "12 13", "12x", "1e3", "99999999999", "2147483648", "000", "001", "777"] check(group_to_stop(it, 777) == 0, "\"%\" names no group to stop", it);
    check(group_to_stop("4321\n", 777) == 4321 && group_to_stop("2", 777) == 2 && group_to_stop("2147483647", 777) == 2147483647, "what a test writes");
}

manifests :: () {
    for key: string.["run", "compile", "needs", "windows_needs", "archive", "version"] for BAD_NAMES if it.count && find_byte(it, #char "\n") < 0 && find_byte(it, 0) < 0 && find_byte(it, #char "#") < 0 {
        text := ifx key == "archive" || key == "version" then tprint("% = \"%\"", key, it) else tprint("% = [\"%\"]", key, it);
        l, problem := parse_manifest(text);
        check(problem.count > 0, "% isn't a manifest's", text);
    }
    l, problem := parse_manifest("archive = \"a-b\"\nversion = \"1.2.3-1\"\nrun = [\"hello\", \"tracker/main\"]\nneeds = [\"llvm-faust\"]   # why\n");
    check(problem == "" && l.archive == "a-b" && l.version == "1.2.3-1" && l.run.count == 2 && l.needs.count == 1, "a usual one: %", problem);
    for string.["needs = [\"a/b\"]", "archive = \"a/b\"", "version = \"1/2\"", "run = \"a", "run = [\"a\"", "frob = \"a\""] { l, problem = parse_manifest(it); check(problem.count > 0, "%", it); }
}

// ---- Really doing it, in a folder of this test's own ----

library :: "bindings/a";
base, outside: string;

really :: (temporary: string) {
    token, ok := new_token();
    another := new_token();
    check(ok && is_token(token) && token != another, "a token is new: %", token);
    base = copy_string(tprint("%/owned_test_%", temporary, token));
    if file_exists(base) || !make_directory_if_it_does_not_exist(base) { check(false, "can't make %", base); return; }
    outside = copy_string(tprint("%/outside", base));
    put(tprint("%/kept.txt", outside), "kept");
    owned_root = copy_string(tprint("%/repo", base));
    repository = owned_root;
    in_library := copy_string(tprint("%/%", owned_root, library));

    // Nothing at all without the repository's marks.
    run := owned(library, .RUN, TOKEN);
    put(tprint("%/jai-libs.toml", in_library), "");
    put(tprint("%/mine.txt", path_of(run)), "x");
    check(holds(make_problem(run), "isn't this repository") && holds(clear_place(run), "isn't this repository"), "without build_new.jai");
    put(tprint("%/build_new.jai", owned_root), "");
    file_delete(tprint("%/jai-libs.toml", in_library));
    check(holds(clear_place(run), "has no jai-libs.toml"), "without a manifest");
    put(tprint("%/jai-libs.toml", in_library), "");
    check(text_of(tprint("%/mine.txt", path_of(run))) == "x", "what's there is as it was");

    // Every place, made, written in, and cleared, with a neighbour that stays.
    for type_info(Place).names {
        place := cast(Place) type_info(Place).values[it_index];
        o := owned(ifx place == .RESULTS then "" else library, place, token_for(place));
        name := ifx place == .EXAMPLE_FILES then tprint("x/faust/lib/%/a.txt", HOST) else "one/two/a.txt";
        neighbour := copy_string(tprint("%-neighbour/a.txt", path_of(o)));
        put(neighbour, "x");
        if place != .RUN check(make_problem(o) == "", "% is made", it);
        check(make_problem(o) == "", "% is there already, and that's fine", it);
        problem, taken := make_place(o, new = true);
        check(problem.count > 0 && taken, "% isn't made as a new one", it);
        check(make_folders(o, folder_of(name)) == "" && write_file(o, name, "first") == "" && write_file(o, name, "second") == "", "a file is written in %, and replaced", it);
        check(text_of(path_of(o, name)) == "second" && names_beside(path_of(o, name)) == 1, "with nothing left beside it");
        check(kind_of(o, name) == .FILE && kind_of(o, folder_of(name)) == .FOLDER && (place == .EXAMPLE_FILES || kind_of(o, "nothing") == .NOTHING) && kind_of(o) == .FOLDER, "and what's where in % is told", it);
        if place == .RESULTS || place == .EXAMPLE_FILES {
            check(clear_place(o).count > 0 && text_of(path_of(o, name)) == "second", "% isn't cleared", it);
            continue;
        }
        check(clear_place(o) == "" && kind_of(o) == .NOTHING && !file_exists(path_of(o)), "% is cleared", it);
        check(clear_place(o) == "", "% cleared again is no problem", it);
        check(text_of(neighbour) == "x", "what's beside % stays", it);
    }
    check(tokens_of(library, .RUN).count == 0, "no runs: %", tokens_of(library, .RUN));
    for string.[TOKEN, "fedcba9876543210"] make_problem(owned(library, .RUN, it));
    put(tprint("%/.build/r-mine/a.txt", in_library), "x");
    check(tokens_of(library, .RUN).count == 2, "two runs, and a folder that isn't one: %", tokens_of(library, .RUN));
    clear_place(owned(library, .RUN, "fedcba9876543210"));

    moving(run);
    installing();
    listed_only();
    links(run, in_library);
    check(text_of(tprint("%/kept.txt", outside)) == "kept" && names_beside(tprint("%/kept.txt", outside)) == 1, "all along, what's outside stays as it was");
}

make_problem :: (o: Owned) -> string { problem := make_place(o, new = false); return problem; }
put :: (path: string, text: string) { make_directory_if_it_does_not_exist(folder_of(path), recursive = true); check(write_entire_file(path, text), "the test writes %", path); }
text_of :: (path: string) -> string { if !file_exists(path) return "(nothing)"; text := read_entire_file(path); return text; }
names_beside :: (path: string) -> int { return entries_in(folder_of(path)).count; }

moving :: (run: Owned) {
    write_file(run, "a", "a");
    write_file(run, "b", "b");
    check(holds(move_file(run, "a", run, "b"), "in the way") && text_of(path_of(run, "b")) == "b", "a file that's there stays");
    check(move_file(run, "a", run, "b", replace = true) == "" && text_of(path_of(run, "b")) == "a", "unless it's to be replaced");
    make_folders(run, "f");
    check(holds(move_file(run, "b", run, "f", replace = true), "in the way"), "a folder is never replaced");
    check(move_file(run, "b", run, "new/folders/b") == "" && text_of(path_of(run, "new/folders/b")) == "a", "a file moves into new folders");
    check(move_file(run, "nothing", run, "c").count > 0, "nothing can't be moved");
    before, lib := owned(library, .LIB_BEFORE_BUILD), owned(library, .LIB);
    make_problem(before);
    write_file(before, "x", "x");
    check(move_place(before, lib) == "" && text_of(path_of(lib, "x")) == "x" && kind_of(before) == .NOTHING, "a place moves");
    make_problem(before);
    check(holds(move_place(before, lib), "in the way") && text_of(path_of(lib, "x")) == "x", "but not onto another");
    check(move_place(lib, owned("", .RESULTS)).count > 0, "nor to one that isn't cleared");
    clear_place(before);
    clear_place(lib);
}

// Old files and new ones: all of one or all of the other.
installing :: () {
    OLD :: string.["libx.a", STAMP, "more/a.h"];
    NEW :: string.["libx.a", "more/a.h", "more/b.h"];
    lib, unpacking := owned(library, .LIB), owned(library, .UNPACKING, TOKEN);
    set_up :: (lib: Owned, unpacking: Owned) {
        clear_place(lib);
        clear_place(unpacking);
        make_problem(lib);
        make_problem(unpacking);
        make_folders(lib, "more");
        make_folders(unpacking, "new/more");
        for OLD write_file(lib, it, "old");
        write_file(lib, "mine.so", "mine");
        for NEW write_file(unpacking, tprint("new/%", it), "new");
        write_file(unpacking, STAMP, "new");
    }
    is_old :: (lib: Owned, what: string) {
        for OLD check(text_of(path_of(lib, it)) == "old", "%: % is the old one", what, it);
        check(text_of(path_of(lib, "mine.so")) == "mine" && !file_exists(path_of(lib, "more/b.h")), "%: nothing else is there", what);
    }
    set_up(lib, unpacking);
    check(install_files(unpacking, "new", NEW, "libx.a", lib) == "", "new files take the place of old ones");
    for NEW check(text_of(path_of(lib, it)) == "new", "% is new", it);
    check(text_of(path_of(lib, STAMP)) == "new" && text_of(path_of(lib, "mine.so")) == "mine", "so is the record, and what wasn't listed stays");

    // Something in the way: a folder that holds a file of someone's.
    set_up(lib, unpacking);
    put(path_of(lib, "more/b.h/mine.txt"), "mine");
    check(holds(install_files(unpacking, "new", NEW, "libx.a", lib), "in the way") && text_of(path_of(lib, "more/b.h/mine.txt")) == "mine", "a folder in a file's place is a problem, and stays");
    for OLD check(text_of(path_of(lib, it)) == "old", "and % is the old one", it);

    // A move that fails, for each file in turn: the new one isn't there.
    for missing: NEW {
        set_up(lib, unpacking);
        clear_new := path_of(unpacking, tprint("new/%", missing));
        file_delete(clear_new);
        check(holds(install_files(unpacking, "new", NEW, "libx.a", lib), "is there again"), "with no new %, it fails and says so", missing);
        is_old(lib, tprint("after that, with no new %", missing));
    }
    set_up(lib, unpacking);
    file_delete(path_of(unpacking, STAMP));
    check(holds(install_files(unpacking, "new", NEW, "libx.a", lib), "is there again"), "with no new record too");
    is_old(lib, "after that");

    // Stopped in the middle: what the next run does.
    set_up(lib, unpacking);
    make_folders(unpacking, OLD_FILES);
    for OLD move_file(lib, it, unpacking, tprint("%/%", OLD_FILES, it));
    move_file(unpacking, "new/more/a.h", lib, "more/a.h");
    check(put_old_files_back(unpacking, lib, "libx.a") == "", "old files are put back over new ones");
    is_old(lib, "after that");
    clear_place(lib);
    clear_place(unpacking);
}

listed_only :: () {
    lib := owned(library, .LIB);
    make_problem(lib);
    for string.["include/deeper", "empty/empty", "gone"] make_folders(lib, it);
    for string.["kept.a", "junk.so", "include/kept.h", "include/deeper/b.h", "gone/x"] write_file(lib, it, "x");
    check(delete_unlisted(library, string.["kept.a", "include/kept.h"]) == "", "what isn't listed is deleted");
    for string.["kept.a", "include/kept.h"] check(text_of(path_of(lib, it)) == "x", "% is listed, so it stays", it);
    for string.["junk.so", "include/deeper", "empty", "gone"] check(kind_of(lib, it) == .NOTHING, "% isn't, so it goes", it);
    clear_place(lib);
    check(delete_unlisted(library, string.["a"]) == "" && kind_of(lib) == .NOTHING, "with nothing there it's no problem");
}

// Links lead only to this test's own folder `outside`, which must stay as it is.
links :: (run: Owned, in_library: string) {
    make_problem(run);
    at_run := path_of(run);
    make_link(outside, tprint("%/way_out", at_run), folder = true);
    check(kind_of(run, "way_out") == .LINK, "a link is seen as one");
    for string.["way_out/new.txt", "way_out/kept.txt"] check(holds(write_file(run, it, "x"), "is a link"), "nothing is written at %", it);
    check(holds(make_folders(run, "way_out/new"), "is a link"), "no folder is made through a link");
    check(move_file(run, "way_out/kept.txt", run, "taken").count > 0, "nothing is taken through one");
    write_file(run, "mine", "x");
    check(move_file(run, "mine", run, "way_out/mine").count > 0 && move_file(run, "mine", run, "way_out", replace = true).count > 0, "nothing is moved through one, or over it");
    #if OS != .WINDOWS {
        make_link(tprint("%/kept.txt", outside), tprint("%/file_link", at_run), folder = false);
        make_link("/nowhere/at/all", tprint("%/broken", at_run), folder = false);
        check(write_file(run, "file_link", "new") == "" && kind_of(run, "file_link") == .FILE && text_of(tprint("%/file_link", at_run)) == "new", "a file takes the place of a link, and isn't written through it");
        make_link(tprint("%/kept.txt", outside), tprint("%/another", at_run), folder = false);
    }
    check(clear_place(run) == "" && !file_exists(at_run), "a place with links in it is cleared, and they go themselves");

    // A link at each step of the way. What was there is moved aside, so the link hides it.
    for step: string.["bindings", "bindings/a", "bindings/a/lib", "bindings/a/.build", "place"] for place: Place.[.LIB, .UNPACKING, .LIB_LOCK, .RUN, .BUILD_LOCK] {
        o := owned(library, place, token_for(place));
        below := ifx step == "place" then tprint("%/%", library, place_path(o)) else step;
        if step == "bindings/a/lib" && !begins(place_path(o), "lib/") continue;
        if step == "bindings/a/.build" && !begins(place_path(o), ".build/") continue;
        make_problem(o);
        write_file(o, "mine.txt", "mine");
        real := copy_string(tprint("%/%", owned_root, below));
        aside := copy_string(tprint("%/aside", base));
        check(file_move(real, aside), "moving % aside", below);
        make_link(aside, real, folder = true);
        hidden := ifx step == "place" then tprint("%/mine.txt", aside) else tprint("%1%2/mine.txt", aside, from(tprint("%/%", library, place_path(o)), below.count));
        check(text_of(hidden) == "mine", "what the link at % hides is there", below);
        check(write_file(o, "mine.txt", "x").count > 0 && write_file(o, "new.txt", "x").count > 0, "nothing is written through a link at %", below);
        problem, taken := make_place(o, new = true);
        check(problem.count > 0, "nor made");
        check(clear_place(o).count > 0 && (place != .LIB || delete_unlisted(library, .[]).count > 0), "nor deleted");
        if place != .LIB check(move_place(o, owned(library, .LIB_BEFORE_BUILD)).count > 0, "nor moved");
        check(text_of(hidden) == "mine" && names_beside(hidden) == 1, "and what it leads to, through %, is as it was", below);
        remove_link(real);
        check(file_move(aside, real), "moving % back", below);
        check(clear_place(o) == "", "with the folder back, % is cleared", place);
    }

    // A home folder in the way.
    home := environment(HOME_VARIABLES[0]);
    make_folders_of(run, "home/someone");
    set_environment(HOME_VARIABLES[0], path_of(run, "home/someone"));
    check(holds(clear_place(run), "home folder") && kind_of(run, "home/someone") == .FOLDER, "a place that holds the home folder stays");
    set_environment(HOME_VARIABLES[0], path_of(run, "no/such/home"));
    check(clear_place(run) == "", "a home that isn't there keeps nothing");
    set_environment(HOME_VARIABLES[0], home);
}

make_folders_of :: (o: Owned, name: string) { make_problem(o); make_folders(o, name); }

#if OS == .WINDOWS {
    as_windows :: (path: string) -> string { r := copy_string(path); for i: 0..r.count-1 if r[i] == #char "/" r[i] = #char "\\"; return r; }
    // A junction needs no rights, unlike a link.
    make_link :: (target: string, at: string, folder: bool) {
        result, out, err := run_command("cmd", "/c", "mklink", "/J", as_windows(at), as_windows(target), capture_and_return_output = true);
        check(result.exit_code == 0 && link_at(at) == .LINK, "making the junction %1: %2%3", at, out, err);
    }
    remove_link :: (at: string) { run_command("cmd", "/c", "rmdir", as_windows(at)); check(link_at(at) == .NOTHING_THERE, "the junction % is gone", at); }
} else {
    libc_for_test :: #system_library "libc";
    c_symlink :: (target: *u8, link: *u8) -> s32 #foreign libc_for_test "symlink";
    c_unlink_link :: (link: *u8) -> s32 #foreign libc_for_test "unlink";   // removes a link, and no folder
    make_link :: (target: string, at: string, folder: bool) { check(c_symlink(temp_c_string(target), temp_c_string(at)) == 0, "making the link %", at); }
    remove_link :: (at: string) { check(c_unlink_link(temp_c_string(at)) == 0, "the link % is gone", at); }
}

main :: () {}
