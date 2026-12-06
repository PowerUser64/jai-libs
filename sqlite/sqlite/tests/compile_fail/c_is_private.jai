// test: compile_fail("unknown identifier `C`")
#import "Basic";
#import "sqlite";
main :: () { C.libversion(); }
