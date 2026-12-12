// Question: how much memory does one compiler run keep for each program it has built in a workspace? Jacket frees almost
// nothing (README, round 6), which decides how many programs one build run may compile. Linux only: it reads /proc.
// (In round 6 this had `%%` in a tprint, which the official compiler doesn't take for a percent sign.)
// Builds 40 small programs; prints this compiler's resident memory before, and after 1, 10, 20 and 40.
#import "Basic";
#import "Compiler";
#import "File";
#import "Process";
#if OS == .LINUX #import "POSIX";

ID :: "ws_memory";

#load "helpers/ws_build.jai";

#run,stallable {
    #if OS == .LINUX {
        dir := scratch_dir();
        before := memory_mb();
        at: [4] int;
        n := 0;
        for 1..40 {
            source := tprint("#import \"Basic\";\n#import \"Math\";\nNUMBER :: %;\nmain :: () { for 1..NUMBER print(\"%\", it); }\n", it, "%");
            if !build_text("small", source, dir) { print("FAIL %: program % didn't build\n", ID, it); return; }
            if it == 1 || it == 10 || it == 20 || it == 40 { at[n] = memory_mb(); n += 1; }
        }
        print("INFO %: resident MB before %, after 1 program %, 10: %, 20: %, 40: %\n", ID, before, at[0], at[1], at[2], at[3]);
    } else print("INFO %: not this platform (Linux only), skipped on %\n", ID, OS);
}

#if OS == .LINUX {
    memory_mb :: () -> int {
        result, output := run_command("cat", tprint("/proc/%/status", getpid()), capture_and_return_output = true, timeout_ms = 20_000);
        NAME :: "VmRSS:";
        for i: 0..output.count - NAME.count - 1 {
            at: string;
            at.data = output.data + i;
            at.count = NAME.count;
            if at != NAME continue;
            kb := 0;
            for j: i + NAME.count..output.count-1 {
                c := output[j];
                if c == #char "\n" break;
                if c >= #char "0" && c <= #char "9" kb = kb * 10 + (c - #char "0");
            }
            return kb / 1024;
        }
        return -1;
    }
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
