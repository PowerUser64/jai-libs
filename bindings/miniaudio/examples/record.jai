// Records five seconds from the default input device into record.wav, as 16-bit PCM at the device's rate.
//     jaic examples/record.jai -import_dir .. -exe examples/record.bin && examples/record.bin [seconds]
//
// The callback runs on miniaudio's audio thread and only copies samples into a buffer reserved beforehand; the file
// is written here, after the device stops, so the audio thread never waits on the disk.
#import "Basic";
#import "File";
#import "miniaudio";

Recording :: struct {
    samples: [] s16;
    written: int;       // samples, not frames
}

take :: (r: *Recording, output: [] s16, input: [] s16, frames: int) {
    n := min(input.count, r.samples.count - r.written);
    if n > 0 memcpy(r.samples.data + r.written, input.data, n * size_of(s16));
    r.written += max(n, 0);
}

main :: () {
    seconds := 5;
    args := get_command_line_arguments();
    if args.count > 1 seconds = max(1, string_to_int(args[1]));

    r: Recording;
    device, error := open_device(.{kind = .CAPTURE}, *r, take);
    defer close(*device);
    if error.kind != .NONE { print("%\n", error_text(error)); exit(1); }
    r.samples = NewArray(seconds * device.sample_rate * device.capture_channels, s16);

    print("recording % s from % (%), % Hz, % channels\n", seconds, device.capture_name, backend_name(device.backend), device.sample_rate, device.capture_channels);
    start(*device);
    sleep_milliseconds(cast(s32) (seconds * 1000 + 100));
    stop(*device);

    write_wav("record.wav", array_view(r.samples, 0, r.written), device.capture_channels, device.sample_rate);
    print("wrote record.wav, % frames\n", r.written / device.capture_channels);
}

write_wav :: (path: string, samples: [] s16, channels: int, rate: int) {
    b: String_Builder;
    put32 :: (b: *String_Builder, v: int) { for 0..3 append(b, cast(u8) ((v >> (8 * it)) & 0xff)); }
    put16 :: (b: *String_Builder, v: int) { for 0..1 append(b, cast(u8) ((v >> (8 * it)) & 0xff)); }
    append(*b, "RIFF"); put32(*b, 36 + samples.count * 2); append(*b, "WAVE");
    append(*b, "fmt "); put32(*b, 16); put16(*b, 1); put16(*b, channels); put32(*b, rate);
    put32(*b, rate * channels * 2); put16(*b, channels * 2); put16(*b, 16);
    append(*b, "data"); put32(*b, samples.count * 2);
    for samples put16(*b, cast(int) cast,no_check(u16) it);
    write_entire_file(path, builder_to_string(*b));
}
