// Question: the same, in the older spelling with a backtick.
#import "Basic";
stop_if_negative :: (n: int) #expand { if n < 0 `return "negative"; }
describe :: (n: int) -> string { stop_if_negative(n); return "fine"; }
main :: () {
    if describe(-1) == "negative" && describe(1) == "fine" print("PASS return_backtick\n");
    else print("FAIL return_backtick: \"%\" and \"%\"\n", describe(-1), describe(1));
}
