// Question: when a #run has run other programs and printed, and then calls exit(1), does the process that started the
// compiler see exit code 1 and every line? This is what the build does when a test fails. The child compiler's output goes
// to a pipe, where a program that doesn't flush before exiting would lose its last lines.
#import "Basic";
#import "File";
#import "Process";
#import "System";

ID :: "run_exit_after_output";

LINES :: 200;

CHILD :: #string END
#import "Basic";
#import "Process";
#run {
    for 1..LINES {
        if it == 1 || it == LINES {
            #if OS == .WINDOWS result, output := run_command("cmd", "/c", "echo from-child", capture_and_return_output = true, timeout_ms = 20000);
            else               result, output := run_command("sh", "-c", "echo from-child", capture_and_return_output = true, timeout_ms = 20000);
            print("@@probe child % % bytes\n", result.exit_code, output.count);
        }
        print("@@probe line %\n", it);
    }
    exit(1);
}
main :: () {}
END

#run {
    dir := scratch_dir();
    source := tprint("%/fails.jai", dir);
    write_entire_file(source, tprint("LINES :: %;\n%", LINES, CHILD));
    result, output, error, timed_out := run_command(get_path_of_running_executable(), source, "-output_path", dir,
        "-exe", "fails", working_directory = dir, capture_and_return_output = true, timeout_ms = 60_000);
    lines := count_of(output, "@@probe line ") + count_of(error, "@@probe line ");
    children := count_of(output, "@@probe child 0 ") + count_of(error, "@@probe child 0 ");
    last := count_of(output, tprint("@@probe line %\n", LINES)) + count_of(error, tprint("@@probe line %\n", LINES));
    good := !timed_out && result.exit_code == 1 && lines == LINES && children == 2 && last == 1;
    print("% %: the child compiler exited %; % of % lines arrived, the last one %; % of 2 child programs reported\n",
          ifx good then "PASS" else "FAIL", ID, result.exit_code, lines, LINES, ifx last then "too" else "missing", children);
}

count_of :: (haystack: string, needle: string) -> int {
    n := 0;
    for i: 0..haystack.count - needle.count {
        match := true;
        for j: 0..needle.count-1 if haystack[i + j] != needle[j] { match = false; break; }
        if match n += 1;
    }
    return n;
}

here :: () -> string {
    dir := #filepath;
    if dir.count && dir[dir.count-1] != #char "/" && dir[dir.count-1] != #char "\\" return tprint("%/", dir);
    return dir;
}

scratch_dir :: () -> string {
    out := tprint("%.out", here());
    make_directory_if_it_does_not_exist(out);
    dir := tprint("%/%", out, ID);
    make_directory_if_it_does_not_exist(dir);
    return dir;
}

main :: () {}
