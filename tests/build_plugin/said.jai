// The second step of tests/build_plugin/check.jai, which compiles this program: reads what the compiler printed in the first step, and the
// results that it wrote, and says whether everything passed:
//
//     .build/build_plugin/said <the first step's output> .build/build_plugin/results.txt
//
// Each build's part of the output is between its markers, and a line `SAYS <build> <check> <place> <text>` of the results asks that the
// part holds the text. It exits with 0 only if the first step got to its end, every check passed, every build is in the output, and each
// said what it had to.
#import "Basic";
#import "File";
#import "String";

BEGINS :: "[build_plugin] build ";      // as in check.jai
ENDS   :: "[build_plugin] end of build ";

Part :: struct { text: String_Builder; begun: bool; ended: bool; }

main :: () {
    words := get_command_line_arguments();
    if words.count != 3 { print("usage: said <the output of check.jai> <its results.txt>\n"); exit(2); }
    log, log_ok := read_entire_file(words[1]);
    results, results_ok := read_entire_file(words[2]);
    if !log_ok     { print("FAIL can't read %\n", words[1]); exit(1); }
    if !results_ok { print("FAIL can't read %\n", words[2]); exit(1); }

    lines := split(results, "\n");
    while lines.count && lines[lines.count-1] == "" lines.count -= 1;
    wrong, right := 0, 0;
    token := "";
    builds := -1;
    if lines.count && begins_with(lines[0], "RUN ") token = slice(lines[0], 4, lines[0].count - 4);
    if !token { print("FAIL the results don't start with the run's token\n"); wrong += 1; }
    if !lines.count || lines[lines.count-1] != "DONE" { print("FAIL the first step didn't get to its end\n"); wrong += 1; }
    for lines if begins_with(it, "BUILDS ") {
        rest := slice(it, 7, it.count - 7);
        number, ok := parse_int(*rest);
        if ok builds = number;
    }
    if builds < 0 { print("FAIL the results don't say how many builds there were\n"); wrong += 1; builds = 0; }

    // The parts of the output, by number.
    parts := NewArray(builds + 1, Part);
    in_part := 0;
    for line: split(log, "\n") {
        line := trim_right(line, "\r");
        if begins_with(line, BEGINS) {
            number, of_this_run := marker(line, BEGINS, token);
            if !of_this_run continue;
            if number < 1 || number > builds || parts[number].begun { print("FAIL the output has another start of build %\n", number); wrong += 1; in_part = 0; continue; }
            parts[number].begun = true;
            in_part = number;
            continue;
        }
        if begins_with(line, ENDS) {
            number, of_this_run := marker(line, ENDS, token);
            if !of_this_run continue;
            if number != in_part { print("FAIL build % ends where it didn't begin\n", number); wrong += 1; }
            else parts[number].ended = true;
            in_part = 0;
            continue;
        }
        if in_part { append(*parts[in_part].text, line); append(*parts[in_part].text, "\n"); }
    }
    texts := NewArray(builds + 1, string);
    for 1..builds {
        texts[it] = builder_to_string(*parts[it].text);
        if !parts[it].begun || !parts[it].ended { print("FAIL build % isn't whole in the output: is it of the same run as the results?\n", it); wrong += 1; }
    }

    for lines {
        if begins_with(it, "PASS ") { right += 1; continue; }
        if begins_with(it, "SKIP ") { print("%\n", it); continue; }
        if begins_with(it, "FAIL ") {
            wrong += 1;
            print("%\n", it);
            // `[build <n>]` at its end: what that build said.
            at := -1;
            for < i: it.count - 7..0 if slice(it, i, 7) == "[build " { at = i; break; }
            if at >= 0 && ends_with(it, "]") {
                rest := slice(it, at + 7, it.count - at - 8);
                number, ok := parse_int(*rest);
                if ok && number >= 1 && number <= builds show(texts[number]);
            }
            continue;
        }
        if begins_with(it, "SAYS ") {
            // SAYS <build> <check> <place> <text>
            fields := split(slice(it, 5, it.count - 5), " ");
            if fields.count < 4 { print("FAIL can't read \"%\"\n", it); wrong += 1; continue; }
            rest := fields[0];
            number, ok := parse_int(*rest);
            offset := 5 + fields[0].count + fields[1].count + fields[2].count + 3;
            text := slice(it, offset, it.count - offset);
            if !ok || number < 1 || number > builds { print("FAIL %: there's no build %\n", fields[1], fields[0]); wrong += 1; continue; }
            if contains(texts[number], text) { right += 1; continue; }
            print("FAIL %: build % didn't say \"%\" (%)\n", fields[1], number, text, fields[2]);
            show(texts[number]);
            wrong += 1;
        }
    }
    print("DONE said: % passed, % failed, % builds\n", right, wrong, builds);
    if wrong exit(1);
}

// The number in a marker line, and whether it's this run's.
marker :: (line: string, start: string, token: string) -> int, bool {
    rest := slice(line, start.count, line.count - start.count);
    number, ok := parse_int(*rest);
    if !ok return 0, false;
    rest = trim_left(rest, " ");
    return number, begins_with(rest, tprint("% ", token)) || begins_with(rest, tprint("%:", token));
}

show :: (text: string) {
    print("    what it said:\n");
    for split(text, "\n") if it.count print("    | %\n", it);
}
