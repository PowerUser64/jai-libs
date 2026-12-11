#!/usr/bin/env -S jaic -interp
// own_commands: what this library leaves out is a few lines of your own. An `rm` that runs the system's, with the check you
// want, and a stage for a pipeline. It removes nothing: `dry_run` stays on, and it only prints what it would have run.
#import "Basic";
#import "String";
#import,dir "..";

dry_run := true;

// rm -r, only under build/. Windows has no rm: there it would be system_shell("rmdir /s /q ...") or File_Utilities.
my_rm :: (path: string) -> error: string {
    if !begins_with(path, "build/") || contains(path, "..") return tprint("my_rm: % isn't in build/", path);
    c := cmd("rm", "-r", "--", path);
    if dry_run { print("would run: %\n", command_text(c)); return ""; }
    _, error := run(c);
    return error;
}

// `nl`: each line with its number. `data` is whatever the stage needs; here, where to start.
number_lines :: (input: *Shell_Reader, output: *Shell_Writer, first: *int) -> error: string {
    n := first.*;
    while true {
        line, ok := read_line(input);
        if !ok break;
        if !write_line(output, tprint("%  %", n, line)) break;   // the next stage has seen enough
        n += 1;
        reset_temporary_storage();
    }
    return "";
}

main :: () {
    for string.["build/old objects", "src", "build/../src"] {
        error := my_rm(it);
        if error print("refused: %\n", error);
    }

    first := 10;
    p := sort() | stage(number_lines, *first, "number_lines") | head(2);
    p.stdin = from_text("pear\napple\nfig\n");
    text, error := output(p);
    if error die(error);
    print("%\n", text);
    if text != "10  apple\n11  fig" die("wrong answer");
}
