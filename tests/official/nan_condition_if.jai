// Question: is an ordered comparison with a NaN false as an `if` condition? (As a value, round 8 found it true.)
#import "Basic";
#load "helpers/nan_conditions.jai";

ID :: "nan_condition_if";

main :: () {
    x := nan64();
    one: float64 = 1;
    wrong := "";
    if x < one  wrong = tprint("% <", wrong);
    if x <= one wrong = tprint("% <=", wrong);
    if x > one  wrong = tprint("% >", wrong);
    if x >= one wrong = tprint("% >=", wrong);
    if one < x  wrong = tprint("% reversed <", wrong);
    if !wrong.count print("PASS %\n", ID);
    else print("FAIL %: true with a NaN:%\n", ID, wrong);
}
