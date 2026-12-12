// SPDX-License-Identifier: MIT
// Globs, braces and paths as text. Nothing here looks at a file system.

// Whether `name` matches a glob: `*` (any run), `?` (one byte), `[abc]`, `[a-z]`, `[!abc]` or `[^abc]`, none of which match
// "/", and `\` to take the next character literally, inside `[...]` too (on Unix). A leading "." must be matched explicitly, as in a shell.
//
// ```jai
// assert(glob_match("*.jai", "module.jai") && !glob_match("*.jai", ".hidden.jai"));
// assert(glob_match("file?.[ch]", "file1.c") && !glob_match("file?.[!ch]", "file1.c"));
// ```
glob_match :: (pattern: string, name: string) -> bool {
    if name && name[0] == #char "." && !(pattern && pattern[0] == #char ".") return false;
    return match_glob(pattern, name);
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

// `basename`: the last part of a path, ignoring trailing slashes. A view into `path`.
//
// ```jai
// assert(shell_basename("/usr/lib/") == "lib" && shell_basename("a.txt") == "a.txt" && shell_basename("/") == "/");
// ```
shell_basename :: (path: string) -> string {
    p := path;
    while p.count > 1 && is_separator(p[p.count-1]) p.count -= 1;
    if p.count == 1 && is_separator(p[0]) return p;
    i := p.count;
    while i > 0 && !is_separator(p[i-1]) i -= 1;
    return slice(p, i, p.count - i);
}

// `dirname`: all but the last part, "." when there's none. A view into `path`.
//
// ```jai
// assert(shell_dirname("/usr/lib/") == "/usr" && shell_dirname("a.txt") == "." && shell_dirname("/a") == "/");
// ```
shell_dirname :: (path: string) -> string {
    p := path;
    while p.count > 1 && is_separator(p[p.count-1]) p.count -= 1;
    i := p.count;
    while i > 0 && !is_separator(p[i-1]) i -= 1;
    if i == 0 return ".";
    while i > 1 && is_separator(p[i-1]) i -= 1;
    return slice(p, 0, i);
}

#scope_module

is_separator :: (c: u8) -> bool {
    #if OS == .WINDOWS return c == #char "/" || c == #char "\\";
    else return c == #char "/";
}

// When something doesn't match, only the last `*` has to try a longer run: an earlier one can't do better, since what
// follows it has matched already and a `*` takes anything but "/". So the time is at most the two lengths multiplied.
match_glob :: (p: string, s: string) -> bool {
    pi, si := 0;
    after_star, star_end := -1;     // where the pattern goes on after the last `*`, and how far that has reached
    while true {
        if pi < p.count && p[pi] == #char "*" {
            pi += 1;
            after_star, star_end = pi, si;
            continue;
        }
        if si == s.count && pi == p.count return true;
        if si < s.count && pi < p.count {
            matched, after := match_one(p, pi, s[si]);
            if matched { pi = after; si += 1; continue; }
        }
        if after_star < 0 || star_end >= s.count || s[star_end] == #char "/" return false;
        star_end += 1;
        pi, si = after_star, star_end;
    }
    return false;
}

// Whether the one thing at `pi`, which isn't a `*`, matches `c`, and where the pattern goes on.
match_one :: (p: string, pi: int, c: u8) -> bool, after: int {
    if p[pi] == #char "?" return c != #char "/", pi + 1;
    if p[pi] == #char "[" {
        negate := pi + 1 < p.count && (p[pi + 1] == #char "!" || p[pi + 1] == #char "^");
        // One character of the set, and where the next begins.
        in_set :: (p: string, at: int) -> u8, after: int {
            #if OS != .WINDOWS { if p[at] == #char "\\" && at + 1 < p.count return p[at + 1], at + 2; }
            return p[at], at + 1;
        }
        found := false;
        j := pi + 1 + cast(int) negate;
        start := j;
        while j < p.count && (p[j] != #char "]" || j == start) {     // first, it's one of the set
            lo, after := in_set(p, j);
            hi := lo;
            if after + 1 < p.count && p[after] == #char "-" && p[after + 1] != #char "]" hi, after = in_set(p, after + 1);
            if c >= lo && c <= hi found = true;
            j = after;
        }
        if j < p.count return found != negate && c != #char "/", j + 1;
        // An unclosed "[" is itself.
    }
    #if OS != .WINDOWS {
        if p[pi] == #char "\\" && pi + 1 < p.count return p[pi + 1] == c, pi + 2;
    }
    return p[pi] == c, pi + 1;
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
