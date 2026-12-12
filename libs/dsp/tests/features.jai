// Mel filterbank, mel spectrogram, log-mel, MFCC and Whisper front-end tests against librosa (and Whisper's
// algorithm in NumPy).

#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "dsp";
#import,dir "fft_golden";

mel_filterbank_matches_librosa :: (t: *Test) {
    a := make_mel_filterbank(float64, 16000, 400, 80);
    defer close(*a);
    expect_close(a.weights, golden("mel.whisper80"), 1.0e-9, 1.0e-12, "librosa.filters.mel 16 kHz 400 80");
    b := make_mel_filterbank(float64, 22050, 256, 32);
    defer close(*b);
    expect_close(b.weights, golden("mel.default22050"), 1.0e-9, 1.0e-12, "librosa.filters.mel 22050 256 32");
    c := make_mel_filterbank(float64, 22050, 512, 24, fmin = 100, fmax = 8000, htk = true, norm = .NONE);
    defer close(*c);
    expect_close(c.weights, golden("mel.htk"), 1.0e-9, 1.0e-12, "librosa.filters.mel htk");
    d := make_mel_filterbank(float32, 16000, 400, 80);
    defer close(*d);
    expect_close(d.weights, golden("mel.whisper80"), 1.0e-6, 1.0e-9, "float32 bank");

    hz := float64.[0, 440, 999, 1000, 1001, 4000, 11025];
    mels := golden("mel.hz_to_mel");
    for hz {
        if !assert_that(abs(hz_to_mel(it) - mels[it_index]), less_than(1.0e-12)) print("hz_to_mel(%)\n", it);
        if !assert_that(abs(mel_to_hz(hz_to_mel(it)) - it), less_than(1.0e-9)) print("round trip %\n", it);
    }
    htk := golden("mel.hz_to_mel_htk");
    for f: float64.[0, 440, 1000, 11025] assert_that(abs(hz_to_mel(f, htk = true) - htk[it_index]), less_than(1.0e-10));
} @test

mel_filterbank_ranges_cover_the_weights :: (t: *Test) {
    bank := make_mel_filterbank(float32, 16000, 512, 40);
    defer close(*bank);
    for m: 0..bank.mel_count - 1 {
        for k: 0..bank.bin_count - 1 {
            inside := k >= bank.first_bin[m] && k < bank.end_bin[m];
            if !inside expect(bank.weights[m * bank.bin_count + k] == 0, tprint("band % bin % outside its range", m, k));
        }
    }
    zero := make_mel_filterbank(float32, 16000, 512, 40);
    close(*zero);
    close(*zero);
} @test

mel_features_match_librosa :: (t: *Test) {
    y := golden("features.input");
    options: Mel_Options;
    options.stft = .{ n_fft = 512, hop = 160 };
    options.mel_count = 40;

    mel := mel_spectrogram(y, 16000, options);
    defer free_frames(*mel);
    want_mel := golden("features.mel");
    // librosa builds this bank in float32 even for float64 input, hence 1e-6 rather than the bank's 1e-9.
    expect_close(mel.data, want_mel, 1.0e-6, 1.0e-12 * peak(want_mel), "librosa.feature.melspectrogram");

    db := log_mel(y, 16000, options);
    defer free_frames(*db);
    expect_close(db.data, golden("features.log_mel"), 0, 1.0e-5, "librosa.power_to_db");

    c := mfcc(y, 16000, 13, options);
    defer free_frames(*c);
    expect(c.width == 13 && c.count == mel.count);
    expect_close(c.data, golden("features.mfcc"), 0, 1.0e-4, "librosa.feature.mfcc");

    l := mfcc(y, 16000, 13, options, lifter = 22);
    defer free_frames(*l);
    expect_close(l.data, golden("features.mfcc_lifter"), 0, 1.0e-4, "librosa.feature.mfcc lifter=22");

    // float32 within the survey's 1e-4 for MFCCs.
    c32 := mfcc(to_float32(y), 16000, 13, options);
    defer free_frames(*c32);
    expect_close(c32.data, golden("features.mfcc"), 1.0e-4, 1.0e-3, "float32 mfcc");
} @test

whisper_log_mel_matches_whisper :: (t: *Test) {
    y := to_float32(golden("features.input"));
    w := whisper_log_mel(y);
    defer free_frames(*w);
    want := golden("whisper.log_mel");
    expect(w.width == 80 && w.count == want.count / 80, tprint("% frames of %", w.count, w.width));
    expect_close(w.data, want, 0, 1.0e-4, "whisper log_mel_spectrogram");
} @test

power_to_db_floors :: (t: *Test) {
    v := float64.[1, 10, 100, 0, 1.0e-20];
    power_to_db(v, top_db = 25);
    assert_that(abs(v[0]), less_than(1.0e-12)); assert_that(abs(v[1] - 10), less_than(1.0e-12)); assert_that(abs(v[2] - 20), less_than(1.0e-12));
    assert_that(abs(v[3] - (-5)), less_than(1.0e-12)); assert_that(abs(v[4] - (-5)), less_than(1.0e-12));
    u := float64.[0, 1];
    power_to_db(u, top_db = -1);
    assert_that(abs(u[0] + 100), less_than(1.0e-12)); expect(u[1] == 0);
} @test

WHISPER_BANK :: #run make_mel_filterbank(float32, 16000, 400, 80);

mel_filterbank_works_in_run :: (t: *Test) {
    bank := make_mel_filterbank(float32, 16000, 400, 80);
    defer close(*bank);
    for bank.weights expect(it == WHISPER_BANK.weights[it_index]);
    expect(WHISPER_BANK.first_bin[10] == bank.first_bin[10]);
} @test
