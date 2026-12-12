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
    kind := ifx h.must_not_compile then "rror" else "arning";
    // The text can be a whole line of the compiler's, as in `bad.jai:4:6: error[mismatch]: ...`. Then the error has to be at that place too. Or it begins with the code, as in `error[mismatch]: ...`, and the
    // place doesn't matter.
    wanted, _, has_place := message_of(want, kind);
    if !has_place wanted, _, has_place = message_of(tprint("%:", want), kind);   // up to the code, with no message
    for messages_in(found.text, kind) {
        if !has_place && holds(it.text, want) return "";
        if has_place && (!wanted.place.count || is_at(it.place, wanted.place)) && it.what == wanted.what && holds(it.text, wanted.text) return "";
    }
    return tprint("the compiler should say \"%1\", and said:\n%2", want, found.text);
}

Message :: struct {
    place: string;   // "tests/bad.jai:3:10". "" for an error that has none
    what: string;    // "error[unknown-identifier]"
    text: string;
}

// `place` can have folders in front.
is_at :: (place: string, wanted: string) -> bool { return place == wanted || ends(place, tprint("/%", wanted)); }

// What the compiler says in each of its errors, or of its warnings, with the notes that belong to it: for a call that no overload takes, they say why. Nothing else that's in the output counts: not where the
// error is, the source line that's shown, a hint, or what compile-time code printed. But for an error in text that was inserted, the line that's shown isn't in any file, and is the library's to choose. `kind` is "rror" or "arning", as they're written in two ways:
//
//     Jacket      tests/bad.jai:3:10: error[unknown-identifier]: unknown identifier `x`
//     official    /home/me/tests/bad.jai:3,10: Error: Undeclared identifier 'x'.
//
// A message can go on for more lines. Both compilers show the source with blanks in front, so the first line with one ends it, as do an empty line, the next message, and Jacket's hints.
messages_in :: (text: string, kind: string) -> [..] Message {
    found: [..] Message;
    inside := false;     // in a message's own lines
    belongs := false;    // after one that's wanted, up to the next that isn't a note
    for lines_of(text) {
        message, is_wanted, is_message := message_of(it, kind);
        if belongs && is_message && (message.what == "note" || message.what == "Info") {
            last := *found[found.count-1];
            last.text = copy_string(tprint("%\n%", last.text, message.text));
            inside = true;
            continue;
        }
        goes_on := inside && !is_message && it.count && !is_blank(it[0]) && !begins(it, "note:") && !begins(it, "help:");
        if goes_on { last := *found[found.count-1]; last.text = copy_string(tprint("%\n%", last.text, it)); continue; }
        if belongs && !is_message && it.count && is_blank(it[0]) && begins(found[found.count-1].place, INSERTED) {
            last := *found[found.count-1];
            last.text = copy_string(tprint("%\n%", last.text, it));
        }
        inside = is_wanted;
        if is_message belongs = is_wanted;
        if inside array_add(*found, message);
    }
    return found;
}

INSERTED :: "<#insert at ";   // how Jacket's place begins for an error in inserted text

// `is_message` for the first line of any error, warning or note that has a place, and of an error without one.
message_of :: (line: string, kind: string) -> message: Message, is_wanted: bool, is_message: bool {
    m: Message;
    for word: string.["error", "Error", "warning", "Warning", "note", "Info"] {
        at := 0;
        if !begins(line, word) {
            at = find(line, tprint(": %", word));
            if at < 0 || !ends_with_a_place(cut(line, 0, at)) continue;
            at += 2;
        } else if word == "note" continue;
        rest := from(line, at + word.count);
        if begins(rest, "[") {
            close := find_byte(rest, #char "]");
            if close < 0 continue;
            rest = from(rest, close + 1);
        }
        if !begins(rest, ":") continue;
        if at m.place = cut(line, 0, at - 2);
        m.what = cut(line, at, line.count - at - rest.count);
        m.text = trimmed(from(rest, 1));
        return m, ends(word, kind), true;
    }
    return m, false, false;
}

// "a.jai:3:10" and "a.jai:3,10", as a file's name can hold anything else.
ends_with_a_place :: (s: string) -> bool {
    digits :: (s: string) -> int { i := s.count; while i > 0 && s[i-1] >= #char "0" && s[i-1] <= #char "9" i -= 1; return i; }
    column := digits(s);
    if column == s.count || !column || (s[column-1] != #char ":" && s[column-1] != #char ",") return false;
    rest := cut(s, 0, column - 1);
    line := digits(rest);
    return line < rest.count && line > 1 && rest[line-1] == #char ":";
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
