// Question: how far is Math's cos, for float32, from the right answer? Written by math_values.py: the arguments and the right answers are bits.
#import "Basic";
#import "Math";
#load "helpers/math_bits.jai";

ID :: "math_cos_float32";
NAN :: ANY_NAN_32;

CASES :: Math_Case_32.[
    .{"0", 0x00000000, 0x00000000, 0x3f800000},
    .{"0.1", 0x3dcccccd, 0x00000000, 0x3f7eb898},
    .{"-0.1", 0xbdcccccd, 0x00000000, 0x3f7eb898},
    .{"0.5", 0x3f000000, 0x00000000, 0x3f60a940},
    .{"0.7853981633974483", 0x3f490fdb, 0x00000000, 0x3f3504f3},
    .{"1", 0x3f800000, 0x00000000, 0x3f0a5140},
    .{"1.5707963267948966", 0x3fc90fdb, 0x00000000, 0xb33bbd2e},
    .{"2", 0x40000000, 0x00000000, 0xbed51133},
    .{"3", 0x40400000, 0x00000000, 0xbf7d7026},
    .{"3.141592653589793", 0x40490fdb, 0x00000000, 0xbf800000},
    .{"4", 0x40800000, 0x00000000, 0xbf275530},
    .{"5.5", 0x40b00000, 0x00000000, 0x3f356b62},
    .{"6.283185307179586", 0x40c90fdb, 0x00000000, 0x3f800000},
    .{"10", 0x41200000, 0x00000000, 0xbf56cd64},
    .{"100", 0x42c80000, 0x00000000, 0x3f5cc0ee},
    .{"1000", 0x447a0000, 0x00000000, 0x3f0ff813},
    .{"100000.5", 0x47c35040, 0x00000000, 0xbf64e7b4},
    .{"inf", 0x7f800000, 0x00000000, NAN},
    .{"nan", 0x7fc00000, 0x00000000, NAN},
];

main :: () {
    r: Math_Report;
    for CASES add_result(*r, it, cos(float_from(it.a)));
    finish(*r, ID);
}
