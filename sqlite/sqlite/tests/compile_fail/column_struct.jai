// test: compile_fail("sqlite.column: cannot read a Foo")
#import "Basic";
#import "sqlite";
Foo :: struct { a: int; }
main :: () { s: Sqlite_Stmt; column(s, 0, Foo); }
