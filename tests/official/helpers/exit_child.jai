// Shared by the exit_* probes. Each writes a child source whose #run leaves a marker file at each stage and ends with
// exit(7), a code no compile error gives, and compiles it with a second run of this compiler through a pipe. The markers
// tell a child that didn't compile from one that ran and lost its output. The loading probe imports Basic, File,
// File_Utilities, Process and System.

CHILD_HEAD :: #string END
#import "Basic";
#import "File";
#import "Process";
mark :: (stage: string) { write_entire_file(tprint("%/%.txt", DIR, stage), "reached"); }
END

// `body` is what the child's #run does between its first marker and its last. It prints `expected` lines that start with
// "@@probe line ".
check_exit_child :: (id: string, dir: string, body: string, expected: int) {
    started_file := tprint("%/started.txt", dir);
    ended_file := tprint("%/ended.txt", dir);
    for string.[started_file, ended_file] if file_exists(it) file_delete(it);
    source := tprint("%/child.jai", dir);
    b: String_Builder;
    print_to_builder(*b, "DIR :: \"%\";\n", dir);
    append(*b, CHILD_HEAD);
    append(*b, "#run {\n    mark(\"started\");\n");
    append(*b, body);
    append(*b, "    mark(\"ended\");\n    exit(7);\n}\nmain :: () {}\n");
    write_entire_file(source, builder_to_string(*b));

    result, output, error, timed_out := run_command(get_path_of_running_executable(), source, "-output_path", dir,
        "-exe", "child", working_directory = dir, capture_and_return_output = true, timeout_ms = 60_000);
    started := file_exists(started_file);
    ended := file_exists(ended_file);
    on_output := count_lines(output);
    on_error := count_lines(error);
    if timed_out {
        print("FAIL %: the child compiler was still running after 60 s (its #run started %, reached its end %)\n", id, started, ended);
    } else if !started {
        print("FAIL %: NO ANSWER: the child's #run never started, so its source didn't compile (child compiler exit %)\n", id, result.exit_code);
        print("%\n%\n", output, error);  // the driver shows this in verbose mode only
    } else if !ended {
        print("FAIL %: NO ANSWER: the child's #run started but stopped before its end (child compiler exit %)\n", id, result.exit_code);
        print("%\n%\n", output, error);
    } else {
        good := result.exit_code == 7 && on_output + on_error == expected;
        print("% %: the child's #run started and reached its end; exit % (7 wanted); % of % lines arrived (% on standard output, % on standard error)\n",
              ifx good then "PASS" else "FAIL", id, result.exit_code, on_output + on_error, expected, on_output, on_error);
    }
}

count_lines :: (text: string) -> int {
    prefix := "@@probe line ";
    n := 0;
    at_line_start := true;
    for i: 0..text.count-1 {
        if at_line_start && text[i] == #char "@" && text.count - i >= prefix.count {
            match := true;
            for j: 0..prefix.count-1 if text[i + j] != prefix[j] { match = false; break; }
            if match n += 1;
        }
        at_line_start = text[i] == #char "\n";
    }
    return n;
}
