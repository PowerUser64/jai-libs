// Denoises a WAV file: 16-bit PCM, any number of channels, at any sample rate. Each channel is denoised on its own,
// and audio not at 48 kHz is resampled there and back with bindings/soxr.
//   jacket run -- noisy.wav clean.wav     (from this folder, whose jacket.toml finds the libraries)
#import "Basic";
#import "File";
#import "Wav_File";
#import "rnnoise";
#import "soxr";

main :: () {
    args := get_command_line_arguments();
    if args.count != 3 {
        print("usage: % in.wav out.wav\n", args[0]);
        exit(1);
    }
    data, ok := read_entire_file(args[1]);
    if !ok fail("can't read %", args[1]);
    format, pcm, parsed := get_wav_header(data);
    if !parsed || format.wFormatTag != WAVE_FORMAT_PCM || format.wBitsPerSample != 16 fail("% isn't a 16-bit PCM WAV file", args[1]);
    channels := cast(int) format.nChannels;
    rate := cast(float64) format.nSamplesPerSec;
    frames := pcm.count / (2 * channels);
    interleaved: [] s16;
    interleaved.data = cast(*s16) pcm.data;
    interleaved.count = frames * channels;

    output := NewArray(frames * channels, s16);
    channel := NewArray(frames, float32);
    for c: 0..channels - 1 {
        for f: 0..frames - 1 channel[f] = interleaved[f * channels + c] / 32768.0;
        at_48k := channel;
        if rate != cast(float64) RNNOISE_SAMPLE_RATE {
            resampled, error := resample(channel, rate, cast(float64) RNNOISE_SAMPLE_RATE);
            if error fail("%", error);
            at_48k = resampled;
        }
        clean, error := rnnoise(at_48k);
        if error fail("%", error);
        if rate != cast(float64) RNNOISE_SAMPLE_RATE {
            back, back_error := resample(clean, cast(float64) RNNOISE_SAMPLE_RATE, rate);
            if back_error fail("%", back_error);
            clean = back;
        }
        for f: 0..frames - 1 {
            v := ifx f < clean.count then clean[f] * 32768.0 else 0;
            output[f * channels + c] = cast(s16) clamp(v, -32768.0, 32767.0);
        }
    }
    write_wav(args[2], output, channels, format.nSamplesPerSec);
    print("wrote %: % frames, % channels, % Hz\n", args[2], frames, channels, format.nSamplesPerSec);
}

write_wav :: (path: string, samples: [] s16, channels: int, rate: s32) {
    builder: String_Builder;
    put :: (b: *String_Builder, value: u32, bytes: int) {
        for 0..bytes - 1 append(b, cast(u8) ((value >> (8 * it)) & 0xff));
    }
    size := cast(u32) (samples.count * 2);
    append(*builder, "RIFF");
    put(*builder, 36 + size, 4);
    append(*builder, "WAVEfmt ");
    put(*builder, 16, 4);
    put(*builder, 1, 2);
    put(*builder, cast(u32) channels, 2);
    put(*builder, cast(u32) rate, 4);
    put(*builder, cast(u32) (rate * channels * 2), 4);
    put(*builder, cast(u32) (channels * 2), 2);
    put(*builder, 16, 2);
    append(*builder, "data");
    put(*builder, size, 4);
    append(*builder, cast(*u8) samples.data, samples.count * 2);
    if !write_entire_file(path, builder_to_string(*builder)) fail("can't write %", path);
}

fail :: (format: string, args: ..Any) {
    print(format, ..args);
    print("\n");
    exit(1);
}
