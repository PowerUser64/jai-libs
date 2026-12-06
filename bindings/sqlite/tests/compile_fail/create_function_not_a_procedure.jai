// test: compile_fail("sqlite.create_function: this takes a procedure, and s64 isn")
#import "Basic";
#import "sqlite";
main :: () { db: Sqlite_Db; x := 1; create_function(db, "f", x); }
