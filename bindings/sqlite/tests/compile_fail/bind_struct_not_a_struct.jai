// test: compile_fail("sqlite.bind_struct: this works on a struct, and s64 isn")
#import "Basic";
#import "sqlite";
main :: () { s: Sqlite_Stmt; x := 1; bind_struct(s, x); }
