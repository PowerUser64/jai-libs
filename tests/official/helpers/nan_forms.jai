// What the nan_form_* probes share. Each asks one form of comparison: the file that loads this has ID, FORM (an expression of x and y) and WANTED (a digit for each of PAIRS: what
// IEEE 754 says). The form is used as the condition of an if, a while and an ifx, as an argument, as a value and in `if ... return`, as guards have it, for float64 and float32, in a program built without optimization
// and in an optimized one. The program writes the numbers' bits while it runs, so that nothing can be worked out when compiling, and answers with integers that it sets in the branch taken.
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "Process";

PAIRS :: string.["nan,1", "1,nan", "nan,nan", "1,1", "1,2", "-1,1"];

PROGRAM :: #string END
#import "Basic";
take :: (b: bool) -> int { if b return 1; return 0; }
leave_early :: (x: $T, y: T) -> int {
    if FORM return 1;
    return 0;
}
ask :: (x: $T, y: T) {
    by_if, by_while, by_ifx, by_argument, by_value: int;
    if FORM by_if = 1;
    while FORM { by_while = 1; break; }
    by_ifx = ifx FORM then 1 else 0;
    by_argument = take(FORM);
    value := FORM;
    if value by_value = 1;
    print("%1%2%3%4%5%6 ", by_if, by_while, by_ifx, by_argument, by_value, leave_early(x, y));
}
bits64: [4] u64;
bits32: [4] u32;
main :: () {
    words := get_command_line_arguments();
    n := cast(u64) words.count;  // 1, and not known when compiling
    bits64[0] = 0x7ff8_0000_0000_0000 * n;  // NaN
    bits64[1] = 0x3ff0_0000_0000_0000 * n;  // 1
    bits64[2] = 0x4000_0000_0000_0000 * n;  // 2
    bits64[3] = 0xbff0_0000_0000_0000 * n;  // -1
    bits32[0] = cast(u32) (0x7fc0_0000 * n);
    bits32[1] = cast(u32) (0x3f80_0000 * n);
    bits32[2] = cast(u32) (0x4000_0000 * n);
    bits32[3] = cast(u32) (0xbf80_0000 * n);
    xs := int.[0, 1, 0, 1, 1, 3];
    ys := int.[1, 0, 0, 1, 2, 1];
    for i: 0..5 ask((cast(*float64) *bits64[xs[i]]).*, (cast(*float64) *bits64[ys[i]]).*);
    for i: 0..5 ask((cast(*float32) *bits32[xs[i]]).*, (cast(*float32) *bits32[ys[i]]).*);
}
END

USES :: string.["if", "while", "ifx", "argument", "value", "return"];

ask_form :: () {
    dir := scratch_dir();
    answers, wrong: int;
    lines: [..] string;
    for optimized: 0..1 {
        how := ifx optimized then "optimized" else "unoptimized";
        output, problem := build_and_run(dir, how, optimized == 1);
        if !problem.count && output.count != 2 * PAIRS.count * (USES.count + 1) problem = tprint("its program printed % bytes", output.count);
        if problem.count { wrong += 1; array_add(*lines, tprint("%: %", how, problem)); continue; }
        for type: 0..1 for pair: 0..PAIRS.count-1 {
            b: String_Builder;
            bad := 0;
            for use: 0..USES.count-1 {
                digit := output[(type * PAIRS.count + pair) * (USES.count + 1) + use];
                answers += 1;
                if digit != WANTED[pair] bad += 1;
                print_to_builder(*b, " % %", USES[use], ifx digit == #char "1" then 1 else 0);
            }
            wrong += bad;
            array_add(*lines, tprint("% % (%):%, wanted %", how, ifx type == 0 then "float64" else "float32", PAIRS[pair],
                builder_to_string(*b), ifx WANTED[pair] == #char "1" then 1 else 0));
            if bad lines[lines.count-1] = tprint("% WRONG", lines[lines.count-1]);
        }
    }
    print("% %: `%`, % of % answers wrong\n", ifx wrong then "FAIL" else "PASS", ID, FORM, wrong, answers);
    for lines print("INFO %: %\n", ID, it);
}

build_and_run :: (dir: string, name: string, optimized: bool) -> output: string, problem: string {
    w := compiler_create_workspace("probe_nan_form");
    options := get_build_options(w);
    options.output_executable_name = name;
    options.output_path = dir;
    if optimized set_optimization(*options, .OPTIMIZED);
    set_build_options(options, w);
    compiler_begin_intercept(w);
    b: String_Builder;
    mark :: "FORM";
    at := 0;
    while at < PROGRAM.count {  // PROGRAM with the form in place of its name
        here := at + mark.count <= PROGRAM.count;
        if here for i: 0..mark.count-1 if PROGRAM[at + i] != mark[i] { here = false; break; }
        if here { append(*b, FORM); at += mark.count; }
        else    { print_character(*b, PROGRAM[at]); at += 1; }
    }
    add_build_string(builder_to_string(*b), w);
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
    if !built return "", "it didn't build";
    exe := tprint("%/%", dir, name);
    if !file_exists(exe) exe = tprint("%.exe", exe);
    run, output := run_command(exe, capture_and_return_output = true, timeout_ms = 20_000);
    if run.exit_code != 0 return "", tprint("its program ended with %", run.exit_code);
    return output, "";
}

print_character :: (b: *String_Builder, c: u8) {
    one: string;
    byte := c;
    one.data = *byte;
    one.count = 1;
    append(b, one);
}

scratch_dir :: () -> string {
    dir := #filepath;  // helpers/
    if dir.count && (dir[dir.count-1] == #char "/" || dir[dir.count-1] == #char "\\") dir.count -= 1;
    while dir.count && dir[dir.count-1] != #char "/" && dir[dir.count-1] != #char "\\" dir.count -= 1;
    out := tprint("%.out", dir);
    make_directory_if_it_does_not_exist(out);
    folder := tprint("%/%", out, ID);
    make_directory_if_it_does_not_exist(folder);
    return folder;
}
