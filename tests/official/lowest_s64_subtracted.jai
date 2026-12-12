// Question: is `cast(s64) (-9223372036854775807 - 1)` the lowest s64, as a constant? `cast(s64) (-9223372036854775808)` is refused (round 11, ffmpeg). ffmpeg has this now.
#import "Basic";
#import "Math";

ID :: "lowest_s64_subtracted";
LOWEST :: cast(s64) (-9223372036854775807 - 1);

main :: () {
    value := LOWEST;
    if type_of(value) == s64 && value == S64_MIN print("PASS %\n", ID); else print("FAIL %: % (%)\n", ID, value, type_of(value));
}
