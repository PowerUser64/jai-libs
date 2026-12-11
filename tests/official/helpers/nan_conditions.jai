// What the nan_condition_* probes share. Each comparison has a NaN on one side, so each answer should be false.
nan64 :: () -> float64 {
    bits: u64 = 0x7ff8_0000_0000_0000;
    return (cast(*float64) *bits).*;
}
