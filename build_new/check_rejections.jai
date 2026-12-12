// Reads what `rejections` printed, and says whether each program was rejected, or warned about, for the reason that its first line gives. rejections.jai
// says how it's used, and build_new.jai makes it:
//
//     check_rejections <the output of `rejections`> <its results file>
//
// It exits with 0 only if that run got to its end, nothing in it failed, and every reason was the right one.
#import "Basic";
#import "File";
#import "File_Utilities";
#load "text.jai";
#load "program_header.jai";

main :: () {
    words := get_command_line_arguments();
    if words.count != 3 { print("usage: check_rejections <output of `rejections`> <its results file>\n"); exit(2); }
    here := with_plain_slashes(#filepath);
    while here.count && here[here.count-1] == #char "/" here.count -= 1;
    repository := copy_string(folder_of(here));

    log, log_ok := read_entire_file(words[1]);
    results, results_ok := read_entire_file(words[2]);
    if !log_ok     { print("FAIL can't read %\n", words[1]); exit(1); }
    if !results_ok { print("FAIL can't read %\n", words[2]); exit(1); }
    if words[1] == words[2] { print("FAIL the output and the results file are the same file\n"); exit(1); }

    parts := parts_of_log(log);
    wrong, right: int;
    lines := lines_of(results);
    if !lines.count || !begins(lines[lines.count-1], "DONE rejections ") {
        print("FAIL that run didn't get to its end: %\n", ifx lines.count then lines[lines.count-1] else "its results file is empty");
        wrong += 1;
    }
    // Each program in the results needs its part of the log, and the other way round.
    for lines {
        name := "";
        if begins(it, "REJECTED ") name = from(it, 9);
        else if begins(it, "PASS ") && ends(it, ".jai") name = from(it, 5);
        else if begins(it, "FAIL ") { print("%\n", it); wrong += 1; continue; }
        else continue;
        problem := check_reason(repository, name, parts);
        if problem.count { print("FAIL %: %\n", name, problem); wrong += 1; }
        else             { print("PASS %\n", name); right += 1; }
    }
    for parts {
        told := false;
        for line: lines if line == tprint("REJECTED %", it.name) || line == tprint("PASS %", it.name) || begins(line, tprint("FAIL %: ", it.name)) told = true;
        if !told { print("FAIL %: it's in the output, and not in the results: are they from one run?\n", it.name); wrong += 1; }
    }
    print("DONE check_rejections: % right, % wrong\n", right, wrong);
    if wrong exit(1);
}

Part :: struct { name: string; text: string; ended: bool; }

parts_of_log :: (log: string) -> [..] Part {
    parts: [..] Part;
    lines := lines_of(log);
    b: String_Builder;
    inside := false;
    for lines {
        if begins(it, REJECTION_BEGINS) {
            p: Part;
            p.name = trimmed(from(it, REJECTION_BEGINS.count));
            array_add(*parts, p);
            inside = true;
            continue;
        }
        if begins(it, REJECTION_ENDS) && inside {
            p := *parts[parts.count-1];
            p.ended = p.name == trimmed(from(it, REJECTION_ENDS.count));
            p.text = builder_to_string(*b);
            inside = false;
            continue;
        }
        if inside print_to_builder(*b, "%\n", without_colors(it));
    }
    return parts;
}

check_reason :: (repository: string, name: string, parts: [] Part) -> problem: string {
    h := header_of(tprint("%/%", repository, name));
    if h.problem.count return h.problem;
    want := ifx h.must_not_compile then h.says else h.warns;
    if !want.count return "its first line doesn't say what the compiler must say";
    found: *Part;
    for * parts if it.name == name {
        if found return "it's in the output twice";
        found = it;
    }
    if !found       return "it isn't in the output";
    if !found.ended return "its part of the output doesn't end: the rest was lost";
    if !holds(found.text, want) return tprint("the compiler should say \"%1\", and said:\n%2", want, found.text);
    return "";
}

// The compiler may color what it says.
without_colors :: (line: string) -> string {
    b: String_Builder;
    i := 0;
    while i < line.count {
        if line[i] == 27 && i + 1 < line.count && line[i+1] == #char "[" {
            i += 2;
            while i < line.count && line[i] != #char "m" i += 1;
            i += 1;
            continue;
        }
        append(*b, line[i]);
        i += 1;
    }
    return builder_to_string(*b);
}
