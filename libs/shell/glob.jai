// SPDX-License-Identifier: MIT
// Globbing, brace expansion, scoped directories and environment, and script helpers.

// Whether `name` matches a glob: `*` (any run, not "/"), `?` (one byte), `[abc]`, `[a-z]`, `[!abc]` or `[^abc]`, and
// `\` to take the next character literally (on Unix). A leading "." must be matched explicitly, as in a shell.
//
// ```jai
// assert(glob_match("*.jai", "module.jai") && !glob_match("*.jai", ".hidden.jai"));
// assert(glob_match("file?.[ch]", "file1.c") && !glob_match("file?.[!ch]", "file1.c"));
// ```
glob_match :: (pattern: string, name: string) -> bool {
    if name && name[0] == #char "." && !(pattern && pattern[0] == #char ".") return false;
    return match_from(pattern, 0, name, 0);
}

// Expands `{a,b}` and `{1..3}` (nested too) into every combination, as bash does before anything else; text
// without braces comes back as the only entry. From `context.allocator`; free with [free_lines].
//
// ```jai
// words := brace_expand("x{a,b{1..2}}y");
// defer free_lines(*words);
// assert(words.count == 3 && words[0] == "xay" && words[1] == "xb1y" && words[2] == "xb2y");
// ```
brace_expand :: (text: string) -> [..] string {
    result: [..] string;
    expand_into(text, *result);
    return result;
}

// The paths matching a glob pattern, sorted; none when nothing matches (bash's `nullglob`). `**` as a whole part
// matches any depth of folders, not following links; `~` at the start is the home folder. Braces aren't expanded:
// use [brace_expand] first. From `context.allocator`; free with [free_lines].
//
// ```jai,no_run
// sources := glob("src/**/*.jai");
// ```
glob :: (pattern: string) -> [..] string {
    result: [..] string;
    p := expand_tilde(pattern);
    #if OS == .WINDOWS p = replace(p, "\\", "/",, temp);
    parts := split(p, "/",, temp);
    base := "";
    first := 0;
    if begins_with(p, "/") { base = "/"; first = 1; }
    #if OS == .WINDOWS {
        if parts && parts[0].count == 2 && parts[0][1] == #char ":" { base = tprint("%/", parts[0]); first = 1; }
    }
    current: [..] string;
    current.allocator = temp;
    array_add(*current, base);
    for i: first..parts.count-1 {
        part := parts[i];
        if !part continue;
        next: [..] string;
        next.allocator = temp;
        last := i == parts.count - 1;
        for dir: current {
            if part == "**" {
                collect_dirs(dir, *next);
            } else if !has_magic(part) {
                candidate := join_path(dir, part);
                if last || is_dir(candidate) array_add(*next, candidate);
            } else {
                listing := ifx dir then dir else ".";
                if !is_dir(listing) continue;
                names, _ := ls(listing, all = true);
                for names if glob_match(part, it) {
                    candidate := join_path(dir, it);
                    if last || is_dir(candidate) array_add(*next, candidate);
                }
                free_lines(*names);
            }
        }
        // A trailing "**" also matches the files in those folders.
        if part == "**" && last {
            files: [..] string;
            files.allocator = temp;
            for next {
                names, _ := ls(ifx it then it else ".");
                for n: names array_add(*files, join_path(it, n));
                free_lines(*names);
            }
            for files array_add(*next, it);
        }
        current = next;
    }
    seen: [..] string;
    seen.allocator = temp;
    for current if it && (exists(it) || is_link(it)) {
        duplicate := false;
        for s: seen if s == it duplicate = true;
        if duplicate continue;
        array_add(*seen, it);
        array_add(*result, copy_string(it));
    }
    quick_sort(result, compare_strings);
    return result;
}

// Changes this program's working directory, for good. See [push_dir] for a scoped change.
shell_cd :: (path: string) -> error: string {
    return os_chdir(expand_tilde(path));
}

// The current working directory, in temporary storage.
shell_cwd :: () -> string {
    #if OS == .WINDOWS return to_slashes(os_cwd());
    else return os_cwd();
}

// `pushd`: changes the working directory until the end of the calling scope, when the old one comes back, also when
// the scope is left early by `return` or `break`. Returns the error, if any; the old directory comes back either way.
//
// ```jai,no_run
// build :: () -> error: string {
//     error := push_dir("build");
//     if error return error;
//     _, error = run(cmd("make"));
//     return error;     // back in the old folder here
// }
// ```
push_dir :: (path: string, caller := #scope_caller) -> error: string #expand {
    __old_dir := copy_string(os_cwd());
    defer,scope(caller) { os_chdir(__old_dir); free(__old_dir); }
    return os_chdir(expand_tilde(path));
}

// An environment variable of this program, in temporary storage; "" when unset.
env :: (name: string) -> string {
    value, _ := os_get_env(name);
    return value;
}

// Whether a variable is set, even to "".
has_env :: (name: string) -> bool {
    _, found := os_get_env(name);
    return found;
}

// Sets a variable of this program (and so of the commands it starts), for good.
set_env :: (name: string, value: string) -> bool { return os_set_env(name, value); }

// Removes a variable of this program.
unset_env :: (name: string) -> bool { return os_unset_env(name); }

// Every variable of this program as "NAME=value", in temporary storage.
shell_env :: () -> [..] string { return os_env_list(); }

// Sets a variable until the end of the calling scope, when its old value (or its absence) comes back.
push_env :: (name: string, value: string, caller := #scope_caller) #expand {
    __old_value, __was_set := os_get_env(name);
    __old_copy := copy_string(__old_value);
    defer,scope(caller) {
        if __was_set os_set_env(name, __old_copy); else os_unset_env(name);
        free(__old_copy);
    }
    os_set_env(name, value);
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

// `sleep`.
sleep :: (seconds: float64) {
    sleep_milliseconds(cast(s32) (seconds * 1000));
}

// Seconds since 1970, UTC.
shell_unix_time :: () -> s64 {
    return to_seconds(current_time_consensus() - APOLLO_TIME_FOR_JAN_1_1970);
}

// `date +format` for local time: %Y %m %d %H %M %S %y %j-less subset: also %z (+hhmm), %s (Unix seconds), %%.
// `unix_seconds` of -1 means now. In temporary storage.
//
// ```jai
// assert(format_date("%Y", 0).count == 4);
// ```
format_date :: (format := "%Y-%m-%d %H:%M:%S", unix_seconds: s64 = -1) -> string {
    t := ifx unix_seconds < 0 then shell_unix_time() else unix_seconds;
    f := os_local_time(t);
    builder: String_Builder;
    builder.allocator = temp;
    i := 0;
    two :: (b: *String_Builder, v: int) { print_to_builder(b, "%", formatInt(v, minimum_digits = 2)); }
    while i < format.count {
        c := format[i];
        if c != #char "%" || i + 1 >= format.count { append(*builder, c); i += 1; continue; }
        i += 1;
        if format[i] == {
            case #char "Y"; print_to_builder(*builder, "%", f[0]);
            case #char "y"; two(*builder, f[0] % 100);
            case #char "m"; two(*builder, f[1]);
            case #char "d"; two(*builder, f[2]);
            case #char "H"; two(*builder, f[3]);
            case #char "M"; two(*builder, f[4]);
            case #char "S"; two(*builder, f[5]);
            case #char "s"; print_to_builder(*builder, "%", t);
            case #char "z";
                off := f[7];
                sign := ifx off < 0 then "-" else "+";
                off = (ifx off < 0 then -off else off) / 60;
                print_to_builder(*builder, "%", sign);
                two(*builder, off / 60);
                two(*builder, off % 60);
            case #char "%"; append(*builder, "%");
            case; append(*builder, "%"); append(*builder, format[i]);
        }
        i += 1;
    }
    return builder_to_string(*builder,, temp);
}

#scope_module

color_enabled :: (stream: Shell_Stream) -> bool {
    if has_env("NO_COLOR") return false;
    if env("FORCE_COLOR") return true;
    if env("TERM") == "dumb" return false;
    return is_terminal(stream);
}

has_magic :: (part: string) -> bool {
    for c: cast([] u8) part if c == #char "*" || c == #char "?" || c == #char "[" return true;
    return false;
}

join_path :: (dir: string, name: string) -> string {
    if !dir return name;
    if ends_with(dir, "/") return tprint("%0%", dir, name);
    return tprint("%/%", dir, name);
}

collect_dirs :: (dir: string, result: *[..] string) {
    array_add(result, dir);
    names, _ := ls(ifx dir then dir else ".");
    defer free_lines(*names);
    for names {
        p := join_path(dir, it);
        if is_dir(p) && !is_link(p) collect_dirs(p, result);
    }
}

match_from :: (p: string, pi: int, s: string, si: int) -> bool {
    while pi < p.count {
        c := p[pi];
        if c == #char "*" {
            while pi < p.count && p[pi] == #char "*" pi += 1;
            if pi == p.count return true;
            for k: si..s.count if match_from(p, pi, s, k) return true;
            return false;
        }
        if si >= s.count return false;
        if c == #char "?" { pi += 1; si += 1; continue; }
        if c == #char "[" {
            end := pi + 1;
            if end < p.count && (p[end] == #char "!" || p[end] == #char "^") end += 1;
            if end < p.count && p[end] == #char "]" end += 1;
            while end < p.count && p[end] != #char "]" end += 1;
            if end < p.count {
                negate := p[pi + 1] == #char "!" || p[pi + 1] == #char "^";
                j := pi + 1 + cast(int) negate;
                found := false;
                first := true;
                while j < end {
                    if j + 2 < end && p[j + 1] == #char "-" {
                        if s[si] >= p[j] && s[si] <= p[j + 2] found = true;
                        j += 3;
                    } else {
                        if s[si] == p[j] found = true;
                        j += 1;
                    }
                    first = false;
                }
                if found == negate return false;
                pi = end + 1;
                si += 1;
                continue;
            }
            // An unclosed "[" is itself.
        }
        #if OS != .WINDOWS {
            if c == #char "\\" && pi + 1 < p.count { pi += 1; c = p[pi]; }
        }
        if s[si] != c return false;
        pi += 1;
        si += 1;
    }
    return si == s.count;
}

expand_into :: (text: string, result: *[..] string) {
    // The first top-level {...} that holds a "," or "..".
    depth := 0;
    open := -1;
    for i: 0..text.count-1 {
        c := text[i];
        if c == #char "{" { if depth == 0 open = i; depth += 1; }
        else if c == #char "}" && depth > 0 {
            depth -= 1;
            if depth == 0 {
                inner := slice(text, open + 1, i - open - 1);
                options := split_top_level(inner);
                if options.count < 2 {
                    lo, hi, ok := parse_range(inner);
                    if ok {
                        options.count = 0;
                        step := ifx lo <= hi then 1 else -1;
                        v := lo;
                        while true {
                            array_add(*options, tprint("%", v));
                            if v == hi break;
                            v += step;
                        }
                    }
                }
                if options.count >= 2 {
                    prefix := slice(text, 0, open);
                    suffix := slice(text, i + 1, text.count - i - 1);
                    for options expand_into(tprint("%1%2%3", prefix, it, suffix), result);
                    return;
                }
            }
        }
    }
    array_add(result, copy_string(text));
}

split_top_level :: (inner: string) -> [..] string {
    parts: [..] string;
    parts.allocator = temp;
    depth := 0;
    start := 0;
    for i: 0..inner.count-1 {
        c := inner[i];
        if c == #char "{" depth += 1;
        else if c == #char "}" depth -= 1;
        else if c == #char "," && depth == 0 { array_add(*parts, slice(inner, start, i - start)); start = i + 1; }
    }
    array_add(*parts, slice(inner, start, inner.count - start));
    if parts.count == 1 parts.count = 0;
    return parts;
}

parse_range :: (inner: string) -> int, int, bool {
    dots := find_index_from_left(inner, "..");
    if dots < 0 return 0, 0, false;
    lo, ok1, rest1 := string_to_int(slice(inner, 0, dots));
    hi, ok2, rest2 := string_to_int(slice(inner, dots + 2, inner.count - dots - 2));
    if !ok1 || !ok2 || rest1 || rest2 return 0, 0, false;
    return lo, hi, true;
}

#scope_export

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
    start := env("JAI_SHELL_START_DIR");
    if !start start = env("PWD");
    if start && is_dir(start) os_chdir(start);
}
