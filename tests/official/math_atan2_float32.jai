// Question: how far is Math's atan2, for float32, from the right answer? Written by math_values.py: the arguments and the right answers are bits.
#import "Basic";
#import "Math";
#load "helpers/math_bits.jai";

ID :: "math_atan2_float32";
NAN :: ANY_NAN_32;

CASES :: Math_Case_32.[
    .{"1, 1", 0x3f800000, 0x3f800000, 0x3f490fdb},
    .{"1, -1", 0x3f800000, 0xbf800000, 0x4016cbe4},
    .{"-1, -1", 0xbf800000, 0xbf800000, 0xc016cbe4},
    .{"-1, 1", 0xbf800000, 0x3f800000, 0xbf490fdb},
    .{"0.5, 2", 0x3f000000, 0x40000000, 0x3e7adbb0},
    .{"0.5, -2", 0x3f000000, 0xc0000000, 0x40396220},
    .{"-0.5, -2", 0xbf000000, 0xc0000000, 0xc0396220},
    .{"-0.5, 2", 0xbf000000, 0x40000000, 0xbe7adbb0},
    .{"3, 0.25", 0x40400000, 0x3e800000, 0x3fbe6b7b},
    .{"3, -0.25", 0x40400000, 0xbe800000, 0x3fd3b43a},
    .{"-3, -0.25", 0xc0400000, 0xbe800000, 0xbfd3b43a},
    .{"-3, 0.25", 0xc0400000, 0x3e800000, 0xbfbe6b7b},
    .{"1e-16, -1", 0x24e69595, 0xbf800000, 0x40490fdb},
    .{"-1e-16, -1", 0xa4e69595, 0xbf800000, 0xc0490fdb},
    .{"1e-08, -1", 0x322bcc77, 0xbf800000, 0x40490fdb},
    .{"-1e-08, -1", 0xb22bcc77, 0xbf800000, 0xc0490fdb},
    .{"1e-16, 1", 0x24e69595, 0x3f800000, 0x24e69595},
    .{"1, 1e-16", 0x3f800000, 0x24e69595, 0x3fc90fdb},
    .{"1, -1e-16", 0x3f800000, 0xa4e69595, 0x3fc90fdb},
    .{"0, 1", 0x00000000, 0x3f800000, 0x00000000},
    .{"-0, 1", 0x80000000, 0x3f800000, 0x80000000},
    .{"0, -1", 0x00000000, 0xbf800000, 0x40490fdb},
    .{"-0, -1", 0x80000000, 0xbf800000, 0xc0490fdb},
    .{"1, 0", 0x3f800000, 0x00000000, 0x3fc90fdb},
    .{"-1, 0", 0xbf800000, 0x00000000, 0xbfc90fdb},
    .{"1, -0", 0x3f800000, 0x80000000, 0x3fc90fdb},
    .{"0, 0", 0x00000000, 0x00000000, 0x00000000},
    .{"-0, -0", 0x80000000, 0x80000000, 0xc0490fdb},
    .{"inf, inf", 0x7f800000, 0x7f800000, 0x3f490fdb},
    .{"inf, -inf", 0x7f800000, 0xff800000, 0x4016cbe4},
    .{"1, -inf", 0x3f800000, 0xff800000, 0x40490fdb},
    .{"nan, 1", 0x7fc00000, 0x3f800000, NAN},
];

main :: () {
    r: Math_Report;
    for CASES add_result(*r, it, atan2(float_from(it.a), float_from(it.b)));
    finish(*r, ID);
}
