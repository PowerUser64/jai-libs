// Question: how far is Math's atan, for float32, from the right answer? Written by math_values.py: the arguments and the right answers are bits.
#import "Basic";
#import "Math";
#load "helpers/math_bits.jai";

ID :: "math_atan_float32";
NAN :: ANY_NAN_32;

CASES :: Math_Case_32.[
    .{"0", 0x00000000, 0x00000000, 0x00000000},
    .{"0.1", 0x3dcccccd, 0x00000000, 0x3dcc1f14},
    .{"0.5", 0x3f000000, 0x00000000, 0x3eed6338},
    .{"1", 0x3f800000, 0x00000000, 0x3f490fdb},
    .{"2", 0x40000000, 0x00000000, 0x3f8db70d},
    .{"10", 0x41200000, 0x00000000, 0x3fbc4de9},
    .{"10000000000", 0x501502f9, 0x00000000, 0x3fc90fdb},
    .{"-0.5", 0xbf000000, 0x00000000, 0xbeed6338},
    .{"-2", 0xc0000000, 0x00000000, 0xbf8db70d},
    .{"inf", 0x7f800000, 0x00000000, 0x3fc90fdb},
    .{"nan", 0x7fc00000, 0x00000000, NAN},
];

main :: () {
    r: Math_Report;
    for CASES add_result(*r, it, atan(float_from(it.a)));
    finish(*r, ID);
}
