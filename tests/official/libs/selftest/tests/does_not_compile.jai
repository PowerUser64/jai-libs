// A type error on purpose: the kit must report this file, and still run the one beside it.
#import "Extensions/Testing";

never_runs :: (t: *Test) {
    number: int = "not a number";
    expect(number == 1);
} @test
