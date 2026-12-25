// The second step of tests/build_plugin/check.jai, which compiles this program: reads what the compiler printed in the first step, and the
// results that it wrote, and says whether everything passed:
//
//     .build/build_plugin/said <the first step's output> .build/build_plugin/results.txt
//
// Each build's part of the output is between its markers, and shown when one of its checks fails. A line `SAYS <build> <check> <place>
// <text>` of the results asks that the build said the text. That's decided by what the compiler's messages hold, not by their place
// between the markers, which the official compiler may print out of order: each refusal names the author's script, in the check's folder. It exits with 0 only if the first step got to its end, every check passed, every build is in the output, and each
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
    builds := -1;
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
    log_lines := split(log, "\n");
    for line: log_lines {
        line := trim_right(line, "\r");
        if begins_with(line, BEGINS) {
            number, ok := marker(line, BEGINS);
            if !ok continue;
            if number < 1 || number > builds || parts[number].begun { print("FAIL the output has another start of build %\n", number); wrong += 1; in_part = 0; continue; }
            parts[number].begun = true;
            in_part = number;
            continue;
        }
        if begins_with(line, ENDS) {
            number, ok := marker(line, ENDS);
            if !ok continue;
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
            // By what the compiler's messages hold, not by where they are: the official compiler may not keep what's printed and its messages
            // in order. A refusal names the author's script, as <check>/a/b/c/build.jai:<line>, and this check's builds that must say the same
            // text need as many of those lines as there are of them.
            script := tprint("/%/a/b/c/build.jai:", fields[1]);
            wanted := 0;
            for other: lines if begins_with(other, "SAYS ") {
                f := split(slice(other, 5, other.count - 5), " ");
                if f.count >= 4 && f[1] == fields[1] && slice(other, 5 + f[0].count + f[1].count + f[2].count + 3, other.count - (5 + f[0].count + f[1].count + f[2].count + 3)) == text wanted += 1;
            }
            found := 0;
            for line: log_lines if contains(with_slashes(line), script) && contains(line, text) found += 1;
            if found >= wanted { right += 1; continue; }
            print("FAIL %: build % didn't say \"%\" (%): % of the check's refusals say it, and % must\n", fields[1], number, text, fields[2], found, wanted);
            show(texts[number]);
            wrong += 1;
        }
    }
    print("DONE said: % passed, % failed, % builds\n", right, wrong, builds);
    if wrong exit(1);
}

// The number in a marker line.
marker :: (line: string, start: string) -> int, bool {
    rest := slice(line, start.count, line.count - start.count);
    number, ok := parse_int(*rest);
    return number, ok;
}

show :: (text: string) {
    print("    what it said:\n");
    for split(text, "\n") if it.count print("    | %\n", it);
}

with_slashes :: (text: string) -> string {
    copy := copy_string(text,, temp);
    for 0..copy.count-1 if copy[it] == #char "\\" copy[it] = #char "/";
    return copy;
}
