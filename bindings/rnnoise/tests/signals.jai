// The test signals, shared by the tests (jacket test loads every file here into one program) and by tools/oracle.jai,
// which runs the same signals through upstream's rnnoise_demo. It holds no tests.
//
// Everything is float64 arithmetic with no C library (no sin, exp or pow from libm), so each signal is the same bits on
// every platform, and the inputs the oracle saw are the inputs the tests make.

#import "Basic";
#import "Math";

SR :: 48000;

// sin(x), from a Taylor series after reducing x to [-pi, pi]: within about 1e-15 there, and the same bits everywhere.
test_sin :: (x: float64) -> float64 {
    r := x - TAU64 * floor(x / TAU64 + 0.5);
    term := r;
    sum := r;
    for k: 1..14 {
        term *= -r * r / ((2.0 * k) * (2.0 * k + 1));
        sum += term;
    }
    return sum;
}

test_cos :: (x: float64) -> float64 {
    return test_sin(x + PI64 / 2);
}

// e^x for |x| up to about 20, by halving x until it's small, a Taylor series, then squaring back.
test_exp :: (x: float64) -> float64 {
    halvings := 0;
    y := x;
    while y > 0.5 || y < -0.5 {
        y *= 0.5;
        halvings += 1;
    }
    term: float64 = 1;
    sum: float64 = 1;
    for k: 1..20 {
        term *= y / k;
        sum += term;
    }
    for 1..halvings sum *= sum;
    return sum;
}

// 10^(db / 10): a power ratio.
power_ratio :: (db: float64) -> float64 {
    return test_exp(db / 10 * 2.302585092994045684);
}

// A fixed xorshift generator, independent of the program's random state.
Noise :: struct {
    state: u64 = 0x9E3779B97F4A7C15;
}

// White noise, uniform in [-1, 1), so its power is 1/3.
next :: (n: *Noise) -> float64 {
    n.state ^= n.state << 13;
    n.state ^= n.state >> 7;
    n.state ^= n.state << 17;
    return (cast(float64) (n.state >> 11)) / (cast(float64) (1 << 52)) - 1;
}

white_noise :: (count: int, seed: u64 = 1) -> [] float64 {
    n := Noise.{ state = 0x9E3779B97F4A7C15 ^ (seed * 0xBF58476D1CE4E5B9) };
    result := NewArray(count, float64, initialized = false);
    for *result it.* = next(*n);
    return result;
}

// A synthetic voice: a pulse train at a gliding pitch (120 Hz, +-30 Hz over 1.4 s, with 5.5 Hz vibrato) through three
// formant resonators that step through five vowels every 200 ms, shaped into 250 ms syllables with every fourth one
// silent. Not speech, but it has what RNNoise's model listens for: harmonics, formants, pitch and syllabic rhythm.
// Peak 0.3.
speech_like :: (count: int) -> [] float64 {
    // F1, F2, F3 in Hz for /a/, /i/, /u/, /e/, /o/ (Peterson and Barney's averages for men).
    FORMANTS :: float64.[730, 1090, 2440, 270, 2290, 3010, 300, 870, 2240, 530, 1840, 2480, 570, 840, 2410];
    RADIUS :: float64.[0.9948, 0.9922, 0.9896]; // pole radii: bandwidths of about 40, 60 and 80 Hz at 48 kHz
    result := NewArray(count, float64, initialized = false);
    phase: float64 = 0;
    y1: [3] float64;
    y2: [3] float64;
    for i: 0..count - 1 {
        t := i / cast(float64) SR;
        f0 := 120 + 30 * test_sin(TAU64 * 0.7 * t) + 3 * test_sin(TAU64 * 5.5 * t);
        phase += f0 / SR;
        pulse: float64 = 0;
        if phase >= 1 {
            phase -= 1;
            pulse = 1;
        }
        vowel := (cast(int) (t / 0.2)) % 5;
        syllable := t / 0.25;
        envelope := test_sin(PI64 * (syllable - floor(syllable)));
        envelope *= envelope;
        if (cast(int) syllable) % 4 == 3 envelope = 0;
        out: float64 = 0;
        for k: 0..2 {
            r := RADIUS[k];
            a1 := 2 * r * test_cos(TAU64 * FORMANTS[vowel * 3 + k] / SR);
            y := pulse * (1 - r) + a1 * y1[k] - r * r * y2[k];
            y2[k] = y1[k];
            y1[k] = y;
            out += y / (k + 1);
        }
        result[i] = out * envelope;
    }
    peak: float64 = 0;
    for result peak = max(peak, abs(it));
    for *result it.* *= 0.3 / peak;
    return result;
}

// Three steady tones, 300, 700 and 1500 Hz, at 0.2, 0.15 and 0.1.
tones :: (count: int) -> [] float64 {
    result := NewArray(count, float64, initialized = false);
    for *result {
        t := it_index / cast(float64) SR;
        it.* = 0.2 * test_sin(TAU64 * 300 * t) + 0.15 * test_sin(TAU64 * 700 * t) + 0.1 * test_sin(TAU64 * 1500 * t);
    }
    return result;
}

// A linear chirp from 100 Hz to 8 kHz over the whole length, at 0.3.
chirp :: (count: int) -> [] float64 {
    result := NewArray(count, float64, initialized = false);
    duration := count / cast(float64) SR;
    for *result {
        t := it_index / cast(float64) SR;
        it.* = 0.3 * test_sin(TAU64 * (100 * t + (8000 - 100) / (2 * duration) * t * t));
    }
    return result;
}

mean_power :: (x: [] $T, from := 0, to := -1) -> float64 {
    end := ifx to < 0 then x.count else to;
    sum: float64 = 0;
    for i: from..end - 1 {
        v := cast(float64) x[i];
        sum += v * v;
    }
    return sum / (end - from);
}

// `clean` plus white noise scaled so that the signal-to-noise ratio over the whole length is `snr_db`. Returns the
// noise added too.
add_noise :: (clean: [] float64, snr_db: float64, seed: u64 = 1) -> noisy: [] float64, noise: [] float64 {
    noise := white_noise(clean.count, seed);
    scale := sqrt(mean_power(clean) / mean_power(noise) / power_ratio(snr_db));
    noisy := NewArray(clean.count, float64, initialized = false);
    for *noise {
        it.* *= scale;
        noisy[it_index] = clean[it_index] + it.*;
    }
    return noisy, noise;
}

to_float32 :: (x: [] float64) -> [] float32 {
    result := NewArray(x.count, float32, initialized = false);
    for x result[it_index] = cast(float32) it;
    return result;
}

// Rounded to the nearest 16-bit value, and clamped.
to_s16 :: (x: [] float64) -> [] s16 {
    result := NewArray(x.count, s16, initialized = false);
    for x result[it_index] = cast(s16) clamp(floor(it * 32768 + 0.5), -32768.0, 32767.0);
    return result;
}

// 64-bit FNV-1a.
fnv1a64 :: (bytes: [] u8) -> u64 {
    h: u64 = 0xcbf29ce484222325;
    for bytes {
        h ^= it;
        h *= 0x100000001b3;
    }
    return h;
}

as_bytes :: (x: [] $T) -> [] u8 {
    result: [] u8;
    result.data = cast(*u8) x.data;
    result.count = x.count * size_of(T);
    return result;
}

// The signals compared bit for bit with upstream's rnnoise_demo (tests/oracle.jai, tools/oracle.jai), as 16-bit PCM.
ORACLE_CASES :: string.["speech_5db", "tones_chirp_10db", "noise"];

// From `context.allocator`.
oracle_input :: (name: string) -> [] s16 {
    if name == {
        case "speech_5db";
            noisy := add_noise(speech_like(SR,, temp), 5, seed = 1,, temp);
            return to_s16(noisy);
        case "tones_chirp_10db";
            clean := tones(SR / 2,, temp);
            sweep := chirp(SR / 2,, temp);
            for *clean it.* = 0.6 * it.* + 0.4 * sweep[it_index];
            noisy := add_noise(clean, 10, seed = 2,, temp);
            return to_s16(noisy);
        case "noise";
            noise := white_noise(SR / 2, seed = 3,, temp);
            for *noise it.* *= 0.1;
            return to_s16(noise);
    }
    assert(false, "no oracle case %", name);
    return .[];
}
