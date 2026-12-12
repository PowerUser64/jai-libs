// jai-script: runs a Jai file as a script, `jai-script file.jai args...`, so a script can take arguments behind a
// shebang (`#!/usr/bin/env jai-script`). `jaic -interp` itself only takes program arguments after `--`.
// Build it once and put it on PATH:
//
//     jaic interp/jai_script.jai -import_dir .. -o -exe ~/.local/bin/jai-script
//
// It sets JAI_SHELL_START_DIR to the folder it was started in (see `script_start`), adds `-import_dir $JAI_LIBS`
// when that is set, and exits with the script's status.
#import "Basic";
#import "shell";
#if #exists(BUILD_OS) { Environment :: #import "Extensions/Environment"; }   // Jacket's alone, as the interpreter this starts is

main :: () {
    args := get_command_line_arguments();
    if args.count < 2 {
        die("usage: jai-script file.jai [arguments...]", 2);
    }
    c := cmd("jaic", args[1], "-interp");
    libs := Environment.environment_variable("JAI_LIBS");
    if libs add_args(*c, "-import_dir", libs);
    add_args(*c, "--");
    for 2..args.count-1 add_args(*c, args[it]);
    set_env(*c, "JAI_SHELL_START_DIR", get_working_directory());
    c.stderr = INHERIT;
    c.check = false;
    result, error := run(c);
    if error die(tprint("jai-script: %", error), 127);
    exit(cast(s32) result.exit_code);
}
