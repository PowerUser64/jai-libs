// SPDX-License-Identifier: MIT
// Regular expressions for grep and sed, from uniform, this repository's library for them. Nothing else here uses it.
#scope_module

// It's beside this folder in a clone, and in a program's modules/ folder. Found from here, so that a program or a script that finds this
// library by its path needs nothing on its import path.
#if #run file_exists(tprint("%../uniform/module.jai", #filepath)) Uniform :: #import,dir "../uniform";
else Uniform :: #import "uniform";

Line_Regex :: Uniform.Uniform_Regex;

compile_regex :: (pattern: string, ignore_case := false) -> Line_Regex, error: string {
    word := word_mark(pattern);
    if word return .{}, tprint("bad regular expression `%`: % isn't the edge of a word here: write \\b for that, or the character without its backslash", shown_pattern(pattern), word);
    re, error := Uniform.compile_regex(pattern, .{case_insensitive = ignore_case, max_instructions = shell_options.max_regex_instructions});
    if error.kind != .NONE return re, describe_regex_error(pattern, error);
    return re, "";
}

free_line_regex :: (re: *Line_Regex) { Uniform.close(re); }
regex_matches :: (re: *Line_Regex, line: string) -> bool { return Uniform.matches(re, line); }

// In temporary storage.
regex_replace :: (re: *Line_Regex, line: string, replacement: string, all: bool) -> string {
    // Not `,, temp`: what a search and a growing result need on the way would stay there too.
    replaced := ifx all then Uniform.replace_all(re, line, replacement) else Uniform.replace(re, line, replacement);
    result := copy_string(replaced,, temp);
    free(replaced);
    return result;
}

// `\<` or `\>`, if it's in the pattern outside `[...]` and `\Q...\E`. GNU's grep takes them for the start and end of a word, and uniform for
// the characters themselves, so a pattern meant for grep would match nothing and say nothing.
word_mark :: (pattern: string) -> string {
    i := 0;
    in_set := false;
    while i < pattern.count {
        c := pattern[i];
        if c == #char "\\" && i + 1 < pattern.count {
            next := pattern[i + 1];
            if !in_set && (next == #char "<" || next == #char ">") return slice(pattern, i, 2);
            i += 2;
            if next == #char "Q" while i < pattern.count && !begins_with(slice(pattern, i, pattern.count - i), "\\E") i += 1;
            continue;
        }
        if in_set {
            if c == #char "]" in_set = false;
            else if c == #char "[" && i + 1 < pattern.count && pattern[i + 1] == #char ":" {
                end := find_index_from_left(slice(pattern, i, pattern.count - i), ":]");
                if end > 0 i += end + 1;
            }
        } else if c == #char "[" {
            in_set = true;
            if i + 1 < pattern.count && pattern[i + 1] == #char "^" i += 1;
            if i + 1 < pattern.count && pattern[i + 1] == #char "]" i += 1;     // first, it's one of the set
        }
        i += 1;
    }
    return "";
}

// In one line, and cut if it's long: the message names the part that's wrong.
shown_pattern :: (pattern: string) -> string {
    shown := pattern;
    if pattern.count > 100 {
        end := 100;
        while end > 0 && (pattern[end] & 0xC0) == 0x80 end -= 1;     // not in the middle of a character
        shown = tprint("%...", slice(pattern, 0, end));
    }
    return replace(replace(shown, "\n", "\\n",, temp), "\0", "\\0",, temp);
}

// "bad regular expression `a(b`: missing closing )".
describe_regex_error :: (pattern: string, error: Uniform.Uniform_Error) -> string {
    if error.kind == .TOO_LARGE return tprint("bad regular expression `%`: %. Its size is limited by shell_options.max_regex_instructions, now %", shown_pattern(pattern), error.message, shell_options.max_regex_instructions);

    // What people know from Perl and Python, and what can't be done in time that's linear in the text.
    part := slice(pattern, error.position, pattern.count - error.position);
    hint := "";
    if begins_with(part, "(?=") || begins_with(part, "(?!") || begins_with(part, "(?<=") || begins_with(part, "(?<!") hint = " (there's no look-ahead or look-behind)";
    if part.count >= 2 && part[0] == #char "\\" && part[1] >= #char "1" && part[1] <= #char "9" hint = " (there are no backreferences)";
    return tprint("bad regular expression `%`: %0%", shown_pattern(pattern), error.message, hint);
}
