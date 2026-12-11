// delta's tests: never run, because delta doesn't compile.
#import "checks";
#import "delta";

returns_a_value :: () {
    check_equal(broken_value(), 0, "broken_value()");
} @test
