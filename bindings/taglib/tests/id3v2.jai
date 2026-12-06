// MP3 with ID3v2.4: tags built here by hand and read by TagLib, and tags written by TagLib and read here by hand.

// The tag every test here starts from, with what it holds.
hand_made_mp3 :: () -> [] u8 {
    frames: [..] u8;
    id3_text_utf8(*frames, "TIT2", "Grüße, 世界");
    id3_text_utf8(*frames, "TPE1", "Ann", "Bo");
    id3_text_utf16(*frames, "TALB", "Ålbum ☃ 🎵");
    id3_text_utf8(*frames, "TRCK", "7/12");
    id3_text_utf8(*frames, "TDRC", "2024-05-06");
    id3_text_utf8(*frames, "TCON", "Jazz");
    {
        body: [..] u8;
        put_u8(*body, 3);
        put_text(*body, "eng");
        put_u8(*body, 0); // Empty description
        put_text(*body, "A comment");
        id3_frame(*frames, "COMM", body);
    }
    {
        body: [..] u8;
        put_u8(*body, 3);
        put_text(*body, "MyKey");
        put_u8(*body, 0);
        put_text(*body, "my value");
        id3_frame(*frames, "TXXX", body);
    }
    {
        body: [..] u8;
        put_u8(*body, 0);
        put_text(*body, "image/png");
        put_u8(*body, 0);
        put_u8(*body, 3); // Front cover
        put_text(*body, "Cover");
        put_u8(*body, 0);
        put_bytes(*body, fake_png());
        id3_frame(*frames, "APIC", body);
    }
    b: [..] u8;
    put_bytes(*b, id3_tag(frames));
    put_bytes(*b, mp3_audio());
    return b;
}

reads_a_hand_made_id3v24_tag :: (t: *Test) {
    push_allocator(temp);
    file, error := open_tag_memory(hand_made_mp3());
    defer close(*file);
    require(expect_ok(error));
    expect_equal(file.format, Taglib_Format.MPEG);
    expect(file.in_memory && !file.read_only);

    basic, tags_error := tags(file);
    expect_ok(tags_error);
    expect_equal(basic.title, "Grüße, 世界");
    expect_equal(basic.album, "Ålbum ☃ 🎵");
    expect_equal(basic.comment, "A comment");
    expect_equal(basic.genre, "Jazz");
    expect_equal(basic.year, 2024);
    expect_equal(basic.track, 7);

    artists := property(file, "artist");
    expect_equal(artists.count, 2);
    if artists.count == 2 {
        expect_equal(artists[0], "Ann");
        expect_equal(artists[1], "Bo");
    }
    expect_equal(property(file, "TRACKNUMBER"), string.["7/12"]);
    expect_equal(property(file, "DATE"), string.["2024-05-06"]);
    expect_equal(property(file, "MYKEY"), string.["my value"]);
    expect_equal(property(file, "NOT_THERE").count, 0);

    pics := pictures(file);
    require(expect_equal(pics.count, 1));
    expect_equal(pics[0].mime_type, "image/png");
    expect_equal(pics[0].description, "Cover");
    expect_equal(pics[0].picture_type, Taglib_Picture_Type.FRONT_COVER);
    expect_equal(pics[0].data, fake_png());
} @test

mp3_audio_properties_match_the_frames :: (t: *Test) {
    push_allocator(temp);
    for style: Taglib_Read_Style.[.FAST, .AVERAGE, .ACCURATE] {
        file, error := open_tag_memory(hand_made_mp3(), style);
        defer close(*file);
        require(expect_ok(error));
        audio, audio_error := audio_properties(file);
        expect_ok(audio_error);
        expect_equal(audio.sample_rate, 44100);
        expect_equal(audio.channels, 1);
        expect_equal(audio.length_ms, MP3_LENGTH_MS);
        expect_equal(audio.bits_per_sample, 0);
        // The Xing header's byte count over its length: 33 * 417 bytes in 835.9 ms.
        expect_equal(audio.bitrate_kbps, 132);
    }
    file := open_tag_memory(hand_made_mp3(), .NONE);
    defer close(*file);
    _, error := audio_properties(file);
    expect_kind(error, .NOT_AVAILABLE);
    basic := tags(file);
    expect_equal(basic.genre, "Jazz"); // Tags still read.
} @test

// Writes into an MP3 with no tag, and checks the result byte by byte against the ID3v2.4 specification.
writes_id3v24_to_the_specification :: (t: *Test) {
    push_allocator(temp);
    audio := mp3_audio();
    file, error := open_tag_memory(audio);
    defer close(*file);
    require(expect_ok(error));
    expect_ok(set_title(*file, "Hello"));
    expect_ok(set_artist(*file, "Ünïcødé ☃ 🎵"));
    expect_ok(set_album(*file, "Café"));
    expect_ok(set_year(*file, 1999));
    expect_ok(set_track(*file, 3));
    expect_ok(set_comment(*file, "Nice"));
    expect_ok(set_genre(*file, "Ambient"));
    expect_ok(save(*file));

    data, bytes_error := bytes(file);
    expect_ok(bytes_error);
    frames, end, ok := read_id3v24(t, data);
    require(ok);

    // The audio follows the tag unchanged, then TagLib's default ID3v1 tag: 128 bytes, Latin-1, zero-padded fields.
    require(expect_equal(data.count - end, audio.count + 128, "audio and ID3v1 size after the tag"));
    expect(memcmp(data.data + end, audio.data, audio.count) == 0, "audio changed");
    v1 := view(data, data.count - 128, 128);
    field :: (b: [] u8, at: int, size: int) -> string {
        n := 0;
        while n < size && b[at + n] n += 1;
        for at + n..at + size - 1 if b[it] != 0 return "<not zero-padded>";
        return latin1_to_utf8(view(b, at, n));
    }
    expect_equal(text_at(v1, 0, 3), "TAG");
    expect_equal(field(v1, 3, 30), "Hello");
    expect_equal(field(v1, 63, 30), "Café");
    expect_equal(text_at(v1, 93, 4), "1999");
    expect_equal(field(v1, 97, 28), "Nice");
    expect_equal(v1[125], 0, "ID3v1.1 marker");
    expect_equal(v1[126], 3, "ID3v1.1 track");
    expect_equal(v1[127], 26, "genre: Ambient is 26 in ID3v1's list");

    check_text :: (frames: [] Id3_Frame, id: string, want_encoding: int, want: string) #expand {
        frame := find_frame(frames, id);
        if !expect(frame != null, tprint("no % frame", id)) return;
        expect_equal(frame.flags, 0, tprint("% flags", id));
        encoding, values := text_frame_values(frame);
        expect_equal(encoding, want_encoding, tprint("% encoding", id));
        expect_equal(values, string.[want], id);
    }
    // TagLib writes Latin-1 where the text fits, which "Café" does, and UTF-8 otherwise, as ID3v2.4 allows.
    check_text(frames, "TIT2", 0, "Hello");
    check_text(frames, "TPE1", 3, "Ünïcødé ☃ 🎵");
    check_text(frames, "TALB", 0, "Café");
    check_text(frames, "TDRC", 0, "1999");
    check_text(frames, "TRCK", 0, "3");
    check_text(frames, "TCON", 0, "Ambient");
    expect(find_frame(frames, "TYER") == null, "TYER is ID3v2.3's; ID3v2.4 has TDRC");

    comment := find_frame(frames, "COMM");
    if expect(comment != null, "no COMM frame") {
        body := comment.body;
        expect_equal(body[0], 0, "COMM encoding");
        // No language was given, and id3v2.4.0-structure.txt section 4 says unknown is "XXX".
        expect_equal(text_at(body, 1, 3), "XXX", "COMM language");
        description, text, found := split_terminated(view(body, 4, body.count - 4), 1);
        expect(found && description.count == 0, "COMM description");
        expect_equal(latin1_to_utf8(text), "Nice");
    }

    // The bytes TagLib wrote read back through TagLib the same.
    again := open_tag_memory(data);
    defer close(*again);
    basic := tags(again);
    expect_equal(basic.artist, "Ünïcødé ☃ 🎵");
    expect_equal(basic.year, 1999);
} @test

properties_round_trip :: (t: *Test) {
    push_allocator(temp);
    file, error := open_tag_memory(hand_made_mp3());
    defer close(*file);
    require(expect_ok(error));

    expect_ok(set_property(*file, "Composer", "Clara", "Dmitri", "Ëlo 🎹"));
    expect_ok(remove_property(*file, "mykey"));
    expect_ok(remove_property(*file, "never was"));
    expect_ok(save(*file));

    again := open_tag_memory(bytes(file));
    defer close(*again);
    map := properties(again);
    seen := 0;
    keys: [..] string;
    for map {
        expect_equal(it_index, seen);
        seen += 1;
        array_add(*keys, it.key);
        if it.key == "COMPOSER" expect_equal(it.values, string.["Clara", "Dmitri", "Ëlo 🎹"]);
        if it.key == "ARTIST" expect_equal(it.values, string.["Ann", "Bo"]);
        expect(it.key != "MYKEY", "MYKEY was removed");
    }
    expect_equal(seen, map.entries.count);
    expect(array_find(keys, "COMPOSER") && array_find(keys, "TITLE") && array_find(keys, "ALBUM"), tprint("keys: %", keys));

    // Stopping early works.
    count := 0;
    for map { count += 1; if count == 2 break; }
    expect_equal(count, 2);

    // Replacing the whole map removes what isn't listed.
    expect_ok(set_properties(*again, .[.{"TITLE", .["Only"]}, .{"ARTIST", .["X", "Y"]}, .{"artist", .["Z"]}]));
    expect_ok(save(*again));
    third := open_tag_memory(bytes(again));
    defer close(*third);
    map = properties(third);
    expect_equal(map.entries.count, 2);
    expect_equal(property(third, "ARTIST"), string.["X", "Y", "Z"]);
    expect_equal(property(third, "TITLE"), string.["Only"]);
    expect_equal(pictures(third).count, 1); // Pictures aren't properties

    // The frames are where ID3v2.4 puts them: TPE1 with values split by zero bytes.
    frames, _, ok := read_id3v24(t, bytes(third));
    require(ok);
    artist := find_frame(frames, "TPE1");
    if expect(artist != null, "no TPE1") {
        _, values := text_frame_values(artist);
        expect_equal(values, string.["X", "Y", "Z"]);
    }
    expect(find_frame(frames, "TCOM") == null && find_frame(frames, "TALB") == null, "old frames stayed");
} @test

pictures_are_written_as_apic_frames :: (t: *Test) {
    push_allocator(temp);
    file, error := open_tag_memory(mp3_audio());
    defer close(*file);
    require(expect_ok(error));
    expect_equal(pictures(file).count, 0);

    jpeg_ish: [..] u8;
    put_bytes(*jpeg_ish, u8.[0xFF, 0xD8, 0xFF, 0xE0]);
    put_zeros(*jpeg_ish, 1000);
    put_bytes(*jpeg_ish, u8.[0xFF, 0xD9]);
    expect_ok(add_picture(*file, .{data = fake_png(), mime_type = "image/png", description = "Front ☃", picture_type = .FRONT_COVER}));
    expect_ok(add_picture(*file, .{data = jpeg_ish, mime_type = "image/jpeg", picture_type = .BACK_COVER}));
    expect_ok(save(*file));

    frames, _, ok := read_id3v24(t, bytes(file));
    require(ok);
    check_apic :: (frame: *Id3_Frame, mime: string, type: int, description: string, data: [] u8) #expand {
        if !expect(frame != null, "missing APIC") return;
        body := frame.body;
        encoding := cast(int) body[0];
        rest := view(body, 1, body.count - 1);
        got_mime, after, found := split_terminated(rest, 1);
        expect(found, "APIC MIME type has no terminator");
        expect_equal(cast(string) got_mime, mime);
        expect_equal(after[0], type, "picture type");
        width := ifx encoding == 1 || encoding == 2 then 2 else 1;
        got_description, picture := split_terminated(view(after, 1, after.count - 1), width);
        expect_equal(decode_id3_text(encoding, got_description), description);
        expect_equal(picture, data);
    }
    check_apic(find_frame(frames, "APIC", 0), "image/png", 3, "Front ☃", fake_png());
    check_apic(find_frame(frames, "APIC", 1), "image/jpeg", 4, "", jpeg_ish);

    expect_ok(remove_pictures(*file, .FRONT_COVER));
    left := pictures(file);
    require(expect_equal(left.count, 1));
    expect_equal(left[0].picture_type, Taglib_Picture_Type.BACK_COVER);
    expect_equal(left[0].data, jpeg_ish);

    expect_ok(remove_pictures(*file));
    expect_ok(save(*file));
    // With nothing else in it, TagLib drops the ID3v2 tag altogether.
    expect(find_bytes(bytes(file), "APIC") < 0, "APIC frames stayed");
    expect_equal(pictures(file).count, 0);
} @test

basic_fields_round_trip_any_text :: (t: *Test) {
    push_allocator(temp);
    samples :: string.["", "plain", "Ünïcødé", "日本語のタイトル", "emoji 🎵🎶 and a 𝄞 clef", "tab\tand \"quotes\""];
    for samples {
        file := open_tag_memory(mp3_audio());
        defer close(*file);
        expect_ok(set_title(*file, it));
        expect_ok(set_comment(*file, it));
        expect_ok(save(*file));
        again := open_tag_memory(bytes(file));
        defer close(*again);
        basic := tags(again);
        expect_equal(basic.title, it);
        expect_equal(basic.comment, it);
    }
} @test
