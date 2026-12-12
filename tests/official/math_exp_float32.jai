// Question: how far is Math's exp, for float32, from the right answer? Written by math_values.py: the arguments and the right answers are bits.
#import "Basic";
#import "Math";
#load "helpers/math_bits.jai";

ID :: "math_exp_float32";
NAN :: ANY_NAN_32;

CASES :: Math_Case_32.[
    .{"0", 0x00000000, 0x00000000, 0x3f800000},
    .{"1", 0x3f800000, 0x00000000, 0x402df854},
    .{"-1", 0xbf800000, 0x00000000, 0x3ebc5ab2},
    .{"0.5", 0x3f000000, 0x00000000, 0x3fd3094c},
    .{"0.6907755278982137", 0x3f30d6aa, 0x00000000, 0x3fff64c1},
    .{"-0.6931471805599453", 0xbf317218, 0x00000000, 0x3f000000},
    .{"1e-10", 0x2edbe6ff, 0x00000000, 0x3f800000},
    .{"-1e-10", 0xaedbe6ff, 0x00000000, 0x3f800000},
    .{"10", 0x41200000, 0x00000000, 0x46ac14ee},
    .{"-10", 0xc1200000, 0x00000000, 0x383e6bce},
    .{"88", 0x42b00000, 0x00000000, 0x7ef882b7},
    .{"-87", 0xc2ae0000, 0x00000000, 0x00b33687},
    .{"700", 0x442f0000, 0x00000000, 0x7f800000},
    .{"-700", 0xc42f0000, 0x00000000, 0x00000000},
    .{"710", 0x44318000, 0x00000000, 0x7f800000},
    .{"-745", 0xc43a4000, 0x00000000, 0x00000000},
    .{"-746", 0xc43a8000, 0x00000000, 0x00000000},
    .{"inf", 0x7f800000, 0x00000000, 0x7f800000},
    .{"-inf", 0xff800000, 0x00000000, 0x00000000},
    .{"nan", 0x7fc00000, 0x00000000, NAN},
];

main :: () {
    r: Math_Report;
    for CASES add_result(*r, it, exp(float_from(it.a)));
    finish(*r, ID);
}
