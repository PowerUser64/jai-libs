// Decodes an Ogg Opus file to a 16-bit WAV at 48 kHz, showing its header and tags on the way:
//   jaic examples/decode_file.jai -import_dir .. -exe examples/decode_file.bin
//   ./examples/decode_file.bin in.opus [out.wav]
//
// With no arguments, it writes a short file of its own in examples/ and decodes that. The WAV defaults to the input's
// name with .wav.
#import "Basic";
#import "File";
#import "Math";
#import "String";
#import "opus";

main :: () {
    args := get_command_line_arguments();
    input := "";
    if args.count >= 2 {
        input = args[1];
    } else {
        input = tprint("%sweep.opus", #filepath);
        sweep := NewArray(48000 * 3, float32);
        phase: float64;
        for * sweep {
            phase += TAU64 * (100 * pow(100.0, it_index / cast(float64) sweep.count)) / 48000;
            it.* = cast(float32) (0.3 * sin(phase));
        }
        error := write_ogg_opus(input, sweep, 48000, 1, .{comments = .["TITLE=Sweep", "ARTIST=decode_file.jai"]});
        if error.kind { print("%\n", error_text(error)); exit(1); }
        print("no arguments: wrote a 3 s sweep to %\n", input);
    }
    output := ifx args.count >= 3 then args[2] else tprint("%.wav", path_strip_extension(input));

    f, error := open_ogg_opus(input);
    defer close(*f);
    if error.kind { print("%\n", error_text(error)); exit(1); }
    head := f.head;
    total := total_samples(f);
    print("%\n", input);
    print("  % channels, mapping family %, % streams (% coupled)\n", head.channels, head.mapping_family, head.streams, head.coupled_streams);
    print("  pre-skip %, original rate % Hz, output gain % dB\n", head.pre_skip, head.input_sample_rate, head.output_gain_db);
    print("  % samples per channel: % s, % kbit/s on average\n", total, formatFloat(total / 48000.0, trailing_width = 3, zero_removal = .NO), average_bitrate(f) / 1000);
    found := tags(f);
    print("  vendor: %\n", found.vendor);
    for found.comments print("  %\n", it);

    pcm: [..] s16;
    buffer := NewArray(5760 * f.channels, float32);
    peak: float;
    while true {
        n, read_error := read(*f, buffer);
        if read_error.kind == .HOLE { print("  a gap in the data at sample %\n", tell(f)); continue; }
        if read_error.kind { print("%\n", error_text(read_error)); exit(1); }
        if !n break;
        for 0..n * f.channels - 1 {
            v := buffer[it];
            peak = max(peak, abs(v));
            array_add(*pcm, cast(s16) (clamp(v, -1, 1) * 32767));
        }
    }
    write_wav(output, pcm, f.channels, 48000);
    print("wrote %: % samples per channel, peak % dBFS\n", output, pcm.count / f.channels, formatFloat(20 * log(max(peak, 1.0e-9)) / log(10.0), trailing_width = 1, zero_removal = .NO));
    if total >= 0 && pcm.count / f.channels != total exit(1);
}

write_wav :: (path: string, pcm: [] s16, channels: int, rate: int) {
    b: [..] u8;
    put :: (b: *[..] u8, value: int, bytes: int) { for 0..bytes - 1 array_add(b, cast,no_check(u8) (value >> (8 * it))); }
    array_add(*b, ..cast([] u8) "RIFF");
    put(*b, 36 + pcm.count * 2, 4);
    array_add(*b, ..cast([] u8) "WAVEfmt ");
    put(*b, 16, 4); put(*b, 1, 2); put(*b, channels, 2); put(*b, rate, 4);
    put(*b, rate * channels * 2, 4); put(*b, channels * 2, 2); put(*b, 16, 2);
    array_add(*b, ..cast([] u8) "data");
    put(*b, pcm.count * 2, 4);
    bytes: [] u8;
    bytes.count, bytes.data = pcm.count * 2, cast(*u8) pcm.data;
    array_add(*b, ..bytes);
    write_entire_file(path, b.data, b.count);
}
