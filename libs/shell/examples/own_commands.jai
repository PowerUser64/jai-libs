#!/usr/bin/env -S jaic -interp
// own_commands: what this library leaves out is a few lines of your own. A command with the check you want, and a stage for a
// pipeline. `dry_run` stays on here, so it only prints what it would have run.
#import "Basic";
#import "String";
#import,dir "..";

dry_run := true;

// `git tag`, only for a version.
is_version :: (text: string) -> bool {
    if !begins_with(text, "v") return false;
    parts := split(slice(text, 1, text.count - 1), ".",, temp);
    for parts {
        if !it return false;
        for c: cast([] u8) it if c < #char "0" || c > #char "9" return false;
    }
    return parts.count == 3;
}

tag_release :: (version: string) -> error: string {
    if !is_version(version) return tprint("\"%\" isn't a version like v1.2.3", version);
    c := cmd("git", "tag", "-a", version, "-m", tprint("Release %", version));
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
    for string.["v1.2.3", "v1.2.3 x; y", "--delete"] {
        error := tag_release(it);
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
