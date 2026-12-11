// A module with a test of its own, as the official standard library has: the kit must not take it for one of the file's.
#import "Basic";
not_this_files_test :: () { assert(false, "this is another module's test and must never run as one of the file's"); } @test
elsewhere_value :: () -> int { if not_this_files_test == null return 1; return 2; }
