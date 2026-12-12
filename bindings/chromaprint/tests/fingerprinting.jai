// What fingerprints do: stay the same for the same audio, stay close for similar audio, and differ for other audio.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "testkit";
#import "chromaprint";

identical_input_gives_identical_output :: (t: *Test) {
    song := make_song(1, 10);
    defer array_free(song);
    for algorithm: ALGORITHMS {
        a, error := fingerprint(song, SAMPLE_RATE, 1, algorithm);
        defer free_fingerprint(*a);
        expect_equal(error, "");
        expect(a.raw.count > 0);
        expect(a.algorithm == algorithm);

        b, error2 := fingerprint(song, SAMPLE_RATE, 1, algorithm);
        defer free_fingerprint(*b);
        expect_equal(error2, "");
        expect_equal(a.encoded, b.encoded);
        expect_equal(a.hash, b.hash);
        expect_same_items(a.raw, b.raw);
    }
} @test

streaming_matches_one_shot_at_any_block_size :: (t: *Test) {
    check :: (samples: [] s16, rate: int, channels: int, block_sizes: [] int, algorithm: Chromaprint_Algorithm) {
        whole, error := fingerprint(samples, rate, channels, algorithm);
        defer free_fingerprint(*whole);
        expect_equal(error, "");
        expect(whole.raw.count > 0);

        f, open_error := open_fingerprinter(algorithm);
        defer close(*f);
        expect_equal(open_error, "");
        for size: block_sizes {
            expect_equal(start(*f, rate, channels), "");
            at := 0;
            while at < samples.count {
                block := array_view(samples, at, min(size, samples.count - at));
                expect_equal(feed(*f, block), "");
                at += block.count;
            }
            fp, finish_error := finish(*f);
            defer free_fingerprint(*fp);
            expect_equal(finish_error, "");
            expect_equal(fp.encoded, whole.encoded);
            expect_equal(fp.hash, whole.hash);
            expect_same_items(fp.raw, whole.raw);
        }
    }

    song := make_song(2, 10);
    defer array_free(song);
    stereo := to_channels(song, 2);
    defer array_free(stereo);

    // Odd sizes split stereo frames in two, and 32768 is the size of Chromaprint's own buffer.
    SIZES := int.[1, 3, 7, 441, 1024, 4096, 32767, 32768, 32769, 100_000];
    for ALGORITHMS check(song, SAMPLE_RATE, 1, SIZES, it);
    check(stereo, SAMPLE_RATE, 2, SIZES, .TEST2);

    // At Chromaprint's own rate, where it skips the resampler, and at a rate below it.
    low := make_song(3, 10, 11025);
    defer array_free(low);
    check(low, 11025, 1, SIZES, .TEST2);
    lower := make_song(4, 10, 8000);
    defer array_free(lower);
    check(lower, 8000, 1, SIZES, .TEST2);
} @test

identical_channels_mix_to_the_same_mono :: (t: *Test) {
    song := make_song(5, 8);
    defer array_free(song);
    mono, error := fingerprint(song, SAMPLE_RATE, 1);
    defer free_fingerprint(*mono);
    expect_equal(error, "");
    for channels: 2..6 {
        wide := to_channels(song, channels);
        defer array_free(wide);
        fp, wide_error := fingerprint(wide, SAMPLE_RATE, channels);
        defer free_fingerprint(*fp);
        expect_equal(wide_error, "");
        expect_equal(fp.encoded, mono.encoded);
    }
} @test

similar_audio_scores_high :: (t: *Test) {
    song := make_song(6);
    defer array_free(song);
    original, error := fingerprint(song, SAMPLE_RATE, 1);
    defer free_fingerprint(*original);
    expect_equal(error, "");

    check :: (samples: [] s16, rate: int, original: [] u32, label: string, minimum: float64) {
        fp, error := fingerprint(samples, rate, 1);
        defer free_fingerprint(*fp);
        expect_equal(error, "");
        score := similarity(original, fp.raw);
        print("%: %\n", label, score);
        if !assert_that(score, at_least(minimum)) print("%: score %\n", label, score);
    }

    quieter := scaled(song, 3, 10);
    defer array_free(quieter);
    check(quieter, SAMPLE_RATE, original.raw, "quieter", 0.98);

    noisy := with_noise(song, 2000);
    defer array_free(noisy);
    check(noisy, SAMPLE_RATE, original.raw, "with noise", 0.85);

    // Half the sample rate, as a crude downsample would give.
    half := NewArray(song.count / 2, s16);
    defer array_free(half);
    for *half it.* = song[it_index * 2];
    check(half, SAMPLE_RATE / 2, original.raw, "half the sample rate", 0.9);

    // The start cut off, so that only alignment can find it.
    cut := array_view(song, SAMPLE_RATE * 3, song.count - SAMPLE_RATE * 3);
    cut_fp, cut_error := fingerprint(cut, SAMPLE_RATE, 1);
    defer free_fingerprint(*cut_fp);
    expect_equal(cut_error, "");
    score, offset := similarity(original.raw, cut_fp.raw);
    print("three seconds cut: % at offset %\n", score, offset);
    if !assert_that(score, at_least(0.85)) print("cut: score %\n", score);
    // 3 seconds at 44100 Hz is 3 * 11025 / 1365 = 24.2 items in.
    expect(offset >= 23 && offset <= 25, tprint("cut: offset %", offset));
    // And not aligned, it scores like other audio.
    unaligned := similarity(original.raw, cut_fp.raw, max_offset = 0);
    if !assert_that(unaligned, less_than(CHROMAPRINT_MATCH_SCORE)) print("cut, unaligned: score %\n", unaligned);
} @test

unrelated_audio_scores_low :: (t: *Test) {
    SONGS :: 5;
    prints: [SONGS] Fingerprint;
    defer for *prints free_fingerprint(it);
    for *prints {
        song := make_song(cast(u32) (100 + it_index * 37));
        defer array_free(song);
        error: string;
        it.*, error = fingerprint(song, SAMPLE_RATE, 1);
        expect_equal(error, "");
    }

    // White noise has nothing in common with a tune, or with other noise.
    silent: [SAMPLE_RATE * 20] s16;
    noise := with_noise(silent, 15000);
    defer array_free(noise);
    noise_print, noise_error := fingerprint(noise, SAMPLE_RATE, 1);
    defer free_fingerprint(*noise_print);
    expect_equal(noise_error, "");

    highest: float64;
    for i: 0..SONGS - 1 {
        for j: i + 1..SONGS - 1 {
            score := similarity(prints[i].raw, prints[j].raw);
            highest = max_or_nan(highest, score);
            if !assert_that(score, less_than(CHROMAPRINT_MATCH_SCORE)) print("songs % and %: score %\n", i, j, score);
        }
        score := similarity(prints[i].raw, noise_print.raw);
        highest = max_or_nan(highest, score);
        if !assert_that(score, less_than(CHROMAPRINT_MATCH_SCORE)) print("song % and noise: score %\n", i, score);
    }
    print("highest score between unrelated audio: %\n", highest);
} @test

// Upstream's Start() doesn't reset the silence remover, which is why `start` replaces the context.
reusing_a_fingerprinter_matches_a_new_one :: (t: *Test) {
    song := make_song(7, 8);
    defer array_free(song);
    quiet_start := NewArray(song.count + SAMPLE_RATE, s16); // a second of silence, then the song
    defer array_free(quiet_start);
    memcpy(quiet_start.data + SAMPLE_RATE, song.data, song.count * size_of(s16));

    for algorithm: ALGORITHMS {
        fresh, error := fingerprint(quiet_start, SAMPLE_RATE, 1, algorithm);
        defer free_fingerprint(*fresh);
        expect_equal(error, "");

        f := open_fingerprinter(algorithm);
        defer close(*f);
        for 1..3 {
            expect_equal(start(*f, SAMPLE_RATE, 1), "");
            expect_equal(feed(*f, quiet_start), "");
            fp, finish_error := finish(*f);
            defer free_fingerprint(*fp);
            expect_equal(finish_error, "");
            expect_equal(fp.encoded, fresh.encoded);
        }

        // An abandoned run leaves nothing behind.
        expect_equal(start(*f, SAMPLE_RATE, 1), "");
        expect_equal(feed(*f, song), "");
        expect_equal(start(*f, SAMPLE_RATE, 1), "");
        expect_equal(feed(*f, quiet_start), "");
        fp, finish_error := finish(*f);
        defer free_fingerprint(*fp);
        expect_equal(finish_error, "");
        expect_equal(fp.encoded, fresh.encoded);
    }
} @test

test4_ignores_leading_silence_and_others_dont :: (t: *Test) {
    song := make_song(8, 10);
    defer array_free(song);
    with_gap := NewArray(song.count + SAMPLE_RATE * 2, s16);
    defer array_free(with_gap);
    memcpy(with_gap.data + SAMPLE_RATE * 2, song.data, song.count * size_of(s16));

    count_of :: (samples: [] s16, algorithm: Chromaprint_Algorithm) -> int {
        fp, error := fingerprint(samples, SAMPLE_RATE, 1, algorithm);
        defer free_fingerprint(*fp);
        expect_equal(error, "");
        return fp.raw.count;
    }
    // 2 seconds at 11025 Hz is about 16 items, and each algorithm has one for every 1365 samples.
    expect_equal(count_of(with_gap, .TEST4), count_of(song, .TEST4));
    expect(count_of(with_gap, .TEST2) >= count_of(song, .TEST2) + 15);
} @test

algorithms_give_different_fingerprints :: (t: *Test) {
    song := make_song(9, 10);
    defer array_free(song);
    previous: Fingerprint;
    defer free_fingerprint(*previous);
    for ALGORITHMS {
        fp, error := fingerprint(song, SAMPLE_RATE, 1, it);
        expect_equal(error, "");
        // The first encoded byte states the algorithm.
        _, algorithm, header_error := decode_fingerprint_header(fp.encoded);
        expect_equal(header_error, "");
        expect(algorithm == it);
        if it_index expect(fp.encoded != previous.encoded);
        free_fingerprint(*previous);
        previous = fp;
    }
} @test

take_fingerprint_splits_the_same_items :: (t: *Test) {
    song := make_song(10, 12);
    defer array_free(song);
    whole, error := fingerprint(song, SAMPLE_RATE, 1);
    defer free_fingerprint(*whole);
    expect_equal(error, "");

    f := open_fingerprinter();
    defer close(*f);
    expect_equal(start(*f, SAMPLE_RATE, 1), "");
    items: [..] u32;
    defer array_free(items);
    at := 0;
    pieces := 0;
    while at < song.count {
        block := array_view(song, at, min(SAMPLE_RATE, song.count - at));
        expect_equal(feed(*f, block), "");
        at += block.count;
        piece, take_error := take_fingerprint(*f);
        defer free_fingerprint(*piece);
        expect_equal(take_error, "");
        if piece.raw.count pieces += 1;
        array_add(*items, ..piece.raw);
    }
    last, finish_error := finish(*f);
    defer free_fingerprint(*last);
    expect_equal(finish_error, "");
    array_add(*items, ..last.raw);

    expect(pieces > 3);
    expect_same_items(items, whole.raw);
} @test

// Chromaprint's internal rate, and how its items relate to it, from fingerprinter_configuration.h: a 4096-sample frame
// moving a third of the way each time under .TEST2, and a quarter under .TEST5.
timing_is_as_documented_upstream :: (t: *Test) {
    f := open_fingerprinter();
    defer close(*f);
    expect_equal(target_sample_rate(f), 11025);
    expect_equal(item_duration(f), 1365);
    expect_equal(item_duration_ms(f), 123);
    expect(delay(f) > 0);
    expect_equal(delay_ms(f), delay(f) * 1000 / 11025);

    faster := open_fingerprinter(.TEST5);
    defer close(*faster);
    expect_equal(item_duration(faster), 1024);

    // The number of items follows from those.
    song := make_song(11, 10);
    defer array_free(song);
    fp, error := fingerprint(song, SAMPLE_RATE, 1);
    defer free_fingerprint(*fp);
    expect_equal(error, "");
    expected := (10 * 11025 - delay(f)) / item_duration(f);
    expect(abs(fp.raw.count - expected) <= 1, tprint("% items where about % were expected", fp.raw.count, expected));
} @test

duration_rounds_down :: (t: *Test) {
    samples: [44100 * 2 + 100] s16;
    expect_equal(duration(samples, 44100, 1), 2);
    expect_equal(duration(samples, 44100, 2), 1);
    expect_equal(duration(samples, 0, 1), 0);
    expect_equal(duration(samples, 44100, 0), 0);

    f := open_fingerprinter();
    defer close(*f);
    expect_equal(duration(f), 0);
    expect_equal(start(*f, 44100, 1), "");
    expect_equal(feed(*f, samples), "");
    expect_equal(duration(f), 2);
} @test


// Found by running this same audio through the `fpcalc` of Arch's chromaprint 1.6.2 package, which uses another FFT, and
// through upstream's own CMake build with KissFFT. Both gave exactly this. See "How it was checked" in the README.
GOLDEN_ENCODED :: "AQAAZEouKbqCKw1OEe9hK8Jf4PkIhzmO_DGadU8gHqEV6nhCojmloI8c3Dqe5ImGdA_0XMjzBK5o487x5CiZDs3j42wRRxSLhHnw2LgSmDuHv0au4lCT9ziV5IEdibjDQ_zxP8KzLHhY-DEOfcGZCD8eicXZpMKPZhpPhA7OHy-sKcevCE1OTejxy3gFLz8eIR-qK3gWwu2NU8_QwsdzRdCjh6i_I0z0GW8qdFGSPHCo50Lz4Bfx53h45Dl0Hs2bB4yc40nyEH-K2gmY_MQfwP2DJ4mOMzr6osnx4w-uOgABCEIGAUAIIkpgg4gAAjBJoBIIESkMsQgBBBAiAgAEBCJCEIWwIkwgIAVBBChAmEGLWOCoGQAQoQgjhghihBCYCiIQYUYQAwACiggDoACAGCIMcohIAw";

GOLDEN_HASH :: 1845764111;

matches_what_the_reference_tools_give_for_the_same_audio :: (t: *Test) {
    song := make_song(12345, 15);
    defer array_free(song);
    fp, error := fingerprint(song, SAMPLE_RATE, 1);
    defer free_fingerprint(*fp);
    expect_equal(error, "");

    // The bit error rate is printed on every platform, so CI logs show how close each one is (chromaprint.yml's
    // reference job). Exact where CI has confirmed it: Linux x64 and arm64, and Windows x64 (run 48512450323, rate 0).
    // A different libm could round a table entry differently, so that a rare bit flips, which changes nothing for
    // matching, so macOS only needs to stay very close until a run there confirms it.
    golden, _, decode_error := decode_fingerprint(GOLDEN_ENCODED);
    defer array_free(golden);
    expect_equal(decode_error, "");
    expect_equal(fp.raw.count, golden.count);
    rate := bit_error_rate(fp.raw, golden);
    print("    against the reference: bit error rate %, encoded %, hash % (reference %)\n", rate,
          ifx fp.encoded == GOLDEN_ENCODED then "identical" else "different", fp.hash, GOLDEN_HASH);
    #if OS == .LINUX || OS == .WINDOWS {
        expect_equal(fp.encoded, GOLDEN_ENCODED);
        expect_equal(fp.hash, GOLDEN_HASH);
        expect_equal(rate, 0.0);
    } else {
        expect(rate < 0.01, tprint("bit error rate %", rate));
    }
} @test
