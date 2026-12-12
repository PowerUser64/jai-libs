// Question: is `cast,no_check(s64) 0x8000_0000_0000_0000` the lowest s64, as a constant? `cast(s64) (-9223372036854775808)` is refused (round 11, ffmpeg).
#import "Basic";
#import "Math";

ID :: "lowest_s64_from_bits";
LOWEST :: cast,no_check(s64) 0x8000_0000_0000_0000;

main :: () {
    value := LOWEST;
    if type_of(value) == s64 && value == S64_MIN print("PASS %\n", ID); else print("FAIL %: % (%)\n", ID, value, type_of(value));
}
