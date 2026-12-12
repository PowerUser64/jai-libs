// Decoding WAV in memory and from a file, with miniaudio's channel and rate conversion, and the errors.
#import "Basic";
#import "File";
#import "Extensions/Testing";
#import "miniaudio";

// A 16-bit PCM WAV of `samples`, written out by hand.
make_wav :: (samples: [] s16, channels: int, rate: int) -> [] u8 {
    b: String_Builder;
    put32 :: (b: *String_Builder, v: int) { for 0..3 append(b, cast(u8) ((v >> (8 * it)) & 0xff)); }
    put16 :: (b: *String_Builder, v: int) { for 0..1 append(b, cast(u8) ((v >> (8 * it)) & 0xff)); }
    data := samples.count * 2;
    append(*b, "RIFF"); put32(*b, 36 + data); append(*b, "WAVE");
    append(*b, "fmt "); put32(*b, 16); put16(*b, 1); put16(*b, channels); put32(*b, rate);
    put32(*b, rate * channels * 2); put16(*b, channels * 2); put16(*b, 16);
    append(*b, "data"); put32(*b, data);
    for samples put16(*b, cast(int) cast,no_check(u16) it);
    return cast([] u8) builder_to_string(*b);
}

decodes_pcm_exactly :: (t: *Test) {
    samples := s16.[0, 16384, -16384, 32767, -32768, 8192];
    wav := make_wav(samples, 2, 22050);
    defer free(cast(string) wav);
    audio, error := decode_audio(wav);
    defer free_decoded_audio(*audio);
    require(error.kind == .NONE, error_text(error));
    expect_equal(audio.channels, 2);
    expect_equal(audio.sample_rate, 22050);
    expect_equal(audio.frames, 3);
    require(audio.samples.count == 6);
    // miniaudio's s16 to f32: x / 32768.
    for samples expect_equal(audio.samples[it_index], cast(float) it / 32768.0);
} @test

converts_channels :: (t: *Test) {
    samples := s16.[8192, -8192, 4096];
    wav := make_wav(samples, 1, 8000);
    defer free(cast(string) wav);
    audio, error := decode_audio(wav, channels = 2);
    defer free_decoded_audio(*audio);
    require(error.kind == .NONE, error_text(error));
    expect_equal(audio.channels, 2);
    expect_equal(audio.frames, 3);
    // Mono to stereo copies the one channel to both.
    for f: 0..2 {
        expect_equal(audio.samples[f * 2], cast(float) samples[f] / 32768.0);
        expect_equal(audio.samples[f * 2 + 1], cast(float) samples[f] / 32768.0);
    }
} @test

converts_the_rate :: (t: *Test) {
    // A second of a constant at 8 kHz, to 16 kHz: twice the frames, and a constant stays the constant.
    samples: [8000] s16;
    for * samples it.* = 8192;
    wav := make_wav(samples, 1, 8000);
    defer free(cast(string) wav);
    audio, error := decode_audio(wav, sample_rate = 16000);
    defer free_decoded_audio(*audio);
    require(error.kind == .NONE, error_text(error));
    expect_equal(audio.sample_rate, 16000);
    expect(abs(audio.frames - 16000) <= 2, tprint("% frames", audio.frames));
    for 100..audio.frames - 100 if !assert_that(abs(audio.samples[it] - 0.25), at_most(1.0e-6)) { print("sample % is %\n", it, audio.samples[it]); break; }
} @test

decodes_a_file :: (t: *Test) {
    dir := copy_string(temp_dir(t));
    defer free(dir);
    path := tprint("%/tone.wav", dir);
    samples := s16.[1000, 2000, 3000, 4000];
    wav := make_wav(samples, 1, 44100);
    defer free(cast(string) wav);
    require(write_entire_file(path, wav.data, wav.count));
    audio, error := decode_audio_file(path);
    defer free_decoded_audio(*audio);
    require(error.kind == .NONE, error_text(error));
    expect_equal(audio.frames, 4);
    expect_equal(audio.samples[3], 4000.0 / 32768.0);
} @test

errors :: (t: *Test) {
    _, e1 := decode_audio(.[]);
    expect_equal(e1.kind, Miniaudio_Error_Kind.FILE);
    junk := cast([] u8) "this is not audio at all, not even close to it.";
    _, e2 := decode_audio(junk);
    expect(e2.kind != .NONE, "junk decoded");
    _, e3 := decode_audio_file("/no/such/file.wav");
    expect_equal(e3.kind, Miniaudio_Error_Kind.FILE);
    a: Decoded_Audio;
    free_decoded_audio(*a);
    free_decoded_audio(*a);
} @test

temporary_storage_works :: (t: *Test) {
    wav := make_wav(s16.[1, 2], 1, 8000,, temp);
    audio, error := decode_audio(wav,, temp);
    expect(error.kind == .NONE);
    expect_equal(audio.frames, 2);
} @test
