// Encodes a second of a two-note chord at 64 kbit/s, decodes it, and shows that the notes survive, then writes it to
// examples/hello.opus and reads that back. Needs no input:
//   jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin
#import "Basic";
#import "Math";
#import "opus";

main :: () {
    print("%\n", opus_version());
    RATE :: 48000;
    FRAME :: 960; // 20 ms
    chord := NewArray(RATE, float32);
    for * chord it.* = 0.3 * sin(TAU * 440 * it_index / cast(float) RATE) + 0.2 * sin(TAU * 660 * it_index / cast(float) RATE);

    encoder, error := open_opus_encoder(RATE, channels = 1, options = .{bitrate = 64000});
    defer close(*encoder);
    if error.kind { print("%\n", error_text(error)); exit(1); }
    decoder := open_opus_decoder(RATE, channels = 1);
    defer close(*decoder);

    decoded: [..] float32;
    bytes := 0;
    for frame: 0..RATE / FRAME - 1 {
        packet, error := encode(*encoder, array_view(chord, frame * FRAME, FRAME),, temp);
        if error.kind { print("%\n", error_text(error)); exit(1); }
        bytes += packet.count;
        out: [FRAME] float32;
        n := decode(*decoder, packet, out);
        array_add(*decoded, ..array_view(out, 0, n));
    }
    print("% packets, % bytes: % kbit/s; the decoder lags by % samples\n", RATE / FRAME, bytes, bytes * 8 / 1000, lookahead(encoder));

    // How strong each note is in the decoded audio, after the lookahead, against a note that isn't there.
    delay := lookahead(encoder);
    view := array_view(decoded, delay, decoded.count - delay);
    for hz: float.[440, 660, 550] print("% Hz: amplitude %\n", hz, formatFloat(amplitude_at(view, hz, RATE), trailing_width = 3, zero_removal = .NO));

    path := tprint("%hello.opus", #filepath);
    error = write_ogg_opus(path, chord, RATE, channels = 1, .{comments = .["TITLE=Chord"]});
    if error.kind { print("%\n", error_text(error)); exit(1); }
    audio, read_error := read_ogg_opus(path);
    defer free_audio(*audio);
    if read_error.kind { print("%\n", error_text(read_error)); exit(1); }
    print("wrote and read back %: % samples, as written: %\n", path, audio.samples.count, audio.samples.count == chord.count);
    if audio.samples.count != chord.count || amplitude_at(audio.samples, 440, RATE) < 0.25 exit(1);
}

// The amplitude of the component of `x` at `hz`, by correlation with a sine and a cosine.
amplitude_at :: (x: [] float32, hz: float, rate: int) -> float {
    re, im: float64;
    for x {
        phase := TAU64 * hz * it_index / rate;
        re += it * cos(phase);
        im += it * sin(phase);
    }
    return cast(float) (2 * sqrt(re * re + im * im) / x.count);
}
