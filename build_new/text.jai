// Small text helpers of our own, so that the build depends on no standard module's names for them.

// `count` bytes of `s` from `start`, sharing its memory.
cut :: (s: string, start: int, count: int) -> string {
    r: string;
    r.data = s.data + start;
    r.count = count;
    return r;
}

// `s` from `start` to its end, sharing its memory.
from :: (s: string, start: int) -> string { return cut(s, start, s.count - start); }

is_blank :: (c: u8) -> bool { return c == #char " " || c == #char "\t" || c == #char "\r" || c == #char "\n"; }

trimmed :: (s: string) -> string {
    r := s;
    while r.count && is_blank(r[0]) { r.data += 1; r.count -= 1; }
    while r.count && is_blank(r[r.count-1]) r.count -= 1;
    return r;
}

begins :: (s: string, prefix: string) -> bool {
    return s.count >= prefix.count && cut(s, 0, prefix.count) == prefix;
}

ends :: (s: string, suffix: string) -> bool {
    return s.count >= suffix.count && from(s, s.count - suffix.count) == suffix;
}

// Where `part` first is in `s`, or -1.
find :: (s: string, part: string) -> int {
    i := 0;
    while i + part.count <= s.count {
        if cut(s, i, part.count) == part return i;
        i += 1;
    }
    return -1;
}

find_byte :: (s: string, c: u8) -> int {
    for i: 0..s.count-1 if s[i] == c return i;
    return -1;
}

find_last_byte :: (s: string, c: u8) -> int {
    i := s.count - 1;
    while i >= 0 && s[i] != c i -= 1;
    return i;
}

holds :: (s: string, part: string) -> bool { return find(s, part) >= 0; }

// A new string, with a dash for each slash: a name for a file of one folder.
with_dashes :: (path: string) -> string {
    r := copy_string(path);
    for i: 0..r.count-1 if r[i] == #char "/" r[i] = #char "-";
    return r;
}

// The lines of a text, without their line ends.
lines_of :: (text: string) -> [..] string {
    return parts_of(text, #char "\n", drop_carriage_returns = true);
}

// What `separator` separates: "a//b" has three parts, and "" has none.
parts_of :: (text: string, separator: u8, drop_carriage_returns := false) -> [..] string {
    parts: [..] string;
    start := 0;
    for i: 0..text.count {
        if i < text.count && text[i] != separator continue;
        if i == text.count && start == text.count break;
        part := cut(text, start, i - start);
        if drop_carriage_returns && part.count && part[part.count-1] == #char "\r" part.count -= 1;
        array_add(*parts, part);
        start = i + 1;
    }
    return parts;
}

has :: (list: [] string, s: string) -> bool {
    for list if it == s return true;
    return false;
}

add_once :: (list: *[..] string, s: string) {
    if !has(list.*, s) array_add(list, s);
}

joined :: (list: [] string, separator: string) -> string {
    b: String_Builder;
    for list { if it_index > 0 append(*b, separator); append(*b, it); }
    return builder_to_string(*b);
}

// A whole number above or equal to 0, with nothing around it. -1 for anything else, and for what doesn't fit in 18 digits.
whole_number :: (s: string) -> int {
    if !s.count || s.count > 18 return -1;
    value := 0;
    for i: 0..s.count-1 {
        if s[i] < #char "0" || s[i] > #char "9" return -1;
        value = value * 10 + (s[i] - #char "0");
    }
    return value;
}

sort_names :: (list: [] string) {
    for i: 1..list.count-1 {
        j := i;
        while j > 0 && comes_before(list[j], list[j-1]) {
            t := list[j];
            list[j] = list[j-1];
            list[j-1] = t;
            j -= 1;
        }
    }
}

comes_before :: (a: string, b: string) -> bool {
    n := ifx a.count < b.count then a.count else b.count;
    for i: 0..n-1 if a[i] != b[i] return a[i] < b[i];
    return a.count < b.count;
}

// Forward slashes, and no "//" or "/./": how the two compilers' paths are compared. ".." stays. So does a backslash anywhere but on Windows, where a folder can be called a\b: it's
// another than b in a.
with_plain_slashes :: (path: string) -> string {
    b: String_Builder;
    i := 0;
    last: u8 = 0;
    while i < path.count {
        c := path[i];
        #if OS == .WINDOWS if c == #char "\\" c = #char "/";
        if c == #char "/" && last == #char "/" { i += 1; continue; }
        if c == #char "." && last == #char "/" && i + 1 < path.count && (path[i+1] == #char "/" || (OS == .WINDOWS && path[i+1] == #char "\\")) {
            i += 2;
            continue;
        }
        append(*b, c);
        last = c;
        i += 1;
    }
    return builder_to_string(*b);
}

folder_of :: (path: string) -> string {
    slash := find_last_byte(path, #char "/");
    return ifx slash < 0 then "" else cut(path, 0, slash);
}

file_name_of :: (path: string) -> string { return from(path, find_last_byte(path, #char "/") + 1); }

// The last line with something on it: what a program that gave up said about it.
last_line :: (text: string) -> string {
    found := "";
    for lines_of(text) if trimmed(it).count found = trimmed(it);
    return found;
}

// One line, for a result: line ends become spaces.
one_line :: (text: string) -> string {
    r := copy_string(trimmed(text));
    for i: 0..r.count-1 if r[i] == #char "\n" || r[i] == #char "\r" r[i] = #char " ";
    return r;
}
