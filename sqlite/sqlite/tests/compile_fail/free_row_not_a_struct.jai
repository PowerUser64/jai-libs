// test: compile_fail("sqlite.free_row: this works on a struct, and string isn")
#import "Basic";
#import "sqlite";
main :: () { x: string; free_row(*x); }
