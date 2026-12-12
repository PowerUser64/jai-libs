// For check.jai: what's public here is known, and is in EXAMPLE there.
// The word only_the_neighbours isn't a name here: example_neighbour has it, and is asked about in the same program.
#import "Basic";
#scope_module
#load "other.jai";
#import "String";
Kept_Module :: #import "Atomics";
kept_count: int;
#scope_export

Example :: struct { member: int; Inner :: 1; }
Color :: enum { RED; }
shown :: (text: string) -> bool { helper :: () {} helper(); return begins_with(text, "a"); }
shown_count: int;
Shown_Module :: #import "Atomics";
#if OS == .LINUX   { only_on_linux :: 1; }
#if OS == .WINDOWS { only_on_windows :: 1; }
#if OS != .MACOS   not_on_macos :: () {}
#scope_file
hidden :: 1;
