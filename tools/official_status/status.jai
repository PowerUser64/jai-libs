// Writes docs/OFFICIAL_STATUS.md: where each library stands on the official Jai compiler. Or checks that it's still right.
//
//     jaic tools/official_status/status.jai -                    # check: exit code 1 if the page isn't what this would write, or a fact is out of date
//     jaic tools/official_status/status.jai - -write             # write the page
//     jaic tools/official_status/status.jai - -digest <folder>   # print the digest of a library's code, for rounds.txt
//
// What tools/translate says about each library comes from the reports that ask.jai writes, one library a compiler run. They have to be newer than the code. So for the first two, use
//
//     tools/official_status/status.sh            # asks about every library, then checks
//     tools/official_status/status.sh -write     # asks about every library, then writes the page
//
// That needs the archive of every library that has one: `jaic build.jai -interp -- libs`. The rest comes from facts.txt and rounds.txt.
//
// Line numbers aren't on the page, so moving code doesn't make the check fail.
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "Sort";
#import "String";
#load "../sha256.jai";
#load "library_files.jai";

#run,stallable {
    set_build_options_dc(.{do_output = false});
    args := get_build_options().compile_time_command_line;
    if args.count == 2 && args[0] == "-digest" { print("%\n", digest(args[1])); return; }
    if args.count > 1 || (args.count == 1 && args[0] != "-write") { compiler_report("status.jai takes -write, -digest <folder>, or nothing"); return; }
    make_page(args.count == 1);
}

Problem :: struct { known: bool; what: string; who: string; places: int; }
Library :: struct { name, folder: string; problems: [..] Problem; uses: [..] string; }
Fields :: [..] string;

root: string;
libraries: [..] *Library;
facts, rounds: [..] Fields;
who_used, since_used: [..] bool;
failures: int;
writing: bool;   // the page, not only checking it

fail :: (format: string, args: ..Any) { print("FAIL "); print(format, ..args); print("\n"); failures += 1; }

make_page :: (write: bool) {
    root = copy_string(path_strip_filename(#file));
    for 1..2 root = copy_string(path_strip_filename(slice(root, 0, root.count - 1)));
    if ends_with(root, "/") root.count -= 1;
    facts = read_fields("facts.txt");
    rounds = read_fields("rounds.txt");
    array_resize(*who_used, facts.count);
    array_resize(*since_used, rounds.count);
    for kind: string.["bindings", "libs", "ports"] {
        names: [..] string;
        visit_files(tprint("%/%", root, kind), false, *names, (info: *File_Visit_Info, names: *[..] string) {
            if info.is_directory array_add(names, copy_string(info.short_name));
        }, visit_files = false, visit_directories = true);
        for quick_sort(names, compare_strings) if file_exists(tprint("%/%/%/jai-libs.toml", root, kind, it)) {
            library := New(Library);
            library.name = it;
            library.folder = sprint("%/%/%", root, kind, it);
            array_add(*libraries, library);
        }
    }
    if libraries.count < 30 fail("only % libraries found", libraries.count);
    writing = write;
    newest := newest_code();
    for libraries read_report(it, newest);
    for facts if it[0] == "fact" add_fact(it);
    for facts if it[0] == "who" && !who_used[it_index] fail("facts.txt: nothing is reported any more for: % / %", it[1], it[2]);
    for rounds if !find(it[1]) fail("rounds.txt: no library %", it[1]);

    path := tprint("%/docs/OFFICIAL_STATUS.md", root);
    page := page_text();
    for rounds if it[0] == "since" && !since_used[it_index] fail("rounds.txt: the line about % says what differs from the round in code that isn't there any more", it[1]);
    if write {
        // With a failure, it could say more than is known.
        if failures print("The page is left as it was\n");
        else if !write_entire_file(path, page) fail("can't write %", path);
    } else {
        old, ok := read_entire_file(path, log_errors = false);
        if !ok fail("no docs/OFFICIAL_STATUS.md");
        else if replace(old, "\r\n", "\n") != page {
            fail("docs/OFFICIAL_STATUS.md is out of date: run tools/official_status/status.sh -write, and read what changed");
            show_difference(old, page);
        }
    }
    if failures compiler_report(tprint("official status: % failures", failures));
    else print("official status: % libraries, %\n", libraries.count, ifx write then "written" else "up to date");
}

Newest :: struct { time: Apollo_Time; path: string; }

// Of the code that users import, in any library, as they use each other, and of what asks.
newest_code :: () -> Newest {
    newest: Newest;
    look :: (newest: *Newest, path: string) {
        time, size, ok := file_modtime_and_size(path);
        if ok && (!newest.path || time > newest.time) { newest.time = time; newest.path = copy_string(path); }
    }
    for library: libraries for imported_files(library.folder) look(*newest, tprint("%/%", library.folder, it));
    for folder: string.["tools/translate", "tools/official_status"]
        for file_list(tprint("%/%", root, folder), recursive = false) if ends_with(it, ".jai") && path_filename(it) != "status.jai" look(*newest, it);
    look(*newest, tprint("%/tools/translate/kept.txt", root));
    return newest;
}

// What ask.jai learned about the code that users import.
read_report :: (library: *Library, newest: Newest) {
    if contains(read_entire_file(tprint("%/jai-libs.toml", library.folder)), "\narchive") && !file_exists(tprint("%/lib", library.folder)) fail("% has no lib/: its archive is needed to ask the compiler", library.name);
    report := report_path(root, library.name);
    text, ok := read_entire_file(report, log_errors = false);
    if !ok { fail("% hasn't been asked about: run tools/official_status/status.sh", library.name); return; }
    time := file_modtime_and_size(report);
    if time < newest.time { fail("what was asked about % is older than %: run tools/official_status/status.sh", library.name, newest.path); return; }
    if text == NOT_DONE {
        // Then nothing is known about the library, and the others are still looked at.
        if writing fail("tools/translate wrote no report for %: see what ask.jai printed. The page would say that nothing is known", library.name);
        else print("tools/translate wrote no report for %: see what ask.jai printed\n", library.name);
        add_problem(library, false, "`tools/translate` ended before it could say anything about it", "nobody yet");
        return;
    }
    if !ends_with(text, tprint("\n%", END_OF_REPORT)) { fail("what was asked about % is cut off: run tools/official_status/status.sh", library.name); return; }
    asked, found := false, false;
    for split(text, "\n") {
        f := split(it, "\t");
        if f[0] == "asked" && f[1] == "compiler" asked = true;
        if f[0] == "library" && f[1] == library.name found = true;
        if f[0] == "uses" && f[1] == library.name array_add(*library.uses, f[2]);
        // `pending` is what tools/translate could write by itself, and hasn't been written. Without it, a library whose verdict is `not_translated_yet` looks as if nothing was found.
        pending := f[0] == "pending";
        if (f[0] != "left" && !pending) || f[1] != library.name || f[2] != "module" continue;
        text_of_it := ifx pending then f[5] else f[6];
        who := ifx pending then "`tools/translate -write`" else "nobody yet";
        for w: facts if w[0] == "who" && w[1] == library.name && contains(text_of_it, w[2]) { who = w[3]; who_used[it_index] = true; }
        if pending { add_problem(library, true, pending_message(f[3]), who); continue; }
        message := short_message(f[6]);
        if library.name == "sqlite" && begins_with(f[5], "orm/") message = sprint("ORM only: %", message);
        add_problem(library, f[3] == "known", message, who);
    }
    if !asked || !found fail("tools/translate's report for % isn't one: asked=% found=%", library.name, asked, found);
}

pending_message :: (rule: string) -> string {
    if rule == {
        case "ENUM_VALUE";       return "enum members are written with `=`, which is refused there";
        case "IFX_LITERALS";     return "an `ifx` between whole numbers where another type is wanted";
        case "INTEGER_TO_FLOAT"; return "a whole number is given where a float is wanted";
    }
    return sprint("a form that `tools/translate` can change (%)", rule);
}

// Without the source's numbering, and what follows from the type of place.
short_message :: (message: string) -> string {
    if contains(message, "an ifx between integer constants") return "an `ifx` between whole numbers, whose type may be another there";
    if contains(message, "has the name of its type") return "a parameter has the name of its own type, as in `_context: *_context`";
    found, left := split_from_left(message, " (entr");
    return ifx found then left else message;
}

add_problem :: (library: *Library, known: bool, what: string, who: string) {
    for * library.problems if it.what == what && it.who == who { it.places += 1; return; }
    array_add(*library.problems, .{known, what, who, 1});
}

add_fact :: (f: Fields) {
    library := find(f[1]);
    if !library { fail("facts.txt: no library %", f[1]); return; }
    text, ok := read_entire_file(tprint("%/%", library.folder, f[3]), log_errors = false);
    if !ok || !contains(text, f[4]) { fail("facts.txt: % no longer has \"%\" in %. If the problem is solved, remove the line", f[1], f[4], f[3]); return; }
    add_problem(library, f[2] == "known", f[5], f[6]);
}

find :: (name: string) -> *Library {
    for libraries if it.name == name return it;
    return null;
}

read_fields :: (name: string) -> [..] Fields {
    result: [..] Fields;
    text, ok := read_entire_file(tprint("%/tools/official_status/%", root, name), log_errors = false);
    if !ok { fail("can't read %", name); return result; }
    for split(replace(text, "\r\n", "\n"), "\n") if it.count && it[0] != #char "#" {
        fields: Fields;
        for split(it, "\t") array_add(*fields, it);
        wanted := ifx fields[0] == "fact" then 7 else ifx fields[0] == "who" then 4 else ifx fields[0] == "round" then 13 else ifx fields[0] == "since" then 5 else 0;
        if fields.count != wanted fail("%: % fields, not %: %", name, fields.count, wanted, it);
        else array_add(*result, fields);
    }
    return result;
}

// Of what users import: names and contents, whatever the line ends. Lines that are only a comment, empty lines and the message about a missing archive don't count.
digest :: (folder: string) -> string {
    relative := imported_files(folder);
    if !relative.count { compiler_report(tprint("status.jai: no code found in %. Give an absolute path", folder)); return ""; }
    b: String_Builder;
    for path: relative {
        text, ok := read_entire_file(tprint("%/%", folder, path));
        print_to_builder(*b, "%\n", path);
        for split(replace(text, "\r\n", "\n"), "\n") {
            line := trim(it);
            // Not code that a program with its archive in place runs.
            if !line.count || begins_with(line, "//") || (contains(line, "compiler_report(tprint(") && contains(line, "isn't here")) continue;
            print_to_builder(*b, "%\n", it);
        }
    }
    return slice(sha256_hex(cast([] u8) builder_to_string(*b)), 0, 16);
}

Standing :: enum { WORKS; CHANGED; PARTLY; NOTHING_FOUND; UNKNOWN; NOT; }

// A library that uses another one of this repository is no better than that one.
all_problems :: (library: *Library, out: *[..] Problem, seen: *[..] *Library, top := true) {
    if array_find(seen.*, library) return;
    array_add(seen, library);
    for library.problems {
        p := it;
        if !top p.what = sprint("through %: %", library.name, p.what);
        array_add(out, p);
    }
    for library.uses { used := find(it); if used all_problems(used, out, seen, false); }
}

page_text :: () -> string {
    table: String_Builder;
    counts: [6] int;
    for library: libraries {
        problems: [..] Problem;
        seen: [..] *Library;
        all_problems(library, *problems, *seen);
        standing := Standing.NOTHING_FOUND;
        evidence := "Nothing has run there";
        tried := false;
        for r: rounds if r[0] == "round" && r[1] == library.name {   // the last one counts
            tried = true;
            passed, failed := string_to_int(r[6]), string_to_int(r[7]);
            if r[10] == "works"       standing = .WORKS;
            else if r[10] == "partly" standing = .PARTLY;
            else if r[10] == "not"    standing = .NOT;
            else fail("rounds.txt: % is % and has to be works, partly or not", library.name, r[10]);
            if standing == .WORKS && (!passed || failed) fail("rounds.txt: % can't be works with % tests passed and % failed", library.name, passed, failed);
            evidence = sprint("Round %, %. Tests: % passed, % failed, % skipped. %. Archive: %", r[2], r[4], r[6], r[7], r[8], r[12], r[11]);
            now := digest(library.folder);
            if now != r[9] {
                why := "The code has changed since";
                only_comments := false;
                for rounds if it[0] == "since" && it[1] == library.name && it[2] == now {
                    if it[3] != "code" && it[3] != "comments" fail("rounds.txt: % since is % and has to be code or comments", library.name, it[3]);
                    only_comments = it[3] == "comments";
                    why = it[4];
                    since_used[it_index] = true;
                }
                if standing == .WORKS && !only_comments standing = .CHANGED;
                evidence = sprint("%. **%**", evidence, why);
            }
        }
        for problems if it.known {
            if !tried standing = .NOT;
            else if standing == .WORKS || standing == .CHANGED standing = .PARTLY;
        }
        if standing == .NOTHING_FOUND for problems standing = .UNKNOWN;
        counts[cast(int) standing] += 1;

        what, who: String_Builder;
        for problems {
            print_to_builder(*what, "%1%2%3", ifx it_index then "<br>" else "", it.what, ifx it.places > 1 then tprint(" (% places)", it.places) else "");
            print_to_builder(*who, "%1%2", ifx it_index then "<br>" else "", it.who);
        }
        module, ok := read_entire_file(tprint("%/module.jai", library.folder), log_errors = false);
        if ok && contains(module, "\nC :: #import,file \"c/module.jai\";") && !has_public_raw_name(module) {
            print_to_builder(*what, "%handles don't pass to `#import \"%/c\"`", ifx problems.count then "<br>" else "", library.name);
            print_to_builder(*who, "%the import form that round 9 settled ([RAW_MODULES.md](RAW_MODULES.md))", ifx problems.count then "<br>" else "");
        }
        w, o := builder_to_string(*what), builder_to_string(*who);
        print_to_builder(*table, "| % | % | % | % | % |\n", library.name, STANDINGS[cast(int) standing], evidence, ifx w then w else "—", ifx o then o else ifx standing == .NOTHING_FOUND then "a round that tries it" else "—");
    }
    b: String_Builder;
    append(*b, HEAD);
    for STANDINGS print_to_builder(*b, "| % | % | % |\n", it, counts[it_index], MEANINGS[it_index]);
    append(*b, "\n## The libraries\n\n| Library | Standing | What ran there | What stands in the way | Who or what removes it |\n| --- | --- | --- | --- | --- |\n");
    append(*b, builder_to_string(*table));
    return builder_to_string(*b);
}

// `Zstd_C :: #import,file "c/module.jai";` or `Vst3 :: C;`
has_public_raw_name :: (module: string) -> bool {
    for split(module, "\n") {
        if begins_with(it, "C ::") continue;
        if ends_with(it, " :: #import,file \"c/module.jai\";") || ends_with(it, " :: C;") return true;
    }
    return false;
}

show_difference :: (old: string, new: string) {
    a, b := split(replace(old, "\r\n", "\n"), "\n"), split(new, "\n");
    for b if !array_find(a, it) print("  now:  %\n", it);
    for a if !array_find(b, it) print("  page: %\n", it);
}

STANDINGS :: string.["Works", "Worked with other code", "Works in part", "Nothing found", "Unknown", "Doesn't work"];
MEANINGS :: string.[
    "The official compiler type-checked all of it, and ran its tests and examples without a failure. Tests that were skipped are counted on its line",
    "The same, but with code that isn't quite what's here. Its line says what differs",
    "Some of it ran there, and something is missing or failed, or its main use was never tried, or not checked in a way that can be relied on. Its line says what",
    "No rule found a reason why it wouldn't work. **Nobody has tried it there**",
    "Something in it may not work there, and nothing has shown either way",
    "It can't be imported there, or most of it doesn't compile. For a library that nobody has tried, something in it is known not to compile",
];

HEAD :: #string END
# The libraries on the official Jai compiler

Written by `tools/official_status/status.jai`: don't edit it. Change `facts.txt` or `rounds.txt` there, and run `tools/official_status/status.sh -write`.
CI fails when this page isn't what that program would write.

Where the answers come from:

- **What ran there** is from the generated parts of the reports of people who have the official compiler. Every one was on linux-x64. Nothing has run on Windows, macOS or ARM64.
- **What stands in the way** is what those reports show, what `tools/translate` finds in the code that users import, and what people have found besides.
- It's about the code in this repository, not about released packages, which can be older. The exception is sherpa-onnx's package from 2.0.3-6 on.
- **Comparisons with a NaN can come out wrong there.** Alone as a condition, `x == y` is true with one. As a value, `<`, `>` and the like are true, and `x != y` is false. Beside `&&` and `||`, `<`, `>` and the like are true too.
  Beside them, `x != y` is false, and `x == y` is right. `!(x == x)` and `!(x == x && x > 0)` are right alone as a condition and as a value, and `!(x == x)` after `||` too. Entry 49 of [OFFICIAL_JAI_COMPATIBILITY.md](OFFICIAL_JAI_COMPATIBILITY.md) has the table. It's the compiler's, so it's true of any code.
- **Some passed tests couldn't have seen a NaN.** Since round 11 the trial's checks look at a number's bits, and its check of itself passes. What's left is tests that fail only for `if error > limit`, which is false for a NaN on any
  compiler: at least 9, counted on the libraries' lines. Others keep the largest error with `max` or `min`, and nobody has asked how that compiler's take a NaN.
  A library is only said to work if its main job is checked in a way that a NaN can't pass. Its line says how. In rounds 8 to 10, whose lines are older, the checks within a tolerance took a NaN too.
- Not looked at: code that a library builds as text, unless a line says so.

| Standing | Libraries | Means |
| --- | --- | --- |
END
