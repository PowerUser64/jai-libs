// Question: how far is Math's asin, for float64, from the right answer? Written by math_values.py: the arguments and the right answers are bits.
#import "Basic";
#import "Math";
#load "helpers/math_bits.jai";

ID :: "math_asin_float64";
NAN :: ANY_NAN_64;

CASES :: Math_Case_64.[
    .{"0", 0x0000000000000000, 0x0000000000000000, 0x0000000000000000},
    .{"0.1", 0x3fb999999999999a, 0x0000000000000000, 0x3fb9a49276037884},
    .{"0.5", 0x3fe0000000000000, 0x0000000000000000, 0x3fe0c152382d7366},
    .{"0.9", 0x3feccccccccccccd, 0x0000000000000000, 0x3ff1ea93705fa172},
    .{"1", 0x3ff0000000000000, 0x0000000000000000, 0x3ff921fb54442d18},
    .{"-0.5", 0xbfe0000000000000, 0x0000000000000000, 0xbfe0c152382d7366},
    .{"-1", 0xbff0000000000000, 0x0000000000000000, 0xbff921fb54442d18},
    .{"1.5", 0x3ff8000000000000, 0x0000000000000000, NAN},
];

main :: () {
    r: Math_Report;
    for CASES add_result(*r, it, asin(float_from(it.a)));
    finish(*r, ID);
}
