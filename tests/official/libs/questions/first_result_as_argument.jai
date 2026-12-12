// Question: is a call that returns two values, used as an argument, its first value? The tests pass
// `integrated_loudness(meter)`, which also returns an error, straight to expect_near.
#import "Basic";
two :: () -> float64, string { return 1.5, "second"; }
show :: (value: float64, more: float64 = 4) -> float64 { return value + more; }
main :: () {
    if show(two(), 1) == 2.5 print("PASS first_result_as_argument\n");
    else print("FAIL first_result_as_argument\n");
}
