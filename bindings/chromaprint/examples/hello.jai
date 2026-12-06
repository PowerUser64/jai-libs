// Generates audio, fingerprints it, and shows that the same audio matches and different audio doesn't.
#import "Basic";
#import "Math";
#import "chromaprint";

SAMPLE_RATE :: 44100;

// Twenty seconds of a random melody over a drone. The seed picks the tune.
make_song :: (seed: u32) -> [] s16 {
    state := seed;
    SCALE :: float64.[220, 247, 277, 330, 370, 440, 494, 554, 660, 740];
    samples := NewArray(SAMPLE_RATE * 20, s16);
    note := SCALE[0];
    for *samples {
        if it_index % (SAMPLE_RATE / 4) == 0 {
            state = state * 1664525 + 1013904223; // a small generator, so that every run makes the same tunes
            note = SCALE[(state >> 16) % SCALE.count];
        }
        t := cast(float64) it_index / SAMPLE_RATE;
        value := 0.5 * sin(TAU64 * note * t) + 0.25 * sin(TAU64 * note * 2 * t) + 0.15 * sin(TAU64 * note * 3 * t);
        it.* = cast(s16) (value * 16000);
    }
    return samples;
}

main :: () {
    print("Chromaprint %\n", chromaprint_version());

    song := make_song(1);
    other_song := make_song(2);
    defer array_free(song);
    defer array_free(other_song);

    // The same song a little quieter, as a re-encode might leave it.
    copy := array_copy(song);
    defer array_free(copy);
    for *copy it.* = cast(s16) (cast(int) it.* * 7 / 10);

    a, error := fingerprint(song, SAMPLE_RATE, 1);
    if error {
        print("%\n", error);
        exit(1);
    }
    defer free_fingerprint(*a);
    print("% items, hash %, encoded: %...\n", a.raw.count, a.hash, slice_of(a.encoded, 32));

    b:, error = fingerprint(copy, SAMPLE_RATE, 1);
    if error {
        print("%\n", error);
        exit(1);
    }
    defer free_fingerprint(*b);

    c:, error = fingerprint(other_song, SAMPLE_RATE, 1);
    if error {
        print("%\n", error);
        exit(1);
    }
    defer free_fingerprint(*c);

    same := similarity(a.raw, b.raw);
    different := similarity(a.raw, c.raw);
    print("the same song, quieter: % (%)\n", same, verdict(same));
    print("a different song:       % (%)\n", different, verdict(different));

    if same < CHROMAPRINT_MATCH_SCORE || different >= CHROMAPRINT_MATCH_SCORE exit(1);
}

verdict :: (score: float64) -> string {
    return ifx score >= CHROMAPRINT_MATCH_SCORE then "match" else "no match";
}

slice_of :: (text: string, count: int) -> string {
    result := text;
    result.count = min(count, text.count);
    return result;
}
