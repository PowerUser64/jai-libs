// Question: is an ordered comparison with a NaN false as the condition of ifx and of while?
#import "Basic";
#load "helpers/nan_conditions.jai";

ID :: "nan_condition_ifx_while";

main :: () {
    x := nan64();
    one: float64 = 1;
    wrong := "";
    if (ifx x > one then 1 else 0) == 1 wrong = tprint("% ifx", wrong);
    while x > one { wrong = tprint("% while", wrong); break; }
    if !wrong.count print("PASS %\n", ID);
    else print("FAIL %: true with a NaN:%\n", ID, wrong);
}
