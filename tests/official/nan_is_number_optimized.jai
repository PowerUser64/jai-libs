// Question: in optimized code, is `d := x - x; return d == d;` false for a NaN and for both infinities, and true for numbers? audio-plugin's is_number is that, inlined and with no context. An optimizer that takes x - x for 0 would break it.
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "Process";

ID :: "nan_is_number_optimized";

// The bits come from an array that's written at run time, so nothing is known when compiling.
PROGRAM :: #string END
#import "Basic";
is_number :: inline (x: float64) -> bool #no_context { d := x - x; return d == d; }
usable :: inline (x: float64) -> bool #no_context { return is_number(x) && x >= 1 && x <= 1.0e7; }
bits: [9] u64;
main :: () {
    bits[0] = 0x7ff8_0000_0000_0000;    // NaN
    bits[1] = 0xfff8_0000_0000_0000;    // NaN, with its sign set
    bits[2] = 0x7ff0_0000_0000_0000;    // infinity
    bits[3] = 0xfff0_0000_0000_0000;    // -infinity
    bits[4] = 0;                        // 0
    bits[5] = 1;                        // the smallest denormal
    bits[6] = 0x7fef_ffff_ffff_ffff;    // the largest number
    bits[7] = 0xffef_ffff_ffff_ffff;    // and its negative
    bits[8] = 0x40e7_7000_0000_0000;    // 48000
    for * bits {
        x := (cast(*float64) it).*;
        as_value := is_number(x);
        by_if := false;
        if is_number(x) by_if = true;
        refused := !is_number(x);
        print("%1%2%3%4 ", cast(int) as_value, cast(int) by_if, cast(int) refused, cast(int) usable(x));
    }
}
END

// For each: is_number as a value, as a condition, under !, and beside && with two ordered comparisons.
WANTED :: "0010 0010 0010 0010 1100 1100 1100 1100 1101 ";

#run,stallable {
    dir := scratch_dir();
    w := compiler_create_workspace("probe_is_number");
    options := get_build_options(w);
    options.output_executable_name = "is_number";
    options.output_path = dir;
    set_optimization(*options, .OPTIMIZED);
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_string(PROGRAM, w);
    built := false;
    while true {
        message := compiler_wait_for_message();
        if message.workspace != w continue;
        if message.kind == .COMPLETE {
            complete := cast(*Message_Complete) message;
            built = complete.error_code == .NONE;
            break;
        }
    }
    compiler_end_intercept(w);
    if !built { print("FAIL %: the optimized workspace didn't build\n", ID); return; }
    exe := tprint("%/is_number", dir);
    if !file_exists(exe) exe = tprint("%/is_number.exe", dir);
    run, output := run_command(exe, capture_and_return_output = true, timeout_ms = 20_000);
    if run.exit_code == 0 && output == WANTED print("PASS %: %\n", ID, output);
    else print("FAIL %: exit %, got \"%\", wanted \"%\"\n", ID, run.exit_code, output, WANTED);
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
