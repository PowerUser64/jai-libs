// What more than one of the test files needs. Each imports it, so that each can also be compiled without the others: a compiler that
// can't compile one of them can then still say something about the rest.
#import "Basic";
#import "String";
#import "File";
#import "File_Utilities";
#import "Extensions/Testing";
#import "shell";

#load "scratch.jai";
#load "build_child.jai";

// Whether `folder`, however it's spelled, is the one `write_text(tprint("%/mark", ...))` marked.
is_marked :: (folder: string) -> bool { return folder != "" && file_exists(tprint("%/mark", folder)); }

make_pipe :: (dir: string, name: string) -> string {
    path := inside(tprint("%/%", dir, name));
    _, error := run(cmd("mkfifo", path));
    expect_equal(error, "");
    return path;
}

#if OS != .WINDOWS {
    // Runs the program on a terminal of its own, and gives what it wrote there.
    in_terminal :: (t: *Test, typed: string, allowed_seconds: int, program: ..string) -> string {
        script := tprint("%in_terminal.py", #filepath);
        c := cmd("python3", "-I", script, typed, tprint("%", allowed_seconds));
        add_args(*c, ..program);
        text, error := output(c);
        expect_equal(error, "");
        result := copy_string(text,, temp);
        free(text);
        return result;
    }
}

// Waits so many millionths of a second without giving up the processor.
spin :: (microseconds: int) {
    seconds := cast(float64) microseconds / 1_000_000.0;
    began := current_time_monotonic();
    while to_float64_seconds(current_time_monotonic() - began) < seconds {}
}
