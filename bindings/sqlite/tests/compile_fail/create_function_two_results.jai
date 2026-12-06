// test: compile_fail("sqlite.create_function: a function returns one value at most")
#import "Basic";
#import "sqlite";
main :: () { db: Sqlite_Db; create_function(db, "f", () -> int, int { return 1, 2; }); }
