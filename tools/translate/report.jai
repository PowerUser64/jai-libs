// The report: what's left, per library, in lines of fields separated by tabs, for a release script to read.
//
//     asked   <who>                               `compiler`, or `nobody` with -text_only
//     left_out <what>                             what wasn't looked at, a line each. Read these before trusting a `nothing_found`
//     library <name> <own> <with_uses>
//         own: what was found in the code that users import. `known_not_to_work`, `unknown`, `not_translated_yet` or `nothing_found`; with -text_only,
//         `nothing_found_in_text`. `not_translated_yet` only comes without -write and -output: there are `pending` lines, and nothing worse.
//         with_uses: the same, counting the libraries of this repository it imports there too.
//     uses    <name> <other library>              one that the code users import imports
//     left    <name> <where> <certainty> <rule> <path>:<line> <message>
//         rule: `not_read` for a file that can't be read, or not as Jai, and `not_compiled` for a `failed` program. Too little is known about them, so a library with one is
//         `unknown`.
//         where: `module` for the code that users import, or `tests`, `tools` or `examples`. certainty: `known` or `unknown`.
//     pending <name> <where> <rule> <path>:<line> <message>       what would be translated. Only without -write and -output
//     values  <name> <where> <rule> <path>:<line> <message>        both compilers take it, and give another result for some values, such as a NaN. It doesn't change what `library` says:
//         whether such a value can come there is for a person to say
//     failed  <program>                           wasn't compiled, or didn't compile, so the compiler said less about it
//
// `nothing_found` means no rule found a reason why a library wouldn't work. A rule exists only for a difference somebody has seen, so it doesn't mean the library
// works: only a run on the official compiler shows that. A library may be released as compatible only if its <with_uses> is `nothing_found`, with the compiler
// asked, and the official compiler has then run its tests. What belongs to no library is under the name `-`.

Report :: struct {
    libraries: [..] *Library;
    failed: [..] string;
    text_only: bool;
    only_shown: bool;   // the edits weren't written anywhere
}

// What no rule looks at, on any run.
NEVER_LOOKED_AT :: string.[
    "whether a NaN can come to a comparison, or a value that Math's procedures get wrong there: the `values` lines are the places where it would matter",
    "linking: what an archive needs from the C compiler's runtime library (round 9, blake3 and box2d)",
    "what stopped the compiler at an ifx between two pieces of C data in sodium's tests (round 9). Small programs like it work (round 12), so the cause isn't known",
    "names that a module of ours and a standard one of theirs both have, other than Complex (round 9, dsp)",
    "whether types agree by the official compiler's rules, beyond the forms that the rules name",
    "code in strings, which some tools and macros write",
];

// What the rules that need types do without the compiler. Each still reports the places it can't decide, as unknown, except where it says otherwise.
NOT_DECIDED_BY_TEXT :: string.[
    "RETURN_FORWARD: a return from a procedure with defaults for its results",
    "NEW_INITIALIZED: whose New or NewArray is called",
    "IFX_LITERALS: the type of an ifx between integer constants, and which names in lower case are constants (those aren't reported at all)",
    "TYPE_CAST: what is cast to Type",
    "FORMAT_ARGUMENTS: whose tprint or print is called",
    "LIBRARY_NAME: which systems load a file",
    "CAST_REACH, FORCED_FLOAT, FLOAT32_CONSTANT, FLOAT_IFX, MATH_PROCEDURE, INTEGER_CONSTANT, UNION_LITERAL, MIXED_ARGUMENTS and OTHER_POINTER: the types (those aren't reported at all)",
    "CONSTANT_VALUE: what is a procedure type",
    "INTEGER_TO_FLOAT: where an integer is given and a float wanted (those aren't reported at all)",
    "LONG_NUMBER: what is a float32 (those aren't reported at all)",
    "NAN_COMPARISON: whether x in x != x is a float",
    "ARRAY_LITERAL: what a .{} is for (those aren't reported at all)",
    "REPLACEMENT: whose procedure is called",
];

Library :: struct {
    name: string;
    uses: [..] string;
    left: [..] Left;
    pending: [..] Left;   // edits that weren't written. `known` means nothing here
    values: [..] Left;    // what differs for some values. `known` means nothing here
}

Left :: struct {
    place: string;
    known: bool;
    rule: string;   // or `not_read`, for a whole file
    at: string;
    message: string;
}

note_file :: (report: *Report, path: string, text: string, t: Translate.Translation) {
    name, rest := library_of(path);
    library := find_library(report, name);
    if !library {
        library = New(Library);
        library.name = name;
        array_add(*report.libraries, library);
    }
    place := place_of(rest);
    if !t.ok array_add(*library.left, .{copy_string(place), false, "not_read", copy_string(rest), t.error});
    for t.problems if it.kind == .SOME_VALUES array_add(*library.values, .{copy_string(place), true, sprint("%", it.rule), sprint("%:%", rest, it.line), it.message});
    else array_add(*library.left, .{copy_string(place), Translate.is_known(it.kind), sprint("%", it.rule), sprint("%:%", rest, it.line), it.message});
    if report.only_shown for t.changes array_add(*library.pending, .{copy_string(place), true, sprint("%", it.rule), sprint("%:%", rest, it.line), it.message});
    if place == "module" for Translate.imported_modules(text) {
        found, first := split_from_left(it, "/");
        module := ifx found then first else it;
        if module != name array_add_if_unique(*library.uses, module);
    }
}

// "module" for the code that users import.
place_of :: (rest: string) -> string {
    for split(rest, "/",, temp) {
        if it == "tests" || it == "benches" return "tests";
        if it == "tools"    return "tools";
        if it == "examples" return "examples";
    }
    return "module";
}

// `failed` is the program's path, and for which system or why after a blank. What a rule needs the compiler for wasn't looked at in it, so its library isn't known to be fine.
note_failed :: (report: *Report, failed: string) {
    array_add(*report.failed, failed);
    end := find_index_from_left(failed, ".jai");
    if end < 0 return;
    path, why := slice(failed, 0, end + 4), slice(failed, end + 5, failed.count - end - 5);
    name, rest := library_of(path);
    library := find_library(report, name);
    if library array_add(*library.left, .{copy_string(place_of(rest)), false, "not_compiled", copy_string(rest), sprint("the compiler couldn't be asked about this program (%)", why)});
}

// `.../bindings/zstd/tests/api.jai` is `tests/api.jai` in zstd. `-` is for what isn't in a library.
library_of :: (path: string) -> name: string, rest: string {
    within := path_in_repository(path);
    if within {
        parts := split(within, "/",, temp);
        if parts.count < 3 || !is_library_folder(parts[0]) return "-", copy_string(within);
        return copy_string(parts[1]), join(..array_view(parts, 2), "/");
    }
    // A library by itself, outside any repository.
    parts := split(path, "/",, temp);
    for < i: 0..parts.count-3 if is_library_folder(parts[i]) return copy_string(parts[i + 1]), join(..array_view(parts, i + 2), "/");
    return "-", copy_string(path);
}

is_library_folder :: (name: string) -> bool { return name == "bindings" || name == "libs" || name == "ports"; }

find_library :: (report: *Report, name: string) -> *Library {
    for report.libraries if it.name == name return it;
    return null;
}

Verdict :: enum u8 { nothing_found; not_translated_yet; unknown; known_not_to_work; }

own_verdict :: (library: *Library) -> Verdict {
    verdict := Verdict.nothing_found;
    for library.pending if it.place == "module" verdict = .not_translated_yet;
    for library.left if it.place == "module" verdict = max(verdict, ifx it.known then Verdict.known_not_to_work else .unknown);
    return verdict;
}

verdict_with_uses :: (report: *Report, library: *Library, seen: *[..] *Library) -> Verdict {
    for seen.* if it == library return .nothing_found;
    array_add(seen, library);
    verdict := own_verdict(library);
    for library.uses {
        used := find_library(report, it);
        if used verdict = max(verdict, verdict_with_uses(report, used, seen));
        else if is_in_repository(it) verdict = max(verdict, .unknown);   // not among what was looked at
    }
    return verdict;
}

is_in_repository :: (name: string) -> bool {
    for string.["bindings", "libs", "ports"] if is_directory(tprint("%/%/%", repository_root(), it, name)) return true;
    return false;
}

verdict_text :: (report: *Report, verdict: Verdict) -> string {
    if verdict == .nothing_found && report.text_only return "nothing_found_in_text";
    return tprint("%", verdict);
}

report_text :: (report: *Report) -> string {
    b: String_Builder;
    print_to_builder(*b, "asked\t%\n", ifx report.text_only then "nobody" else "compiler");
    if report.text_only for NOT_DECIDED_BY_TEXT print_to_builder(*b, "left_out\t%\n", it);
    for NEVER_LOOKED_AT print_to_builder(*b, "left_out\t%\n", it);
    for library: report.libraries {
        if library.name == "-" continue;
        seen: [..] *Library;
        print_to_builder(*b, "library\t%\t%\t%\n", library.name, verdict_text(report, own_verdict(library)), verdict_text(report, verdict_with_uses(report, library, *seen)));
    }
    for library: report.libraries for library.uses if is_in_repository(it) print_to_builder(*b, "uses\t%\t%\n", library.name, it);
    for library: report.libraries for library.left {
        print_to_builder(*b, "left\t%\t%\t%\t%\t%\t%\n", library.name, it.place, ifx it.known then "known" else "unknown", it.rule, it.at, it.message);
    }
    for library: report.libraries for library.pending print_to_builder(*b, "pending\t%\t%\t%\t%\t%\n", library.name, it.place, it.rule, it.at, it.message);
    for library: report.libraries for library.values print_to_builder(*b, "values\t%\t%\t%\t%\t%\n", library.name, it.place, it.rule, it.at, it.message);
    for report.failed print_to_builder(*b, "failed\t%\n", it);
    return builder_to_string(*b);
}
