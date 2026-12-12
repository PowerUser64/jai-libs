// What the math_* probes share. Arguments, results and right answers are handled as bits, so that neither the type of a literal nor a comparison of
// floats (the nan_* probes) has a part in the answer.

Math_Case_64 :: struct { name: string; a, b, want: u64; }
Math_Case_32 :: struct { name: string; a, b, want: u32; }

// As the right answer: any NaN. No right answer has these bits.
ANY_NAN_64 : u64 : 0x7fff_ffff_ffff_ffff;
ANY_NAN_32 : u32 : 0x7fff_ffff;

float_from :: (bits: u64) -> float64 { b := bits; return (cast(*float64) *b).*; }
float_from :: (bits: u32) -> float32 { b := bits; return (cast(*float32) *b).*; }
bits_of :: (x: float64) -> u64 { y := x; return (cast(*u64) *y).*; }
bits_of :: (x: float32) -> u32 { y := x; return (cast(*u32) *y).*; }

Math_Report :: struct { text: String_Builder; count, same, worst, wrong_kind: int; }

add_result :: (r: *Math_Report, c: Math_Case_64, got: float64) {
    g := bits_of(got);
    magnitude := cast(s64) (g & 0x7fff_ffff_ffff_ffff);
    wanted := cast(s64) (c.want & 0x7fff_ffff_ffff_ffff);
    add_bits(r, c.name, g, c.want, magnitude > 0x7ff0_0000_0000_0000, c.want == ANY_NAN_64, ifx (g >> 63) != 0 then -magnitude else magnitude, ifx (c.want >> 63) != 0 then -wanted else wanted);
}

add_result :: (r: *Math_Report, c: Math_Case_32, got: float32) {
    g := bits_of(got);
    magnitude := cast(s64) (g & 0x7fff_ffff);
    wanted := cast(s64) (c.want & 0x7fff_ffff);
    add_bits(r, c.name, cast(u64) g, cast(u64) c.want, magnitude > 0x7f80_0000, c.want == ANY_NAN_32, ifx (g >> 31) != 0 then -magnitude else magnitude, ifx (c.want >> 31) != 0 then -wanted else wanted);
}

// "(arguments)=bits", then the distance from the right answer in units in the last place, or what it should have been. `place` and `wanted_place` are
// whole numbers in the floats' own order: neighbours differ by 1, and 0 and -0 are both 0.
add_bits :: (r: *Math_Report, name: string, got: u64, want: u64, is_nan: bool, want_nan: bool, place: s64, wanted_place: s64) {
    r.count += 1;
    print_to_builder(*r.text, " (%)=%", name, formatInt(got, base = 16));
    if is_nan && want_nan { r.same += 1; return; }
    if want_nan { r.wrong_kind += 1; print_to_builder(*r.text, "!NaN wanted"); return; }
    if is_nan   { r.wrong_kind += 1; print_to_builder(*r.text, "!% wanted", formatInt(want, base = 16)); return; }
    if got == want { r.same += 1; return; }
    off := place - wanted_place;
    if off == 0 { print_to_builder(*r.text, "!the other zero"); return; }
    if off > 0 print_to_builder(*r.text, "+%", off);
    else       print_to_builder(*r.text, "%", off);
    if off < 0 off = -off;
    if off > r.worst r.worst = off;
}

finish :: (r: *Math_Report, id: string) {
    print("INFO %: % of % are the nearest, the farthest is % units off, % have a NaN too many or too few;%\n", id, r.same, r.count, r.worst, r.wrong_kind, builder_to_string(*r.text));
}
