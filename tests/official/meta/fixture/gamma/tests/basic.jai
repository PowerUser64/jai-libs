// gamma's tests: it passes; the import problem is the import check's to report.
#import "checks";
#import "gamma";

triples_seven :: () {
    check_equal(triple(7), 21, "triple of 7");
} @test
