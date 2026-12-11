// The report: what's left, per library, in lines of fields separated by tabs, for a release script to read.
//
//     asked   <who>                               `compiler`, or `nobody` with -text_only
//     left_out <what>                             what wasn't looked at, a line each. Read these before trusting a `nothing_found`
//     library <name> <own> <with_uses>
//         own: what was found in the code that users import. `known_not_to_work`, `unknown` or `nothing_found`; with -text_only, `nothing_found_in_text`.
//         with_uses: the same, counting the libraries of this repository it imports there too.
//     uses    <name> <other library>              one that the code users import imports
//     left    <name> <where> <certainty> <rule> <path>:<line> <message>
//         where: `module` for the code that users import, or `tests`, `tools` or `examples`. certainty: `known` or `unknown`.
//     failed  <program>                           wasn't compiled, or didn't compile, so the compiler said less about it
//
// `nothing_found` means no rule found a reason why a library wouldn't work. A rule exists only for a difference somebody has seen, so it doesn't mean the library
// works: only a run on the official compiler shows that. A library may be released as compatible only if its <with_uses> is `nothing_found`, with the compiler
// asked, and the official compiler has then run its tests. What belongs to no library is under the name `-`.

Report :: struct {
    libraries: [..] *Library;
    failed: [..] string;
    text_only: bool;
}

// What no rule looks at, on any run.
NEVER_LOOKED_AT :: string.[
    "whether types agree by the official compiler's rules, beyond the forms that the rules name",
    "code in strings, which some tools and macros write",
];

// What the rules that need types do without the compiler. Each still reports the places it can't decide, as unknown.
NOT_DECIDED_BY_TEXT :: string.[
    "RETURN_FORWARD: a return from a procedure with defaults for its results",
    "NEW_INITIALIZED: whose New or NewArray is called",
    "IFX_LITERALS: the type of an ifx between integer literals",
    "TYPE_CAST: what is cast to Type",
    "FORMAT_ARGUMENTS: whose tprint or print is called",
    "LIBRARY_NAME: which systems load a file",
    "REPLACEMENT: whose procedure is called",
];

Library :: struct {
    name: string;
    uses: [..] string;
    left: [..] Left;
}

Left :: struct {
    place: string;
    known: bool;
    rule: Translate.Rule;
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
    place := "module";
    for split(rest, "/",, temp) {
        if it == "tests" || it == "benches" place = "tests";
        else if it == "tools" || it == "examples" place = it;
        else continue;
        break;
    }
    if !t.ok array_add(*library.left, .{copy_string(place), false, .JACKET_ONLY, copy_string(rest), "not read as Jai"});
    for t.problems array_add(*library.left, .{copy_string(place), Translate.is_known(it.kind), it.rule, sprint("%:%", rest, it.line), it.message});
    if place == "module" for Translate.imported_modules(text) {
        found, first := split_from_left(it, "/");
        module := ifx found then first else it;
        if module != name array_add_if_unique(*library.uses, module);
    }
}

// `.../bindings/zstd/tests/api.jai` is `tests/api.jai` in zstd. `-` is for what isn't in a library.
library_of :: (path: string) -> name: string, rest: string {
    parts := split(path, "/",, temp);
    for < i: 0..parts.count-3 {
        if parts[i] != "bindings" && parts[i] != "libs" && parts[i] != "ports" continue;
        return copy_string(parts[i + 1]), join(..array_view(parts, i + 2), "/");
    }
    root := repository_root();
    return "-", ifx begins_with(path, root) then slice(path, root.count + 1, path.count - root.count - 1) else path;
}

find_library :: (report: *Report, name: string) -> *Library {
    for report.libraries if it.name == name return it;
    return null;
}

Verdict :: enum u8 { nothing_found; unknown; known_not_to_work; }

own_verdict :: (library: *Library) -> Verdict {
    verdict := Verdict.nothing_found;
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
    for report.failed print_to_builder(*b, "failed\t%\n", it);
    return builder_to_string(*b);
}
