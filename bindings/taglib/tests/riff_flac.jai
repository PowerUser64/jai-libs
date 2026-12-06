// WAV with RIFF INFO, and FLAC with Vorbis comments and PICTURE blocks: files built here, read by TagLib, written by
// TagLib and checked here against the formats.

reads_riff_info_and_wav_properties :: (t: *Test) {
    push_allocator(temp);
    wav := wav_file(.["INAM", "A title", "IART", "An artist", "IPRD", "An album", "ICMT", "Odd", "IGNR", "Rock", "ICRD", "2003-01-02", "IPRT", "9"]);
    file, error := open_tag_memory(wav);
    defer close(*file);
    require(expect_ok(error));
    expect_equal(file.format, Taglib_Format.WAV);

    basic := tags(file);
    expect_equal(basic.title, "A title");
    expect_equal(basic.artist, "An artist");
    expect_equal(basic.album, "An album");
    expect_equal(basic.comment, "Odd");
    expect_equal(basic.genre, "Rock");
    expect_equal(basic.year, 2003);
    expect_equal(basic.track, 9);

    audio := audio_properties(file);
    expect_equal(audio.sample_rate, WAV_RATE);
    expect_equal(audio.channels, WAV_CHANNELS);
    expect_equal(audio.bits_per_sample, WAV_BITS);
    expect_equal(audio.length_ms, WAV_FRAMES * 1000 / WAV_RATE);
    expect_equal(audio.bitrate_kbps, (WAV_RATE * WAV_CHANNELS * WAV_BITS + 500) / 1000); // 705.6, rounded
} @test

writes_riff_info_to_the_format :: (t: *Test) {
    push_allocator(temp);
    wav := wav_file();
    file, error := open_tag_memory(wav);
    defer close(*file);
    require(expect_ok(error));
    expect_ok(set_title(*file, "Odd length"));     // 10 bytes and a zero: padded to 12
    expect_ok(set_artist(*file, "Even"));          // 4 bytes and a zero: padded to 6
    expect_ok(set_album(*file, "Ünï"));            // UTF-8, as TagLib 2 writes INFO
    expect_ok(set_year(*file, 2021));
    expect_ok(save(*file));

    data := bytes(file);
    chunks, ok := read_riff(t, data);
    require(ok);
    list: [] u8;
    fmt_found, data_found := false, false;
    for chunks {
        if it.id == "fmt " { fmt_found = true; expect_equal(it.data, view(wav, 20, 16), "fmt chunk changed"); }
        if it.id == "data" { data_found = true; expect_equal(it.data.count, WAV_FRAMES * WAV_CHANNELS * WAV_BITS / 8); }
        if it.id == "LIST" list = it.data;
    }
    expect(fmt_found && data_found, "fmt or data chunk lost");
    require(expect(list.count > 0, "no LIST chunk"));
    fields := read_info(t, list);
    value :: (fields: [] Riff_Chunk, id: string) -> string {
        for fields if it.id == id return cast(string) it.data;
        return "<missing>";
    }
    expect_equal(value(fields, "INAM"), "Odd length");
    expect_equal(value(fields, "IART"), "Even");
    expect_equal(value(fields, "IPRD"), "Ünï");
    expect_equal(value(fields, "ICRD"), "2021");

    // TagLib also writes an ID3v2 tag into WAV, in an "ID3 " chunk, for what INFO can't hold.
    id3: [] u8;
    for chunks if it.id == "ID3 " || it.id == "id3 " id3 = it.data;
    if expect(id3.count > 0, "no ID3 chunk") {
        frames, _, id3_ok := read_id3v24(t, id3);
        if id3_ok {
            title := find_frame(frames, "TIT2");
            if expect(title != null, "no TIT2 in the ID3 chunk") {
                _, values := text_frame_values(title);
                expect_equal(values, string.["Odd length"]);
            }
        }
    }
} @test

reads_flac_comments_and_streaminfo :: (t: *Test) {
    push_allocator(temp);
    flac := flac_file(.["TITLE=Flac title", "artist=One", "ARTIST=Two", "ALBUM=Ålbum 🎵", "DATE=1987", "TRACKNUMBER=4", "GENRE=Folk", "CUSTOM=yes"]);
    file, error := open_tag_memory(flac);
    defer close(*file);
    require(expect_ok(error));
    expect_equal(file.format, Taglib_Format.FLAC);

    basic := tags(file);
    expect_equal(basic.title, "Flac title");
    expect_equal(basic.album, "Ålbum 🎵");
    expect_equal(basic.year, 1987);
    expect_equal(basic.track, 4);
    expect_equal(property(file, "ARTIST"), string.["One", "Two"]);
    expect_equal(property(file, "custom"), string.["yes"]);

    audio := audio_properties(file);
    expect_equal(audio.sample_rate, FLAC_RATE);
    expect_equal(audio.channels, FLAC_CHANNELS);
    expect_equal(audio.bits_per_sample, FLAC_BITS);
    expect_equal(audio.length_ms, FLAC_SAMPLES * 1000 / FLAC_RATE);
} @test

the_flac_built_here_is_valid :: (t: *Test) {
    push_allocator(temp);
    frame := flac_frame();
    // The CRC-16 covers everything before it, so running it over the whole frame gives 0, and CRC-8 likewise over the
    // header with its CRC. That only shows the CRCs agree with themselves; `flac -t` accepted these files by hand, as
    // the README says.
    expect_equal(crc16(frame), 0);
    expect_equal(crc8(view(frame, 0, 8)), 0);
    blocks, audio_start, ok := read_flac(t, flac_file(.["A=b"]));
    require(ok);
    expect_equal(blocks.count, 2);
} @test

writes_flac_metadata_to_the_format :: (t: *Test) {
    push_allocator(temp);
    flac := flac_file(.["TITLE=Old", "KEEP=this"]);
    _, original_start := read_flac(t, flac);
    original_audio := view(flac, original_start, flac.count - original_start);

    file, error := open_tag_memory(flac);
    defer close(*file);
    require(expect_ok(error));
    expect_ok(set_title(*file, "Néw ☃"));
    expect_ok(set_property(*file, "PERFORMER", "P1", "P2"));
    expect_ok(add_picture(*file, .{data = fake_png(), mime_type = "image/png", description = "Front", picture_type = .FRONT_COVER}));
    expect_ok(save(*file));

    data := bytes(file);
    blocks, audio_start, ok := read_flac(t, data);
    require(ok);
    expect_equal(blocks[0].data, view(flac, 8, 34), "STREAMINFO changed");
    expect_equal(view(data, audio_start, data.count - audio_start), original_audio, "audio changed");

    comment_blocks, picture_blocks := 0, 0;
    for blocks {
        if it.type == 4 {
            comment_blocks += 1;
            _, comments := read_vorbis_comment(t, it.data);
            expect(array_find(comments, "TITLE=Néw ☃"), tprint("comments: %", comments));
            expect(array_find(comments, "PERFORMER=P1") && array_find(comments, "PERFORMER=P2"), tprint("comments: %", comments));
            expect(array_find(comments, "KEEP=this"), tprint("comments: %", comments));
            expect(!array_find(comments, "TITLE=Old"), "the old title stayed");
        }
        if it.type == 6 {
            picture_blocks += 1;
            p := it.data;
            expect_equal(get_be32(p, 0), 3, "picture type");
            mime_size := get_be32(p, 4);
            expect_equal(text_at(p, 8, mime_size), "image/png");
            at := 8 + mime_size;
            description_size := get_be32(p, at);
            expect_equal(text_at(p, at + 4, description_size), "Front");
            at += 4 + description_size + 16; // Width, height, depth and colours, 4 bytes each
            size := get_be32(p, at);
            expect_equal(view(p, at + 4, size), fake_png());
            expect_equal(at + 4 + size, p.count, "PICTURE block size");
        }
    }
    expect_equal(comment_blocks, 1);
    expect_equal(picture_blocks, 1);
} @test
