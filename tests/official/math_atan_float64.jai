// Question: how far is Math's atan, for float64, from the right answer? Written by math_values.py: the arguments and the right answers are bits.
#import "Basic";
#import "Math";
#load "helpers/math_bits.jai";

ID :: "math_atan_float64";
NAN :: ANY_NAN_64;

CASES :: Math_Case_64.[
    .{"0", 0x0000000000000000, 0x0000000000000000, 0x0000000000000000},
    .{"0.1", 0x3fb999999999999a, 0x0000000000000000, 0x3fb983e282e2cc4d},
    .{"0.5", 0x3fe0000000000000, 0x0000000000000000, 0x3fddac670561bb4f},
    .{"1", 0x3ff0000000000000, 0x0000000000000000, 0x3fe921fb54442d18},
    .{"2", 0x4000000000000000, 0x0000000000000000, 0x3ff1b6e192ebbe44},
    .{"10", 0x4024000000000000, 0x0000000000000000, 0x3ff789bd2c160054},
    .{"10000000000", 0x4202a05f20000000, 0x0000000000000000, 0x3ff921fb543d4de0},
    .{"-0.5", 0xbfe0000000000000, 0x0000000000000000, 0xbfddac670561bb4f},
    .{"-2", 0xc000000000000000, 0x0000000000000000, 0xbff1b6e192ebbe44},
    .{"inf", 0x7ff0000000000000, 0x0000000000000000, 0x3ff921fb54442d18},
    .{"nan", 0x7ff8000000000000, 0x0000000000000000, NAN},
];

main :: () {
    r: Math_Report;
    for CASES add_result(*r, it, atan(float_from(it.a)));
    finish(*r, ID);
}
