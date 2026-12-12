// Ogg Opus written here and read back through opusfile, whose reader is Xiph's and checks every page's CRC, plus the
// page layout RFC 7845 asks for, checked by a page parser written for this test.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Math";
#import "String";
#import "Extensions/Testing";
#import "opus";

Page :: struct {
    flags: u8;
    granule: s64;
    serial: u32;
    sequence: u32;
    crc_ok: bool;
    lacing: [] u8;
    body: [] u8;
}

// Splits an Ogg stream into pages, checking each CRC against its stored one. Asserts on anything malformed. Temporary.
parse_pages :: (bytes: [] u8) -> [..] Page {
    pages: [..] Page;
    pages.allocator = temp;
    at := 0;
    while at < bytes.count {
        assert(at + 27 <= bytes.count && memcmp(bytes.data + at, "OggS".data, 4) == 0, "no page at %", at);
        p: Page;
        p.flags = bytes[at + 5];
        for 0..7 p.granule |= (cast(s64) bytes[at + 6 + it]) << (8 * it);
        for 0..3 p.serial |= (cast(u32) bytes[at + 14 + it]) << (8 * it);
        for 0..3 p.sequence |= (cast(u32) bytes[at + 18 + it]) << (8 * it);
        stored: u32;
        for 0..3 stored |= (cast(u32) bytes[at + 22 + it]) << (8 * it);
        segments := cast(int) bytes[at + 26];
        p.lacing = array_view(bytes, at + 27, segments);
        size := 0;
        for p.lacing size += it;
        header := 27 + segments;
        p.body = array_view(bytes, at + header, size);
        copy := array_copy(array_view(bytes, at, header + size),, temp);
        for 0..3 copy[22 + it] = 0;
        p.crc_ok = ogg_crc(copy) == stored;
        array_add(*pages, p);
        at += header + size;
    }
    return pages;
}

// The packets in a run of pages, joined across page boundaries. Temporary.
packets_of :: (pages: [] Page) -> [..] [] u8 {
    packets: [..] [] u8;
    packets.allocator = temp;
    current: [..] u8;
    current.allocator = temp;
    for page: pages {
        offset := 0;
        for page.lacing {
            array_add(*current, ..array_view(page.body, offset, it));
            offset += it;
            if it < 255 {
                array_add(*packets, current);
                empty: [..] u8;
                empty.allocator = temp;
                current = empty;
            }
        }
    }
    return packets;
}

le16 :: (b: [] u8, at: int) -> int { return (cast(int) b[at]) + ((cast(int) b[at + 1]) << 8); }
le32 :: (b: [] u8, at: int) -> int { return le16(b, at) + (le16(b, at + 2) << 16); }

// The layout RFC 7845 section 3 asks for: OpusHead alone on a BOS page, OpusTags ending the next, audio after, granule
// positions counting 48 kHz samples with pre-skip, and EOS on the last page at exactly pre-skip plus the audio's length.
writes_rfc_7845_layout :: (t: *Test) {
    N :: 48000 + 123; // not a whole number of frames
    input := sine(440, 0.5, 48000, N);
    defer array_free(input);
    bytes, error := encode_ogg_opus(input, 48000, 1, .{comments = .["TITLE=Test tone", "ARTIST=jai"], serial = 0x1234_5678});
    defer array_free(bytes);
    require(!error.kind, error_text(error));
    pages := parse_pages(bytes);
    require(pages.count >= 4);

    for pages {
        expect(it.crc_ok, tprint("page % has a bad CRC", it_index));
        expect_equal(it.serial, 0x1234_5678);
        expect_equal(it.sequence, cast(u32) it_index);
    }
    head := pages[0];
    expect_equal(head.flags, 2);                 // BOS only
    expect_equal(head.granule, 0);
    expect_equal(head.lacing.count, 1);
    expect_equal(head.body.count, 19);           // RFC 7845 5.1: 19 bytes for mapping family 0
    expect(memcmp(head.body.data, "OpusHead".data, 8) == 0);
    expect_equal(head.body[8], 1);               // version
    expect_equal(head.body[9], 1);               // channels
    pre_skip := le16(head.body, 10);
    expect_equal(pre_skip, 312);                 // the encoder's lookahead at 48 kHz
    expect_equal(le32(head.body, 12), 48000);    // input sample rate
    expect_equal(le16(head.body, 16), 0);        // gain
    expect_equal(head.body[18], 0);              // mapping family

    tags := pages[1];
    expect_equal(tags.flags, 0);
    expect_equal(tags.granule, 0);
    expect(memcmp(tags.body.data, "OpusTags".data, 8) == 0);
    expect(tags.lacing[tags.lacing.count - 1] < 255, "OpusTags must end its page");

    last := pages[pages.count - 1];
    expect_equal(last.flags, 4);                 // EOS
    expect_equal(last.granule, pre_skip + N);
    for 2..pages.count - 2 expect_equal(pages[it].flags & 6, 0);
    // Granule positions grow, and every audio page's matches the packets completed on it at 960 samples each.
    audio := packets_of(array_view(pages, 2, pages.count - 2));
    expect_equal(audio.count, (N + pre_skip + 959) / 960);
    total := 0;
    done := 0;
    for page: array_view(pages, 2, pages.count - 3) {
        for page.lacing if it < 255 done += 1;
        expect_equal(page.granule, done * 960);
        expect(page.granule - total <= 48000 + 960, "a page holds more than a second");
        total = page.granule;
    }

    // And opusfile reads it to exactly the samples written, without delay: pre-skip removes the lookahead.
    audio_out, read_error := decode_ogg_opus(bytes);
    defer free_audio(*audio_out);
    require(!read_error.kind, error_text(read_error));
    expect_equal(audio_out.samples.count, N);
    expect_equal(audio_out.channels, 1);
    expect_equal(best_lag(array_view(input, 4800, 24000), audio_out.samples, 40), 0);
    snr := snr_db(array_view(input, 960, N - 1920), array_view(audio_out.samples, 960, N - 1920));
    if !assert_that(snr, greater_than(20)) print("SNR % dB\n", snr);
} @test

reads_back_every_layout :: (t: *Test) {
    Case :: struct { rate: int; channels: int; samples: int; frame_ms: float; }
    for Case.[.{48000, 2, 30000, 20}, .{16000, 1, 16001, 20}, .{8000, 1, 799, 60}, .{24000, 2, 7, 2.5}, .{48000, 6, 48000, 10}, .{48000, 1, 0, 20}] {
        // Each channel gets its own tone, so a swapped channel would show.
        input := NewArray(it.samples * it.channels, float32);
        defer array_free(input);
        for i: 0..it.samples - 1 for c: 0..it.channels - 1
            input[i * it.channels + c] = cast(float32) (0.3 * sin(TAU64 * tone(c, it.channels) * i / it.rate));
        bytes, error := encode_ogg_opus(input, it.rate, it.channels, .{frame_ms = it.frame_ms, encoder = .{bitrate = 64000 * it.channels}});
        defer array_free(bytes);
        require(!error.kind, tprint("%: %", it, error_text(error)));
        f, open_error := open_ogg_opus_memory(bytes);
        defer close(*f);
        require(!open_error.kind, tprint("%: %", it, error_text(open_error)));
        expect_equal(f.channels, it.channels);
        expect_equal(f.head.input_sample_rate, it.rate);
        scale := 48000 / it.rate;
        expect_equal(total_samples(f), it.samples * scale, tprint("%", it));
        if it.channels == 6 {
            expect_equal(f.head.mapping_family, 1);
            expect_equal(f.head.streams, 4);
            expect_equal(f.head.coupled_streams, 2);
        }
        audio, read_error := decode_ogg_opus(bytes);
        defer free_audio(*audio);
        require(!read_error.kind, error_text(read_error));
        expect_equal(audio.samples.count, it.samples * scale * it.channels, tprint("%", it));
        if it.samples >= 16000 for c: 0..it.channels - 1 {
            x := channel(audio.samples, it.channels, c);
            defer array_free(x);
            tail := array_view(x, x.count / 4, x.count / 2);
            hz := tone(c, it.channels);
            expect_near(db(amplitude_at(tail, hz, 48000)), db(0.3), 1);
        }
    }
} @test

// Each channel's own frequency. In 5.1, channel 5 is the LFE, which only carries low frequencies.
tone :: (c: int, channels: int) -> float64 { return ifx channels == 6 && c == 5 then 80.0 else 300.0 + 200 * c; }

tags_and_header_read_back :: (t: *Test) {
    input := sine(1000, 0.25, 48000, 9600);
    defer array_free(input);
    bytes := encode_ogg_opus(input, 48000, 1, .{comments = .["TITLE=Tone", "ARTIST=Someone", "ARTIST=Someone else"], vendor = "test vendor", output_gain_db = -6});
    defer array_free(bytes);
    f, error := open_ogg_opus_memory(bytes);
    defer close(*f);
    require(!error.kind, error_text(error));
    found := tags(f);
    expect_equal(found.vendor, "test vendor");
    expect_equal(found.comments.count, 3);
    expect_equal(tag(f, "title"), "Tone");
    expect_equal(tag(f, "ARTIST", 1), "Someone else");
    expect_equal(tag(f, "ALBUM"), "");
    expect_equal(f.head.output_gain_db, -6.0);
    // opusfile applies the gain: -6 dB is half the amplitude.
    audio := decode_ogg_opus(bytes);
    defer free_audio(*audio);
    expect_near(db(amplitude_at(array_view(audio.samples, 2400, 4800), 1000, 48000)), db(0.25) - 6, 0.5);
} @test

// Seeking lands on the sample asked for, and reads on as reading from the start would.
seeks_to_a_sample :: (t: *Test) {
    // 4 kHz, so that being one sample out of place would show: it shifts the phase by 30 degrees.
    input := sine(4000, 0.4, 48000, 48000 * 3);
    defer array_free(input);
    dir := copy_string(temp_dir(t)); // copied before any other temporary allocation
    defer free(dir);
    path := sprint("%/seek.opus", dir);
    defer free(path);
    error := write_ogg_opus(path, input, 48000, 1, .{encoder = .{bitrate = 96000}});
    require(!error.kind, error_text(error));
    whole, read_error := read_ogg_opus(path);
    defer free_audio(*whole);
    require(!read_error.kind);
    f, open_error := open_ogg_opus(path);
    defer close(*f);
    require(!open_error.kind && f.seekable);
    for target: int.[100000, 4321, 0, 48000 * 3 - 4800] {
        expect(!seek(*f, target).kind);
        expect_equal(tell(f), target);
        out: [4800] float32;
        got := 0;
        while got < out.count {
            n := read(*f, array_view(out, got, out.count - got));
            if !n break;
            got += n;
        }
        expect_equal(got, 4800);
        // The decoder restarts 80 ms before the target, so its state converges on reading through rather than matching
        // it at once: here by about 6 dB per 20 ms. 80 ms on, the two agree far below the codec's own noise, and line
        // up exactly in time.
        later := array_view(out, 3840, 960);
        snr := snr_db(array_view(whole.samples, target + 3840, 960), later);
        if !assert_that(snr, greater_than(40)) print("after seeking to %, % dB from reading through\n", target, snr);
        if !assert_that(snr_db(array_view(whole.samples, target + 3841, 959), later), less_than(10)) print("a sample later fits as well\n");
    }
    expect(seek(*f, -5).kind != .NONE);
} @test

// The memory and file writers give the same bytes, and pages split packets of any size correctly.
writer_paths_agree :: (t: *Test) {
    input := sine(440, 0.3, 48000, 20000);
    defer array_free(input);
    dir := copy_string(temp_dir(t)); // copied before any other temporary allocation
    defer free(dir);
    path := sprint("%/same.opus", dir);
    defer free(path);
    options := Ogg_Opus_Options.{serial = 99};
    require(!write_ogg_opus(path, input, 48000, 1, options).kind);
    in_memory := encode_ogg_opus(input, 48000, 1, options);
    defer array_free(in_memory);
    on_disk, ok := read_entire_file(path);
    defer free(on_disk);
    expect(ok && on_disk == cast(string) in_memory, "the file and memory writers differ");

    // Packets around and past the page limits (255 segments of 255 bytes), checked by reassembly.
    w, error := make_ogg_opus_writer(.{channels = 1, pre_skip = 0}, serial = 7);
    defer close(*w);
    require(!error.kind);
    sizes := int.[1, 254, 255, 256, 510, 65025, 65026, 70000, 3];
    for sizes {
        packet := NewArray(it, u8,, temp);
        for * packet it.* = cast,no_check(u8) (it_index * 7 + packet.count);
        expect(!write_packet(*w, packet, 960).kind);
    }
    expect(!finish(*w).kind);
    pages := parse_pages(w.bytes);
    for pages expect(it.crc_ok);
    packets := packets_of(pages);
    expect_equal(packets.count, 2 + sizes.count);
    for sizes {
        p := packets[it_index + 2];
        expect_equal(p.count, it);
        good := true;
        for p if it != cast,no_check(u8) (it_index * 7 + p.count) good = false;
        expect(good, tprint("packet of % bytes came back changed", it));
    }
    // A page continuing a packet says so, and one completing none has granule -1.
    continued := 0;
    for pages if it.flags & 1 { continued += 1; }
    expect(continued >= 2, tprint("% continued pages", continued));
    expect(pages[pages.count - 1].flags & 4 != 0);
    expect_equal(pages[pages.count - 1].granule, 960 * sizes.count);
} @test

reading_errors_are_clear :: (t: *Test) {
    _, error := open_ogg_opus("/nonexistent/x.opus");
    expect(error.kind == .IO, error_text(error));
    junk := u8.[1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32];
    _, error = open_ogg_opus_memory(junk);
    expect(error.kind == .NOT_OPUS, error_text(error));

    // Five seconds, so about five audio pages of a second each.
    input := sine(440, 0.3, 48000, 48000 * 5);
    defer array_free(input);
    bytes := encode_ogg_opus(input, 48000, 1);
    defer array_free(bytes);
    pages := parse_pages(bytes);
    require(pages.count >= 6, tprint("% pages", pages.count));
    pre_skip := 312;
    page_start :: (pages: [] Page, bytes: [] u8, index: int) -> int { return cast(int) (pages[index].lacing.data - 27 - bytes.data); }

    // A damaged audio page: its CRC no longer matches, so opusfile drops it and reports the gap once.
    damaged := array_copy(bytes);
    defer array_free(damaged);
    lost := 3;
    damaged[page_start(pages, bytes, lost) + 40 + pages[lost].lacing.count] ^= 0xFF;
    f, open_error := open_ogg_opus_memory(damaged);
    defer close(*f);
    require(!open_error.kind, error_text(open_error));
    holes, total := 0, 0;
    out: [5760] float32;
    while true {
        n, read_error := read(*f, out);
        if read_error.kind == .HOLE { holes += 1; continue; }
        require(!read_error.kind, error_text(read_error));
        if !n break;
        total += n;
    }
    expect_equal(holes, 1);
    // opusfile treats a gap as a seek, and drops 80 ms after it while its decoder settles (opusfile.c, op_fetch_and_process_page).
    missing := pages[lost].granule - pages[lost - 1].granule;
    expect_equal(total, 48000 * 5 - missing - 80 * 48);

    // Cut short after a page: what's there reads, up to that page's granule position.
    cut := 4;
    truncated := array_view(bytes, 0, page_start(pages, bytes, cut + 1) + 10);
    audio, short_error := decode_ogg_opus(truncated);
    defer free_audio(*audio);
    expect(!short_error.kind, error_text(short_error));
    expect_equal(audio.samples.count, pages[cut].granule - pre_skip);

    zero: Ogg_Opus_File;
    _, error = read(*zero, out);
    expect(error.kind == .NOT_OPEN);
    expect(seek(*zero, 0).kind == .NOT_OPEN);
    close(*zero);
    close(*zero);
} @test

writing_errors_are_clear :: (t: *Test) {
    _, error := encode_ogg_opus(.[0, 0], 44100, 1);
    expect(error.kind == .BAD_ARG && contains(error.message, "44100"), error_text(error));
    _, error = encode_ogg_opus(.[0, 0, 0], 48000, 2);
    expect(error.kind == .BAD_ARG, error_text(error));
    _, error = make_ogg_opus_encoder(48000, 1, .{frame_ms = 15});
    expect(error.kind == .BAD_ARG, error_text(error));
    _, error = open_ogg_opus_writer("/nonexistent/dir/x.opus", .{channels = 1});
    expect(error.kind == .IO, error_text(error));
    _, error = make_ogg_opus_writer(.{channels = 3});
    expect(error.kind == .BAD_ARG, error_text(error));

    w, _ := make_ogg_opus_writer(.{channels = 1, pre_skip = 312});
    defer close(*w);
    expect(write_packet(*w, .[], 960).kind == .BAD_ARG);
    expect(write_packet(*w, .[0xF8], 960).kind == .NONE);
    expect(finish(*w, 2000).kind == .BAD_ARG); // more than the packets hold
    w2, _ := make_ogg_opus_writer(.{channels = 1});
    defer close(*w2);
    expect(!finish(*w2).kind);
    expect(write_packet(*w2, .[0xF8], 960).kind == .INVALID_STATE);
    expect(finish(*w2).kind == .INVALID_STATE);

    zero: Ogg_Opus_Writer;
    expect(write_packet(*zero, .[0xF8], 960).kind == .NOT_OPEN);
    close(*zero);
    z: Ogg_Opus_Encoder;
    expect(write(*z, .[0]).kind == .NOT_OPEN);
    expect(finish(*z).kind == .NOT_OPEN);
    close(*z);
    close(*z);
} @test

crc_matches_the_known_check_value :: (t: *Test) {
    // RFC 3533's CRC is CRC-32/CKSUM of the RevEng catalogue without its final XOR of 0xFFFFFFFF. That one's check
    // value, for "123456789", is 0x765E7680, so this one's is its complement.
    expect_equal(ogg_crc(cast([] u8) "123456789"), 0x89A1897F);
    expect_equal(ogg_crc(.[]), 0);
    // Incremental use gives the same as one call.
    expect_equal(ogg_crc(cast([] u8) "6789", ogg_crc(cast([] u8) "12345")), 0x89A1897F);
} @test
