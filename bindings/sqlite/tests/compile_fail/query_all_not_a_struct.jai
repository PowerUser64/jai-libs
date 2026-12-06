// test: compile_fail("sqlite.query_all: this works on a struct, and s64 isn")
#import "Basic";
#import "sqlite";
main :: () { db: Sqlite_Db; query_all(db, int, "select 1"); }
