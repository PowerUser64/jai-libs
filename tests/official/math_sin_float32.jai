// Question: how far is Math's sin, for float32, from the right answer? Written by math_values.py: the arguments and the right answers are bits.
#import "Basic";
#import "Math";
#load "helpers/math_bits.jai";

ID :: "math_sin_float32";
NAN :: ANY_NAN_32;

CASES :: Math_Case_32.[
    .{"0", 0x00000000, 0x00000000, 0x00000000},
    .{"0.1", 0x3dcccccd, 0x00000000, 0x3dcc7577},
    .{"-0.1", 0xbdcccccd, 0x00000000, 0xbdcc7577},
    .{"0.5", 0x3f000000, 0x00000000, 0x3ef57744},
    .{"0.7853981633974483", 0x3f490fdb, 0x00000000, 0x3f3504f3},
    .{"1", 0x3f800000, 0x00000000, 0x3f576aa4},
    .{"1.5707963267948966", 0x3fc90fdb, 0x00000000, 0x3f800000},
    .{"2", 0x40000000, 0x00000000, 0x3f68c7b7},
    .{"3", 0x40400000, 0x00000000, 0x3e1081c3},
    .{"3.141592653589793", 0x40490fdb, 0x00000000, 0xb3bbbd2e},
    .{"4", 0x40800000, 0x00000000, 0xbf41bdcf},
    .{"5.5", 0x40b00000, 0x00000000, 0xbf349e4a},
    .{"6.283185307179586", 0x40c90fdb, 0x00000000, 0x343bbd2e},
    .{"10", 0x41200000, 0x00000000, 0xbf0b44f8},
    .{"100", 0x42c80000, 0x00000000, 0xbf01a12e},
    .{"1000", 0x447a0000, 0x00000000, 0x3f53ae61},
    .{"100000.5", 0x47c35040, 0x00000000, 0xbee53f0a},
    .{"inf", 0x7f800000, 0x00000000, NAN},
    .{"nan", 0x7fc00000, 0x00000000, NAN},
];

main :: () {
    r: Math_Report;
    for CASES add_result(*r, it, sin(float_from(it.a)));
    finish(*r, ID);
}
