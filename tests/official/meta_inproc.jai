// Question: does the build prototype that starts no compiler (meta/build_inproc.jai) give its expected results? Its verdict is
// the last line of its results file, not its exit code: the fixture has a library that doesn't compile on purpose, so
// the compiler exits 1 even when everything matches.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "System";

ID :: "meta_inproc";

#load "helpers/meta_copy.jai";

#run {
    copy, ok := copy_meta(here());
    if !ok { print("FAIL %: couldn't copy meta/ into .out/\n", ID); return; }
    result, output, error, timed_out := run_command(get_path_of_running_executable(), "build_inproc.jai", "-", "all",
        working_directory = copy.meta, capture_and_return_output = true, timeout_ms = 240_000);
    text, read_ok := read_entire_file(tprint("%/.out/inproc/results.txt", copy.meta));
    if !read_ok { print("FAIL %: exit %, timed out %, no results file\n", ID, result.exit_code, timed_out); return; }
    matches := has_text(text, "matches fixture/expected.txt: yes");
    arrived := has_text(output, "matches fixture/expected.txt: yes") || has_text(error, "matches fixture/expected.txt: yes");
    print("% %: % result lines, matching: %; the summary line also arrived through the pipe: %; exit % (1 expected)\n",
          ifx matches then "PASS" else "FAIL", ID, result_lines(text).count, matches, arrived, result.exit_code);
}

has_text :: (haystack: string, needle: string) -> bool {
    for i: 0..haystack.count - needle.count {
        at: string;
        at.data = haystack.data + i;
        at.count = needle.count;
        if at == needle return true;
    }
    return false;
}

here :: () -> string {
    dir := #filepath;
    if dir.count && dir[dir.count-1] != #char "/" && dir[dir.count-1] != #char "\\" return tprint("%/", dir);
    return dir;
}

main :: () {}
