// Question: how far is Math's asin, for float32, from the right answer? Written by math_values.py: the arguments and the right answers are bits.
#import "Basic";
#import "Math";
#load "helpers/math_bits.jai";

ID :: "math_asin_float32";
NAN :: ANY_NAN_32;

CASES :: Math_Case_32.[
    .{"0", 0x00000000, 0x00000000, 0x00000000},
    .{"0.1", 0x3dcccccd, 0x00000000, 0x3dcd2494},
    .{"0.5", 0x3f000000, 0x00000000, 0x3f060a92},
    .{"0.9", 0x3f666666, 0x00000000, 0x3f8f549b},
    .{"1", 0x3f800000, 0x00000000, 0x3fc90fdb},
    .{"-0.5", 0xbf000000, 0x00000000, 0xbf060a92},
    .{"-1", 0xbf800000, 0x00000000, 0xbfc90fdb},
    .{"1.5", 0x3fc00000, 0x00000000, NAN},
];

main :: () {
    r: Math_Report;
    for CASES add_result(*r, it, asin(float_from(it.a)));
    finish(*r, ID);
}
