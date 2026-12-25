// test: compile_fail("libfaust can't run at compile time")
// The same call is fine in a running program: see ../programs/plain_import.jai and the other tests.
#import "Basic";
#import "faust";
#run compile_dsp("process = _;");
main :: () {}
