#!/usr/bin/env -S jaic -interp
// log_grep: the five most frequent error codes in a log, as a pipeline. With no argument it uses a sample log.
//
// The bash it replaces:
//     grep -E 'ERROR [A-Z]+[0-9]+' app.log | awk '{print $4}' | sort | uniq -c | sort -rn | head -5
//
// Here the stages are Jai, running on threads joined by pipes, so it works the same on Windows; with a large log it
// streams rather than loading it whole. On Linux and macOS it also runs the same pipeline with the system's own
// tools and checks that both agree.
#import "Basic";
#import "String";
#import,dir "..";

main :: () {
    script_start();
    args := get_command_line_arguments();
    log: Shell_Redirect;
    if args.count > 1 log = from_file(args[1]);
    else {
        builder: String_Builder;
        codes := string.["E17", "E42", "E42", "E7", "E42", "E99", "E17", "E3", "E42", "E17", "E7"];
        for i: 0..19999 {
            if i % 3 == 0 print_to_builder(*builder, "2026-12-06 10:%:% ERROR % disk trouble\n", (i / 60) % 60, i % 60, codes[i % codes.count]);
            else print_to_builder(*builder, "2026-12-06 10:%:% INFO request %\n", (i / 60) % 60, i % 60, i);
        }
        log = from_text(builder_to_string(*builder));
    }
    pick_code :: (line: string) -> string { return field(line, 4); }
    is_error :: (line: string) -> bool { return field(line, 3) == "ERROR"; }

    p := filter_lines(is_error) | map_lines(pick_code) | sort() | uniq(count = true) | sort(numeric = true, reverse = true) | head(5);
    p.stdin = log;
    top, error := output(p);
    if error die(error);
    print("%\n", top);

    #if OS != .WINDOWS {
        if which("grep") && which("awk") {
            theirs_p := cmd("grep", "-E", "ERROR [A-Z]+[0-9]+") | cmd("awk", "{print $4}") | cmd("sort") | cmd("uniq", "-c") | cmd("sort", "-rn") | cmd("head", "-5");
            theirs_p.stdin = log;
            theirs, error2 := output(theirs_p);
            if error2 die(error2);
            // uniq -c pads its counts; compare the fields.
            same := true;
            a := split_lines(top);
            b := split_lines(theirs);
            if a.count != b.count same = false;
            else for a if field(it, 1) != field(b[it_index], 1) || field(it, 2) != field(b[it_index], 2) same = false;
            print("%\n", ifx same then "the system's grep | awk | sort | uniq agrees" else "the system's tools disagree!");
            if !same exit(1);
        }
    }
}
