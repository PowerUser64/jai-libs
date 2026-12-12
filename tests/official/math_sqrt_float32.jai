// Question: how far is Math's sqrt, for float32, from the right answer? Written by math_values.py: the arguments and the right answers are bits.
#import "Basic";
#import "Math";
#load "helpers/math_bits.jai";

ID :: "math_sqrt_float32";
NAN :: ANY_NAN_32;

CASES :: Math_Case_32.[
    .{"2", 0x40000000, 0x00000000, 0x3fb504f3},
    .{"0.5", 0x3f000000, 0x00000000, 0x3f3504f3},
    .{"3", 0x40400000, 0x00000000, 0x3fddb3d7},
    .{"1e-30", 0x0da24260, 0x00000000, 0x26901d7d},
    .{"1e+30", 0x7149f2ca, 0x00000000, 0x58635fa9},
    .{"0", 0x00000000, 0x00000000, 0x00000000},
    .{"-0", 0x80000000, 0x00000000, 0x80000000},
    .{"-1", 0xbf800000, 0x00000000, NAN},
    .{"inf", 0x7f800000, 0x00000000, 0x7f800000},
    .{"nan", 0x7fc00000, 0x00000000, NAN},
];

main :: () {
    r: Math_Report;
    for CASES add_result(*r, it, sqrt(float_from(it.a)));
    finish(*r, ID);
}
