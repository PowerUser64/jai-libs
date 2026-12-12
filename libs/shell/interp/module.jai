// SPDX-License-Identifier: MIT
// shell/interp: for scripts run by `jaic script.jai -interp`, which only Jacket has. It's apart from shell because it changes
// this program's working folder, and `#import "shell"` doesn't bring it in.
//
// ```jai,ignore
// #import "shell/interp";      // or, from a script beside a copy of shell: #import,dir "shell/interp";
//
// main :: () {
//     script_start();
//     ...
// }
// ```
//
// jai_script.jai, next to this file, is a launcher that lets a script take arguments behind a shebang.
#import "Basic";
#import "String";
#import "File_Utilities";
#import "System";

#if #exists(BUILD_OS) {       // a name only Jacket declares
    // Call first in a script's `main`. `jaic -interp` runs a program from its own folder; this goes back to the folder
    // the script was started from (`JAI_SHELL_START_DIR`, which the launcher sets, else the shell's `PWD`), so relative
    // paths on the command line mean what the user typed. It does nothing in a native build.
    script_start :: () {
        args := get_command_line_arguments(,, temp);
        // With a `--`, the interpreter gives the script's name as the first argument. Without one, it says it's the program
        // a build would write next to the script, which isn't there. A built program's own file always is. (So a script
        // without arguments, with a built program of the same name beside it, is taken for that program.)
        interpreted := args && ends_with(args[0], ".jai");
        if !interpreted && file_exists(get_path_of_running_executable(,, temp)) return;
        start := Environment.environment_variable("JAI_SHELL_START_DIR",, temp);
        if !start start = Environment.environment_variable("PWD",, temp);
        if start set_working_directory(start);
    }

    #scope_file
    Environment :: #import "Extensions/Environment";
} else {
    #assert false "shell/interp is for `jaic -interp`, which only Jacket has";
}
