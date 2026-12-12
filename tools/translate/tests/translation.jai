// Each file in fixtures/ is a text and what it should become, and marks what can't be translated with `// problem: <kind> <rule>` on its line.
// Those with `_by_text` in their name are translated from the text alone. The others are compiled, before and after, for every target, so the
// facts are real and the results are known to compile on Jacket and, where they say so in an #assert, to do the same.
//
// The compiler can only be asked in #run, so that's where everything happens. The tests look at what came of it.
#import "Basic";
#import "String";
#import "File";
#import "File_Utilities";
#import "Extensions/Testing";

FIXTURES :: string.["assert", "returns", "returns_by_text", "returns_defer", "returns_defer_by_text", "returns_operator", "align", "scopes", "new", "new_of_its_own", "libraries", "ifx", "ifx_limits", "invoker", "formats", "circular", "nan", "numbers", "forms", "values", "members", "layout", "layout_names", "layout_again", "layout_types", "problems_by_text", "mentions_by_text"];

// Empty: as it should be.
OUTCOMES :: #run,stallable run_fixtures();

every_fixture_becomes_what_it_should :: (t: *Test) {
    expect_equal(OUTCOMES.count, FIXTURES.count * 5);
    for OUTCOMES expect(it.count == 0, it);
} @test

// Five outcomes for each fixture.
run_fixtures :: () -> [FIXTURES.count * 5] string {
    outcomes: [FIXTURES.count * 5] string;
    folder := tprint("%../.build/fixtures", #filepath);
    make_directory_if_it_does_not_exist(folder, recursive = true);
    for name, n: FIXTURES {
        text, ok := read_entire_file(tprint("%fixtures/%.txt", #filepath, name));
        assert(ok, "no fixture %", name);
        found, before, after := split_from_left(text, "---- after ----\n");
        assert(found, "% has no result", name);
        outcome := array_view(outcomes, n * 5, 5);

        // Compiling is most of what this costs, in time and memory (each workspace keeps its memory until the end), so nothing is compiled twice.
        facts: Translate.Facts;
        options: Translate.Options;
        path := tprint("%/%_before.jai", folder, name);
        if !contains(name, "_by_text") options.facts = ask(*facts, path, before);

        // The same with the line ends of Windows, which move nothing to another line or column, so the facts are the same.
        variants := string.[before, replace(before, "\n", "\r\n")];
        for variant, v: variants {
            result := Translate.translate_text(variant, path, options);
            wanted := ifx v then replace(after, "\n", "\r\n") else after;
            if !result.ok outcome[v] = sprint("%: %", name, result.error);
            else if result.text != wanted outcome[v] = difference(name, result.text, wanted);
            if facts.failed outcome[v] = sprint("% doesn't compile", facts.failed[0]);
            if v continue;
            outcome[2] = problems_differ(name, variant, result.problems);
            if (result.changes.count == 0) != (before == after) outcome[2] = sprint("%: % changes listed", name, result.changes.count);

            // Once more: nothing is left to change, and the result compiles.
            again_facts: Translate.Facts;
            again: Translate.Options;
            again_path := tprint("%/%_after.jai", folder, name);
            if options.facts again.facts = ask(*again_facts, again_path, result.text);
            second := Translate.translate_text(result.text, again_path, again);
            if second.edits || second.text.data != result.text.data outcome[3] = difference(tprint("% again", name), second.text, result.text);
            if again_facts.failed outcome[3] = sprint("% doesn't compile", again_facts.failed[0]);
            outcome[4] = problems_differ(tprint("% again", name), result.text, second.problems);
        }
    }
    return outcomes;
}

ask :: (facts: *Translate.Facts, path: string, text: string) -> *Translate.Facts {
    write_entire_file(path, text);
    program: Translate.Program;
    array_add(*program.files, path);
    // Where nothing depends on the system, one is enough to compile. The facts are then the others' too.
    if contains(text, "OS ") Translate.gather_facts(facts, .[program], Translate.DEFAULT_TARGETS, .[]);
    else {
        Translate.gather_facts(facts, .[program], .[.{OS, CPU}], .[]);
        for facts.files if it.known it.known = Translate.OS_WINDOWS | Translate.OS_LINUX | Translate.OS_MACOS;
        for facts.files it.systems = it.known;
    }
    return facts;
}

// The problems found against the comments, line by line.
problems_differ :: (name: string, text: string, problems: [] Translate.Problem) -> string {
    b: String_Builder;
    for line: split(text, "\n") {
        at := find_index_from_left(line, "// problem: ");
        number := it_index + 1;
        above := find_index_from_left(line, "// problem above: ");
        if above >= 0 { at = above + 6; number -= 1; }
        wanted := ifx at >= 0 then trim(slice(line, at + 12, line.count - at - 12)) else "";
        if above >= 0 number = it_index;
        found := "";
        // What differs for some values is for values.txt: nearly every comparison of floats is one.
        for problems if it.line == number && (it.kind != .SOME_VALUES || begins_with(name, "values")) found = tprint("%1%2% %", found, ifx found then " and " else "", it.kind, it.rule);
        if above < 0 && it_index + 1 < split(text, "\n").count && contains(split(text, "\n")[it_index + 1], "// problem above: ") continue;
        if found != wanted print_to_builder(*b, "% line %: wanted \"%\", found \"%\"\n", name, number, wanted, found);
    }
    return builder_to_string(*b);
}

difference :: (name: string, got: string, wanted: string) -> string {
    g, w := split(got, "\n"), split(wanted, "\n");
    for 0..min(g.count, w.count)-1 if g[it] != w[it] return sprint("% line %:\n  got    %\n  wanted %", name, it + 1, g[it], w[it]);
    return sprint("%: % lines for %", name, g.count, w.count);
}
