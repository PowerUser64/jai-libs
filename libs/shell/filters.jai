// SPDX-License-Identifier: MIT
// Jai stages in a pipeline: readers and writers over pipes, line helpers, and the text built-ins as stages.

// The input of a filter stage. [read_line] and [read_chunk] return views into its buffer, valid until the next read.
Shell_Reader :: struct {
    fd: Fd;
    data: [..] u8;
    start: int;
    scanned: int;   // bytes after `start` known to hold no newline
    eof: bool;
    stop: *bool;    // set when the job gives up on its pipes (a timeout or a kill); reads then end
}

// The output of a filter stage, buffered. `closed` turns true when the next stage stopped reading (as `head` does);
// a filter should then stop, which isn't an error.
Shell_Writer :: struct {
    fd: Fd;
    buffer: [..] u8;
    closed: bool;
    stop: *bool;
}

// The next line, without its "\n" (or "\r\n"); `ok` is false at the end of the input. A last line without a newline
// is still a line.
read_line :: (r: *Shell_Reader) -> line: string, ok: bool {
    while true {
        for i: r.start + r.scanned..r.data.count-1 {
            if r.data[i] == #char "\n" {
                line := string.{i - r.start, r.data.data + r.start};
                r.start = i + 1;
                r.scanned = 0;
                if line && line[line.count-1] == #char "\r" line.count -= 1;
                return line, true;
            }
        }
        r.scanned = r.data.count - r.start;
        if r.eof {
            r.scanned = 0;
            if r.start < r.data.count {
                line := string.{r.data.count - r.start, r.data.data + r.start};
                r.start = r.data.count;
                if line && line[line.count-1] == #char "\r" line.count -= 1;
                return line, true;
            }
            return "", false;
        }
        fill(r);
    }
    return "", false;
}

// The next piece of input, of whatever size arrived; `ok` is false at the end.
read_chunk :: (r: *Shell_Reader) -> string, ok: bool {
    if r.start >= r.data.count {
        if r.eof return "", false;
        fill(r);
        if r.start >= r.data.count return "", false;
    }
    chunk := string.{r.data.count - r.start, r.data.data + r.start};
    r.start = r.data.count;
    r.scanned = 0;
    return chunk, true;
}

// The rest of the input as one string, from `context.allocator`.
read_all :: (r: *Shell_Reader) -> string {
    builder: String_Builder;
    while true {
        chunk, ok := read_chunk(r);
        if !ok break;
        append(*builder, chunk);
    }
    return builder_to_string(*builder);
}

// Writes text; `false` once the reader has gone.
write :: (w: *Shell_Writer, text: string) -> bool {
    if w.closed return false;
    array_add(*w.buffer, ..cast([] u8) text);
    if w.buffer.count >= 65536 return flush(w);
    return true;
}

// Writes text and a newline.
write_line :: (w: *Shell_Writer, text: string) -> bool {
    if !write(w, text) return false;
    return write(w, "\n");
}

flush :: (w: *Shell_Writer) -> bool {
    if w.closed return false;
    if w.buffer.count && !os_write_all_stoppable(w.fd, w.buffer.data, w.buffer.count, w.stop) w.closed = true;
    w.buffer.count = 0;
    return !w.closed;
}

// A stage keeping the lines for which `keep` is true, as `grep` does with a test written in Jai. It runs on its own
// thread, so `keep` must not touch the caller's temporary storage.
//
// ```jai
// is_even :: (line: string) -> bool { n, ok := string_to_int(line); return ok && n % 2 == 0; }
// text, error := output(system_shell("echo 1&& echo 2&& echo 3&& echo 4") | filter_lines(is_even));
// assert(!error && text == "2\n4");
// free(text);
// ```
filter_lines :: (keep: (line: string) -> bool) -> Shell_Filter {
    return .{proc = run_filter_lines, name = "filter_lines", user_proc = cast(*void) keep};
}

// As above, with user data: `keep(line, data)`.
filter_lines :: (keep: (line: string, data: *$T) -> bool, data: *T) -> Shell_Filter {
    return .{proc = run_filter_lines_data, name = "filter_lines", user_proc = cast(*void) keep, data = data};
}

// A stage writing `change(line)` for each line. The returned text may be temporary: temporary storage on the
// stage's thread is reset after each line.
map_lines :: (change: (line: string) -> string) -> Shell_Filter {
    return .{proc = run_map_lines, name = "map_lines", user_proc = cast(*void) change};
}

map_lines :: (change: (line: string, data: *$T) -> string, data: *T) -> Shell_Filter {
    return .{proc = run_map_lines_data, name = "map_lines", user_proc = cast(*void) change, data = data};
}

// A stage that sees every line and writes nothing, to count or collect in Jai: the last stage of a pipeline that
// consumes its input. `data` is shared with the caller's thread: read it after the pipeline ends.
each_line :: (use: (line: string, data: *$T), data: *T) -> Shell_Filter {
    return .{proc = run_each_line, name = "each_line", user_proc = cast(*void) use, data = data};
}

// A stage running any procedure over the reader and writer. Return an error to fail the stage.
stage :: (proc: (input: *Shell_Reader, output: *Shell_Writer, data: *$T) -> error: string, data: *T, name := "stage") -> Shell_Filter {
    return .{proc = run_stage, name = name, user_proc = cast(*void) proc, data = data};
}

// `tee`: passes its input on unchanged and also writes it to `path` (appending with `append`).
tee :: (path: string, append := false) -> Shell_Filter {
    params := New(Tee_Params,, temp);
    params.* = .{path, append};
    return .{proc = run_tee, name = tprint("tee %", path), data = params};
}

// The text built-ins as stages: the same options as their forms on `[] string` in text.jai.

grep :: (pattern: string, regex := false, ignore_case := false, invert := false, line_numbers := false) -> Shell_Filter {
    params := New(Grep_Params,, temp);
    params.* = .{pattern, regex, ignore_case, invert, line_numbers};
    return .{proc = run_grep, name = tprint("grep %", pattern), data = params};
}

head :: (count: int) -> Shell_Filter {
    return .{proc = run_head, name = tprint("head -n %", count), data = cast(*void) count};
}

tail :: (count: int) -> Shell_Filter {
    return .{proc = run_tail, name = tprint("tail -n %", count), data = cast(*void) count};
}

sort :: (numeric := false, reverse := false, unique := false) -> Shell_Filter {
    params := New(Sort_Params,, temp);
    params.* = .{numeric, reverse, unique};
    return .{proc = run_sort, name = "sort", data = params};
}

uniq :: (count := false) -> Shell_Filter {
    return .{proc = run_uniq, name = "uniq", data = cast(*void) cast(int) count};
}

// Writes one line: "lines words bytes".
wc :: () -> Shell_Filter {
    return .{proc = run_wc, name = "wc"};
}

cut :: (fields: [] int, delimiter := "\t") -> Shell_Filter {
    params := New(Cut_Params,, temp);
    params.* = .{array_copy(fields,, temp), delimiter};
    return .{proc = run_cut, name = "cut", data = params};
}

tr :: (from: string, to: string) -> Shell_Filter {
    params := New(Tr_Params,, temp);
    params.* = .{from, to, false};
    return .{proc = run_tr, name = tprint("tr % %", from, to), data = params};
}

// `tr -d`.
tr_delete :: (chars: string) -> Shell_Filter {
    params := New(Tr_Params,, temp);
    params.* = .{chars, "", true};
    return .{proc = run_tr, name = tprint("tr -d %", chars), data = params};
}

// `sed 's/pattern/replacement/g'` per line: fixed text unless `regex`; with `regex`, `$1` and `${name}` in the
// replacement are groups. Only the first match per line unless `all`.
sed :: (pattern: string, replacement: string, regex := false, all := true) -> Shell_Filter {
    params := New(Sed_Params,, temp);
    params.* = .{pattern, replacement, regex, all};
    return .{proc = run_sed, name = tprint("sed %", pattern), data = params};
}

#scope_module

Tee_Params :: struct { path: string; append: bool; }
Grep_Params :: struct { pattern: string; regex: bool; ignore_case: bool; invert: bool; line_numbers: bool; }
Sort_Params :: struct { numeric: bool; reverse: bool; unique: bool; }
Cut_Params :: struct { fields: [] int; delimiter: string; }
Tr_Params :: struct { from: string; to: string; delete: bool; }
Sed_Params :: struct { pattern: string; replacement: string; regex: bool; all: bool; }

fill :: (r: *Shell_Reader) {
    if r.start > 0 {
        remaining := r.data.count - r.start;
        if remaining memcpy(r.data.data, r.data.data + r.start, remaining);
        r.data.count = remaining;
        r.start = 0;
    }
    array_reserve(*r.data, r.data.count + 65536);
    n := os_read_stoppable(r.fd, r.data.data + r.data.count, 65536, r.stop);
    if n <= 0 { r.eof = true; return; }
    r.data.count += n;
}

run_filter_lines :: (input: *Shell_Reader, output: *Shell_Writer, f: *Shell_Filter) -> string {
    keep := cast((line: string) -> bool) f.user_proc;
    while true {
        line, ok := read_line(input);
        if !ok break;
        if keep(line) && !write_line(output, line) break;
        reset_temporary_storage();
    }
    return "";
}

run_filter_lines_data :: (input: *Shell_Reader, output: *Shell_Writer, f: *Shell_Filter) -> string {
    keep := cast((line: string, data: *void) -> bool) f.user_proc;
    while true {
        line, ok := read_line(input);
        if !ok break;
        if keep(line, f.data) && !write_line(output, line) break;
        reset_temporary_storage();
    }
    return "";
}

run_map_lines :: (input: *Shell_Reader, output: *Shell_Writer, f: *Shell_Filter) -> string {
    change := cast((line: string) -> string) f.user_proc;
    while true {
        line, ok := read_line(input);
        if !ok break;
        if !write_line(output, change(line)) break;
        reset_temporary_storage();
    }
    return "";
}

run_map_lines_data :: (input: *Shell_Reader, output: *Shell_Writer, f: *Shell_Filter) -> string {
    change := cast((line: string, data: *void) -> string) f.user_proc;
    while true {
        line, ok := read_line(input);
        if !ok break;
        if !write_line(output, change(line, f.data)) break;
        reset_temporary_storage();
    }
    return "";
}

run_each_line :: (input: *Shell_Reader, output: *Shell_Writer, f: *Shell_Filter) -> string {
    use := cast((line: string, data: *void)) f.user_proc;
    while true {
        line, ok := read_line(input);
        if !ok break;
        use(line, f.data);
        reset_temporary_storage();
    }
    return "";
}

run_stage :: (input: *Shell_Reader, output: *Shell_Writer, f: *Shell_Filter) -> string {
    proc := cast((input: *Shell_Reader, output: *Shell_Writer, data: *void) -> string) f.user_proc;
    return proc(input, output, f.data);
}

run_tee :: (input: *Shell_Reader, output: *Shell_Writer, f: *Shell_Filter) -> string {
    params := cast(*Tee_Params) f.data;
    fd, error := os_open_write(params.path, params.append);
    if error return error;
    defer os_close(*fd);
    file_ok := true;
    while true {
        chunk, ok := read_chunk(input);
        if !ok break;
        if file_ok && !os_write_all(fd, chunk.data, chunk.count) file_ok = false;
        write(output, chunk);   // keep copying to the file even if the next stage stopped
    }
    if !file_ok return tprint("writing % failed", params.path);
    return "";
}

Line_Matcher :: struct {
    params: Grep_Params;
    re: Regex.Regex;
    lowered: string;
}

make_matcher :: (params: Grep_Params) -> Line_Matcher, error: string {
    m: Line_Matcher;
    m.params = params;
    if params.regex {
        options: Regex.Options;
        options.case_insensitive = params.ignore_case;
        ok: bool;
        error: Regex.Error;
        m.re, ok, error = Regex.compile(params.pattern, options);
        if !ok return m, tprint("bad regular expression %", params.pattern);
    } else if params.ignore_case {
        m.lowered = to_lower_copy(params.pattern);
    }
    return m, "";
}

free_matcher :: (m: *Line_Matcher) {
    if m.params.regex Regex.free_regex(*m.re);
    free(m.lowered);
}

matches :: (m: *Line_Matcher, line: string) -> bool {
    found: bool;
    if m.params.regex found = Regex.is_match(*m.re, line);
    else if m.params.ignore_case found = contains_nocase(line, m.lowered);
    else found = contains(line, m.params.pattern);
    return found != m.params.invert;
}

contains_nocase :: (text: string, lowered_pattern: string) -> bool {
    if lowered_pattern.count == 0 return true;
    for i: 0..text.count - lowered_pattern.count {
        all := true;
        for j: 0..lowered_pattern.count-1 {
            if to_lower(text[i + j]) != lowered_pattern[j] { all = false; break; }
        }
        if all return true;
    }
    return false;
}

run_grep :: (input: *Shell_Reader, output: *Shell_Writer, f: *Shell_Filter) -> string {
    params := cast(*Grep_Params) f.data;
    m, error := make_matcher(params.*);
    if error return error;
    defer free_matcher(*m);
    number := 0;
    while true {
        line, ok := read_line(input);
        if !ok break;
        number += 1;
        if !matches(*m, line) continue;
        if params.line_numbers write(output, tprint("%:", number));
        if !write_line(output, line) break;
        reset_temporary_storage();
    }
    return "";
}

run_head :: (input: *Shell_Reader, output: *Shell_Writer, f: *Shell_Filter) -> string {
    count := cast(int) f.data;
    for 1..count {
        line, ok := read_line(input);
        if !ok break;
        if !write_line(output, line) break;
    }
    return "";
}

run_tail :: (input: *Shell_Reader, output: *Shell_Writer, f: *Shell_Filter) -> string {
    count := cast(int) f.data;
    if count <= 0 { while read_chunk(input) {} return ""; }
    ring := NewArray(count, string);
    defer { for ring free(it); array_free(ring); }
    total := 0;
    while true {
        line, ok := read_line(input);
        if !ok break;
        slot := total % count;
        free(ring[slot]);
        ring[slot] = copy_string(line);
        total += 1;
    }
    first := max(0, total - count);
    for first..total-1 if !write_line(output, ring[it % count]) break;
    return "";
}

collect_lines :: (input: *Shell_Reader) -> [..] string {
    result: [..] string;
    while true {
        line, ok := read_line(input);
        if !ok break;
        array_add(*result, copy_string(line));
    }
    return result;
}

run_sort :: (input: *Shell_Reader, output: *Shell_Writer, f: *Shell_Filter) -> string {
    params := cast(*Sort_Params) f.data;
    all := collect_lines(input);
    defer free_lines(*all);
    sorted := sort_lines(all, params.numeric, params.reverse, params.unique);
    defer free_lines(*sorted);
    for sorted if !write_line(output, it) break;
    return "";
}

run_uniq :: (input: *Shell_Reader, output: *Shell_Writer, f: *Shell_Filter) -> string {
    with_count := cast(int) f.data != 0;
    previous: [..] u8;
    defer array_free(previous);
    run := 0;
    emit :: () #expand {
        text := string.{previous.count, previous.data};
        if with_count write(output, tprint("%1 ", formatInt(run, minimum_digits = 1, padding = #char " ")));
        write_line(output, text);
    }
    while true {
        line, ok := read_line(input);
        if !ok break;
        if run > 0 && line == string.{previous.count, previous.data} { run += 1; continue; }
        if run > 0 emit();
        if output.closed break;
        previous.count = 0;
        array_add(*previous, ..cast([] u8) line);
        run = 1;
        reset_temporary_storage();
    }
    if run > 0 && !output.closed emit();
    return "";
}

run_wc :: (input: *Shell_Reader, output: *Shell_Writer, f: *Shell_Filter) -> string {
    counts: Shell_Counts;
    in_word := false;
    while true {
        chunk, ok := read_chunk(input);
        if !ok break;
        count_into(*counts, chunk, *in_word);
    }
    write_line(output, tprint("% % %", counts.lines, counts.words, counts.bytes));
    return "";
}

run_cut :: (input: *Shell_Reader, output: *Shell_Writer, f: *Shell_Filter) -> string {
    params := cast(*Cut_Params) f.data;
    while true {
        line, ok := read_line(input);
        if !ok break;
        if !write_line(output, cut_line(line, params.fields, params.delimiter)) break;
        reset_temporary_storage();
    }
    return "";
}

run_tr :: (input: *Shell_Reader, output: *Shell_Writer, f: *Shell_Filter) -> string {
    params := cast(*Tr_Params) f.data;
    table, error := make_tr_table(params.from, params.to, params.delete);
    if error return error;
    while true {
        chunk, ok := read_chunk(input);
        if !ok break;
        if !write(output, apply_tr(*table, chunk)) break;
        reset_temporary_storage();
    }
    return "";
}

run_sed :: (input: *Shell_Reader, output: *Shell_Writer, f: *Shell_Filter) -> string {
    params := cast(*Sed_Params) f.data;
    editor, error := make_sed(params.*);
    if error return error;
    defer free_sed(*editor);
    while true {
        line, ok := read_line(input);
        if !ok break;
        if !write_line(output, apply_sed(*editor, line)) break;
        reset_temporary_storage();
    }
    return "";
}
