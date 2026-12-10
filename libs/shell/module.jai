// SPDX-License-Identifier: MIT
// shell: shell scripting in Jai. Commands are values whose arguments are never split or expanded ([cmd]); they run
// alone or joined by real OS pipes with Jai stages in between (`cmd("a") | filter_lines(f) | cmd("b")`), with
// redirection, timeouts and background jobs. A failing command is an error value naming the command, its exit code
// and the end of its stderr, with pipefail semantics. Built-ins written in Jai cover the usual commands (ls, cp, mv,
// guarded rm, mkdir, find, grep, sort, uniq, wc, cut, tr, sed, head, tail) the same way on every platform.
//
// ```jai
// text, error := output(system_shell("echo b&& echo a&& echo b") | sort(unique = true));
// assert(!error && text == "a\nb");
// free(text);
// ```
//
// Memory: this library calls no C allocator of its own. A Shell_Command and a Shell_Pipeline borrow their strings and
// keep their lists in temporary storage; captured output, lines and other returned data come from
// context.allocator; error strings are temporary.
#import "Basic";
#import "String";
#import "Thread";
#import "File";
#import "File_Utilities";
#import "System";
#import "Sort";

#load "command.jai";
#load "filters.jai";
#load "text.jai";
#load "files.jai";
#load "glob.jai";
#if OS == .WINDOWS #load "platform_windows.jai";
else #load "platform_posix.jai";

#scope_module
Regex :: #import "Extensions/Regex";
Io :: #import "Extensions/Io";
