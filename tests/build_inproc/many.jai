// Compiles many of this repository's real programs inside one compiler run, each in a workspace, and prints what each one
// cost. It answers BUILD_PLAN.md's question whether the in-process design holds at this repository's size. A measuring
// tool for Jacket, not part of the build: to build today's test files as they are, it drives Jacket's own
// Extensions/Testing/Discovery plugin, the one `jacket test` uses.
//
//     jaic tests/build_inproc/many.jai - <out folder> [run] [rejects] [destroy] <library folder>...
//
// Each folder's tests/*.jai without a main are one program together, as `jacket test` builds them, and each
// examples/*.jai is one. With "rejects", so is each tests/compile_fail/*.jai, which must not compile. One line per program:
//     <ok|FAILED> <kind> <source> <compile ms> <memory of this compiler now, MB>
// The run stops by itself once this compiler holds 16 GB, or stop=<MB>. More words, for measuring where memory goes:
//     lean           ask only for type-checked declarations and procedures with notes (tests) or none (the rest)
//     cwd            work in each program's own folder while it compiles
//     times=<n>      compile each program n times
//     only=<text>    only programs whose source contains the text
// With "run", each test program also runs afterwards, and its last line of output is printed. "destroy" frees each
// workspace when it's done. child.sh compiles the same programs with one compiler each, for comparison.
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "Process";
#import "String";
#import "Sort";
#import "POSIX";
Discovery :: #import "Extensions/Testing/Discovery";

Build :: struct {
    kind: string;       // "test", "example" or "reject"
    source: string;     // the file, or for a test the folder of its files
    files: [..] string;
    import_dirs: [..] string;
    exe_name: string;
    ok: bool;
}

root: string;
out: string;
run_tests, rejects, destroy, lean, cwd: bool;
times := 1;
only := "";
memory_stop_mb := 16_000;
builds: [..] Build;

#run,stallable {
    set_build_options_dc(.{do_output = false});
    set_working_directory(#filepath);
    set_working_directory("../..");
    root = get_working_directory();
    if root.count && root[root.count-1] == #char "/" root.count -= 1;
    words := get_build_options().compile_time_command_line;
    if words.count < 2 { print("usage: many.jai - <out folder> [run] [rejects] [destroy] <library folder>...\n"); exit(2); }
    out = words[0];
    make_directory_if_it_does_not_exist(out, recursive = true);
    for array_view(words, 1) {
        if it == {
            case "run";       run_tests = true;
            case "rejects";   rejects = true;
            case "destroy";   destroy = true;
            case "lean";      lean = true;
            case "cwd";       cwd = true;
            case;
                if begins_with(it, "times=") times = string_to_int(slice(it, 6, it.count - 6));
                else if begins_with(it, "stop=") memory_stop_mb = string_to_int(slice(it, 5, it.count - 5));
                else if begins_with(it, "only=") only = slice(it, 5, it.count - 5);
                else add_library(it);
        }
    }

    start := seconds_since_init();
    failed := 0;
    done := 0;
    for * build: builds for 1..times {
        t := seconds_since_init();
        compile(build);
        done += 1;
        if !build.ok failed += 1;
        taken := cast(int) ((seconds_since_init() - t) * 1000);
        memory := memory_mb("VmRSS:");
        print("\n% % % % %\n", ifx build.ok then "ok" else "FAILED", build.kind, build.source, taken, memory);
        if memory > memory_stop_mb { print("=== stopped: over % MB\n", memory_stop_mb); break build; }
    }
    print("=== % programs, % failed, % ms, peak % MB\n", done, failed, cast(int) ((seconds_since_init() - start) * 1000), memory_mb("VmHWM:"));

    if run_tests for builds if it.kind == "test" && it.ok {
        result, output, error, timed_out := run_command(tprint("%/%", out, it.exe_name), working_directory = path_strip_filename(it.source),
            capture_and_return_output = true, timeout_ms = 120_000);
        print("ran % exit % %: %\n", it.source, result.exit_code, ifx timed_out then "timed out" else "", last_line(ifx output.count then output else error));
    }
}

add_library :: (folder: string) {
    // sqlite's nested modules have tests of their own but use sqlite's jacket.toml.
    home := folder;
    while !file_exists(tprint("%/%/jacket.toml", root, home)) home = path_strip_filename(home, true);
    paths: [..] string;
    for import_paths(tprint("%/%/jacket.toml", root, home)) array_add(*paths, tprint("%/%/%", root, home, it));

    tests: [..] string;
    for files_in(tprint("%/%/tests", root, folder), "") if !contains(read_entire_file(it), "main ::") array_add(*tests, it);
    if tests.count add(folder, "test", "all", tprint("%/%/tests", root, folder), tests, paths);
    for files_in(tprint("%/%/examples", root, folder), "main ::") add(folder, "example", path_basename(it), it, string.[it], paths);
    if rejects for files_in(tprint("%/%/tests/compile_fail", root, folder), "") add(folder, "reject", path_basename(it), it, string.[it], paths);
}

add :: (folder: string, kind: string, name: string, source: string, files: [] string, import_dirs: [..] string) {
    if only.count && !contains(source, only) return;
    b: Build;
    b.kind = kind;
    b.source = copy_string(source);
    array_add(*b.files, ..files);
    b.import_dirs = import_dirs;
    b.exe_name = tprint("%_%_%.bin", folder, kind, name);
    replace_chars(b.exe_name, "/", #char "_");
    array_add(*builds, b);
}

path_strip_filename :: (path: string, without_slash: bool) -> string {
    folder := path_strip_filename(path);
    if without_slash && folder.count && folder[folder.count-1] == #char "/" folder.count -= 1;
    return folder;
}

// The .jai files directly in a folder that contain text, in name order.
files_in :: (dir: string, text: string) -> [..] string {
    files, found: [..] string;
    if !file_exists(dir) return found;
    visit_files(dir, false, *files, (info: *File_Visit_Info, files: *[..] string) {
        if ends_with(info.short_name, ".jai") array_add(files, copy_string(info.full_name));
    });
    quick_sort(files, compare_strings);
    for files if !text.count || contains(read_entire_file(it), text) array_add(*found, it);
    return found;
}

// The import-path list of a jacket.toml.
import_paths :: (path: string) -> [..] string {
    found: [..] string;
    text := read_entire_file(path);
    for split(text, "\n") if begins_with(it, "import-path") {
        parts := split(it, "\"");
        for parts if it_index % 2 == 1 array_add(*found, it);
    }
    return found;
}

compile :: (b: *Build) {
    // A compiler started on a file runs that file's #run code in its folder. A workspace gets whatever folder the build is in.
    if cwd set_working_directory(path_strip_filename(b.files[0]));
    w := compiler_create_workspace(b.exe_name);
    plugin := Discovery.get_plugin();
    plugin.workspace = w;
    options := get_build_options(w);
    options.output_executable_name = b.exe_name;
    options.output_path = out;
    paths: [..] string;
    array_add(*paths, ..options.import_path);
    array_add(*paths, ..b.import_dirs);
    options.import_path = paths;
    options.text_output_flags = 0;
    if b.kind == "reject" options.output_type = .NO_OUTPUT;
    set_build_options(options, w);
    flags: Intercept_Flags;
    if b.kind == "test" plugin.before_intercept(plugin, *flags);
    if lean {
        flags |= .SKIP_EXPRESSIONS_WITHOUT_NOTES;
        if b.kind != "test" flags |= .SKIP_ALL;
    }
    compiler_begin_intercept(w, flags);
    for b.files add_build_file(it, w);
    while true {
        message := compiler_wait_for_message();
        if message.workspace != w continue;
        if b.kind == "test" plugin.message(plugin, message);
        if message.kind == .COMPLETE { b.ok = ((cast(*Message_Complete) message).error_code == .NONE) == (b.kind != "reject"); break; }
    }
    compiler_end_intercept(w);
    if destroy compiler_destroy_workspace(w);
}

// A line of /proc/self/status (Linux), in MB: VmRSS is this process now, VmHWM its highest so far.
memory_mb :: (name: string) -> int {
    // Through cat: read_entire_file asks for the file's size first, which is 0 in /proc.
    _, status := run_command("cat", tprint("/proc/%/status", getpid()), capture_and_return_output = true);
    for split(status, "\n") if begins_with(it, name) {
        kb := string_to_int(trim(slice(it, name.count, it.count - name.count)));
        return kb / 1024;
    }
    return 0;
}

last_line :: (text: string) -> string {
    last := "";
    for split(text, "\n") if trim(it).count last = trim(it);
    return last;
}

main :: () {}
