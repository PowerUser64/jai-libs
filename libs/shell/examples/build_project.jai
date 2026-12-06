#!/usr/bin/env -S jaic -interp
// build_project: a small build script. It writes a two-file Jai project into a temporary folder, builds it with
// jaic, runs the result, checks its output, and cleans up, stopping at the first failure as `set -euo pipefail`
// would.
//
// The bash it replaces:
//     set -euo pipefail
//     dir=$(mktemp -d); trap 'rm -rf "$dir"' EXIT
//     command -v jaic >/dev/null || { echo "jaic isn't on PATH" >&2; exit 1; }
//     mkdir -p "$dir/src" "$dir/out"
//     printf '...' > "$dir/src/main.jai"
//     ( cd "$dir" && jaic src/main.jai -exe out/app )
//     [ "$("$dir/out/app" 6 7)" = "42" ] || { echo "wrong answer" >&2; exit 1; }
#import "Basic";
#import "String";
#import,dir "..";

MAIN :: #string END
#import "Basic";
#load "times.jai";
main :: () {
    args := get_command_line_arguments();
    a, _ := string_to_int(args[1]);
    b, _ := string_to_int(args[2]);
    print("%\n", times(a, b));
}
END

TIMES :: "times :: (a: int, b: int) -> int { return a * b; }\n";

main :: () {
    script_start();
    shell_options.exit_on_error = true;      // set -e: any failing command ends the script with its message
    shell_options.trace = true;              // set -x

    if !which("jaic") die("build_project: jaic isn't on PATH");
    dir, error := make_temp_dir("build-project-");
    if error die(error);
    defer rm(dir, recursive = true);         // trap 'rm -rf "$dir"' EXIT

    mkdir(tprint("%/src", dir), parents = true);
    mkdir(tprint("%/out", dir), parents = true);
    write_file(tprint("%/src/main.jai", dir), MAIN);
    write_file(tprint("%/src/times.jai", dir), TIMES);

    {
        push_dir(dir);                       // ( cd "$dir" && ... ), undone at the end of this block
        run(cmd("jaic", "src/main.jai", "-exe", "out/app"));
    }
    #if OS == .WINDOWS app := tprint("%/out/app.exe", dir); else app := tprint("%/out/app", dir);
    answer, _ := output(cmd(app, "6", "7"));
    if answer != "42" die(tprint("build_project: wrong answer %", answer));
    print("%\n", colored("built and checked: 6 * 7 = 42", .GREEN));
}
