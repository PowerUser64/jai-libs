// Question: are ordered comparisons with a NaN false on each side of && and || in an `if`?
#import "Basic";
#load "helpers/nan_conditions.jai";

ID :: "nan_condition_and_or";

main :: () {
    x := nan64();
    one: float64 = 1;
    wrong := "";
    yes := get_command_line_arguments().count > 0;
    if x > 0 && yes wrong = tprint("% first of &&", wrong);
    if yes && x > 0 wrong = tprint("% second of &&", wrong);
    if x > 0 || !yes wrong = tprint("% first of ||", wrong);
    if !yes || x > 0 wrong = tprint("% second of ||", wrong);
    if !wrong.count print("PASS %\n", ID);
    else print("FAIL %: true with a NaN:%\n", ID, wrong);
}
