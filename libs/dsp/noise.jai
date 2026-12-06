// Noise: white, from a seedable generator that gives the same samples on every platform, and pink, -3 dB an octave.
//
// The generator is SplitMix64 (Steele, Lea and Flood, "Fast splittable pseudorandom number generators", OOPSLA 2014;
// constants as in Vigna's public-domain C version): one add and two multiplies a sample, any seed including 0. It's
// not for cryptography. Pink noise filters the white through Paul Kellett's sum of first-order filters (the "refined"
// coefficients he posted to the music-dsp list in 1999), which he gives as within 0.05 dB of -3 dB an octave from
// 9.2 Hz up at 44.1 kHz; at other rates the band moves with the rate.

// White noise, uniform from -1 up to 1, so its variance is 1/3. The zero value is seed 0 and works.
//
// ```jai
// a, b: White_Noise;
// init(*a, seed = 7);
// init(*b, seed = 7);
// for 1..100 assert(tick(*a) == tick(*b));
// ```
White_Noise :: struct (T: Type = float32) {
    #assert(T == float32 || T == float64, "dsp.White_Noise: T is float32 or float64");
    state: u64;
}

// Starts the noise at `seed`. The same seed gives the same samples, on every platform and in `#run`.
init :: (noise: *White_Noise, seed: u64 = 0) {
    noise.state = seed;
}

// The next sample, uniform from -1 up to 1, a multiple of 2^-23 (so exact in `float32`). Doesn't allocate.
tick :: (noise: *White_Noise($T)) -> T {
    return cast(T) uniform_from_bits(splitmix64_next(*noise.state));
}

// Fills `out` with the next `out.count` samples. Doesn't allocate.
process :: (noise: *White_Noise($T), out: [] T) {
    for * out it.* = tick(noise);
}

// Pink noise: power falling by half, -3 dB, with each octave, with an RMS of about 0.2, rarely past ±1. The zero
// value is seed 0 and works.
Pink_Noise :: struct (T: Type = float32) {
    #assert(T == float32 || T == float64, "dsp.Pink_Noise: T is float32 or float64");
    white: White_Noise(float64);
    b: [7] float64;
}

// Starts the noise at `seed`, with the filters at rest.
init :: (noise: *Pink_Noise, seed: u64 = 0) {
    noise.* = .{};
    init(*noise.white, seed);
}

// The next sample. Doesn't allocate.
tick :: (noise: *Pink_Noise($T)) -> T {
    w := tick(*noise.white);
    using noise;
    b[0] = 0.99886 * b[0] + w * 0.0555179;
    b[1] = 0.99332 * b[1] + w * 0.0750759;
    b[2] = 0.96900 * b[2] + w * 0.1538520;
    b[3] = 0.86650 * b[3] + w * 0.3104856;
    b[4] = 0.55000 * b[4] + w * 0.5329522;
    b[5] = -0.7616 * b[5] - w * 0.0168980;
    pink := b[0] + b[1] + b[2] + b[3] + b[4] + b[5] + b[6] + w * 0.5362;
    b[6] = w * 0.115926;
    return cast(T) (pink * PINK_GAIN);
}

// Fills `out` with the next `out.count` samples. Doesn't allocate.
process :: (noise: *Pink_Noise($T), out: [] T) {
    for * out it.* = tick(noise);
}

#scope_module

// Brings Kellett's sum, whose RMS is about 1.8 for this uniform input, to about 0.2.
PINK_GAIN :: 0.11;

splitmix64_next :: inline (state: *u64) -> u64 #no_context {
    state.* += 0x9E37_79B9_7F4A_7C15;
    z := state.*;
    z = (z ^ (z >> 30)) * 0xBF58_476D_1CE4_E5B9;
    z = (z ^ (z >> 27)) * 0x94D0_49BB_1331_11EB;
    return z ^ (z >> 31);
}

// The top 24 bits of `bits` as a number from -1 up to 1, in steps of 2^-23.
uniform_from_bits :: inline (bits: u64) -> float64 #no_context {
    return (cast(float64) cast(s64) (bits >> 40) - 8388608.0) / 8388608.0;
}
