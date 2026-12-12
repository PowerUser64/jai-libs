// Shared by the meta_* probes. Each works on a fresh copy of ../meta (the build prototype) under .out/<id>/copy_<n>/, so
// nothing is written in meta/ itself, nothing is deleted, and no earlier run's files are there. The loading probe imports
// Basic, File, File_Utilities, Process and System, and defines ID.

Meta_Copy :: struct {
    root: string;            // .out/<id>/copy_<n>
    meta: string;            // root + "/meta"
    copied: [..] string;     // paths relative to root
}

copy_meta :: (kit: string) -> Meta_Copy, bool {
    copy: Meta_Copy;
    out := tprint("%.out", kit);
    make_directory_if_it_does_not_exist(out);
    dir := tprint("%/%", out, ID);
    make_directory_if_it_does_not_exist(dir);
    n := 1;
    while file_exists(tprint("%/copy_%/meta/build_meta.jai", dir, n)) n += 1;
    copy.root = copy_string(tprint("%/copy_%", dir, n));
    copy.meta = copy_string(tprint("%/meta", copy.root));
    make_directory_if_it_does_not_exist(copy.root);
    ok := copy_folder(*copy, tprint("%meta", kit), "meta");
    return copy, ok;
}

// Copies files and folders, leaving out names that a run of the prototype makes.
copy_folder :: (copy: *Meta_Copy, from: string, relative: string) -> bool {
    make_directory_if_it_does_not_exist(tprint("%/%", copy.root, relative));
    entries: Entries;
    list_folder(from, *entries);
    ok := true;
    for entries.files {
        text, read_ok := read_entire_file(tprint("%/%", from, it));
        path := copy_string(tprint("%/%", relative, it));
        if !read_ok || !write_entire_file(tprint("%/%", copy.root, path), text) ok = false;
        array_add(*copy.copied, path);
    }
    for entries.folders {
        if it == ".out" || it == ".build" continue;
        if !copy_folder(copy, copy_string(tprint("%/%", from, it)), copy_string(tprint("%/%", relative, it))) ok = false;
    }
    return ok;
}

Entries :: struct { files: [..] string; folders: [..] string; }

list_folder :: (path: string, entries: *Entries) {
    visit_files(path, false, entries, (info: *File_Visit_Info, entries: *Entries) {
        if info.is_directory array_add(*entries.folders, copy_string(info.short_name));
        else array_add(*entries.files, copy_string(info.short_name));
    }, visit_directories = true, follow_directory_symlinks = false);
}

// Runs "<this compiler> build_meta.jai - <words>" from inside the copy, as a person would.
run_meta :: (copy: Meta_Copy, words: ..string) -> (output: string, exit_code: int) {
    command: [..] string;
    array_add(*command, get_path_of_running_executable(), "build_meta.jai", "-");
    array_add(*command, ..words);
    result, output, error, timed_out := run_command(..command, working_directory = copy.meta,
        capture_and_return_output = true, timeout_ms = 240_000);
    if timed_out return output, -1000;
    return output, result.exit_code;
}

// Compares the PASS, FAIL and LIB lines in what the command printed with the expected ones, in any order, and prints this
// probe's line. Every one of these commands should exit 0.
check_meta :: (kit: string, expected: [] string, words: ..string) {
    copy, ok := copy_meta(kit);
    if !ok { print("FAIL %: couldn't copy meta/ into .out/\n", ID); return; }
    output, code := run_meta(copy, ..words);
    got := result_lines(output);
    missing, unexpected: int;
    first := "";
    for expected if !has_line(got, it) { missing += 1; if !first.count first = tprint("; first missing: %", it); }
    for got if !has_line(expected, it) unexpected += 1;
    if code == 0 && !missing && !unexpected && got.count == expected.count
        print("PASS %: expected lines: %, nothing else, exit 0\n", ID, expected.count);
    else print("FAIL %: exit %, % lines, % missing, % unexpected%\n", ID, code, got.count, missing, unexpected, first);
}

result_lines :: (text: string) -> [..] string {
    lines: [..] string;
    start := 0;
    for i: 0..text.count {
        if i < text.count && text[i] != #char "\n" continue;
        line: string;
        line.data = text.data + start;
        line.count = i - start;
        if line.count && line[line.count-1] == #char "\r" line.count -= 1;
        if starts(line, "PASS ") || starts(line, "FAIL ") || starts(line, "LIB ") array_add(*lines, line);
        start = i + 1;
    }
    return lines;
}

has_line :: (lines: [] string, line: string) -> bool {
    for lines if it == line return true;
    return false;
}

starts :: (s: string, prefix: string) -> bool {
    if s.count < prefix.count return false;
    for i: 0..prefix.count-1 if s[i] != prefix[i] return false;
    return true;
}
