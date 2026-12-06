// Compares two WAV files by how they sound:
//     compare a.wav b.wav
//
// The WAV reader is here in the example, in plain Jai: 8, 16, 24 and 32-bit PCM and 32-bit float, any rate and channel
// count. Chromaprint itself only takes samples, so for other formats, decode them with whatever you have.
#import "Basic";
#import "File";
#import "chromaprint";

main :: () {
    args := get_command_line_arguments();
    if args.count != 3 {
        print("usage: % a.wav b.wav\n", args[0]);
        exit(2);
    }

    a := fingerprint_file(args[1]);
    b := fingerprint_file(args[2]);
    defer free_fingerprint(*a);
    defer free_fingerprint(*b);

    score, offset := similarity(a.raw, b.raw);
    print("score %, at offset %: % lines up % items into %\n", score, offset, args[2], offset, args[1]);
    if score >= CHROMAPRINT_MATCH_SCORE print("These sound like the same audio.\n");
    else print("These sound different.\n");
}

fingerprint_file :: (path: string) -> Fingerprint {
    wav, read_error := read_wav(path);
    if read_error {
        print("%: %\n", path, read_error);
        exit(1);
    }
    defer array_free(wav.samples);

    fp, error := fingerprint(wav.samples, wav.sample_rate, wav.channels);
    if error {
        print("%: %\n", path, error);
        exit(1);
    }
    print("%: % Hz, % channels, % seconds, % items, hash %\n", path, wav.sample_rate, wav.channels,
          duration(wav.samples, wav.sample_rate, wav.channels), fp.raw.count, fp.hash);
    return fp;
}

Wav :: struct {
    samples: [] s16; // Interleaved. From context.allocator.
    sample_rate: int;
    channels: int;
}

read_wav :: (path: string) -> Wav, error: string {
    data, ok := read_entire_file(path, log_errors = false);
    if !ok return .{}, "cannot read the file";
    defer free(data);

    if data.count < 12 || slice_at(data, 0, 4) != "RIFF" || slice_at(data, 8, 4) != "WAVE" return .{}, "not a WAV file";

    FORMAT_PCM :: 1;
    FORMAT_FLOAT :: 3;
    FORMAT_EXTENSIBLE :: 0xFFFE;

    wav: Wav;
    format, bits := 0;
    at := 12;
    while at + 8 <= data.count {
        id := slice_at(data, at, 4);
        size := little_endian(data, at + 4, 4);
        body := at + 8;
        if id == "fmt " {
            if size < 16 || body + size > data.count return .{}, "bad fmt chunk";
            format = little_endian(data, body, 2);
            wav.channels = little_endian(data, body + 2, 2);
            wav.sample_rate = little_endian(data, body + 4, 4);
            bits = little_endian(data, body + 14, 2);
            if format == FORMAT_EXTENSIBLE && size >= 26 format = little_endian(data, body + 24, 2);
        } else if id == "data" {
            if !wav.channels return .{}, "the data chunk comes before the fmt chunk";
            supported := (format == FORMAT_PCM && (bits == 8 || bits == 16 || bits == 24 || bits == 32)) || (format == FORMAT_FLOAT && bits == 32);
            if !supported return .{}, tprint("format % at % bits isn't supported", format, bits);

            size = min(size, data.count - body); // Streamed files can claim more than they have.
            width := bits / 8;
            wav.samples = NewArray(size / width, s16);
            for *wav.samples {
                sample_at := body + it_index * width;
                if format == FORMAT_FLOAT {
                    raw := cast(u32) little_endian(data, sample_at, 4);
                    value := (cast(*float32) *raw).*;
                    it.* = cast(s16) (clamp(value, -1, 1) * 32767);
                } else if bits == 8 {
                    it.* = cast(s16) ((cast(int) data[sample_at] - 128) * 256); // 8-bit WAV alone is unsigned
                } else {
                    // The top two bytes of a little-endian signed sample.
                    it.* = cast,no_check(s16) little_endian(data, sample_at + width - 2, 2);
                }
            }
            return wav, "";
        }
        at = body + size + (size & 1); // Chunks are padded to even sizes.
    }
    return .{}, "no data chunk";
}

slice_at :: (data: string, at: int, count: int) -> string {
    result: string;
    result.data = data.data + at;
    result.count = count;
    return result;
}

little_endian :: (data: string, at: int, bytes: int) -> int {
    value := 0;
    for 0..bytes - 1 value |= (cast(int) data[at + it]) << (it * 8);
    return value;
}
