// SPDX-License-Identifier: MIT
// shell: write shell-script-like programs in Jai. WORK IN PROGRESS: commands as values (no shell parsing), real OS
// pipelines mixing processes and Jai stages, redirection, pipefail-style errors, text built-ins.
//
// Memory: a Shell_Command and Shell_Pipeline borrow their strings and keep their lists in temporary storage;
// captured output and returned lines come from context.allocator; error strings are temporary.
#import "Basic";
#import "String";
#import "Thread";
#import "File";
#import "File_Utilities";
#import "Sort";

#load "command.jai";
#load "filters.jai";
#load "text.jai";
#if OS == .WINDOWS #load "platform_windows.jai";
else #load "platform_posix.jai";

#scope_module
Regex :: #import "Extensions/Regex";
