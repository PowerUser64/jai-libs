#import "Extensions/Testing";
#import "midi";

note_names_round_trip :: (t: *Test) {
    for key: 0..127 {
        for flats: bool.[false, true] {
            name := note_name(key, flats);
            back, ok := parse_note_name(name);
            expect(ok, name);
            expect_equal(back, key);
        }
    }
    expect_equal(note_name(127), "G9");
    expect_equal(note_name(60, middle_c_octave = 3), "C3");
    key, ok := parse_note_name("C3", middle_c_octave = 3);
    expect(ok && key == 60);
    key, ok = parse_note_name("E#4");
    expect(ok && key == 65);
    key, ok = parse_note_name("Cb4");
    expect(ok && key == 59);
    for string.["", "H4", "C", "C#", "C-", "C4x", "G#9", "Cb-1"] {
        _, bad := parse_note_name(it);
        expect(!bad, it);
    }
} @test

// Equal temperament against values computed independently: A4 = 440 by definition, and the others are
// 440 * 2^((n - 69) / 12) to the precision printed in standard tuning tables.
frequencies :: (t: *Test) {
    expect_equal(note_to_frequency(69), 440.0);
    expect_equal(note_to_frequency(81), 880.0);
    expect_equal(note_to_frequency(57), 220.0);
    expect_near(note_to_frequency(60), 261.625565, 1.0e-6);
    expect_near(note_to_frequency(21), 27.500000, 1.0e-6); // A0
    expect_near(note_to_frequency(108), 4186.009045, 1.0e-6); // C8
    expect_near(note_to_frequency(0), 8.175799, 1.0e-6);
    expect_near(note_to_frequency(69, a4 = 432), 432.0, 1.0e-12);
    expect_near(note_to_frequency(60, a4 = 415), 246.760477, 1.0e-6); // baroque pitch
    expect_near(note_to_frequency(69.5), 452.8929841231365, 1.0e-9); // a quarter tone up: 440 * 2^(1/24)
    for key: 0..127 expect_near(frequency_to_note(note_to_frequency(cast(float64) key, 442), 442), cast(float64) key, 1.0e-9);
} @test

velocity_curves :: (t: *Test) {
    linear := Velocity_Curve.{};
    for v: 1..127 expect_equal(cast(int) apply_velocity_curve(linear, v), v);
    expect_equal(apply_velocity_curve(linear, 0), 0);
    soft := Velocity_Curve.{ exponent = 0.5 };
    hard := Velocity_Curve.{ exponent = 2 };
    for v: 2..126 {
        expect(apply_velocity_curve(soft, v) >= v);
        expect(apply_velocity_curve(hard, v) <= v);
    }
    narrow := Velocity_Curve.{ minimum = 40, maximum = 100 };
    expect_equal(apply_velocity_curve(narrow, 127), 100);
    expect_equal(apply_velocity_curve(narrow, 1), 40);
    expect_equal(apply_velocity_curve(narrow, 64), 70);
    expect_equal(velocity_to_gain(127), 1.0);
    expect_equal(velocity_to_gain(0), 0.0);
    expect_near(velocity_to_gain(1, range_db = 40), 0.01, 1.0e-12);
    expect_near(velocity_to_gain(64, range_db = 40), 0.1, 1.0e-12); // halfway: -20 dB
} @test
