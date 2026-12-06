// test: compile_fail("sqlite.create_function: SQL cannot pass a *s64")
#import "Basic";
#import "sqlite";
main :: () { db: Sqlite_Db; create_function(db, "f", (x: *int) -> int { return 1; }); }
