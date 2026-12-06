// test: compile_fail("sqlite.query_value: cannot read a Foo")
#import "Basic";
#import "sqlite";
Foo :: struct { a: int; }
main :: () { db: Sqlite_Db; query_value(db, Foo, "select 1"); }
