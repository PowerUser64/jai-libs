// Writes a short WAV file, tags it, adds a cover picture, then reads everything back: the basic tag, the whole
// property map and the audio properties. Needs no arguments; the file goes to examples/hello_out.wav.
#import "Basic";
#import "File";
#import "Math";
#import "taglib";

// A second of a 440 Hz tone, 16-bit mono at 8 kHz, as a WAV file.
make_wav :: () -> [] u8 {
    RATE :: 8000;
    b: [..] u8;
    put32 :: (b: *[..] u8, v: int) { for 0..3 array_add(b, cast,no_check(u8) (v >> (it * 8))); }
    put16 :: (b: *[..] u8, v: int) { for 0..1 array_add(b, cast,no_check(u8) (v >> (it * 8))); }
    text :: (b: *[..] u8, s: string) { array_add(b, ..cast([] u8) s); }
    text(*b, "RIFF"); put32(*b, 36 + RATE * 2); text(*b, "WAVE");
    text(*b, "fmt "); put32(*b, 16); put16(*b, 1); put16(*b, 1); put32(*b, RATE); put32(*b, RATE * 2); put16(*b, 2); put16(*b, 16);
    text(*b, "data"); put32(*b, RATE * 2);
    for 0..RATE - 1 put16(*b, cast(int) (8000 * sin(TAU64 * 440 * it / RATE)));
    return b;
}

main :: () {
    print("TagLib %\n", taglib_version());
    path := "examples/hello_out.wav";
    wav := make_wav();
    defer array_free(wav);
    if !write_entire_file(path, wav.data, wav.count) { print("can't write %\n", path); exit(1); }

    {
        file, error := open_tag_file(path);
        defer close(*file);
        if error.kind { print("%\n", error_text(error)); exit(1); }
        set_title(*file, "A Tone");
        set_artist(*file, "Jai");
        set_year(*file, 2026);
        set_property(*file, "COMPOSER", "Ann", "Bo");
        cover := u8.[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]; // The start of a PNG: a stand-in for a real cover
        add_picture(*file, .{data = cover, mime_type = "image/png", picture_type = .FRONT_COVER});
        error = save(*file);
        if error.kind { print("%\n", error_text(error)); exit(1); }
    }

    file, error := open_tag_file(path);
    defer close(*file);
    if error.kind { print("%\n", error_text(error)); exit(1); }

    basic := tags(file);
    defer free_tags(*basic);
    print("% (%): \"%\" by %, %\n", path, file.format, basic.title, basic.artist, basic.year);

    map := properties(file);
    defer free_properties(*map);
    for map print("  % = %\n", it.key, it.values);

    found := pictures(file);
    defer array_free(found);
    for found print("  picture: %, %, % bytes\n", it.picture_type, it.mime_type, it.data.count);

    audio := audio_properties(file);
    print("  % ms, % Hz, % channel(s), % bits\n", audio.length_ms, audio.sample_rate, audio.channels, audio.bits_per_sample);

    assert(basic.title == "A Tone" && audio.length_ms == 1000 && audio.sample_rate == 8000 && found.count == 1);
}
