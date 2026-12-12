// Question: how far is Math's log, for float32, from the right answer? Written by math_values.py: the arguments and the right answers are bits.
#import "Basic";
#import "Math";
#load "helpers/math_bits.jai";

ID :: "math_log_float32";
NAN :: ANY_NAN_32;

CASES :: Math_Case_32.[
    .{"1", 0x3f800000, 0x00000000, 0x00000000},
    .{"2", 0x40000000, 0x00000000, 0x3f317218},
    .{"10", 0x41200000, 0x00000000, 0x40135d8e},
    .{"0.5", 0x3f000000, 0x00000000, 0xbf317218},
    .{"2.718281828459045", 0x402df854, 0x00000000, 0x3f7fffff},
    .{"1.0000001", 0x3f800001, 0x00000000, 0x33ffffff},
    .{"0.9999999", 0x3f7ffffe, 0x00000000, 0xb4000001},
    .{"3", 0x40400000, 0x00000000, 0x3f8c9f54},
    .{"1e-30", 0x0da24260, 0x00000000, 0xc28a27b5},
    .{"1e+30", 0x7149f2ca, 0x00000000, 0x428a27b5},
    .{"0", 0x00000000, 0x00000000, 0xff800000},
    .{"-0", 0x80000000, 0x00000000, 0xff800000},
    .{"-1", 0xbf800000, 0x00000000, NAN},
    .{"inf", 0x7f800000, 0x00000000, 0x7f800000},
    .{"nan", 0x7fc00000, 0x00000000, NAN},
];

main :: () {
    r: Math_Report;
    for CASES add_result(*r, it, log(float_from(it.a)));
    finish(*r, ID);
}
