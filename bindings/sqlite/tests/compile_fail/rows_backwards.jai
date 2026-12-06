// test: compile_fail("sqlite.rows: this goes forward, by value")
#import "Basic";
#import "sqlite";
main :: () { s: Sqlite_Stmt; for < rows(*s) {} }
