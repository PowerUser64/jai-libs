// Real speech, when a recording is at hand: maintainers only, and skipped otherwise. Nothing is downloaded or committed.
//
// The recording is test_wavs/0.wav of sherpa-onnx's zipformer-small-en-2023-06-26 model, which bindings/sherpa-onnx's
// tools/fetch_model.jai downloads (SHA-256 6bc58a4e...): 6.6 s of one man reading, 16 kHz mono 16-bit. It's LibriSpeech
// utterance 1089-134686-0000, and LibriSpeech is CC BY 4.0 (Panayotov et al., openslr.org/12), so it may be used in a
// test with credit, though it's still not committed here. The test looks for it under $SHERPA_ONNX_MODELS, then
// ../sherpa-onnx/models; or set RNNOISE_SPEECH_WAV to any 16 kHz mono 16-bit WAV of speech.
//
// It's raised to 48 kHz by 3 with a windowed-sinc filter written here (the binding stays independent of soxr).
// Measured on linux-x64: 528 of 662 frames (80%) have a voice probability over 0.5, the rest being mostly the pauses
// between words; and with white noise at 5 dB SNR added (seed 8), output SNR is 13.0 dB, 7.8 dB better. Thresholds:
// 50% of frames, and 5 dB better.
#import "Basic";
#import "Math";
#import "File";
#import "File_Utilities";
#import "Extensions/Environment";
#import "Extensions/Testing";
#import "rnnoise";

real_speech :: (t: *Test) {
    path := speech_path();
    if !path skip(t, "no speech recording: set RNNOISE_SPEECH_WAV, or fetch sherpa-onnx's models (see the top of tests/speech.jai)");
    speech16, error := read_mono_s16_wav(path);
    require_equal(error, "");
    clean := upsample_by_3(speech16,, temp);

    d := open_rnnoise();
    defer close(*d);
    out: [RNNOISE_FRAME_SIZE] float32;
    frame: [RNNOISE_FRAME_SIZE] float32;
    voiced := 0;
    frames := clean.count / RNNOISE_FRAME_SIZE;
    for k: 0..frames - 1 {
        for i: 0..RNNOISE_FRAME_SIZE - 1 frame[i] = cast(float32) clean[k * RNNOISE_FRAME_SIZE + i];
        if denoise_frame(*d, out, frame) > 0.5 voiced += 1;
    }
    fraction := voiced / cast(float64) frames;
    log("%: % of % frames have voice probability over 0.5", path, voiced, frames);
    if !assert_that(fraction, at_least(0.5)) print("only % of the frames of speech look like a voice\n", fraction);

    noisy := add_noise(clean, 5, 8,, temp);
    denoised := rnnoise(to_float32(noisy,, temp),, temp);
    signal: float64 = 0;
    before: float64 = 0;
    after: float64 = 0;
    for i: SR / 2..clean.count - 1 {
        signal += clean[i] * clean[i];
        before += (noisy[i] - clean[i]) * (noisy[i] - clean[i]);
        e := denoised[i] - clean[i];
        after += e * e;
    }
    gain := 10 * log(before / after) / log(10.0);
    log("speech at 5 dB SNR: % dB better, % dB out", gain, 10 * log(signal / after) / log(10.0));
    if !assert_that(gain, at_least(5)) print("speech at 5 dB SNR came out only % dB better\n", gain);
} @test

#scope_file

speech_path :: () -> string {
    explicit := environment_variable("RNNOISE_SPEECH_WAV");
    if explicit return explicit;
    MODEL :: "sherpa-onnx-zipformer-small-en-2023-06-26/test_wavs/0.wav";
    root := environment_variable("SHERPA_ONNX_MODELS");
    if root && file_exists(tprint("%/%", root, MODEL)) return tprint("%/%", root, MODEL);
    local := tprint("%../../sherpa-onnx/models/%", #filepath, MODEL);
    if file_exists(local) return local;
    return "";
}

// The samples, as floats in [-1, 1], of a 16 kHz mono 16-bit PCM WAV file.
read_mono_s16_wav :: (path: string) -> [] float64, error: string {
    data, ok := read_entire_file(path,, temp);
    if !ok return .[], tprint("can't read %", path);
    u16_at :: (s: string, at: int) -> int {
        return cast(int) s[at] | ((cast(int) s[at + 1]) << 8);
    }
    u32_at :: (s: string, at: int) -> int {
        return u16_at(s, at) | (u16_at(s, at + 2) << 16);
    }
    if data.count < 12 || slice(data, 0, 4) != "RIFF" || slice(data, 8, 4) != "WAVE" return .[], "not a WAV file";
    at := 12;
    rate := 0;
    channels := 0;
    bits := 0;
    while at + 8 <= data.count {
        id := slice(data, at, 4);
        size := u32_at(data, at + 4);
        body := at + 8;
        if id == "fmt " {
            channels = u16_at(data, body + 2);
            rate = u32_at(data, body + 4);
            bits = u16_at(data, body + 14);
        } else if id == "data" {
            if channels != 1 || rate != 16000 || bits != 16 return .[], tprint("% is % Hz, % channels, % bits; this needs 16000 Hz mono 16-bit", path, rate, channels, bits);
            count := min(size, data.count - body) / 2;
            result := NewArray(count, float64,, temp);
            for i: 0..count - 1 {
                v := u16_at(data, body + 2 * i);
                if v >= 32768 v -= 65536;
                result[i] = v / 32768.0;
            }
            return result, "";
        }
        at = body + size + (size & 1);
    }
    return .[], "no data chunk";
}

// 16 kHz to 48 kHz: zeros between samples, then a low-pass at 7.2 kHz, a sinc with a Blackman window over 97 taps.
upsample_by_3 :: (x: [] float64) -> [] float64 {
    TAPS :: 97;
    h: [TAPS] float64;
    for k: 0..TAPS - 1 {
        n := k - (TAPS - 1) / 2;
        cutoff := 7200.0 / 48000.0;
        sinc := ifx n == 0 then 2 * cutoff else sin(TAU64 * cutoff * n) / (PI64 * n);
        window := 0.42 - 0.5 * cos(TAU64 * k / (TAPS - 1)) + 0.08 * cos(2 * TAU64 * k / (TAPS - 1));
        h[k] = 3 * sinc * window;
    }
    out := NewArray(x.count * 3, float64);
    for i: 0..out.count - 1 {
        sum: float64 = 0;
        for k: 0..TAPS - 1 {
            j := i - k + (TAPS - 1) / 2;
            if j < 0 || j >= out.count || j % 3 != 0 continue;
            sum += h[k] * x[j / 3];
        }
        out[i] = sum;
    }
    return out;
}
