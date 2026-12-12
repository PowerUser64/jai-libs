// Sampling, against llama.cpp's own samplers, on fixed logits and with no model. Everything here is what the oracle
// tools/oracle/sampler_ids.cpp prints, from upstream's code; the logits, chains and steps must stay the same in both.
//
// This is the exact test of seeded sampling. Comparing the tokens a model gives can't be: rounding that differs by compiler and
// instruction set moves the logits slightly, and the picks then part ways. Upstream itself shows it, in CI run 48218731101,
// on one machine, from one seed: its MSVC AVX2 build ends a 64-token continuation in 1623 322, its MSVC AVX-512 build in 508
// 788, and its clang-cl AVX2 build in 508 18864. Across 40 seeds, its x64 variants never agreed over all 64 tokens.
//
// One list serves every standard library tried: upstream built with libstdc++ and with LLVM's libc++ picks the same, and this
// test passes through the Windows archive, built with MSVC's. The random pick goes through std::uniform_real_distribution and
// expf, which a standard library or C library could change: if one ever differs here, it needs a list of its own, chosen by
// the library the archive is built with.
#import "Basic";
#import "Extensions/Testing";
#import "ggml";
#import "llama";
C :: #import "llama/c";

CANDIDATES :: 64;
STEPS :: 64;

// Distinct at every step, since 37 is coprime with 64, so no sort has a tie to break. Eighths, so exact in a float.
fixed_logit :: (i: int, step: int) -> float32 {
    return cast(float32) (((i * 37 + step * 11) % CANDIDATES) - 32) / 8;
}

// What the sampler picks at each step, telling it each pick as `sample` would.
picks :: (sampler: *Llama_Sampler) -> [STEPS] Llama_Token {
    result: [STEPS] Llama_Token;
    data: [CANDIDATES] C.llama_token_data;
    for step: 0..STEPS - 1 {
        for i: 0..CANDIDATES - 1 data[i] = .{id = cast(Llama_Token) i, logit = fixed_logit(i, step), p = 0};
        current := C.llama_token_data_array.{data = data.data, size = CANDIDATES, selected = -1, sorted = false};
        C.llama_sampler_apply(sampler.handle, *current);
        if !expect(current.selected >= 0 && current.selected < cast(s64) current.size, tprint("step %: selected %", step, current.selected)) return result;
        result[step] = current.data[current.selected].id;
        C.llama_sampler_accept(sampler.handle, result[step]);
    }
    return result;
}

expect_picks :: (got: [] Llama_Token, want: [] Llama_Token, what: string, loc := #caller_location) {
    expect(got.count == want.count, tprint("%: % picks, expected %", what, got.count, want.count), loc = loc);
    for got if it != want[it_index] {
        expect(false, tprint("%: step % picked %, expected %", what, it_index, it, want[it_index]), loc = loc);
        return;
    }
}

USUAL_OPTIONS :: Llama_Sampler_Options.{temperature = 0.8, top_k = 40, top_p = 0.95, min_p = 0, seed = 42};

the_usual_chain_picks_as_upstream :: (t: *Test) {
    sampler := make_sampler(USUAL_OPTIONS);
    defer close(*sampler);
    got := picks(*sampler);
    expect_picks(got, USUAL_PICKS, "from options");

    // The same chain written out step by step.
    steps := Llama_Sampler_Step.[.{kind = .TOP_K, count = 40}, .{kind = .TOP_P, value = 0.95}, .{kind = .TEMPERATURE, value = 0.8}, .{kind = .DISTRIBUTION, seed = 42}];
    by_hand := make_sampler(steps);
    defer close(*by_hand);
    again := picks(*by_hand);
    expect_picks(again, USUAL_PICKS, "step by step");
} @test

penalties_and_min_p_pick_as_upstream :: (t: *Test) {
    sampler := make_sampler(.{temperature = 1.5, top_k = 20, top_p = 0.9, min_p = 0.02, repeat_penalty = 1.3, frequency_penalty = 0.1, presence_penalty = 0.2, repeat_last = 16, seed = 7});
    defer close(*sampler);
    got := picks(*sampler);
    expect_picks(got, PENALIZED_PICKS, "penalized");
} @test

// How many steps the usual chain has with these penalties, and whether the first one is theirs.
chain_with :: (repeat: float32, frequency: float32, presence: float32) -> steps: int, penalizes: bool {
    sampler := make_sampler(.{repeat_penalty = repeat, frequency_penalty = frequency, presence_penalty = presence});
    defer close(*sampler);
    first := C.llama_sampler_name(C.llama_sampler_chain_get(sampler.handle, 0));
    return C.llama_sampler_chain_n(sampler.handle), to_string(first) == "penalties";
}

// A penalty that's a NaN isn't the one that does nothing, so llama.cpp gets it, as it would from C.
a_penalty_is_left_out_only_if_it_does_nothing :: (t: *Test) {
    bits: u32 = 0x7fc0_0000;
    nan := (cast(*float32) *bits).*;
    usual, penalizes := chain_with(1, 0, 0);
    expect(!penalizes, "no penalties");
    for float32.[1.5, nan] for place: 0..2 {
        steps, there := chain_with(ifx place == 0 then it else 1, ifx place == 1 then it else 0, ifx place == 2 then it else 0);
        expect(there && steps == usual + 1, tprint("% as penalty %: % steps, and % without", it, place, steps, usual));
    }
} @test

// The chain above has min-p 0.02 after top-k 20 and top-p 0.9, where it removes nothing, so it can't show min-p is there.
// Here min-p 0.3 is the only filter, and keeps only the logits within ln(1/0.3) = 1.20 of the largest: 10 of the 64.
min_p_removes_candidates_as_upstream :: (t: *Test) {
    sampler := make_sampler(.{temperature = 1, top_k = 0, top_p = 1, min_p = 0.3, seed = 99});
    defer close(*sampler);
    got := picks(*sampler);
    expect_picks(got, MIN_P_PICKS, "min-p from options");
    // Worked out here too: each pick is one of the 10 largest, whose i * 37 + step * 11 is 54 to 63 (mod 64).
    for got expect((it * 37 + it_index * 11) % CANDIDATES >= CANDIDATES - 10, tprint("step %: min-p 0.3 should have removed %", it_index, it));

    steps := Llama_Sampler_Step.[.{kind = .MIN_P, value = 0.3}, .{kind = .TEMPERATURE, value = 1}, .{kind = .DISTRIBUTION, seed = 99}];
    by_hand := make_sampler(steps);
    defer close(*by_hand);
    again := picks(*by_hand);
    expect_picks(again, MIN_P_PICKS, "min-p step by step");
} @test

typical_sampling_picks_as_upstream :: (t: *Test) {
    steps := Llama_Sampler_Step.[.{kind = .TYPICAL, value = 0.9}, .{kind = .TEMPERATURE, value = 1.1}, .{kind = .DISTRIBUTION, seed = 1234567}];
    sampler := make_sampler(steps);
    defer close(*sampler);
    got := picks(*sampler);
    expect_picks(got, TYPICAL_PICKS, "typical");
} @test

greedy_picks_the_largest :: (t: *Test) {
    sampler := make_sampler(.{temperature = 0});
    defer close(*sampler);
    got := picks(*sampler);
    expect_picks(got, GREEDY_PICKS, "greedy");
    // Worked out here too: the largest logit is the i with i * 37 + step * 11 = 63 (mod 64).
    for got expect((it * 37 + it_index * 11) % CANDIDATES == CANDIDATES - 1, tprint("step %: % isn't the largest", it_index, it));
} @test

a_seed_replays_and_another_differs :: (t: *Test) {
    sampler := make_sampler(USUAL_OPTIONS);
    defer close(*sampler);
    expect_equal(sampler_seed(sampler), 42);
    first := picks(*sampler);
    reset(*sampler);
    second := picks(*sampler);
    expect_picks(second, first, "after reset");

    options := USUAL_OPTIONS;
    options.seed = 7;
    other := make_sampler(options);
    defer close(*other);
    expect_equal(sampler_seed(other), 7);
    different := picks(*other);
    same := 0;
    for different if it == first[it_index] same += 1;
    expect(same < STEPS / 2, tprint("seed 7 picked as seed 42 did at % of % steps", same, STEPS));
} @test

USUAL_PICKS :: Llama_Token.[
    62, 55, 32, 37, 16, 40, 50, 48, 27, 30, 61, 19, 60, 48, 35, 49,
    2, 52, 5, 34, 32, 56, 50, 45, 43, 27, 51, 26, 40, 17, 3, 27,
    51, 52, 52, 31, 55, 27, 44, 47, 26, 10, 48, 39, 18, 40, 26, 5,
    34, 20, 54, 47, 0, 53, 46, 32, 42, 40, 48, 15, 39, 44, 16, 24,
];

PENALIZED_PICKS :: Llama_Token.[
    57, 10, 44, 37, 61, 14, 12, 41, 27, 49, 33, 45, 24, 8, 6, 37,
    28, 62, 17, 39, 32, 9, 2, 45, 15, 46, 44, 23, 21, 0, 48, 20,
    42, 35, 14, 50, 1, 27, 63, 61, 45, 5, 22, 37, 49, 47, 62, 3,
    34, 58, 42, 59, 31, 17, 53, 18, 61, 47, 5, 17, 20, 23, 4, 26,
];

TYPICAL_PICKS :: Llama_Token.[
    12, 48, 18, 35, 47, 45, 29, 29, 20, 49, 16, 38, 24, 20, 44, 37,
    45, 38, 5, 25, 6, 16, 47, 62, 48, 51, 51, 42, 21, 3, 10, 34,
    51, 33, 5, 17, 41, 20, 4, 52, 5, 31, 53, 44, 28, 16, 0, 5,
    60, 13, 49, 57, 0, 29, 20, 6, 23, 28, 45, 17, 34, 63, 42, 33,
];

MIN_P_PICKS :: Llama_Token.[
    43, 55, 46, 44, 16, 59, 43, 29, 51, 30, 16, 33, 31, 22, 32, 23,
    21, 38, 43, 22, 32, 49, 40, 19, 62, 27, 32, 4, 40, 12, 10, 34,
    6, 54, 21, 12, 3, 1, 44, 28, 14, 12, 60, 20, 42, 16, 57, 62,
    3, 51, 4, 40, 57, 43, 60, 13, 11, 28, 5, 36, 15, 25, 61, 2,
];

GREEDY_PICKS :: Llama_Token.[
    19, 36, 53, 6, 23, 40, 57, 10, 27, 44, 61, 14, 31, 48, 1, 18,
    35, 52, 5, 22, 39, 56, 9, 26, 43, 60, 13, 30, 47, 0, 17, 34,
    51, 4, 21, 38, 55, 8, 25, 42, 59, 12, 29, 46, 63, 16, 33, 50,
    3, 20, 37, 54, 7, 24, 41, 58, 11, 28, 45, 62, 15, 32, 49, 2,
];
