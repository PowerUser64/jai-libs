// Streaming filter throughput: `jacket bench` from libs/dsp. Items are samples through one section, so the reported
// rate's inverse is the time per sample per section.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "dsp";

BLOCK :: 4096;

biquad_float32 :: (b: *Bench) {
    run_biquad(b, float32);
} @bench
biquad_float64 :: (b: *Bench) {
    run_biquad(b, float64);
} @bench
sos_8_sections_float32 :: (b: *Bench) {
    run_sos(b, float32);
} @bench
sos_8_sections_float64 :: (b: *Bench) {
    run_sos(b, float64);
} @bench
svf_float32 :: (b: *Bench) {
    s: Svf(float32);
    init(*s, .LOWPASS, 1000, 48000, 2);
    buffer := make_block(float32);
    set_items(b, BLOCK);
    for b process(*s, black_box(buffer));
    black_box(buffer[0]);
} @bench
svf_float32_modulated :: (b: *Bench) {
    s: Svf(float32);
    init(*s, .LOWPASS, 1000, 48000, 2);
    buffer := make_block(float32);
    cutoff := make_block(float32);
    for *cutoff it.* = 200 + 5000 * abs(it.*);
    set_items(b, BLOCK);
    for b process(*s, black_box(buffer), buffer, cutoff);
    black_box(buffer[0]);
} @bench

#scope_file

make_block :: ($T: Type) -> [] T {
    buffer := NewArray(BLOCK, T);
    for *buffer it.* = cast(T) sin(0.01 * it_index);
    return buffer;
}

run_biquad :: (b: *Bench, $T: Type) {
    f: Biquad(T);
    init(*f, design_rbj(.LOWPASS, 1000, 48000));
    buffer := make_block(T);
    set_items(b, BLOCK);
    for b process(*f, black_box(buffer));
    black_box(buffer[0]);
}

run_sos :: (b: *Bench, $T: Type) {
    f: Sos_Filter(T);
    init(*f, design_butterworth(16, 1000, 48000));
    buffer := make_block(T);
    set_items(b, BLOCK * f.count);
    for b process(*f, black_box(buffer));
    black_box(buffer[0]);
}
