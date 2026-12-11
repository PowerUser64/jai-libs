// SPDX-License-Identifier: MIT
// This program's own standard input, output and error.

// `echo`: the parts with spaces between and a newline.
echo :: (parts: ..string) {
    builder: String_Builder;
    builder.allocator = temp;
    for parts { if it_index append(*builder, " "); append(*builder, it); }
    append(*builder, "\n");
    write_string(builder_to_string(*builder,, temp));
}

Shell_Stream :: enum u8 { STDIN; STDOUT; STDERR; }

// Whether a standard stream is a terminal (not a pipe or file).
is_terminal :: (stream: Shell_Stream) -> bool {
    if stream == {
        case .STDIN; return os_is_tty(os_stdin());
        case .STDOUT; return os_is_tty(os_stdout());
        case; return os_is_tty(os_stderr());
    }
}

Shell_Color :: enum u8 { RED :: 31; GREEN :: 32; YELLOW :: 33; BLUE :: 34; MAGENTA :: 35; CYAN :: 36; BOLD :: 1; DIM :: 2; }

// `text` in a colour when `stream` is a terminal (and NO_COLOR isn't set, TERM isn't "dumb"; FORCE_COLOR forces it);
// otherwise the text as it is. In temporary storage.
colored :: (text: string, color: Shell_Color, stream := Shell_Stream.STDOUT) -> string {
    if !color_enabled(stream) return text;
    return tprint("\e[%m%\e[0m", cast(int) color, text);
}

// Asks a question on stderr and reads one line from stdin, without its newline, in temporary storage. `ok` is
// false at the end of the input.
prompt :: (question: string) -> string, ok: bool {
    os_write_all(os_stderr(), question.data, question.count);
    builder: String_Builder;
    builder.allocator = temp;
    got_any := false;
    c: u8;
    while true {
        n := os_read(os_stdin(), *c, 1);
        if n <= 0 break;
        got_any = true;
        if c == #char "\n" break;
        append(*builder, c);
    }
    line := builder_to_string(*builder,, temp);
    if line && line[line.count-1] == #char "\r" line.count -= 1;
    return line, got_any;
}

// Prints the message to stderr and ends the program with `code`.
die :: (message: string, code := 1) {
    write_error_line(message);
    exit(cast(s32) code);
}

// Call first in a script's `main`. `jaic -interp` runs a program from its own folder; this goes back to the folder
// the script was started from (`JAI_SHELL_START_DIR`, which `tools/jai_script.jai` sets, else the shell's `PWD`),
// so relative paths on the command line mean what the user typed. It does nothing in a native build.
script_start :: () {
    args := get_command_line_arguments();
    // With a `--`, the interpreter gives the script's name as the first argument. Without one, it says it's the program
    // a build would write next to the script, which isn't there. A built program's own file always is. (So a script
    // without arguments, with a built program of the same name beside it, is taken for that program.)
    interpreted := args && ends_with(args[0], ".jai");
    if !interpreted && file_exists(get_path_of_running_executable()) return;
    start, _ := os_get_env("JAI_SHELL_START_DIR");
    if !start start, _ = os_get_env("PWD");
    if start os_chdir(start);
}

#scope_module

color_enabled :: (stream: Shell_Stream) -> bool {
    _, no_color := os_get_env("NO_COLOR");
    if no_color return false;
    force, _ := os_get_env("FORCE_COLOR");
    if force return true;
    term, _ := os_get_env("TERM");
    if term == "dumb" return false;
    return is_terminal(stream);
}
