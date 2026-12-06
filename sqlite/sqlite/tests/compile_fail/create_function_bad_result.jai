// test: compile_fail("sqlite.create_function: cannot return a *s64")
#import "Basic";
#import "sqlite";
main :: () { db: Sqlite_Db; create_function(db, "f", () -> *int { return null; }); }
