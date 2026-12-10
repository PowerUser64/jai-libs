// Chromaprint: acoustic fingerprints. It reduces audio to a short list of numbers that stays nearly the same when the
// same recording is re-encoded, so two files can be matched by sound, here with [similarity] or online with AcoustID.
//
// ```jai
// silence: [133120] s16;
// fp, error := fingerprint(silence, sample_rate = 44100, channels = 1);
// defer free_fingerprint(*fp);
// assert(error == "");
// assert(fp.encoded == "AQAAA0mUaEkSRZEGAA");
// assert(similarity(fp.raw, fp.raw) == 1.0);
// ```
//
// Memory: Chromaprint allocates its own state and results with `malloc`, not `context.allocator`, and this module frees
// them before returning; whatever it hands you is a copy from `context.allocator`, so `,, temp` works on any call.
//
// The raw C API stays out of plain imports. To reach it, write `C :: #import "chromaprint/c";`, which is the module this
// one uses, so `f.handle` passes straight to it.

#import "Basic";
#import "Math";

#scope_module
C :: #import,file "c/module.jai";
#scope_export

// Which of Chromaprint's fingerprint recipes to use. Fingerprints only compare within one algorithm. AcoustID uses
// `.TEST2`, the default everywhere here. `.TEST4` is `.TEST2` with leading silence removed. They also differ in how
// much audio they need, up to the seven seconds of `.TEST3`: see [delay_ms].
Chromaprint_Algorithm :: enum s32 {
    TEST1 = 0;
    TEST2 = 1;
    TEST3 = 2;
    TEST4 = 3;
    TEST5 = 4;
}

// The form of an encoded fingerprint. `.BASE64` is URL-safe text, which is what AcoustID takes. `.BINARY` is the same
// data before that step, in bytes that may include zeros.
Fingerprint_Encoding :: enum u8 {
    BASE64;
    BINARY;
}

// A finished fingerprint. Release it with [free_fingerprint]. `encoded` and `raw` come from `context.allocator`, as it
// was when this was made; `,, temp` is fine, in which case don't free it.
Fingerprint :: struct {
    encoded: string; // Compressed and base64-encoded: what [encode_fingerprint] gives for `raw`.
    raw: [] u32; // One value for every [item_duration] samples of 11025 Hz mono audio. Compare with [similarity].
    hash: u32; // A 32-bit summary, close for similar audio: see [hash_fingerprint].
    algorithm: Chromaprint_Algorithm;
    allocator: Allocator;
}

// Frees a [Fingerprint] under the allocator it was made with, and zeroes it. Safe twice, and on a zero value.
free_fingerprint :: (fp: *Fingerprint) {
    if !fp.allocator.proc return;
    push_allocator(fp.allocator);
    free(fp.encoded);
    array_free(fp.raw);
    fp.* = .{};
}

// Fingerprints audio in one call. `samples` is interleaved 16-bit PCM, `channels` values per moment, at any sample rate
// above 1000 Hz; Chromaprint mixes it to mono and resamples it to 11025 Hz.
//
// To get what `fpcalc` gives and AcoustID expects, pass the first 120 seconds only, the limit `fpcalc` applies by default.
//
// Returns an error for bad arguments, or for audio too short to produce any fingerprint: 2.7 seconds under `.TEST2`,
// where [delay_ms] says how long for each algorithm. The result comes from `context.allocator`; release it with [free_fingerprint].
//
// ```jai
// tone: [44100 * 5] s16;
// for *tone it.* = cast(s16) (((it_index / 50) % 2) * 8000);
// fp, error := fingerprint(tone, 44100, 1);
// defer free_fingerprint(*fp);
// assert(error == "" && fp.raw.count > 0);
//
// _, too_short := fingerprint(.[0, 0, 0], 44100, 1);
// assert(too_short != "");
// ```
fingerprint :: (samples: [] s16, sample_rate: int, channels: int, algorithm := Chromaprint_Algorithm.TEST2) -> Fingerprint, error: string {
    f, error := open_fingerprinter(algorithm);
    defer close(*f);
    if error return .{}, error;
    error = start(*f, sample_rate, channels);
    if error return .{}, error;
    if samples.count % channels {
        return .{}, tprint("chromaprint.fingerprint: % samples don't divide into % channels", samples.count, channels);
    }
    error = feed(*f, samples);
    if error return .{}, error;
    result, the_error := finish(*f);
    return result, the_error;
} @UseResult

// One fingerprint in progress, for audio that arrives in pieces: [open_fingerprinter], [start], any number of [feed],
// then [finish], with [close] at the end. The size of the pieces makes no difference to the result.
//
// Don't share one between threads. Separate ones may run on separate threads.
//
// ```jai
// f, error := open_fingerprinter();
// defer close(*f);
// assert(error == "");
//
// assert(start(*f, sample_rate = 44100, channels = 1) == "");
// silence: [1024] s16;
// for 1..130 assert(feed(*f, silence) == "");
// fp:, error = finish(*f);
// defer free_fingerprint(*fp);
// assert(fp.encoded == "AQAAA0mUaEkSRZEGAA");
// ```
Fingerprinter :: struct {
    handle: *C.ChromaprintContext;
    algorithm: Chromaprint_Algorithm; // Fixed when opened. Meaningless on a zero value.

    state: enum u8 {
        READY;
        FEEDING;
        FINISHED;
    };
    sample_rate: s32;
    channels: s32;
    fed: int; // Values passed to [feed] since [start].
    taken: int; // Items handed out by [take_fingerprint] since [start].
    silence_threshold: s32 = -1;
}

// Makes a [Fingerprinter]. Pair it with [close], which is safe even when this fails. Fails only on an `algorithm` that
// isn't one of the enum's values.
open_fingerprinter :: (algorithm := Chromaprint_Algorithm.TEST2) -> Fingerprinter, error: string {
    if !is_known_algorithm(algorithm) return .{}, tprint("chromaprint.open_fingerprinter: unknown algorithm %", cast(s32) algorithm);
    f: Fingerprinter;
    f.handle = C.chromaprint_new(cast(s32) algorithm);
    f.algorithm = algorithm;
    return f, "";
} @Opens

// Frees what a [Fingerprinter] holds, and zeroes it. Safe twice, and on a zero or failed value.
close :: (f: *Fingerprinter) {
    if f.handle C.chromaprint_free(f.handle);
    f.* = .{};
}

// Begins a new fingerprint, dropping any audio and results from before. `sample_rate` must be above 1000 and at most
// 1000000: the upper limit is ours, as the resampler's table grows with it.
start :: (f: *Fingerprinter, sample_rate: int, channels: int) -> error: string {
    if !f.handle return "chromaprint.start: this Fingerprinter isn't open; get one from open_fingerprinter";
    if sample_rate <= 1000 || sample_rate > 1_000_000 return tprint("chromaprint.start: sample rate must be above 1000 and at most 1000000, not %", sample_rate);
    if channels <= 0 || channels > S32_MAX return tprint("chromaprint.start: channels must be at least 1, not %", channels);

    // A context can't be used twice. Upstream's Start() doesn't reset its silence remover, so that a second run under
    // .TEST4 would keep leading silence and give a different answer from the first. So each run after the first has a
    // new one.
    if f.state != .READY {
        C.chromaprint_free(f.handle);
        f.handle = C.chromaprint_new(cast(s32) f.algorithm);
        if f.silence_threshold >= 0 C.chromaprint_set_option(f.handle, "silence_threshold", f.silence_threshold);
    }

    if !C.chromaprint_start(f.handle, xx sample_rate, xx channels) {
        return tprint("chromaprint.start: Chromaprint refused % Hz, % channels", sample_rate, channels);
    }
    f.state = .FEEDING;
    f.sample_rate = xx sample_rate;
    f.channels = xx channels;
    f.fed = 0;
    f.taken = 0;
    return "";
}

// Adds interleaved 16-bit PCM to the fingerprint. A piece may end in the middle of a frame, as long as the next one
// continues it. Fails if [start] hasn't been called since the last [finish].
feed :: (f: *Fingerprinter, samples: [] s16) -> error: string {
    if !f.handle return "chromaprint.feed: this Fingerprinter isn't open; get one from open_fingerprinter";
    if f.state != .FEEDING return "chromaprint.feed: nothing is in progress; call start first";

    // C takes the size as an int. Pieces split on any boundary give the same result.
    CHUNK :: 1 << 30;
    data := samples.data;
    remaining := samples.count;
    while remaining > 0 {
        count := min(remaining, CHUNK);
        if !C.chromaprint_feed(f.handle, data, xx count) return "chromaprint.feed: Chromaprint refused the audio";
        data += count;
        remaining -= count;
    }
    f.fed += samples.count;
    return "";
}

// Ends the audio and returns the fingerprint, from `context.allocator`; release it with [free_fingerprint]. Fails if
// too little audio arrived to produce any, or if the audio stopped in the middle of a frame.
//
// After [take_fingerprint], this returns what has been produced since, which may be nothing.
finish :: (f: *Fingerprinter) -> Fingerprint, error: string {
    if !f.handle return .{}, "chromaprint.finish: this Fingerprinter isn't open; get one from open_fingerprinter";
    if f.state != .FEEDING return .{}, "chromaprint.finish: nothing is in progress; call start first";
    f.state = .FINISHED;
    if f.fed % f.channels return .{}, tprint("chromaprint.finish: % samples don't divide into % channels", f.fed, f.channels);
    if !C.chromaprint_finish(f.handle) return .{}, "chromaprint.finish: Chromaprint refused to finish";

    fp, error := read_fingerprint(f, "finish");
    if error return .{}, error;
    if !fp.raw.count && !f.taken {
        free_fingerprint(*fp);
        milliseconds := f.fed * 1000 / f.channels / f.sample_rate;
        return .{}, tprint("chromaprint.finish: too little audio for a fingerprint: % ms, and % needs more than % ms", milliseconds, f.algorithm, delay_ms(f.*));
    }
    return fp, "";
}

// Returns the part of the fingerprint ready so far, and forgets it, while the audio goes on. For long streams, to get
// many small fingerprints in place of one large one. It's empty, with no error, if no new item has been completed.
// The result comes from `context.allocator`; release it with [free_fingerprint].
take_fingerprint :: (f: *Fingerprinter) -> Fingerprint, error: string {
    if !f.handle return .{}, "chromaprint.take_fingerprint: this Fingerprinter isn't open; get one from open_fingerprinter";
    if f.state != .FEEDING return .{}, "chromaprint.take_fingerprint: nothing is in progress; call start first";
    fp, error := read_fingerprint(f, "take_fingerprint");
    if error return .{}, error;
    if !C.chromaprint_clear_fingerprint(f.handle) {
        free_fingerprint(*fp);
        return .{}, "chromaprint.take_fingerprint: Chromaprint refused to clear the fingerprint";
    }
    f.taken += fp.raw.count;
    return fp, "";
}

// Sets the level below which `.TEST4` treats leading audio as silence, from 0 to 32767. Fails under other algorithms,
// which don't remove silence. Fingerprints made after changing this won't match AcoustID's.
set_silence_threshold :: (f: *Fingerprinter, threshold: int) -> error: string {
    if !f.handle return "chromaprint.set_silence_threshold: this Fingerprinter isn't open; get one from open_fingerprinter";
    if threshold < 0 || threshold > 32767 return tprint("chromaprint.set_silence_threshold: threshold must be from 0 to 32767, not %", threshold);
    if !C.chromaprint_set_option(f.handle, "silence_threshold", xx threshold) {
        return tprint("chromaprint.set_silence_threshold: % doesn't remove silence", f.algorithm);
    }
    f.silence_threshold = xx threshold;
    return "";
}

// The sample rate Chromaprint resamples to, 11025 Hz. Asserts on a zero value, as do the other three below.
target_sample_rate :: (f: Fingerprinter) -> int {
    assert(f.handle != null, "chromaprint.target_sample_rate: this Fingerprinter isn't open");
    return C.chromaprint_get_sample_rate(f.handle);
} @UseResult

// How many samples at [target_sample_rate] one item of `raw` stands for.
item_duration :: (f: Fingerprinter) -> samples: int {
    assert(f.handle != null, "chromaprint.item_duration: this Fingerprinter isn't open");
    return C.chromaprint_get_item_duration(f.handle);
} @UseResult

// How many milliseconds one item of `raw` stands for, rounded down.
item_duration_ms :: (f: Fingerprinter) -> milliseconds: int {
    assert(f.handle != null, "chromaprint.item_duration_ms: this Fingerprinter isn't open");
    return C.chromaprint_get_item_duration_ms(f.handle);
} @UseResult

// How many samples at [target_sample_rate] pass before the first item. The time an item starts at is its index times
// [item_duration]; this is how much it also looks ahead.
delay :: (f: Fingerprinter) -> samples: int {
    assert(f.handle != null, "chromaprint.delay: this Fingerprinter isn't open");
    return C.chromaprint_get_delay(f.handle);
} @UseResult

// The same as [delay], in milliseconds rounded down.
delay_ms :: (f: Fingerprinter) -> milliseconds: int {
    assert(f.handle != null, "chromaprint.delay_ms: this Fingerprinter isn't open");
    return C.chromaprint_get_delay_ms(f.handle);
} @UseResult

// Compresses a raw fingerprint, as [Fingerprint.encoded] is. The result comes from `context.allocator`. Fails only on
// an algorithm that isn't in the enum, or above 16777215 items, the most the format can state.
//
// ```jai
// encoded, error := encode_fingerprint(.[1, 0]);
// defer free(encoded);
// assert(error == "" && encoded == "AQAAAkEA");
// ```
encode_fingerprint :: (raw: [] u32, algorithm := Chromaprint_Algorithm.TEST2, encoding := Fingerprint_Encoding.BASE64) -> string, error: string {
    if !is_known_algorithm(algorithm) return "", tprint("chromaprint.encode_fingerprint: unknown algorithm %", cast(s32) algorithm);
    if raw.count > 0xFF_FFFF return "", tprint("chromaprint.encode_fingerprint: % items is over the format's limit of 16777215", raw.count);

    empty: u32; // C rejects a null pointer, as an empty slice has.
    encoded: *u8;
    size: s32;
    ok := C.chromaprint_encode_fingerprint(ifx raw.count then raw.data else *empty, xx raw.count, xx algorithm, *encoded, *size, xx (encoding == .BASE64));
    if !ok return "", "chromaprint.encode_fingerprint: Chromaprint refused the fingerprint";
    defer C.chromaprint_dealloc(encoded);

    result := alloc_string(size);
    memcpy(result.data, encoded, size);
    return result, "";
}

// Expands an encoded fingerprint back to raw values, and says which algorithm made it. The result comes from
// `context.allocator`; free it with `array_free`. Fails on anything that isn't a valid fingerprint, or that names an
// algorithm unknown to this version.
//
// ```jai
// raw, algorithm, error := decode_fingerprint("AQAAAkEA");
// defer array_free(raw);
// assert(error == "" && algorithm == .TEST2 && raw.count == 2 && raw[0] == 1 && raw[1] == 0);
//
// _, _, bad := decode_fingerprint("not a fingerprint");
// assert(bad != "");
// ```
decode_fingerprint :: (encoded: string, encoding := Fingerprint_Encoding.BASE64) -> raw: [] u32, algorithm: Chromaprint_Algorithm, error: string {
    if encoded.count > S32_MAX return .[], .TEST1, "chromaprint.decode_fingerprint: over 2 GB of input";

    data: *u32;
    size, algorithm_number: s32;
    ok := C.chromaprint_decode_fingerprint(encoded_data(encoded), xx encoded.count, *data, *size, *algorithm_number, xx (encoding == .BASE64));
    if !ok return .[], .TEST1, "chromaprint.decode_fingerprint: this isn't a valid fingerprint";
    defer C.chromaprint_dealloc(data);

    algorithm := cast(Chromaprint_Algorithm) algorithm_number;
    if !is_known_algorithm(algorithm) return .[], .TEST1, tprint("chromaprint.decode_fingerprint: unknown algorithm %", algorithm_number);
    return copy_items(data, size), algorithm, "";
}

// Reads how many items an encoded fingerprint holds and which algorithm made it, without expanding it. Allocates
// nothing. Fails as [decode_fingerprint] does, except that it only sees the start of the data.
decode_fingerprint_header :: (encoded: string, encoding := Fingerprint_Encoding.BASE64) -> items: int, algorithm: Chromaprint_Algorithm, error: string {
    if encoded.count > S32_MAX return 0, .TEST1, "chromaprint.decode_fingerprint_header: over 2 GB of input";

    size, algorithm_number: s32;
    if !C.chromaprint_decode_fingerprint_header(encoded_data(encoded), xx encoded.count, *size, *algorithm_number, xx (encoding == .BASE64)) {
        return 0, .TEST1, "chromaprint.decode_fingerprint_header: this isn't a valid fingerprint";
    }
    algorithm := cast(Chromaprint_Algorithm) algorithm_number;
    if !is_known_algorithm(algorithm) return 0, .TEST1, tprint("chromaprint.decode_fingerprint_header: unknown algorithm %", algorithm_number);
    return size, algorithm, "";
}

// Summarizes a raw fingerprint in 32 bits, so that similar audio tends to give values that differ in few bits. It's
// the value in [Fingerprint.hash]. An empty fingerprint hashes to 0.
//
// ```jai
// assert(hash_fingerprint(.[19681, 22345, 312312, 453425]) == 17249);
// ```
hash_fingerprint :: (raw: [] u32) -> u32 {
    assert(raw.count <= S32_MAX, "chromaprint.hash_fingerprint: over 2 billion items");
    hash: u32;
    if raw.count C.chromaprint_hash_fingerprint(raw.data, xx raw.count, *hash);
    return hash;
} @UseResult

// A score at or above this from [similarity] means the same audio, as far as this binding's tests can tell, on generated
// audio: changed copies scored at least 0.95, and different music at most 0.66. Ours, not Chromaprint's. Tune it to your
// material.
CHROMAPRINT_MATCH_SCORE :: 0.75;

// Compares two raw fingerprints of the same algorithm by their fraction of matching bits, at the best alignment within
// `max_offset` items. It's 1 for identical audio, and 0 if either is empty. Unrelated noise gives about 0.5, and
// unrelated music up to about 0.66, as it shares notes. See [CHROMAPRINT_MATCH_SCORE] for a threshold.
//
// This is part of this binding, not of Chromaprint, and needs no service. `offset` says how the two line up: `a[i +
// offset]` is compared with `b[i]`. At least half of the shorter fingerprint must overlap for an alignment to count.
// One item of `.TEST2` is about 0.124 seconds ([item_duration_ms]), so the default covers about 15 seconds either way;
// use 0 for no searching.
//
// ```jai
// a := u32.[1, 2, 3, 4];
// assert(similarity(a, a) == 1.0);
//
// b := u32.[0xFFFF_FFFF, 1, 2, 3, 4]; // the same, starting one item later
// score, offset := similarity(a, b);
// assert(score == 1.0 && offset == -1);
// ```
similarity :: (a: [] u32, b: [] u32, max_offset := 120) -> score: float64, offset: int {
    assert(max_offset >= 0, "chromaprint.similarity: max_offset can't be negative");
    if !a.count || !b.count return 0, 0;

    needed := max(1, min(a.count, b.count) / 2);
    best: float64 = -1;
    best_offset := 0;
    for step: 0..max_offset * 2 {
        // 0, 1, -1, 2, -2, ..., so that a tie goes to the smallest shift.
        offset := ifx step & 1 then (step + 1) / 2 else -step / 2;
        rate, overlap := errors_at(a, b, offset);
        if overlap >= needed && 1 - rate > best {
            best = 1 - rate;
            best_offset = offset;
        }
    }
    return max(best, 0), best_offset;
} @UseResult

// The fraction of bits that differ between two raw fingerprints, over the items they share, starting together. 0 for
// identical, about 0.5 for unrelated, and 1 if either is empty, as there's nothing to say they match. Ours, as
// [similarity] is.
//
// ```jai
// assert(bit_error_rate(.[0, 0], .[0, 0xFFFF]) == 0.25);
// ```
bit_error_rate :: (a: [] u32, b: [] u32) -> float64 {
    rate := errors_at(a, b, 0);
    return rate;
} @UseResult

// How long some audio lasts, in whole seconds rounded down, which is the `duration` AcoustID's lookup asks for and what
// `fpcalc` prints. 0 on a rate or channel count that makes no sense. Sending anything to AcoustID is up to you.
//
// ```jai
// samples: [88200 + 44] s16;
// assert(duration(samples, sample_rate = 44100, channels = 1) == 2);
// assert(duration(samples, sample_rate = 44100, channels = 2) == 1);
// ```
duration :: (samples: [] s16, sample_rate: int, channels: int) -> seconds: int {
    if sample_rate <= 0 || channels <= 0 return 0;
    return samples.count / channels / sample_rate;
} @UseResult

// How long the audio passed to [feed] since [start] lasts, in whole seconds rounded down.
duration :: (f: Fingerprinter) -> seconds: int {
    if f.sample_rate <= 0 || f.channels <= 0 return 0;
    return f.fed / f.channels / f.sample_rate;
} @UseResult

// Chromaprint's version, such as "1.6.2". Static.
chromaprint_version :: () -> string {
    return to_string(C.chromaprint_get_version());
} @UseResult

#scope_file

is_known_algorithm :: (algorithm: Chromaprint_Algorithm) -> bool {
    return algorithm >= .TEST1 && algorithm <= .TEST5;
}

// C rejects a null pointer even at size 0, where it would go on to report an invalid fingerprint.
encoded_data :: (encoded: string) -> *u8 {
    if encoded.count return encoded.data;
    return "".data;
}

copy_items :: (data: *u32, count: int) -> [] u32 {
    if count <= 0 return .[];
    items: [] u32;
    items.data = alloc(count * size_of(u32));
    items.count = count;
    memcpy(items.data, data, count * size_of(u32));
    return items;
}

// Copies the current state of the fingerprint out of C.
read_fingerprint :: (f: *Fingerprinter, caller: string) -> Fingerprint, error: string {
    raw: *u32;
    size: s32;
    if !C.chromaprint_get_raw_fingerprint(f.handle, *raw, *size) {
        return .{}, tprint("chromaprint.%: Chromaprint gave no raw fingerprint", caller);
    }
    defer C.chromaprint_dealloc(raw);

    encoded: *u8;
    if !C.chromaprint_get_fingerprint(f.handle, *encoded) {
        return .{}, tprint("chromaprint.%: Chromaprint gave no encoded fingerprint", caller);
    }
    defer C.chromaprint_dealloc(encoded);

    hash: u32;
    if !C.chromaprint_get_fingerprint_hash(f.handle, *hash) {
        return .{}, tprint("chromaprint.%: Chromaprint gave no hash", caller);
    }

    fp: Fingerprint;
    fp.encoded = copy_string(to_string(encoded));
    fp.raw = copy_items(raw, size);
    fp.hash = hash;
    fp.algorithm = f.algorithm;
    fp.allocator = context.allocator;
    return fp, "";
}

// Compares `a[i + offset]` with `b[i]`, for every `i` both have.
errors_at :: (a: [] u32, b: [] u32, offset: int) -> rate: float64, overlap: int {
    first_a := max(offset, 0);
    first_b := max(-offset, 0);
    overlap := min(a.count - first_a, b.count - first_b);
    if overlap <= 0 return 1, 0;
    bits := 0;
    for 0..overlap - 1 bits += count_bits(a[first_a + it] ^ b[first_b + it]);
    return cast(float64) bits / (overlap * 32), overlap;
}

count_bits :: (value: u32) -> int {
    x := value;
    x -= (x >> 1) & 0x5555_5555;
    x = (x & 0x3333_3333) + ((x >> 2) & 0x3333_3333);
    x = (x + (x >> 4)) & 0x0F0F_0F0F;
    return cast(int) ((x * 0x0101_0101) >> 24);
}
