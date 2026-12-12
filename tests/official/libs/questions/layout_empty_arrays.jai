// Question: are `string.[]` and `int.[]` empty arrays that pass as `[] string` and `[] int`? The layout checks write them for a struct with no
// members known.
#import "Basic";
count :: (names: [] string, offsets: [] int) -> int { return names.count * 10 + offsets.count; }
ANSWER :: #run count(string.[], int.[]);
main :: () {
    if ANSWER == 0 && count(string.["a"], int.[1]) == 11 print("PASS layout_empty_arrays\n");
    else print("FAIL layout_empty_arrays: %\n", ANSWER);
}
