// test: compile_fail("sqlite.bind: cannot bind a Foo")
#import "Basic";
#import "sqlite";
Foo :: struct { a: int; }
main :: () { s: Sqlite_Stmt; bind(s, ":a", Foo.{1}); }
