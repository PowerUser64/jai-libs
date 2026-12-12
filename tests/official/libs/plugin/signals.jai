// What the three host tests share. `plugins/` beside tests/ holds the bundles: plugin.jai says in its output how they were made.
HALF :: 0.49999999501;                          // 10^(-6.0206/20)
PARAM :: 0x046C1BF5;                            // FNV-1a of "gain_db"

// "JAPS", format 1, state version 1, one value: the parameter's id, then -12.0 as a little-endian double. From audio-plugin/state.jai.
STATE_AT_MINUS_12 :: u8.[
    0x4A, 0x41, 0x50, 0x53,  0x01, 0, 0, 0,  0x01, 0, 0, 0,  0x01, 0, 0, 0,
    0xF5, 0x1B, 0x6C, 0x04,  0, 0, 0, 0, 0, 0, 0x28, 0xC0,
];

bundle :: (name: string) -> string { return tprint("%plugins/%", #filepath, name); }

ramp :: (frames: int) -> [] float {
    r := NewArray(frames, float);
    for * r it.* = (it_index + 1) / cast(float) frames;
    return r;
}

// The largest difference between `output` and `input` times `factor`, from sample `first` up to `end`. A NaN is far off. It's found by its
// bits, as the official compiler's comparisons let it through (probes nan_*).
off_by :: (input: [] float, output: [] float, factor: float64, first := 0, end := -1) -> float64 {
    last := ifx end < 0 then input.count else end;
    worst: float64 = 0;
    for i: first..last - 1 {
        bits := (cast(*u32) *output[i]).*;
        if (bits & 0x7fff_ffff) > 0x7f80_0000 return 1000;
        worst = max(worst, abs(cast(float64) output[i] - cast(float64) input[i] * factor));
    }
    return worst;
}

same_bytes :: (a: [] u8, b: [] u8) -> bool {
    if a.count != b.count return false;
    for a if it != b[it_index] return false;
    return true;
}
