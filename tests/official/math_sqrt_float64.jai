// Question: how far is Math's sqrt, for float64, from the right answer? Written by math_values.py: the arguments and the right answers are bits.
#import "Basic";
#import "Math";
#load "helpers/math_bits.jai";

ID :: "math_sqrt_float64";
NAN :: ANY_NAN_64;

CASES :: Math_Case_64.[
    .{"2", 0x4000000000000000, 0x0000000000000000, 0x3ff6a09e667f3bcd},
    .{"0.5", 0x3fe0000000000000, 0x0000000000000000, 0x3fe6a09e667f3bcd},
    .{"3", 0x4008000000000000, 0x0000000000000000, 0x3ffbb67ae8584caa},
    .{"1e-30", 0x39b4484bfeebc2a0, 0x0000000000000000, 0x3cd203af9ee75616},
    .{"1e+30", 0x46293e5939a08cea, 0x0000000000000000, 0x430c6bf526340000},
    .{"1e-300", 0x01a56e1fc2f8f359, 0x0000000000000000, 0x20ca2fe76a3f9475},
    .{"0", 0x0000000000000000, 0x0000000000000000, 0x0000000000000000},
    .{"-0", 0x8000000000000000, 0x0000000000000000, 0x8000000000000000},
    .{"-1", 0xbff0000000000000, 0x0000000000000000, NAN},
    .{"inf", 0x7ff0000000000000, 0x0000000000000000, 0x7ff0000000000000},
    .{"nan", 0x7ff8000000000000, 0x0000000000000000, NAN},
];

main :: () {
    r: Math_Report;
    for CASES add_result(*r, it, sqrt(float_from(it.a)));
    finish(*r, ID);
}
