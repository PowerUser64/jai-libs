// Question: how far is Math's acos, for float32, from the right answer? Written by math_values.py: the arguments and the right answers are bits.
#import "Basic";
#import "Math";
#load "helpers/math_bits.jai";

ID :: "math_acos_float32";
NAN :: ANY_NAN_32;

CASES :: Math_Case_32.[
    .{"0", 0x00000000, 0x00000000, 0x3fc90fdb},
    .{"0.1", 0x3dcccccd, 0x00000000, 0x3fbc3d91},
    .{"0.5", 0x3f000000, 0x00000000, 0x3f860a92},
    .{"0.9", 0x3f666666, 0x00000000, 0x3ee6ecfe},
    .{"1", 0x3f800000, 0x00000000, 0x00000000},
    .{"-0.5", 0xbf000000, 0x00000000, 0x40060a92},
    .{"-1", 0xbf800000, 0x00000000, 0x40490fdb},
    .{"1.5", 0x3fc00000, 0x00000000, NAN},
];

main :: () {
    r: Math_Report;
    for CASES add_result(*r, it, acos(float_from(it.a)));
    finish(*r, ID);
}
