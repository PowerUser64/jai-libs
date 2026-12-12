// SPDX-License-Identifier: GPL-2.0-or-later
// Stretches a WAV file, in pure Jai.
//
//     stretch_wav IN.wav OUT.wav RATIO [PITCH] [formants]
//
// Reads 16-bit, 24-bit or 32-bit integer and 32-bit float WAV with one or two channels (more channels aren't handled by
// the algorithm). Writes 32-bit float.
#import "Basic";
#import "File";
#import "String";
#import "staffpad-timestretch";

Wav :: struct {
    rate: int;
    channels: int;
    frames: int;
    left: [] float32;
    right: [] float32;
}

main :: () {
    args := get_command_line_arguments();
    if args.count < 4 {
        print("usage: stretch_wav IN.wav OUT.wav RATIO [PITCH] [formants]\n");
        exit(2);
    }
    ratio := number_argument(args[3]);
    pitch: float64 = 1;
    if args.count > 4 pitch = number_argument(args[4]);
    formants := args.count > 5 && args[5] == "formants";

    wav, read_error := read_wav(args[1]);
    if read_error fail(read_error);

    out_left, out_right: [] float32;
    error: string;
    if wav.channels == 1 {
        out_left, error = stretch(wav.left, ratio, pitch, wav.rate, formants);
    } else {
        out_left, out_right, error = stretch(wav.left, wav.right, ratio, pitch, wav.rate, formants);
    }
    if error fail(error);

    if !write_wav(args[2], out_left, out_right, wav.rate) fail(tprint("could not write %", args[2]));
    print("% frames at % Hz became % frames: % s to % s\n", wav.frames, wav.rate, out_left.count, cast(float64) wav.frames / wav.rate, cast(float64) out_left.count / wav.rate);
}

fail :: (message: string) {
    print("%\n", message);
    exit(1);
}

number_argument :: (text: string) -> float64 {
    value, ok := string_to_float64(text);
    if !ok fail(tprint("not a number: %", text));
    return value;
}

read_wav :: (path: string) -> Wav, error: string {
    data, ok := read_entire_file(path);
    if !ok return .{}, tprint("could not read %", path);
    bytes := cast(*u8) data.data;

    u16_at :: (bytes: *u8, offset: int) -> int {
        return (cast(int) bytes[offset]) | ((cast(int) bytes[offset + 1]) << 8);
    }
    u32_at :: (bytes: *u8, offset: int) -> int {
        return u16_at(bytes, offset) | (u16_at(bytes, offset + 2) << 16);
    }

    if data.count < 12 || slice(data, 0, 4) != "RIFF" || slice(data, 8, 4) != "WAVE" return .{}, "not a WAV file";

    wav: Wav;
    format, bits := 0, 0;
    body: *u8;
    body_size := 0;
    position := 12;
    while position + 8 <= data.count {
        id := slice(data, position, 4);
        size := u32_at(bytes, position + 4);
        start := position + 8;
        if id == "fmt " && start + 16 <= data.count {
            format = u16_at(bytes, start);
            wav.channels = u16_at(bytes, start + 2);
            wav.rate = u32_at(bytes, start + 4);
            bits = u16_at(bytes, start + 14);
            if format == 0xfffe && start + 26 <= data.count format = u16_at(bytes, start + 24); // WAVE_FORMAT_EXTENSIBLE
        } else if id == "data" {
            body = bytes + start;
            body_size = min(size, data.count - start);
        }
        position = start + size + (size & 1);
    }
    if !body return .{}, "no audio in the file";
    if wav.channels != 1 && wav.channels != 2 return .{}, tprint("% channels: this algorithm takes one or two", wav.channels);
    if !((format == 1 && (bits == 16 || bits == 24 || bits == 32)) || (format == 3 && bits == 32)) return .{}, tprint("unsupported WAV format % with % bits", format, bits);

    step := bits / 8;
    wav.frames = body_size / (step * wav.channels);
    wav.left = NewArray(wav.frames, float32);
    if wav.channels == 2 wav.right = NewArray(wav.frames, float32);
    for frame: 0..wav.frames - 1 {
        for channel: 0..wav.channels - 1 {
            p := body + (frame * wav.channels + channel) * step;
            value: float32;
            if format == 3 {
                value = (cast(*float32) p).*;
            } else if bits == 16 {
                value = (cast(float32) (cast(*s16) p).*) / 32768.0;
            } else if bits == 24 {
                raw := (cast(s32) p[0]) | ((cast(s32) p[1]) << 8) | ((cast(s32) (cast(*s8) p)[2]) << 16);
                value = (cast(float32) raw) / 8388608.0;
            } else {
                // Divided by 2^31 in two steps, each exact: the official compiler makes `/ 2147483648.0` a float64.
                value = (cast(float32) (cast(*s32) p).*) / 65536 / 32768;
            }
            if channel == 0 wav.left[frame] = value;
            else wav.right[frame] = value;
        }
    }
    return wav, "";
}

write_wav :: (path: string, left: [] float32, right: [] float32, rate: int) -> bool {
    channels := ifx right.count then 2 else 1;
    body_size := left.count * channels * 4;
    file_bytes := NewArray(44 + body_size, u8);
    defer array_free(file_bytes);

    text :: (bytes: [] u8, offset: int, value: string) {
        memcpy(bytes.data + offset, value.data, value.count);
    }
    u16_to :: (bytes: [] u8, offset: int, value: int) {
        bytes[offset] = cast,trunc(u8) value;
        bytes[offset + 1] = cast,trunc(u8) (value >> 8);
    }
    u32_to :: (bytes: [] u8, offset: int, value: int) {
        u16_to(bytes, offset, value);
        u16_to(bytes, offset + 2, value >> 16);
    }
    text(file_bytes, 0, "RIFF");
    u32_to(file_bytes, 4, 36 + body_size);
    text(file_bytes, 8, "WAVEfmt ");
    u32_to(file_bytes, 16, 16);
    u16_to(file_bytes, 20, 3); // float
    u16_to(file_bytes, 22, channels);
    u32_to(file_bytes, 24, rate);
    u32_to(file_bytes, 28, rate * channels * 4);
    u16_to(file_bytes, 32, channels * 4);
    u16_to(file_bytes, 34, 32);
    text(file_bytes, 36, "data");
    u32_to(file_bytes, 40, body_size);

    out := cast(*float32) (file_bytes.data + 44);
    for i: 0..left.count - 1 {
        out[i * channels] = left[i];
        if channels == 2 out[i * channels + 1] = right[i];
    }
    as_text: string;
    as_text.data = file_bytes.data;
    as_text.count = file_bytes.count;
    return write_entire_file(path, as_text);
}
