// SPDX-License-Identifier: MIT
// The two things this library takes from Extensions/, which only Jacket has, and what happens without them. BUILD_OS is
// a name only Jacket declares.
#scope_module

#if #exists(BUILD_OS) {
    Regex :: #import "Extensions/Regex";
    Io :: #import "Extensions/Io";

    Line_Regex :: Regex.Regex;

    compile_regex :: (pattern: string, ignore_case := false) -> Line_Regex, error: string {
        options: Regex.Options;
        options.case_insensitive = ignore_case;
        re, ok := Regex.compile(pattern, options);
        if !ok return re, tprint("bad regular expression %", pattern);
        return re, "";
    }

    free_line_regex :: (re: *Line_Regex) { Regex.free_regex(re); }
    regex_matches :: (re: *Line_Regex, line: string) -> bool { return Regex.is_match(re, line); }

    // In temporary storage.
    regex_replace :: (re: *Line_Regex, line: string, replacement: string, all: bool) -> string {
        // Not `,, temp`: the regex keeps a search cache allocated during the call, and frees it with the regex.
        replaced := ifx all then Regex.replace_all(re, line, replacement) else Regex.replace(re, line, replacement);
        result := copy_string(replaced,, temp);
        free(replaced);
        return result;
    }

    // Whether the program's Ctrl-C handler from Extensions/Io has caught one.
    program_was_interrupted :: () -> bool { return Io.interrupted(); }
} else {
    Line_Regex :: struct {}

    compile_regex :: (pattern: string, ignore_case := false) -> Line_Regex, error: string {
        return .{}, tprint("no regular expressions with this compiler: they need Extensions/Regex, which only Jacket has. Pattern: %", pattern);
    }

    free_line_regex :: (re: *Line_Regex) {}
    regex_matches :: (re: *Line_Regex, line: string) -> bool { return false; }
    regex_replace :: (re: *Line_Regex, line: string, replacement: string, all: bool) -> string { return line; }

    // There's no such handler, so nothing to see. A program's own can call [kill].
    program_was_interrupted :: () -> bool { return false; }
}
