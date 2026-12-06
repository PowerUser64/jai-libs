// EBU Tech 3342's loudness range (LRA) cases 1 to 4, as that document defines their signals: 1 kHz stereo sines at 48
// kHz, expected within 1 LU. Cases 5 and 6 are recorded programmes, which aren't committed.

expect_range :: (segments: [] Segment, want: float64, loc := #caller_location) {
    samples := tone(segments);
    defer array_free(samples);
    meter := measure(samples, 2, .RANGE);
    defer close(*meter);
    got, error := loudness_range(meter);
    expect_kind(error, .NONE, loc = loc);
    expect_near(got, want, 1, loc = loc);

    // Measured with the histogram, it's the same within its 0.1 LU steps.
    approximate := measure(samples, 2, .RANGE | .HISTOGRAM);
    defer close(*approximate);
    expect_near(loudness_range(approximate), got, 0.15, loc = loc);
}

case_1_ten_lu :: (t: *Test) {
    expect_range(.[.{ 20, -20 }, .{ 20, -30 }], 10);
} @test
case_2_five_lu :: (t: *Test) {
    expect_range(.[.{ 20, -20 }, .{ 20, -15 }], 5);
} @test
case_3_twenty_lu :: (t: *Test) {
    expect_range(.[.{ 20, -40 }, .{ 20, -20 }], 20);
} @test
case_4_fifteen_lu :: (t: *Test) {
    expect_range(.[.{ 20, -50 }, .{ 20, -35 }, .{ 20, -20 }, .{ 20, -35 }, .{ 20, -50 }], 15);
} @test

steady_tone_has_no_range :: (t: *Test) {
    expect_range(.[.{ 30, -23 }], 0);
    // Under 3 s, there's no short-term block yet.
    expect_range(.[.{ 2, -20 }, .{ 0.9, -40 }], 0);
} @test

// Several meters measure one programme together: two halves give what one meter gives for the whole.
range_across_meters :: (t: *Test) {
    first := tone(.[.{ 20, -20 }]);
    second := tone(.[.{ 20, -30 }]);
    defer array_free(first);
    defer array_free(second);
    a := measure(first, 2, .RANGE);
    b := measure(second, 2, .RANGE);
    defer close(*a);
    defer close(*b);
    expect_near(loudness_range(a), 0, 0.1);
    expect_near(loudness_range(b), 0, 0.1);
    together, error := loudness_range(*a, *b);
    expect_kind(error, .NONE);
    expect_near(together, 10, 1);
} @test
