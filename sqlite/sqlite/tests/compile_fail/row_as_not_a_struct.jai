// test: compile_fail("sqlite.row_as: this works on a struct, and string isn")
#import "Basic";
#import "sqlite";
main :: () { s: Sqlite_Stmt; row_as(s, string); }
