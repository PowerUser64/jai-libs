// Writes two seconds of tones to libs/dsp/.build/tone.wav, 16-bit stereo at 48 kHz: a PolyBLEP saw, square and
// triangle at A3, then a sine, each faded in and out, with a little pink noise in the right channel, dithered to
// 16 bits with TPDF dither. The file is read back with the stdlib's Wav_File to check it.
//
// Build from libs/dsp: jaic examples/tone.jai -import_dir .. -exe .build/tone && .build/tone
#import "Basic";
#import "Math";
#import "File";
#import "Wav_File";
#import "dsp";

RATE :: 48000;
SECONDS :: 2;

main :: () {
    frames := RATE * SECONDS;
    left := NewArray(frames, float32);
    right := NewArray(frames, float32);
    defer {
        array_free(left);
        array_free(right);
    }

    osc: Poly_Blep_Oscillator;
    init(*osc, cast(float64) RATE, 220, .SAW);
    hiss: Pink_Noise;
    init(*hiss, seed = 1);
    gain := db_to_amplitude(-12.0);
    hiss_gain := db_to_amplitude(-40.0);
    NOTE :: RATE / 2; // four notes of half a second
    for i: 0..frames - 1 {
        // A new waveform each note, at the same phase, so the change lands on its sample.
        if i % NOTE == 0 set_waveform(*osc, Dsp_Waveform.[.SAW, .SQUARE, .TRIANGLE, .SINE][i / NOTE]);
        k := i % NOTE;
        fade := min(1.0, min(k, NOTE - 1 - k) / 480.0); // 10 ms in and out
        x := tick(*osc) * gain * fade;
        left[i] = x;
        right[i] = x + tick(*hiss) * hiss_gain;
    }

    interleaved := NewArray(frames * 2, float32);
    defer array_free(interleaved);
    interleave(.[left, right], interleaved);
    pcm := NewArray(frames * 2, s16);
    defer array_free(pcm);
    dither: Tpdf_Dither;
    init(*dither, seed = 1);
    float_to_int16_dithered(interleaved, pcm, *dither);

    path := tprint("%../.build/tone.wav", #filepath);
    make_directory_if_it_does_not_exist(tprint("%../.build", #filepath));
    bytes := wav_bytes(pcm, channels = 2, rate = RATE);
    defer free(bytes);
    if !write_entire_file(path, bytes) {
        print("couldn't write %\n", path);
        exit(1);
    }

    // Read it back, and measure its level.
    format, samples, ok := get_wav_header(bytes);
    assert(ok && format.nChannels == 2 && format.nSamplesPerSec == RATE && format.wBitsPerSample == 16);
    assert(samples.count == pcm.count * 2);
    level: Envelope_Follower;
    init(*level, cast(float64) RATE, attack_ms = 1, release_ms = 300);
    peak: float;
    for left peak = max(peak, tick(*level, it));
    print("wrote % (% frames, % bytes), peak level % dB\n", path, frames, bytes.count, formatFloat(amplitude_to_db(peak), trailing_width = 1));
}

// A canonical 44-byte WAV header for 16-bit PCM, then the samples. From context.allocator.
wav_bytes :: (pcm: [] s16, channels: int, rate: int) -> string {
    data_size := pcm.count * 2;
    fmt := Waveformatex.{
        wFormatTag = WAVE_FORMAT_PCM,
        nChannels = cast(s16) channels,
        nSamplesPerSec = cast(s32) rate,
        nAvgBytesPerSec = cast(s32) (rate * channels * 2),
        nBlockAlign = cast(s16) (channels * 2),
        wBitsPerSample = 16,
    };
    builder: String_Builder;
    append(*builder, "RIFF");
    put_u32(*builder, cast(u32) (36 + data_size));
    append(*builder, "WAVEfmt ");
    put_u32(*builder, 16);
    append(*builder, cast(*u8) *fmt, 16); // the format chunk, without cbSize
    append(*builder, "data");
    put_u32(*builder, cast(u32) data_size);
    append(*builder, cast(*u8) pcm.data, data_size);
    return builder_to_string(*builder);
}

put_u32 :: (builder: *String_Builder, v: u32) {
    bytes := u8.[cast,trunc(u8) v, cast,trunc(u8) (v >> 8), cast,trunc(u8) (v >> 16), cast,trunc(u8) (v >> 24)];
    append(builder, bytes.data, 4);
}
