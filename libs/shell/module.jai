// SPDX-License-Identifier: MIT
// shell: run programs from Jai, and work on their text. Commands are values whose arguments are never split or expanded
// ([cmd]); they run alone or joined by real OS pipes with Jai stages in between (`cmd("a") | filter_lines(f) | cmd("b")`),
// with redirection, timeouts and background jobs. A failing command is an error value naming the command, its exit code
// and the end of its stderr, with pipefail semantics. The text commands (grep, sed, sort, uniq, wc, cut, tr, head, tail)
// work on lines and as stages, the same on every platform. Nothing here changes files, except a command's redirection to one.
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
#import "File_Utilities";
#import "Sort";

#load "locks.jai";
#load "command.jai";
#load "filters.jai";
#load "text.jai";
#load "patterns.jai";
#load "terminal.jai";
#load "regex.jai";
#load "interrupts.jai";
#if OS == .WINDOWS #load "platform_windows.jai";
else #load "platform_posix.jai";
