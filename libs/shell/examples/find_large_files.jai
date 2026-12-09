#!/usr/bin/env -S jaic -interp
// find_large_files: the biggest files under a folder, as `find . -type f -size +1M | xargs ls -S | head`.
//
//     ./find_large_files.jai                    Linux, macOS: the shebang runs it in the interpreter (no arguments)
//     jai-script find_large_files.jai --min-kb 100 --top 5 ~/Downloads     with the launcher, see the README
//     jaic find_large_files.jai -interp -- --min-kb 100 --top 5 ~/Downloads
//
// The bash it replaces:
//     find "${1:-.}" -type f -size +"${MIN_KB:-0}"k -print0 | xargs -0 du -k | sort -rn | head -n "${TOP:-10}"
#import "Basic";
#import "String";
#import "Sort";
#import,dir "..";          // the shell library, found next to this folder, so the shebang needs no -import_dir
Args :: #import "Extensions/Args";

Cli :: struct {
    root: [..] string;  @positional
    min_kb: int = 0;
    top: int = 10;
}
HELP :: Args.Help(Cli).{ about = "Lists the largest files under a folder.", root = "Folder to search (default: .)", min_kb = "Smallest size to list, in KiB", top = "How many to list" };

main :: () {
    script_start();
    cli := Args.parse(Cli, HELP);
    root := ifx cli.root then expand_tilde(cli.root[0]) else ".";
    if !is_dir(root) die(tprint("find_large_files: % isn't a folder", root), 2);

    files := find(root, .{kind = .FILE, min_size = cli.min_kb * 1024});
    Sized :: struct { path: string; size: int; }
    sized: [..] Sized;
    for files array_add(*sized, .{it, file_info(it).size});
    quick_sort(sized, (a, b) => b.size - a.size);

    for sized {
        if it_index >= cli.top break;
        print("%  %\n", formatInt(it.size / 1024, minimum_digits = 8, padding = #char " "), it.path);
    }
    if !sized print("%\n", colored("no files that large", .YELLOW));
}
