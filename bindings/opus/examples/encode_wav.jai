// Encodes a WAV file to Ogg Opus:
//   jaic examples/encode_wav.jai -import_dir .. -exe examples/encode_wav.bin
//   ./examples/encode_wav.bin in.wav out.opus [kbit/s] [voip|audio|lowdelay]
//
// Reads 16-, 24- and 32-bit integer or 32-bit float PCM, any channel count up to 255 (3 to 8 are taken as the
// standard Vorbis-order layouts), at any sample rate: rates Opus doesn't run at are resampled to 48 kHz here first.
// With no arguments, it writes a short stereo WAV of its own in examples/ at 44.1 kHz and encodes that.
#import "Basic";
#import "File";
#import "Math";
#import "String";
#import "opus";

main :: () {
    args := get_command_line_arguments();
    input, output := "", "";
    kbps := 0;
    application := Opus_Application.AUDIO;
    if args.count >= 3 {
        input, output = args[1], args[2];
        if args.count >= 4 kbps = string_to_int(args[3]);
        if args.count >= 5 {
            if args[4] == "voip" application = .VOIP;
            else if args[4] == "lowdelay" application = .RESTRICTED_LOWDELAY;
        }
    } else if args.count == 1 {
        input = tprint("%demo.wav", #filepath);
        output = tprint("%demo.opus", #filepath);
        write_demo_wav(input);
        print("no arguments: wrote % to encode\n", input);
    } else {
        print("usage: encode_wav in.wav out.opus [kbit/s] [voip|audio|lowdelay]\n");
        exit(2);
    }

    wav, error := read_wav(input);
    if error { print("%\n", error); exit(1); }
    print("%: % Hz, % channels, % seconds\n", input, wav.sample_rate, wav.channels, formatFloat(wav.samples.count / cast(float) (wav.sample_rate * wav.channels), trailing_width = 2, zero_removal = .NO));

    samples, rate := wav.samples, wav.sample_rate;
    if !array_find(OPUS_SAMPLE_RATES, rate) {
        samples = resample(wav.samples, wav.channels, rate, 48000);
        print("resampled % Hz to 48000 Hz\n", rate);
        rate = 48000;
    }

    options: Ogg_Opus_Options;
    options.application = application;
    if kbps options.encoder.bitrate = kbps * 1000;
    options.comments = .["ENCODER=jai-libs opus example"];
    start := seconds_since_init();
    opus_error := write_ogg_opus(output, samples, rate, wav.channels, options);
    if opus_error.kind { print("%\n", error_text(opus_error)); exit(1); }
    written, read_ok := read_entire_file(output);
    size := written.count;
    free(written);
    seconds := samples.count / cast(float64) (rate * wav.channels);
    print("wrote %: % bytes, % kbit/s, in % s\n", output, size, formatFloat(size * 8 / seconds / 1000, trailing_width = 1, zero_removal = .NO), formatFloat(seconds_since_init() - start, trailing_width = 2, zero_removal = .NO));

    // Read it back, as a check.
    f, open_error := open_ogg_opus(output);
    defer close(*f);
    if open_error.kind { print("%\n", error_text(open_error)); exit(1); }
    expected := samples.count / wav.channels * (48000 / rate);
    print("reads back as % samples per channel at 48 kHz (expected %)\n", total_samples(f), expected);
    if total_samples(f) != expected exit(1);
}

Wav :: struct {
    samples: [] float32;  // interleaved, -1 to 1
    channels: int;
    sample_rate: int;
}

// A small WAV reader: PCM at 16, 24 or 32 bits, or 32-bit float, plain or WAVE_FORMAT_EXTENSIBLE.
read_wav :: (path: string) -> Wav, error: string {
    text, ok := read_entire_file(path);
    if !ok return .{}, tprint("can't read %", path);
    data := cast([] u8) text;
    u16le :: (d: [] u8, at: int) -> int { return (cast(int) d[at]) + ((cast(int) d[at + 1]) << 8); }
    u32le :: (d: [] u8, at: int) -> int { return u16le(d, at) + (u16le(d, at + 2) << 16); }
    if data.count < 12 || !begins_with(text, "RIFF") || slice(text, 8, 4) != "WAVE" return .{}, tprint("% isn't a WAV file", path);
    format, channels, rate, bits := 0, 0, 0, 0;
    body: [] u8;
    at := 12;
    while at + 8 <= data.count {
        id := slice(text, at, 4);
        size := u32le(data, at + 4);
        chunk := array_view(data, at + 8, min(size, data.count - at - 8));
        if id == "fmt " && chunk.count >= 16 {
            format, channels, rate, bits = u16le(chunk, 0), u16le(chunk, 2), u32le(chunk, 4), u16le(chunk, 14);
            if format == 0xFFFE && chunk.count >= 26 format = u16le(chunk, 24); // the sub-format GUID's first two bytes
        } else if id == "data" {
            body = chunk;
        }
        at += 8 + size + (size & 1);
    }
    if !channels || !body.data return .{}, tprint("% has no format or no data", path);
    is_float := format == 3;
    if !(format == 1 && (bits == 16 || bits == 24 || bits == 32)) && !(is_float && bits == 32)
        return .{}, tprint("% is format % at % bits; this reads 16-, 24- and 32-bit PCM and 32-bit float", path, format, bits);
    width := bits / 8;
    wav: Wav;
    wav.channels, wav.sample_rate = channels, rate;
    wav.samples = NewArray(body.count / width, float32);
    for * wav.samples {
        p := body.data + it_index * width;
        if is_float it.* = (cast(*float32) p).*;
        else if width == 2 it.* = (cast(*s16) p).* / 32768.0;
        else if width == 3 it.* = cast(float32) ((((cast(s32) p[0]) << 8) | ((cast(s32) p[1]) << 16) | ((cast(s32) p[2]) << 24)) / 2147483648.0);
        else it.* = cast(float32) ((cast(*s32) p).* / 2147483648.0);
    }
    return wav, "";
}

// Windowed-sinc resampling, 32 taps a side: plenty for an example, though not what a dedicated resampler gives.
resample :: (input: [] float32, channels: int, from: int, to: int) -> [] float32 {
    frames := input.count / channels;
    out_frames := cast(int) (cast(s64) frames * to / from);
    out := NewArray(out_frames * channels, float32);
    ratio := cast(float64) from / to;
    cutoff := min(cast(float64) 1, 1 / ratio);
    TAPS :: 32;
    for i: 0..out_frames - 1 {
        center := i * ratio;
        first := cast(int) floor(center) - TAPS + 1;
        for c: 0..channels - 1 {
            sum: float64;
            for k: first..first + 2 * TAPS - 1 {
                if k < 0 || k >= frames continue;
                x := k - center;
                window := 0.5 + 0.5 * cos(PI64 * x / TAPS);
                sinc := ifx abs(x) < 1.0e-9 then 1.0 else sin(PI64 * x * cutoff) / (PI64 * x * cutoff);
                sum += input[k * channels + c] * cutoff * sinc * window;
            }
            out[i * channels + c] = cast(float32) sum;
        }
    }
    return out;
}

// Two seconds of a stereo arpeggio at 44.1 kHz, 16-bit.
write_demo_wav :: (path: string) {
    RATE :: 44100;
    frames := RATE * 2;
    pcm := NewArray(frames * 2, s16);
    notes := float64.[261.63, 329.63, 392.00, 523.25];
    for i: 0..frames - 1 {
        note := notes[(i * 8 / RATE) % notes.count];
        t := (i % (RATE / 8)) / cast(float64) RATE;
        v := 0.4 * sin(TAU64 * note * i / RATE) * exp(-6 * t);
        pcm[2 * i] = cast(s16) (v * 32767);
        pcm[2 * i + 1] = cast(s16) (v * 0.6 * 32767);
    }
    header: [..] u8;
    put :: (b: *[..] u8, value: int, bytes: int) { for 0..bytes - 1 array_add(b, cast,no_check(u8) (value >> (8 * it))); }
    array_add(*header, ..cast([] u8) "RIFF");
    put(*header, 36 + pcm.count * 2, 4);
    array_add(*header, ..cast([] u8) "WAVEfmt ");
    put(*header, 16, 4); put(*header, 1, 2); put(*header, 2, 2); put(*header, RATE, 4);
    put(*header, RATE * 4, 4); put(*header, 4, 2); put(*header, 16, 2);
    array_add(*header, ..cast([] u8) "data");
    put(*header, pcm.count * 2, 4);
    bytes: [] u8;
    bytes.count, bytes.data = pcm.count * 2, cast(*u8) pcm.data;
    array_add(*header, ..bytes);
    write_entire_file(path, header.data, header.count);
}
