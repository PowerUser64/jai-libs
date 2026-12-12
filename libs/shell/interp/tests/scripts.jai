// script_start and the launcher, with real scripts under the interpreter. `jaic` must be on PATH.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "shell";
#load "../../tests/helper/scratch.jai";

SCRIPT :: #filepath;

// Checks that the first line names the folder this test marked, and that the rest is `want`.
check_output :: (text: string, want: string, loc := #caller_location) {
    l := split_lines(text);
    defer free_lines(*l);
    expect(l.count > 0 && file_exists(tprint("%/mark", l[0])), text, loc = loc);
    if !l.count return;
    arguments := join(..array_view(l, 1), "\n",, temp);
    expect_equal(arguments, want, loc = loc);
}

scripts_go_back_to_where_they_were_started :: (t: *Test) {
    // jaic runs a script from the script's folder, whatever the shell's was, and script_start undoes that. The launcher
    // passes JAI_SHELL_START_DIR. A shell's PWD would do without it, except on Windows, where its shells don't set one.
    dir := scratch(t);
    write_text(tprint("%/mark", dir), "");
    for name: string.["JAI_SHELL_START_DIR", "PWD"] for argument: string.["", "a b"] {
        c := cmd("jaic", tprint("%helper/script.jai", SCRIPT), "-interp");
        if argument add_args(*c, "--", argument);
        c.dir = dir;
        set_env(*c, "JAI_SHELL_START_DIR", ifx name == "PWD" then "" else dir);
        set_env(*c, "PWD", ifx name == "PWD" then dir else "");
        text, error := output(c);
        expect_equal(error, "");
        check_output(text, ifx argument then "[a b]" else "");
        free(text);
    }
} @test @timeout(120)

the_launcher_passes_everything_on :: (t: *Test) {
    dir := scratch(t);
    write_text(tprint("%/mark", dir), "");
    launcher := inside(tprint("%/jai-script.exe", dir));
    _, error := run(cmd("jaic", tprint("%../jai_script.jai", SCRIPT), "-import_dir", tprint("%../../..", SCRIPT), "-exe", launcher));
    expect_equal(error, "");
    c := cmd(launcher, tprint("%helper/script.jai", SCRIPT), "a b", "--flag", "$HOME", "fail");
    c.dir = dir;
    c.ok_exit_codes = .[7];
    set_env(*c, "PWD", "");
    set_env(*c, "JAI_LIBS", "");
    result: Shell_Result;
    result, error = capture(c);
    expect_equal(error, "");
    expect_equal(result.exit_code, 7);
    check_output(result.output, "[a b]\n[--flag]\n[$HOME]\n[fail]");
    free_result(*result);
} @test @timeout(120)
