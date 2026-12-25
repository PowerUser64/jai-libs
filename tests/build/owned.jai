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
#load "../../build_new/signals.jai";
#load "../../build_new/lock.jai";

#run {
    set_build_options_dc(.{do_output = false});
    requests();
    names();
    generated_names();
    manifests();
    which_ones();
    releases();
    needed_archives();
    example_folders();
    messages();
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
    if place == .LIB_STALE_LOCK return "7";
    if place == .UNPACKING || place == .RUN || place == .OUTSIDE return TOKEN;
    return "";
}

// Every place, so that a new or changed one has to be looked at here.
EXPECTED :: string.[
    "LIB", "lib/#", "LIB_BEFORE_BUILD", "lib/#.before-build", "LIB_AFTER_BUILD", "lib/#.after-build", "LIB_LOCK", "lib/#.lock", "LIB_STALE_LOCK", "lib/#.lock.stale-7",
    "UNPACKING", "lib/#.unpacking-0123456789abcdef", "EXAMPLE_FILES", "examples",
    "RUN", ".build/r-0123456789abcdef", "RESULTS", ".build/results", "GENERATED", ".", "DOWNLOADS", ".build/downloads", "FROM_SOURCE", ".",
    "OUTSIDE", "jai-libs-r-0123456789abcdef",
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
        library := ifx place == .RESULTS || place == .OUTSIDE then "" else "bindings/a";
        o := owned(library, place, token_for(place));
        want := "";
        i := 0;
        while i < EXPECTED.count { if EXPECTED[i] == it want = with_host(EXPECTED[i+1]); i += 2; }
        check(place_path(o) == want, "% is %, not %", it, want, place_path(o));
        check(request_problem(o, .WRITE, "") == "", "% may be made", it);
        clears := place != .RESULTS && place != .EXAMPLE_FILES && place != .GENERATED && place != .FROM_SOURCE;
        check((request_problem(o, .CLEAR, "") == "") == clears, "% may be cleared: %", it, clears);
        check(request_problem(o, .CLEAR, "a").count > 0, "% isn't cleared in part", it);

        for string.["", "/", ".", "..", "bindings", "bindings/", "bindings/..", "bindings/.", "bindings/a/", "bindings/a/..", "bindings/a/../..", "../repo/bindings/a", "bindings//a", "/bindings/a",
                    "people/someone", "tests/build", ".build/a", "bindings/a b", "bindings/a\\b", "bindings/C:", "bindings/~", "bindings/*", "Bindings/a", "bindings/a/examples/b", "bindings/a.b"]
            if place != .RESULTS && place != .OUTSIDE && (place != .RUN || it.count) for doing: Doing.[.WRITE, .CLEAR] check(request_problem(owned(it, place, token_for(place)), doing, "").count > 0, "the library \"%\" isn't one", it);
        if place == .RESULTS check(request_problem(owned("bindings/a", place), .WRITE, "").count > 0, "the results aren't in a library");
        if place == .OUTSIDE for doing: Doing.[.WRITE, .CLEAR] check(request_problem(owned("bindings/a", place, TOKEN), doing, "").count > 0, "what's outside isn't in a library");
    }
    for string.["", "0", "-1", "x", "7/..", "..", "../7", " 7", "7 "] for place: Place.[.LIB_STALE_LOCK] check(request_problem(owned("bindings/a", place, it), .CLEAR, "").count > 0, "a stale lock of process \"%\"", it);
    for string.["", "7", "..", "0123456789abcde", "0123456789abcdef0", "0123456789abcdeF", "0123456789abcde/", "../../../../../a", "0123456789abcd.."]
        for place: Place.[.UNPACKING, .RUN, .OUTSIDE] check(request_problem(owned(ifx place == .OUTSIDE then "" else "bindings/a", place, it), .CLEAR, "").count > 0, "a run called \"%\"", it);
    for place: Place.[.LIB, .LIB_LOCK, .EXAMPLE_FILES] check(request_problem(owned("bindings/a", place, "7"), .WRITE, "").count > 0, "% has no token", place);
    check(request_problem(owned("bindings/a", cast(Place) 99), .CLEAR, "").count > 0, "a place that isn't one");

    // In examples, only compiled Faust programs, for this platform, and their record: a fetch's, or one of the user's own (libs audio-plugin keep), which a fetch moves aside.
    examples := owned("libs/audio-plugin", .EXAMPLE_FILES);
    check(request_problem(examples, .WRITE, tprint("faust_reverb/faust/lib/%/libreverb_faust.a", HOST)) == "" && request_problem(examples, .WRITE, STAMP) == "" && request_problem(examples, .WRITE, BUILT_RECORD) == "", "what's fetched into examples, and the record of one that's kept");
    for string.["gain/gain.jai", "faust_reverb/faust/reverb.dsp", "faust_reverb/faust/lib/another/x.a", "x"] check(request_problem(examples, .WRITE, it).count > 0, "examples/% is in git", it);
}

GENERATED_FILES :: string.["c/module.jai", "enums.jai", "c/more.jai"];
BY_HAND :: string.["module.jai", "c/link.jai", "c", "c/module.jai/x", "c/../module.jai", "./module.jai", "jai-libs.toml", "README.md", "tools/generate.jai", "tests/a.jai", "vendor/include/a.h", "lib/x.jai", ".jai/x", "C/module.jai"];

generated_names :: () {
    o := owned("bindings/a", .GENERATED);
    for GENERATED_FILES check(request_problem(o, .WRITE, it) == "", "a generator may write %", it);
    for BY_HAND         check(request_problem(o, .WRITE, it).count > 0, "a generator may not write %", it);
    for BAD_NAMES if it.count check(request_problem(o, .WRITE, it).count > 0, "nor \"%\"", it);
    check(is_generated("c/module.jai", "anything") && is_generated("enums.jai", "// Generated by tools/generate.jai from x") && !is_generated("enums.jai", "X :: 1; // Generated by tools/generate.jai"), "which of them say so");
    for string.["module.jai", "c/more.jai", "c/deep/more.jai", "vendor/more.jai"] check(is_generated(it, "// Generated by tools/generate.jai") && !is_generated(it, "X :: 1;"), "% counts by what it says, wherever it is", it);
    judged();
    with_git();

    said := "---- c/module.jai ----\r\nREPLACE c/module.jai\nPROBLEM a b\n1 new: X\nREPLACE enums.jai\n";
    c := read_comparison(tprint("%END\n", said), true);
    check(c.whole && joined(c.replaced, ",") == "c/module.jai,enums.jai" && joined(c.problems, ",") == "a b" && c.others.count == 2, "what the comparison said: %", c);
    check(!read_comparison(said, true).whole && !read_comparison("", true).whole && !read_comparison(tprint("%END\n", said), false).whole && !read_comparison(tprint("%EN", said), true).whole, "one that ended early, or badly, isn't whole");

    script := "// Makes c/module.jai.\n// Not on Windows: long has 32 bits there. \r\n#import \"Basic\";\n";
    check(why_not_run(script, true) == "long has 32 bits there.", "a generator that says why it isn't for Windows: \"%\"", why_not_run(script, true));
    check(why_not_run(script, false) == "", "and it runs elsewhere");
    for string.["", "// Makes c/module.jai.\n", "x := 1; // Not on Windows: no\n"] check(why_not_run(it, true) == "", "\"%\" says nothing of the kind", it);
}

with_git :: () {
    names := names_from_git("a b.h\0tools/x.jai\0");
    check(names.count == 2 && names[0] == "a b.h" && names[1] == "tools/x.jai" && !names_from_git("").count, "names from git: %", names);
    all := string.["bindings/a/vendor/new.h", "bindings/a/c/module.jai", "bindings/a/README.md", "bindings/a/tests/t.jai", "bindings/a/lib/x", "bindings/ab/module.jai", "bindings/b/vendor/b.h", "bindings/b/module.jai",
                   "bindings/c/vendor/c.h", "tools/generator.jai", "tools/translate/module.jai", "tools/translate/tests/t.jai", "README.md"];
    these := for_this_generator(all, "bindings/a", string.["bindings/a", "bindings/b"]);
    check(joined(these, " ") == "bindings/a/vendor/new.h bindings/a/c/module.jai bindings/a/README.md bindings/b/vendor/b.h tools/generator.jai tools/translate/module.jai", "what a's generator gets, which needs b: %", these);

    // On macOS it depends on the selected Xcode whether a generator links.
    old := libclang_is_too_old("/X/libclang.dylib", has_usual = true, has_needed = false);
    check(begins(old, "no generator can run with this Xcode: its libclang has no clang_getFullyQualifiedName") && holds(old, "/X/libclang.dylib"), "a libclang that's too old: %", old);
    check(!libclang_is_too_old("/X", true, true).count && !libclang_is_too_old("/X", false, false).count && !libclang_is_too_old("/X", false, true).count, "one that isn't, or in which no name can be found, isn't why");

    NONE :: string.[];
    H :: string.["bindings/a/vendor/new.h"];
    said :: (why_not: string, untracked: [] string, changed: [] string, only_check: bool) -> string { text, problem := what_was_compared(why_not, untracked, changed, only_check); return ifx problem.count then tprint("problem: %", problem) else text; }
    for bool.[true, false] check(said("", NONE, NONE, it) == "the same as what's in git", "with nothing new or changed");
    check(begins(said("", H, NONE, true), "problem: git doesn't have bindings/a/vendor/new.h"), "a check with a header that git doesn't have: %", said("", H, NONE, true));
    check(begins(said("", H, NONE, false), "the same as what's in this folder, which isn't what's in the last commit: bindings/a/vendor/new.h"), "the same without a check: %", said("", H, NONE, false));
    for bool.[true, false] check(begins(said("", NONE, H, it), "the same as what's in this folder, which isn't"), "a header that's changed: %", said("", NONE, H, it));
    check(holds(said("there's no git here", NONE, NONE, true), "isn't known: there's no git here"), "without git");
    state :: (changed: [] string, differences: string, untracked: [] string, files: string) -> Git_State {
        s: Git_State;
        array_add(*s.changed, ..changed); array_add(*s.untracked, ..untracked);
        s.differences = differences; s.untracked_files = files;
        return s;
    }
    was := state(string.["a.h"], "A", string.["new.h"], "new.h 5 100\n");
    check(!changed_between(was, was).count, "nothing has changed");
    between :: (before: Git_State, after: Git_State) -> string { return joined(changed_between(before, after), " "); }
    check(between(was, state(string.["a.h", "README.md"], "AB", string.["new.h"], "new.h 5 100\n")) == "README.md", "a file that git has: %", between(was, state(string.["a.h", "README.md"], "AB", string.["new.h"], "new.h 5 100\n")));
    check(between(was, state(string.["a.h"], "AB", string.["new.h"], "new.h 5 100\n")) == "a.h", "one that had been changed already");
    check(between(was, state(string.["a.h"], "A", string.["new.h", "more.h"], "new.h 5 100\nmore.h 1 100\n")) == "more.h", "a new file");
    for string.["new.h 6 100\n", "new.h 5 101\n"] check(between(was, state(string.["a.h"], "A", string.["new.h"], it)) == "new.h", "one that git doesn't have, with another size or time: %", it);
    check(between(was, state(string.["a.h"], "A", string.[], "")) == "new.h", "one that's gone");
    check(joined(in_one_only(string.["a", "b"], string.["b", "c"]), " ") == "a c" && !in_one_only(H, H).count, "what's in one only");
}

judged :: () {
    MARK :: "// Generated by tools/generate.jai. Don't edit.\n";
    LISTED :: string.["enums.jai", "c/more.jai", "vendor/listed.jai"];
    say :: (name: string, old: string, new: string) -> string {
        a, b := old, new;
        replace, problem := judge_file(name, ifx old == "-" then null else *a, ifx new == "-" then null else *b, LISTED);
        return ifx problem.count then problem else ifx replace then "replace" else "same";
    }
    // name, the library's, the copy's, and what comes of it. "-" is a file that isn't there.
    CASES :: string.[
        "c/module.jai", "A",        "A",        "same",
        "c/module.jai", "A",        "B",        "replace",
        "c/module.jai", "-",        "B",        "replace",
        "c/module.jai", "A",        "-",        "doesn't write c/module.jai",
        "enums.jai",    "MARK A",   "MARK A",   "same",
        "enums.jai",    "MARK A",   "MARK B",   "replace",
        "enums.jai",    "MARK A",   "-",        "doesn't write enums.jai",
        "c/more.jai",   "MARK A",   "MARK A",   "same",
        "c/more.jai",   "MARK A",   "MARK B",   "replace",
        "c/more.jai",   "MARK A",   "-",        "doesn't write c/more.jai",          // a stale one below the top
        "c/extra.jai",  "A",        "A",        "same",                              // by hand, as ffmpeg's
        "c/extra.jai",  "A",        "B",        "changes c/extra.jai, which isn't generated",
        "c/extra.jai",  "-",        "MARK A",   "isn't in the library",
        "c/extra.jai",  "MARK A",   "-",        "// Also writes: c/extra.jai",        // generated, and not in the script's list
        "c/extra.jai",  "MARK A",   "MARK A",   "// Also writes: c/extra.jai",
        "enums.jai",    "A",        "-",        "enums.jai doesn't begin with",       // in the list, without its mark and not written any more
        "enums.jai",    "A",        "A",        "enums.jai doesn't begin with",
        "enums.jai",    "A",        "MARK A",   "enums.jai doesn't begin with",
        "enums.jai",    "-",        "MARK A",   "isn't in the library",
        "vendor/listed.jai", "A",   "A",        "says that it writes vendor/listed.jai, and no generator may",
        "c/d/more.jai", "MARK A",   "-",        "no generator may write there",
        "vendor/a.jai", "MARK A",   "MARK A",   "no generator may write there",
        "module.jai",   "MARK A",   "-",        "no generator may write there",
        "module.jai",   "A",        "A",        "same",
        "module.jai",   "A",        "-",        "deletes module.jai",
        "README.md",    "MARK A",   "-",        "deletes README.md",
        "README.md",    "A",        "B",        "changes README.md",
        "c/temp.txt",   "-",        "A",        "leaves c/temp.txt behind",
    ];
    names := files_it_writes("// Makes it.\n// Also writes: enums.jai  c/more.jai\r\n// Also writes: x.jai\nx := 1; // Also writes: y.jai\n");
    check(joined(names, ",") == "enums.jai,c/more.jai,x.jai" && !files_it_writes("").count, "what a script says it writes: %", names);
    check(is_for_generator("enums.jai", "A", LISTED) && is_for_generator("c/extra.jai", MARK, LISTED) && is_for_generator("c/module.jai", "A", LISTED) && !is_for_generator("c/extra.jai", "A", LISTED), "what's left for the generator to write");
    with_mark :: (text: string) -> string { return ifx begins(text, "MARK ") then tprint("%1%2", MARK, from(text, 5)) else text; }
    i := 0;
    while i < CASES.count {
        got := say(CASES[i], with_mark(CASES[i+1]), with_mark(CASES[i+2]));
        check(ifx CASES[i+3] == "same" || CASES[i+3] == "replace" then got == CASES[i+3] else holds(got, CASES[i+3]), "%: \"%\" and then \"%\" is \"%\": %", CASES[i], CASES[i+1], CASES[i+2], CASES[i+3], got);
        i += 4;
    }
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

// What tells somebody to delete something may only name that.
messages :: () {
    l: Library;
    l.name = "audio-plugin";
    l.folder = "libs/audio-plugin";
    p, has_package := package_of(l);
    marker := tprint("/repo/%/%", p.folder, p.marker);
    for said: string.[copy_string(not_fetched(marker)), copy_string(unknown_archive(l, marker, "it's another"))] {
        check(has_package && holds(said, marker) && holds(said, "delete that one file"), "audio-plugin's archive, among its examples: %", said);
        rest := from(said, find(said, marker) + marker.count);
        check(!holds(rest, "/repo") && !holds(rest, "examples") && find(said, marker) == 0, "and no folder is named: %", said);
    }
    check(holds(unknown_archive(l, marker, "it's another"), "libs audio-plugin keep"), "nor is it kept in silence");

    // An archive without a record counts as the published one only if all that's here of it is the same, and the archive itself is here.
    N :: string.["a.so", "lib.a", "x/y.h"];
    Y :: true; O :: false;
    is_it :: (there: [3] bool, same: [3] bool) -> bool { return is_the_published_one(N, there, same, "lib.a"); }
    check(is_it(.[Y, Y, Y], .[Y, Y, Y]) && is_it(.[O, Y, O], .[O, Y, O]), "all of it, or the archive alone");
    check(!is_it(.[Y, Y, Y], .[Y, O, Y]) && !is_it(.[O, Y, O], .[O, O, O]), "another archive");
    check(!is_it(.[Y, Y, Y], .[O, Y, Y]) && !is_it(.[Y, Y, Y], .[Y, Y, O]), "the same archive, and another file beside it");
    check(!is_it(.[Y, O, Y], .[Y, O, Y]) && !is_it(.[O, O, O], .[O, O, O]), "no archive");
}

manifests :: () {
    for key: string.["run", "compile", "tests_need", "needs", "windows_needs", "archive", "version"] for BAD_NAMES if it.count && find_byte(it, #char "\n") < 0 && find_byte(it, 0) < 0 && find_byte(it, #char "#") < 0 {
        text := ifx key == "archive" || key == "version" then tprint("% = \"%\"", key, it) else tprint("% = [\"%\"]", key, it);
        l, problem := parse_manifest(text);
        check(problem.count > 0, "% isn't a manifest's", text);
    }
    l, problem := parse_manifest("archive = \"a-b\"\nversion = \"1.2.3-1\"\nrun = [\"hello\", \"tracker/main\"]\nneeds = [\"llvm-faust\"]   # why\ntests_need = [\"tests/a/build\", \"tests/b\"]\n");
    check(problem == "" && l.archive == "a-b" && l.version == "1.2.3-1" && l.run.count == 2 && l.needs.count == 1 && l.tests_need.count == 2 && l.tests_need[0] == "tests/a/build", "a usual one: %", problem);
    l.name = "a-b";
    l.windows_needs = string.["only-there"];
    array_add(*libraries, l);   // where the libraries that it needs are looked up
    defer libraries.count -= 1;
    check(joined(linked_with(l, true), " ") == "a-b only-there llvm-faust", "what's linked on Windows: %", joined(linked_with(l, true), " "));
    check(joined(linked_with(l, false), " ") == "a-b llvm-faust", "and elsewhere: %", joined(linked_with(l, false), " "));
    // What only publishing reads. A key that this build doesn't know would stop every command.
    l, problem = parse_manifest("shared = [\"linux-x64\"]\nlicense = \"MIT; more\"\nlicense_files = [\"vendor/LICENSE\"]\nsource = [\"https://example.org/a-1.2.tar.gz\"]\nsource_without = [\"a-1.2/b/c d.syx\"]\n");
    check(problem == "", "the keys for publishing: %", problem);
    for string.["needs = [\"a/b\"]", "archive = \"a/b\"", "version = \"1/2\"", "run = \"a", "run = [\"a\"", "frob = \"a\""] { l, problem = parse_manifest(it); check(problem.count > 0, "%", it); }
}

example_folders :: () {
    l, plain: Library;
    l.name = "a";
    plain.name = "b";
    for string.["one", "two"] { e: Library; e.name = it; e.folder = tprint("libs/a/examples/%", it); array_add(*l.example_folders, e); }
    found, problem := example_folder_called(l, "two");
    check(found && found.folder == "libs/a/examples/two" && !problem.count, "an example folder by its name: %", problem);
    for string.["three", "", "examples/two", "../two"] { found, problem = example_folder_called(l, it); check(!found && holds(problem, "It has one, two"), "\"%\" isn't one: %", it, problem); }
    found, problem = example_folder_called(plain, "one");
    check(!found && holds(problem, "no example folders"), "a library without any: %", problem);
}

needed_archives :: () {
    before := libraries.count;
    defer libraries.count = before;
    for string.["no_such_archive", "pure"] { l: Library; l.name = it; l.folder = tprint("bindings/%", it); if it != "pure" l.archive = it; array_add(*libraries, l); }
    missing := without_archive(string.["pure", "no_such_archive", "no library"]);
    check(joined(missing, " ") == "no_such_archive", "only a library that has an archive can miss it: %", missing);
    check(holds(needs_archives(string.["a", "b"]), "aren't here: a, b. ") && ends(needs_archives(string.["a", "b"]), " - libs a b"), "what to do about it: %", needs_archives(string.["a", "b"]));
}

releases :: () {
    SUM :: "5a600f4b2889ed02b3031adf01d220c585e67ad358687a7df6eb13b02434c28f";
    l: Library;
    l.name = "tree-sitter";
    l.version = "0.27.2-2";
    check(version_of_release(l, tprint("%1  tree-sitter-0.27.2-1.json\n%1  tree-sitter-linux-x64.tar.gz\n", SUM)) == "0.27.2-1", "a manifest that's ahead of its checksums: they say which release it is");
    check(version_of_release(l, tprint("%1  tree-sitter-linux-x64.tar.gz\r\n%1  tree-sitter-0.27.2-2.json\r\n", SUM)) == "0.27.2-2", "the same version in both, in any order");
    check(version_of_release(l, tprint("%1  tree-sitter-linux-x64.tar.gz\n", SUM)) == "0.27.2-2" && version_of_release(l, "") == "0.27.2-2", "without such a line it's the manifest's");
    for string.["other-1.0.json", "tree-sitter-.json", "tree-sitter-../../x.json", "tree-sitter-a/b.json"] check(version_of_release(l, tprint("%  %\n", SUM, it)) == "0.27.2-2", "% isn't one", it);
    neither, two := version_of_release(l, tprint("%1  tree-sitter-0.27.2-1.json\n%1  tree-sitter-0.27.2-2.json\n", SUM));
    check(neither == "" && holds(two, "0.27.2-1 and 0.27.2-2"), "checksums of two releases are a problem: %", two);
    neither, two = version_of_release(l, tprint("%1  tree-sitter-0.27.2-1.json\n%1  tree-sitter-0.27.2-1.json\n", SUM));
    check(neither == "" && two == "it lists tree-sitter-0.27.2-1.json twice", "the same one twice isn't two releases: %", two);
    check(version_of_release(l, "tree-sitter-0.1.json\n") == "0.27.2-2", "nor is a line without a checksum");
}

which_ones :: () {
    before := libraries.count;
    defer libraries.count = before;
    for string.["bindings/one", "libs/two", "libs/audio-plugin", "libs/shell"] { l: Library; l.folder = it; l.name = file_name_of(it); array_add(*libraries, l); }
    names_of :: (command: string, names: ..string) -> string {
        these, refusal := which_libraries(command, names);
        if refusal.count return tprint("refused: %", refusal);
        all: [..] string;
        for these array_add(*all, it.name);
        return joined(all, " ");
    }
    // This test's folder has no libraries of its own, as find_libraries isn't called.
    check(names_of("libs") == "one two audio-plugin shell", "libs without a name is for all of them: %", names_of("libs"));
    check(names_of("libs", "two", "one") == "two one", "or for those that are named: %", names_of("libs", "two", "one"));
    check(names_of("libs", "audio-plugin") == "audio-plugin", "audio-plugin can be fetched: %", names_of("libs", "audio-plugin"));
    for string.["test", "examples", "imports", "rejections", "generate"] {
        check(names_of(it, "one") == "one", "% of one: %", it, names_of(it, "one"));
        check(begins(names_of(it), "refused: ") && holds(names_of(it), "needs the name"), "% of none: %", it, names_of(it));
        check(holds(names_of(it, "one", "two"), "refused: one library a run, and this names 2: one, two"), "% of two: %", it, names_of(it, "one", "two"));
        check(names_of(it, "audio-plugin") == "audio-plugin", "% of audio-plugin, as of any other: %", it, names_of(it, "audio-plugin"));
    }
    check(holds(nothing_asked("/a b"), "-interp -- libs") && holds(nothing_asked("/a b"), "\"/a b/build_new.jai\" - libs <library>"), "an old command gets the new one: %", nothing_asked("/a b"));
    for string.["integration", "demo"] check(names_of(it) == "" && holds(names_of(it, "one"), "takes no name"), "% of none, and of one: %", it, names_of(it, "one"));
    for string.["libs", "test", "examples", "imports", "rejections", "generate"] check(names_of(it, "shell") == "shell", "% of shell, as of any other: %", it, names_of(it, "shell"));
    check(holds(names_of("libs", "one", "three"), "refused: no library is called three"), "one that's refused stops all of it");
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
    // The folder for temporary files, as TMPDIR names it: its own, beside the repository.
    outside_root = copy_string(tprint("%/temporary", base));
    make_directory_if_it_does_not_exist(outside_root);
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
        if place == .GENERATED || place == .FROM_SOURCE continue;   // generated_files and files_from_source, below
        o := owned(ifx place == .RESULTS || place == .OUTSIDE then "" else library, place, token_for(place));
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

    in_repository := owned("", .RUN, TOKEN);
    check(make_problem(in_repository) == "" && write_file(in_repository, "a", "a") == "" && path_of(in_repository, "a") == tprint("%/.build/r-%/a", owned_root, TOKEN) && clear_place(in_repository) == "", "a run can be in the repository itself");

    moving(run);
    copying(run);
    make_problem(run);
    linking(run);
    make_problem(run);
    generated_files(in_library, run);
    files_from_source(run);
    one_at_a_time();
    holding(run);
    #if OS != .WINDOWS { without_permission(run); short_of_space(run); }
    many_files(run);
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

copying :: (run: Owned) {
    clear_place(run);
    make_problem(run);
    source := copy_string(tprint("%/large", base));
    large := "0123456789,";
    while large.count < 2_500_000 large = copy_string(tprint("%1%1%2,", large, large.count));   // more than one piece, and no two pieces are the same
    put(source, large);
    put(tprint("%/empty", base), "");
    check(copy_into_run(run, "new/folders/large", source) == "" && text_of(path_of(run, "new/folders/large")) == large && names_beside(path_of(run, "new/folders/large")) == 1, "a large file is copied whole");
    check(copy_into_run(run, "empty", tprint("%/empty", base)) == "" && text_of(path_of(run, "empty")) == "", "and an empty one");
    check(holds(copy_into_run(run, "empty", source), "can't copy") && text_of(path_of(run, "empty")) == "" && text_of(source) == large, "what's there already stays");
    check(copy_into_run(run, "nothing", tprint("%/isn't there", base)).count > 0 && names_beside(path_of(run, "empty")) == 2, "what isn't there can't be copied, and leaves nothing");
    for string.["../a", "a/../../b", "/a", ""] check(copy_into_run(run, it, source).count > 0, "nothing is copied to \"%\"", it);
    for place: Place.[.LIB, .RESULTS, .GENERATED, .EXAMPLE_FILES] check(copy_into_run(owned(ifx place == .RESULTS then "" else library, place), "c/module.jai", source).count > 0, "nor into %", place);
    clear_place(run);
}

linking :: (run: Owned) {
    #if OS != .WINDOWS {
        kept := copy_string(tprint("%/kept.txt", outside));
        before := names_beside(path_of(run, "x"));
        unnamed, no_problem := file_without_name(run);
        check(unnamed > 2 && !no_problem.count && names_beside(path_of(run, "x")) == before, "a file without a name is open, and isn't in the folder: % %", unnamed, no_problem);
        close_file_without_name(unnamed);
        for place: Place.[.LIB, .RESULTS, .GENERATED, .EXAMPLE_FILES] { unnamed, no_problem = file_without_name(owned(ifx place == .RESULTS then "" else library, place)); check(unnamed < 0 && no_problem.count > 0, "nor is one made in %", place); }
        check(link_into_run(run, "libraries/a.so.1", kept) == "" && text_of(path_of(run, "libraries/a.so.1")) == "kept" && kind_of(run, "libraries/a.so.1") == .LINK, "a link is made");
        check(link_into_run(run, "libraries/a.so.1", "/nowhere").count > 0 && text_of(path_of(run, "libraries/a.so.1")) == "kept", "not in the place of another");
        for string.["../a", "a/../../b", "/a", ""] check(link_into_run(run, it, kept).count > 0, "no link is made at \"%\"", it);
        for place: Place.[.LIB, .RESULTS, .GENERATED, .EXAMPLE_FILES] check(link_into_run(owned(ifx place == .RESULTS then "" else library, place), "c/module.jai", kept).count > 0, "nor in %", place);
        check(clear_place(run) == "" && text_of(kept) == "kept", "it's cleared, and what it leads to stays");
    }
}

generated_files :: (in_library: string, run: Owned) {
    raw := copy_string(tprint("%/c/module.jai", in_library));
    put(raw, "old");
    check(holds(replace_generated(library, "c/module.jai", "new"), "has no generator") && text_of(raw) == "old", "a raw module in a library with no generator was written by hand");
    put(tprint("%/tools/generate.jai", in_library), "");
    check(replace_generated(library, "c/module.jai", "new") == "" && text_of(raw) == "new" && names_beside(raw) == 1, "with one, it's replaced");
    file_delete(raw);
    check(replace_generated(library, "c/module.jai", "new") == "" && text_of(raw) == "new" && names_beside(raw) == 1, "and made when it isn't there");
    more := copy_string(tprint("%/more.jai", in_library));
    check(holds(replace_generated(library, "more.jai", "new"), "isn't there") && !file_exists(more), "a file that isn't there isn't made");
    put(more, "by hand");
    check(holds(replace_generated(library, "more.jai", "new"), "by hand") && text_of(more) == "by hand", "one that doesn't say it's generated stays");
    put(more, "// Generated by tools/generate.jai. Old");
    check(replace_generated(library, "more.jai", "new") == "" && text_of(more) == "new", "one that does is replaced");
    for BY_HAND check(replace_generated(library, it, "new").count > 0, "% isn't a generator's", it);
    check(text_of(tprint("%/jai-libs.toml", in_library)) == "", "the manifest is as it was");
    o := owned(library, .GENERATED);
    write_file(run, "a", "a");
    check(write_file(o, "c/module.jai", "x") == BY_REPLACING && move_file(o, "c/module.jai", run, "b") == BY_REPLACING && move_file(run, "a", o, "c/module.jai", replace = true) == BY_REPLACING && text_of(raw) == "new", "there's no other way to change one");
    check(clear_place(o).count > 0 && make_folders(o, "c/x").count > 0 && text_of(raw) == "new", "and it isn't cleared");
    put(tprint("%/kept.jai", outside), "kept");
    #if OS != .WINDOWS {
        file_delete(raw);
        make_link(tprint("%/kept.jai", outside), raw, folder = false);
        check(replace_generated(library, "c/module.jai", "new").count > 0 && text_of(tprint("%/kept.jai", outside)) == "kept", "a link isn't written through");
        file_delete(raw);
    }
    file_delete(tprint("%/kept.jai", outside));
    clear_place(run);
}

// vendor/ and tests/corpus/ are all that a build from source may write in a library, beside its archive.
files_from_source :: (run: Owned) {
    in_library := copy_string(tprint("%/%", owned_root, library));
    make_problem(run);
    write_file(run, "new.h", "new");
    o := owned(library, .FROM_SOURCE);
    for string.["vendor/include/a/new.h", "tests/corpus/c/a.txt"] {
        path := tprint("%/%", in_library, it);
        check(replace_from_source(library, it, run, "new.h") == "" && text_of(path) == "new", "% is written, with its folders", it);
        put(path, "old");
        check(replace_from_source(library, it, run, "new.h") == "" && text_of(path) == "new" && names_beside(path) == 1, "and replaced, with nothing left beside it: %", it);
    }
    for string.["module.jai", "jai-libs.toml", "c/module.jai", "tools/build_libs.jai", "tests/a.jai", "vendor", "vendor/", "vendor/../module.jai", "vendor-more/a.h", "tests/corpus", "../a/vendor/x", "lib/x"]
        check(replace_from_source(library, it, run, "new.h").count > 0, "% doesn't come from a library's sources", it);
    check(text_of(tprint("%/jai-libs.toml", in_library)) == "", "the manifest is as it was");
    check(replace_from_source(library, "vendor/b.h", o, "vendor/include/a/new.h").count > 0, "and it only comes from a run");
    check(write_file(o, "vendor/b.h", "x").count > 0 && move_file(run, "new.h", o, "vendor/b.h").count > 0 && move_file(o, "vendor/include/a/new.h", run, "b").count > 0 && clear_place(o).count > 0, "there's no other way to change one");
    #if OS != .WINDOWS {
        put(tprint("%/kept.h", outside), "kept");
        make_link(tprint("%/kept.h", outside), tprint("%/vendor/link.h", in_library), folder = false);
        check(replace_from_source(library, "vendor/link.h", run, "new.h") == "" && text_of(tprint("%/kept.h", outside)) == "kept", "a link is replaced, and not written through");
        file_delete(tprint("%/kept.h", outside));
    }
    // A folder on the way that's a link, to one that this test made.
    target := copy_string(tprint("%/linked", outside));
    put(tprint("%/new.h", target), "kept");
    for string.["vendor", "vendor/include", "tests/corpus"] {
        link := copy_string(tprint("%/%", in_library, it));
        aside := copy_string(tprint("%-aside", link));
        check(file_move(link, aside), "% moves aside", it);
        make_link(target, link, folder = true);
        for name: string.["new.h", "deeper/new.h"] {
            problem := replace_from_source(library, tprint("%/%", it, name), run, "new.h");
            check(holds(problem, "is a link, so nothing is written"), "% is a link, and the problem with %/% says so: %", it, it, name, problem);
        }
        check(text_of(tprint("%/new.h", target)) == "kept" && names_beside(tprint("%/new.h", target)) == 1, "nothing is written where % leads", it);
        remove_link(link);
        check(file_move(aside, link), "% is back", it);
    }
    file_delete(tprint("%/new.h", target));
    delete_directory(target);   // it's empty
    clear_place(run);
}

one_at_a_time :: () {
    for where: string.[library, ""] {
        lock, got, problem := lock_run(where);
        check(got == .HELD && problem == "", "a run locks \"%\": %", where, problem);
        another, another_got, another_problem := lock_run(where);
        check(another_got == .TAKEN && holds(another_problem, "another run"), "and a second one can't: %", another_problem);
        unlock(lock);
        another, another_got, another_problem = lock_run(where);
        check(another_got == .HELD, "until it's done: %", another_problem);
        unlock(another);
    }
}

// What a program is given to write in is the open folder, whatever its name leads to since.
holding :: (run: Owned) {
    make_problem(run);
    make_folders(run, "p");
    held, problem := hold_folder(run, "p");
    check(problem == "", "a folder is held: %", problem);
    put(tprint("%/a", held.path), "a");
    check(text_of(path_of(run, "p/a")) == "a", "what's written there is in it");
    #if OS == .LINUX {
        check(file_move(path_of(run, "p"), path_of(run, "moved")), "moving it away");
        make_link(outside, path_of(run, "p"), folder = true);
        put(tprint("%/b", held.path), "b");
        check(text_of(path_of(run, "moved/b")) == "b" && !file_exists(tprint("%/b", outside)), "also when a link has taken its place: it goes to the folder, and not where the link leads");
        check(kind_of(run, "p") == .LINK, "which is seen afterwards");
    }
    #if OS == .WINDOWS check(!file_move(path_of(run, "p"), path_of(run, "moved")), "it can't be moved away");
    release_folder(*held);
    nothing, nothing_problem := hold_folder(run, "nothing");
    check(nothing_problem.count > 0, "what isn't there can't be held");
    check(clear_place(run) == "", "and when it's let go, it can be cleared");
}

#if OS != .WINDOWS {
    libc_for_limits :: #system_library "libc";
    c_chmod_test :: (path: *u8, mode: u32) -> s32 #foreign libc_for_limits "chmod";
    c_getrlimit  :: (what: s32, limit: *[2] u64) -> s32 #foreign libc_for_limits "getrlimit";
    c_setrlimit  :: (what: s32, limit: *[2] u64) -> s32 #foreign libc_for_limits "setrlimit";
    c_signal     :: (signal: s32, handler: *void) -> *void #foreign libc_for_limits "signal";

    without_permission :: (run: Owned) {
        for mode: u32.[0, 0x140, 0x80] {   // nothing, 0500, 0200
            make_folders_of(run, "a/b");
            write_file(run, "a/b/x", "x");
            write_file(run, "a/y", "y");
            for string.["a/b", "a"] c_chmod_test(temp_c_string(path_of(run, it)), mode);
            check(clear_place(run) == "" && !file_exists(path_of(run)), "folders with permissions % are cleared", mode);
        }
    }

    // A file that can't be written whole, as on a full disk: here, as this process may only write so much. The old one stays, and nothing is left beside it.
    short_of_space :: (run: Owned) {
        make_problem(run);
        write_file(run, "a", "old");
        FILE_SIZE :: 1;
        TOO_LARGE :: 25;       // SIGXFSZ
        before, small: [2] u64;
        c_getrlimit(FILE_SIZE, *before);
        small = before;
        small[0] = 1000;
        long := talloc_string(5000);
        for i: 0..long.count-1 long[i] = #char "x";
        IGNORE := cast(*void) 1;
        was := c_signal(TOO_LARGE, IGNORE);
        c_setrlimit(FILE_SIZE, *small);
        problem := write_file(run, "a", long);
        c_setrlimit(FILE_SIZE, *before);
        c_signal(TOO_LARGE, was);
        check(holds(problem, "is the disk full"), "a file that can't be written whole is a problem: %", problem);
        check(text_of(path_of(run, "a")) == "old" && names_beside(path_of(run, "a")) == 1, "the old one stays, with nothing beside it: %", entries_in(path_of(run)));
        check(write_file(run, "a", long) == "" && text_of(path_of(run, "a")) == long, "and with room it's written");
        clear_place(run);
    }
}

// Not slower for each file the more there are: a compiler may count the steps of compile-time code, and stop the build.
many_files :: (run: Owned) {
    make_folders_of(run, "t");
    COUNT :: 6000;
    folder := path_of(run, "t");
    for 1..COUNT write_entire_file(tprint("%/file_with_a_usual_name_%", folder, (it * 7919) % COUNT), "");
    check(clear_place(run) == "" && !file_exists(folder), "% files are cleared", COUNT);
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

    // One can't go back: then the archive doesn't either, and nothing that's aside is lost.
    set_up(lib, unpacking);
    make_folders(unpacking, OLD_FILES);
    for OLD move_file(lib, it, unpacking, tprint("%/%", OLD_FILES, it));
    put(path_of(lib, "more/a.h/mine.txt"), "mine");
    for 1..2 {
        check(holds(put_old_files_back(unpacking, lib, "libx.a"), "in the way"), "try %: a folder is in the way of an old file", it);
        check(kind_of(lib, "libx.a") == .NOTHING && text_of(path_of(unpacking, "old/libx.a")) == "old" && text_of(path_of(unpacking, "old/more/a.h")) == "old" && text_of(path_of(lib, "more/a.h/mine.txt")) == "mine", "the archive and that file stay aside, and the folder stays too");
    }
    clear_place(lib);
    make_problem(lib);
    check(put_old_files_back(unpacking, lib, "libx.a") == "" && text_of(path_of(lib, "libx.a")) == "old" && text_of(path_of(lib, "more/a.h")) == "old", "with the folder gone, they go back");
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
    for step: string.["bindings", "bindings/a", "bindings/a/lib", "bindings/a/.build", "place"] for place: Place.[.LIB, .UNPACKING, .LIB_LOCK, .RUN] {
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
        check(clear_place(o).count > 0 && link_at(real) == .LINK && (place != .LIB || delete_unlisted(library, .[]).count > 0), "nor deleted");
        if place != .LIB check(move_place(o, owned(library, .LIB_BEFORE_BUILD)).count > 0, "nor moved");
        check(link_at(real) == .LINK, "the link itself is as it was too, as it may be the user's");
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
    #if OS != .WINDOWS {
        // One that can't be found out about: in a folder that nobody may look into.
        put(tprint("%/locked/home/mine.txt", base), "mine");
        c_chmod_test(temp_c_string(tprint("%/locked", base)), 0);
        set_environment(HOME_VARIABLES[0], tprint("%/locked/home", base));
        check(holds(clear_place(run), "home folder") && kind_of(run, "home/someone") == .FOLDER, "with a home folder that can't be found, nothing is cleared");
        c_chmod_test(temp_c_string(tprint("%/locked", base)), 0x1ff);
    }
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
