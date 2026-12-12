// SPDX-License-Identifier: MIT
// Text commands on values: lines in, lines out. Each returns a new array whose strings are new copies, all from
// `context.allocator`; release it with [free_lines]. The same commands work as pipeline stages (filters.jai).

// Splits text into lines, without their "\n" or "\r\n". A final newline doesn't make an empty last line.
//
// ```jai
// l := split_lines("one\ntwo\r\n\nfour\n");
// defer free_lines(*l);
// assert(l.count == 4 && l[1] == "two" && l[2] == "" && l[3] == "four");
// ```
split_lines :: (text: string) -> [..] string {
    result: [..] string;
    start := 0;
    for i: 0..text.count-1 {
        if text[i] != #char "\n" continue;
        line := slice(text, start, i - start);
        if line && line[line.count-1] == #char "\r" line.count -= 1;
        array_add(*result, copy_string(line));
        start = i + 1;
    }
    if start < text.count {
        line := slice(text, start, text.count - start);
        if line && line[line.count-1] == #char "\r" line.count -= 1;
        array_add(*result, copy_string(line));
    }
    return result;
}

// Frees each line and the array.
free_lines :: (lines: *[..] string) {
    for lines.* free(it);
    array_free(lines.*);
    lines.count = 0; lines.data = null; lines.allocated = 0;
}

// The lines joined with "\n" and ending in one, from `context.allocator`.
join_lines :: (lines: [] string) -> string {
    builder: String_Builder;
    for lines { append(*builder, it); append(*builder, "\n"); }
    return builder_to_string(*builder);
}

// `grep`: the lines containing `pattern` (a regular expression with `regex`, see Extensions/Regex). With
// `line_numbers` each kept line starts with "N:". `error` is set for a bad regular expression.
//
// ```jai
// l := string.["apple", "Banana", "cherry"];
// kept, error := grep(l, "an", ignore_case = true);
// defer free_lines(*kept);
// assert(!error && kept.count == 1 && kept[0] == "Banana");
// ```
grep :: (lines: [] string, pattern: string, regex := false, ignore_case := false, invert := false, line_numbers := false) -> [..] string, error: string {
    result: [..] string;
    m, error := make_matcher(.{pattern, regex, ignore_case, invert, line_numbers});
    if error return result, error;
    defer free_matcher(*m);
    for lines if matches(*m, it) {
        array_add(*result, ifx line_numbers then sprint("%:%", it_index + 1, it) else copy_string(it));
    }
    return result, "";
}

// `head -n count`.
head :: (lines: [] string, count: int) -> [..] string {
    return copy_lines(slice_of(lines, 0, count));
}

// `tail -n count`.
tail :: (lines: [] string, count: int) -> [..] string {
    return copy_lines(slice_of(lines, lines.count - count, count));
}

// `sort`: by bytes (as `LC_ALL=C sort`), or with `numeric` by the leading number, as `sort -n`: blanks, then a minus,
// then digits and decimals, which are compared exactly however many there are (no float is involved; 1.5 and 1.50 are
// equal). No number counts as 0; a plus sign, an exponent and a thousands separator aren't part of one. Ties go by bytes.
// `unique` keeps one line of each key, the first in the input (`sort -u`, `sort -nu`).
//
// ```jai
// sorted := sort(.["10", "9", "x", "-2", "9"], numeric = true, unique = true);
// defer free_lines(*sorted);
// assert(sorted.count == 4 && sorted[0] == "-2" && sorted[1] == "x" && sorted[2] == "9" && sorted[3] == "10");
// ```
sort :: (lines: [] string, numeric := false, reverse := false, unique := false) -> [..] string {
    return sort_lines(lines, numeric, reverse, unique);
}

// `uniq`: drops lines equal to the one before.
uniq :: (lines: [] string) -> [..] string {
    result: [..] string;
    for lines if it_index == 0 || it != lines[it_index - 1] array_add(*result, copy_string(it));
    return result;
}

Shell_Line_Count :: struct {
    count: int;
    line: string;
}

// `uniq -c`: each run of equal lines once, with its length. The strings are borrowed from `lines`; free the array
// with `array_free`.
uniq_counts :: (lines: [] string) -> [..] Shell_Line_Count {
    result: [..] Shell_Line_Count;
    for lines {
        if result && result[result.count-1].line == it result[result.count-1].count += 1;
        else array_add(*result, .{1, it});
    }
    return result;
}

Shell_Counts :: struct {
    lines: int;   // newlines, as `wc -l` counts
    words: int;   // runs of non-blank bytes
    bytes: int;
}

// `wc`: newlines, words and bytes in text.
//
// ```jai
// c := wc("one two\nthree\n");
// assert(c.lines == 2 && c.words == 3 && c.bytes == 14);
// ```
wc :: (text: string) -> Shell_Counts {
    counts: Shell_Counts;
    in_word := false;
    count_into(*counts, text, *in_word);
    return counts;
}

// `cut -f fields -d delimiter` on each line; fields count from 1. Unlike `cut`, they come in the order given, as often as
// given. A line without the delimiter is kept whole.
cut :: (lines: [] string, fields: [] int, delimiter := "\t") -> [..] string {
    result: [..] string;
    for lines array_add(*result, copy_string(cut_line(it, fields, delimiter)));
    return result;
}

// Field `n` (from 1) of a line split on runs of blanks, as `awk '{print $n}'`; "" when there's no such field. A view into `line`.
//
// ```jai
// assert(field("  root  1  0.0 bash", 2) == "1");
// assert(field("a b", 3) == "");
// ```
field :: (line: string, n: int) -> string {
    index := 0;
    i := 0;
    while i < line.count {
        while i < line.count && is_blank(line[i]) i += 1;
        if i >= line.count break;
        start := i;
        while i < line.count && !is_blank(line[i]) i += 1;
        index += 1;
        if index == n return slice(line, start, i - start);
    }
    return "";
}

// The fields of a line split on runs of blanks, as views into `line`, in an array from temporary storage.
fields :: (line: string) -> [..] string {
    result: [..] string;
    result.allocator = temp;
    i := 0;
    while i < line.count {
        while i < line.count && is_blank(line[i]) i += 1;
        if i >= line.count break;
        start := i;
        while i < line.count && !is_blank(line[i]) i += 1;
        array_add(*result, slice(line, start, i - start));
    }
    return result;
}

// `tr from to` on text: each byte in `from` becomes the byte at the same place in `to` (the last one when `to` is
// shorter). Both take ranges (`a-z`) and the escapes `\n`, `\r`, `\t`, `\\` and `\-`, a plain dash. Classes such as
// `[:alpha:]` and octal numbers aren't special. From `context.allocator`.
//
// ```jai
// up, error := tr("hello, world", "a-z", "A-Z");
// defer free(up);
// assert(!error && up == "HELLO, WORLD");
// ```
tr :: (text: string, from: string, to: string) -> string, error: string {
    table, error := make_tr_table(from, to, false);
    if error return copy_string(text), error;
    return copy_string(apply_tr(*table, text)), "";
}

// `tr -d chars` on text, from `context.allocator`.
tr_delete :: (text: string, chars: string) -> string, error: string {
    table, error := make_tr_table(chars, "", true);
    if error return copy_string(text), error;
    return copy_string(apply_tr(*table, text)), "";
}

// `sed 's/pattern/replacement/g'` on each line: see the stage form of [sed].
//
// ```jai
// out, error := sed(.["v1.2", "v10"], "v([0-9]+)", "version $1", regex = true);
// defer free_lines(*out);
// assert(!error && out[0] == "version 1.2" && out[1] == "version 10");
// ```
sed :: (lines: [] string, pattern: string, replacement: string, regex := false, all := true) -> [..] string, error: string {
    result: [..] string;
    editor, error := make_sed(.{pattern, replacement, regex, all});
    if error return result, error;
    defer free_sed(*editor);
    for lines array_add(*result, copy_string(apply_sed(*editor, it)));
    return result, "";
}

#scope_module

is_blank :: (c: u8) -> bool { return c == #char " " || c == #char "\t" || c == #char "\n" || c == #char "\r" || c == 11 || c == 12; }

slice_of :: (lines: [] string, start: int, count: int) -> [] string {
    s := clamp(start, 0, lines.count);
    e := clamp(start + count, s, lines.count);
    return array_view(lines, s, e - s);
}

copy_lines :: (lines: [] string) -> [..] string {
    result: [..] string;
    for lines array_add(*result, copy_string(it));
    return result;
}

count_into :: (counts: *Shell_Counts, text: string, in_word: *bool) {
    counts.bytes += text.count;
    for c: cast([] u8) text {
        if c == #char "\n" counts.lines += 1;
        if is_blank(c) in_word.* = false;
        else if !in_word.* { in_word.* = true; counts.words += 1; }
    }
}

cut_line :: (line: string, fields: [] int, delimiter: string) -> string {
    if !delimiter || !contains(line, delimiter) return line;
    parts := split(line, delimiter,, temp);
    builder: String_Builder;
    builder.allocator = temp;
    first := true;
    for n: fields {
        if n < 1 || n > parts.count continue;
        if !first append(*builder, delimiter);
        append(*builder, parts[n - 1]);
        first = false;
    }
    return builder_to_string(*builder,, temp);
}

// The leading number of a line, as `sort -n` reads it: views of its digits, without the zeros that don't count.
Number_Key :: struct {
    negative: bool;
    whole: string;
    fraction: string;
}

number_key :: (line: string) -> Number_Key {
    is_digit :: (c: u8) -> bool { return c >= #char "0" && c <= #char "9"; }
    key: Number_Key;
    i := 0;
    while i < line.count && (line[i] == #char " " || line[i] == #char "\t") i += 1;
    if i < line.count && line[i] == #char "-" { key.negative = true; i += 1; }
    while i < line.count && line[i] == #char "0" i += 1;
    start := i;
    while i < line.count && is_digit(line[i]) i += 1;
    key.whole = slice(line, start, i - start);
    if i < line.count && line[i] == #char "." {
        i += 1;
        start = i;
        while i < line.count && is_digit(line[i]) i += 1;
        while i > start && line[i-1] == #char "0" i -= 1;
        key.fraction = slice(line, start, i - start);
    }
    if !key.whole && !key.fraction key.negative = false;   // -0 is 0
    return key;
}

compare_numbers :: (a: Number_Key, b: Number_Key) -> int {
    if a.negative != b.negative return ifx a.negative then -1 else 1;
    c := a.whole.count - b.whole.count;
    if !c c = cast(int) compare_strings(a.whole, b.whole);
    if !c c = cast(int) compare_strings(a.fraction, b.fraction);
    return ifx a.negative then -c else c;
}

sort_lines :: (lines: [] string, numeric: bool, reverse: bool, unique: bool) -> [..] string {
    Entry :: struct { line: string; key: Number_Key; }
    entries := NewArray(lines.count, Entry);
    scratch := NewArray(lines.count, Entry);
    defer { array_free(entries); array_free(scratch); }
    for lines { entries[it_index].line = it; if numeric entries[it_index].key = number_key(it); }

    compare_keys :: (a: Entry, b: Entry, numeric: bool) -> int {
        if numeric return compare_numbers(a.key, b.key);
        return cast(int) compare_strings(a.line, b.line);
    }
    // Ties go by bytes, except with `unique`: there the first in the input is kept, which a stable sort puts first.
    compare_full :: (a: Entry, b: Entry, numeric: bool, reverse: bool, unique: bool) -> int {
        c := compare_keys(a, b, numeric);
        if c == 0 && numeric && !unique c = cast(int) compare_strings(a.line, b.line);
        return ifx reverse then -c else c;
    }

    // A stable merge sort.
    width := 1;
    while width < entries.count {
        i := 0;
        while i < entries.count {
            mid := min(i + width, entries.count);
            hi := min(i + 2 * width, entries.count);
            a, b, k := i, mid, i;
            while a < mid && b < hi {
                if compare_full(entries[b], entries[a], numeric, reverse, unique) < 0 { scratch[k] = entries[b]; b += 1; }
                else { scratch[k] = entries[a]; a += 1; }
                k += 1;
            }
            while a < mid { scratch[k] = entries[a]; a += 1; k += 1; }
            while b < hi { scratch[k] = entries[b]; b += 1; k += 1; }
            i += 2 * width;
        }
        entries, scratch = scratch, entries;
        width *= 2;
    }

    result: [..] string;
    for entries {
        if unique && it_index && compare_keys(it, entries[it_index - 1], numeric) == 0 continue;
        array_add(*result, copy_string(it.line));
    }
    return result;
}

Tr_Table :: struct {
    map: [256] s16;   // -1: delete
}

expand_tr_set :: (set: string) -> [..] u8, error: string {
    result: [..] u8;
    result.allocator = temp;
    // One character, and whether it was escaped: a `-` that was is itself and makes no range.
    next :: (set: string, at: int) -> c: u8, escaped: bool, after: int {
        c := set[at];
        if c != #char "\\" || at + 1 >= set.count return c, false, at + 1;
        c = set[at + 1];
        if c == #char "n" c = #char "\n";
        else if c == #char "t" c = #char "\t";
        else if c == #char "r" c = #char "\r";
        return c, true, at + 2;
    }
    i := 0;
    while i < set.count {
        lo, _, after := next(set, i);
        i = after;
        if i + 1 < set.count && set[i] == #char "-" {
            hi, _, end := next(set, i + 1);
            if hi < lo return result, tprint("tr: the range %-% is reversed", string.{1, *lo}, string.{1, *hi});
            for x: cast(int) lo..cast(int) hi array_add(*result, cast(u8) x);
            i = end;
        } else array_add(*result, lo);
    }
    return result, "";
}

make_tr_table :: (from: string, to: string, delete: bool) -> Tr_Table, error: string {
    table: Tr_Table;
    for 0..255 table.map[it] = cast(s16) it;
    a, error := expand_tr_set(from);
    if error return table, error;
    if delete {
        for a table.map[it] = -1;
        return table, "";
    }
    b, error2 := expand_tr_set(to);
    if error2 return table, error2;
    if !b return table, "tr: the second set is empty";
    for a table.map[it] = b[min(it_index, b.count - 1)];
    return table, "";
}

apply_tr :: (table: *Tr_Table, text: string) -> string {
    result := talloc_string(text.count);
    n := 0;
    for c: cast([] u8) text {
        m := table.map[c];
        if m < 0 continue;
        result[n] = cast(u8) m;
        n += 1;
    }
    result.count = n;
    return result;
}

Sed_Editor :: struct {
    params: Sed_Params;
    re: Line_Regex;
}

make_sed :: (params: Sed_Params) -> Sed_Editor, error: string {
    e: Sed_Editor;
    e.params = params;
    if params.regex {
        error: string;
        e.re, error = compile_regex(params.pattern);
        if error return e, error;
    } else if !params.pattern return e, "sed: empty pattern";
    return e, "";
}

free_sed :: (e: *Sed_Editor) {
    if e.params.regex free_line_regex(*e.re);
}

// In temporary storage.
apply_sed :: (e: *Sed_Editor, line: string) -> string {
    if e.params.regex return regex_replace(*e.re, line, e.params.replacement, e.params.all);
    if e.params.all return replace(line, e.params.pattern, e.params.replacement,, temp);
    at := find_index_from_left(line, e.params.pattern);
    if at < 0 return line;
    return tprint("%1%2%3", slice(line, 0, at), e.params.replacement, slice(line, at + e.params.pattern.count, line.count - at - e.params.pattern.count));
}
