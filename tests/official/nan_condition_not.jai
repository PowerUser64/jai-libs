// Question: is `if !(x > 0)` taken for a NaN? This is how the libraries refuse one in a setting.
#import "Basic";
#load "helpers/nan_conditions.jai";

ID :: "nan_condition_not";

main :: () {
    x := nan64();
    one: float64 = 1;
    wrong := "";
    if !(x > 0) {} else wrong = tprint("% !(x > 0)", wrong);
    if !(x >= 0 && x < one) {} else wrong = tprint("% !(x >= 0 && x < 1)", wrong);
    if !(x <= one) {} else wrong = tprint("% !(x <= 1)", wrong);
    if !wrong.count print("PASS %\n", ID);
    else print("FAIL %: true with a NaN:%\n", ID, wrong);
}
