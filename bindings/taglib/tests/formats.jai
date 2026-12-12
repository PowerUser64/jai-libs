// Every format, with the files of files.jai: what mutagen and FFmpeg wrote is read through TagLib, and what TagLib writes
// is read by containers.jai. And what must never happen to somebody's file: audio that changes, a save that fails and
// breaks it, or tags of the wrong format in it.

// What tools/test_files.py put into the files.
OLD_TITLE :: "Before é ☃";
OLD_ALBUM :: "Albüm";
old_picture :: () -> [] u8 { return fake_png(120); }

// Two files were tagged by FFmpeg and not by mutagen: one artist, and no picture.
tagged_by_ffmpeg :: (f: Audio_File) -> bool { return f.format == .MATROSKA || f.name == "fragments.m4a"; }

artists_before :: (one: bool) -> [] string {
    both := NewArray(2, string);
    both[0] = "Ann";
    both[1] = "Bø";
    if one both.count = 1;
    return both;
}

// The artists, as a format that has room for one keeps them.
artists_in :: (f: Audio_File, artists: [] string) -> [] string {
    if f.format != .ASF || !artists.count return artists;
    one := NewArray(1, string);
    one[0] = join(..artists, separator = " / ");
    return one;
}

same :: (a: [] u8, b: [] u8) -> bool { return a.count == b.count && memcmp(a.data, b.data, a.count) == 0; }

describe :: (f: Audio_File, what: string) -> string { return tprint("%: %", f.name, what); }

// Whether a file's audio is still `audio`, with these texts and pictures in its tags, by our own readers.
check_contents :: (t: *Test, f: Audio_File, data: [] u8, audio: [] u8, title: string, artists: [] string, pictures: [] [] u8, step: string) {
    c, ok := read_contents(t, f.format, data);
    if !expect(ok, tprint("%, %: our reader can't read it", f.name, step)) return;
    expect(same(c.audio, audio), tprint("%, %: the audio changed, from % to % bytes", f.name, step, audio.count, c.audio.count));
    titles: [] string;
    if title titles = .[title];
    expect_equal(texts_named(c, "TITLE"), titles, tprint("%, %: title", f.name, step));
    expect_equal(texts_named(c, "ARTIST"), artists_in(f, artists), tprint("%, %: artists", f.name, step));
    if expect_equal(c.pictures.count, pictures.count, tprint("%, %: pictures", f.name, step)) {
        for picture: pictures { // In any order: ASF and APE have none.
            found := false;
            for c.pictures if same(it, picture) found = true;
            expect(found, tprint("%, %: picture % changed", f.name, step, it_index));
        }
    }
}

our_own_readers_read_what_others_wrote :: (t: *Test) {
    push_allocator(temp);
    for f: AUDIO_FILES if f.format != .SHORTEN {
        c, ok := read_contents(t, f.format, from_base64(f.base64));
        if !expect(ok, f.name) continue;
        expect(c.audio.count > 100, describe(f, "audio"));
        artists := texts_named(c, "ARTIST");
        if f.format == .ASF && artists.count == 2 { swap := artists[0]; artists[0] = artists[1]; artists[1] = swap; } // The second one's place comes first.
        expect_equal(artists, artists_before(tagged_by_ffmpeg(f)), describe(f, "artists"));
        expect_equal(texts_named(c, "ALBUM"), string.[OLD_ALBUM], describe(f, "album"));
        expect_equal(c.pictures.count, ifx tagged_by_ffmpeg(f) then 0 else 1, describe(f, "pictures"));
        // FFmpeg keeps a Matroska file's title outside its tags.
        if f.format != .MATROSKA expect_equal(texts_named(c, "TITLE"), string.[OLD_TITLE], describe(f, "title"));
    }
} @test

reads_every_format :: (t: *Test) {
    push_allocator(temp);
    for f: AUDIO_FILES {
        file, error := open_tag_memory(from_base64(f.base64));
        defer close(*file);
        if !expect(error.kind == .NONE, describe(f, error_text(error))) continue;
        expect_equal(file.format, f.format, f.name);

        audio, audio_error := audio_properties(file);
        expect_ok(audio_error);
        expect_equal(audio.sample_rate, f.sample_rate, describe(f, "sample rate"));
        expect_equal(audio.channels, f.channels, describe(f, "channels"));
        // TagLib has no bits for Matroska, and 16 for AAC, which has none.
        if f.bits_per_sample && f.format != .MATROSKA expect_equal(audio.bits_per_sample, f.bits_per_sample, describe(f, "bits"));
        if f.name == "fragments.m4a" {
            expect_equal(audio.length_ms, 0, "TagLib doesn't count fragments"); // As the README says
        } else {
            // An encoder for a lossy format adds some silence, and not every format says how much.
            slack := ifx f.bits_per_sample || f.sample_rate > 1_000_000 then 1 else 75;
            expect(audio.length_ms >= f.length_ms - slack && audio.length_ms <= f.length_ms + slack, tprint("%: % ms, for % ms of sound", f.name, audio.length_ms, f.length_ms));
        }
        if f.format == .SHORTEN continue;

        basic := tags(file);
        expect_equal(basic.title, OLD_TITLE, f.name);
        expect_equal(basic.genre, "Jazz", f.name);
        expect_equal(basic.track, 7, f.name);
        expect(begins_with(basic.artist, "Ann"), describe(f, basic.artist));
        expect_equal(property(file, "ALBUM"), string.[OLD_ALBUM], describe(f, "ALBUM"));
        expect_equal(property(file, "DATE"), string.["1999"], describe(f, "DATE"));
        if f.format != .MATROSKA { // FFmpeg's names for these aren't the ones TagLib looks for, as the README says.
            expect_equal(basic.album, OLD_ALBUM, f.name);
            expect_equal(basic.year, 1999, f.name);
        }
        one := tagged_by_ffmpeg(f) || f.format == .ASF; // TagLib sees a WMA's first artist only.
        expect_equal(property(file, "ARTIST"), artists_before(one), describe(f, "ARTIST"));

        found := pictures(file);
        if tagged_by_ffmpeg(f) continue;
        if !expect_equal(found.count, 1, describe(f, "pictures")) continue;
        expect(same(found[0].data, old_picture()), describe(f, "picture"));
        ape := f.format == .APE || f.format == .MPC || f.format == .WAVPACK; // No place for a MIME type
        if !ape expect_equal(found[0].mime_type, "image/png", f.name);
        if f.format != .MP4 { // No place for these
            expect_equal(found[0].description, "Front", f.name);
            expect_equal(found[0].picture_type, Taglib_Picture_Type.FRONT_COVER, f.name);
        }
    }
} @test

// Longer tags, a big picture, shorter ones, none, and all of it again: on disk, each time through a new handle, and
// through one handle that stays open.
writes_every_format :: (t: *Test) {
    dir := test_dir(t);
    push_allocator(temp);
    long := "Näw ☃🎵 long and longer and longest";
    for 1..5 long = tprint("% %", long, long); // Over a kilobyte
    big := fake_png(70_000); // More than an Ogg page, and than an ASF attribute in its usual place
    small := fake_png(99);
    for f: AUDIO_FILES if f.format != .SHORTEN {
        original := from_base64(f.base64);
        before, read_ok := read_contents(t, f.format, original);
        if !expect(read_ok, f.name) continue;
        for one_handle: 0..1 {
            path := tprint("%/% %", dir, one_handle, f.name);
            require(write_bytes(path, original));
            file: Taglib_File;
            defer close(*file);
            for step: 0..5 {
                if !file.handle {
                    error: Taglib_Error;
                    file, error = open_tag_file(path);
                    if !expect(error.kind == .NONE, tprint("%, step %: %", f.name, step, error_text(error))) break;
                }
                title := "";
                artists: [] string;
                images: [] [] u8;
                if step == {
                    case 0; title = long; artists = .["Ann 曲", "Bo", "Çelik"]; images = .[small];
                    case 1; title = long; artists = .["Ann 曲", "Bo", "Çelik"]; images = .[small, big];
                    case 2; title = "S"; artists = .["A"];
                    case 3; // Nothing
                    case 4; title = "Again"; artists = .["X", "Y"]; images = .[small];
                    case 5; title = long; artists = .["Z"];
                }

                if step == 3 {
                    expect_ok(set_properties(*file, .[]));
                    if f.format == .MATROSKA expect_ok(set_title(*file, ""));
                } else {
                    expect_ok(set_title(*file, title));
                    expect_ok(set_property(*file, "ARTIST", ..artists));
                    expect_ok(set_property(*file, "COMPOSER", "Clara"));
                    expect_ok(set_year(*file, 2021));
                }
                list := NewArray(images.count, Taglib_Picture);
                for images list[it_index] = .{data = it, mime_type = "image/png", description = "Frönt", picture_type = ifx it_index then .BACK_COVER else .FRONT_COVER};
                expect_ok(set_pictures(*file, list));
                error := save(*file);
                if !expect(error.kind == .NONE, tprint("%, step %: %", f.name, step, error_text(error))) break;
                if !one_handle close(*file);

                on_disk, on_disk_ok := read_bytes(path);
                require(on_disk_ok);
                check_contents(t, f, on_disk, before.audio, title, artists, images, tprint("step %", step));
                again, again_error := open_tag_memory(on_disk);
                defer close(*again);
                if !expect(again_error.kind == .NONE, tprint("%, step %: %", f.name, step, error_text(again_error))) break;
                if step == 3 {
                    expect_equal(properties(again).entries.count, 0, describe(f, "properties after removing all"));
                } else {
                    expect_equal(tags(again).title, title, f.name);
                    expect_equal(tags(again).year, 2021, f.name);
                    expect_equal(property(again, "ARTIST"), artists_in(f, artists), f.name);
                    expect_equal(property(again, "COMPOSER"), string.["Clara"], f.name);
                }
                expect_equal(pictures(again).count, images.count, f.name);
            }
        }
    }
} @test

an_ape_tag_says_when_it_has_no_room_for_a_picture :: (t: *Test) {
    push_allocator(temp);
    file, error := open_tag_memory(from_base64(WAVPACK_WV));
    defer close(*file);
    require(expect_ok(error));
    front := Taglib_Picture.{data = fake_png(50)};
    back := Taglib_Picture.{data = fake_png(60), picture_type = .BACK_COVER};
    expect_ok(set_pictures(*file, .[front, back]));
    expect_kind(set_pictures(*file, .[front, .{data = fake_png(70)}]), .REJECTED);
} @test

shorten_is_for_reading_only :: (t: *Test) {
    push_allocator(temp);
    file, error := open_tag_memory(from_base64(SILENCE_SHN));
    defer close(*file);
    require(expect_ok(error));
    expect(file.read_only);
    expect_ok(set_title(*file, "x"));
    expect_kind(save(*file), .READ_ONLY);
    expect_kind(set_property(*file, "ARTIST", "x"), .REJECTED);
    expect_equal(bytes(file), from_base64(SILENCE_SHN));
} @test

// ---- Files that aren't what they seem -------------------------------------------------------------------------------

// The names that make TagLib take a file for one of these formats without looking.
TRUSTED_EXTENSIONS :: string.["mp3", "aac", "wav", "aiff", "wv", "ape", "mpc", "tta", "m4a", "flac", "ogg", "wma", "mka", "dsf"];

a_wrong_name_changes_nothing :: (t: *Test) {
    dir := test_dir(t);
    push_allocator(temp);
    for f: AUDIO_FILES if f.format != .SHORTEN {
        original := from_base64(f.base64);
        before, read_ok := read_contents(t, f.format, original);
        if !expect(read_ok, f.name) continue;
        for extension: TRUSTED_EXTENSIONS {
            path := tprint("%/wrong.%", dir, extension);
            require(write_bytes(path, original));
            file, error := open_tag_file(path);
            defer close(*file);
            if !expect(error.kind == .NONE, tprint("% as .%: %", f.name, extension, error_text(error))) continue;
            if !expect_equal(file.format, f.format, tprint("% as .%", f.name, extension)) continue;
            expect_ok(set_title(*file, "New"));
            expect_ok(save(*file));
            after, after_ok := read_contents(t, f.format, read_bytes(path));
            expect(after_ok && same(after.audio, before.audio), tprint("% as .%: the audio changed", f.name, extension));
        }
    }
} @test

what_is_not_audio_is_not_opened_under_any_name :: (t: *Test) {
    dir := test_dir(t);
    push_allocator(temp);
    text: [..] u8;
    for 1..200 put_text(*text, "Just some text. ");
    for data: ([] u8).[text, fake_png(9000), .[]] {
        for extension: TRUSTED_EXTENSIONS {
            path := tprint("%/not audio.%", dir, extension);
            require(write_bytes(path, data));
            file, error := open_tag_file(path);
            defer close(*file);
            expect(error.kind == .UNSUPPORTED_FORMAT, tprint(".%, % bytes: %", extension, data.count, error_text(error)));
            expect_equal(read_bytes(path), data);
        }
    }
} @test

an_mp3_may_begin_with_something_else :: (t: *Test) {
    dir := test_dir(t);
    push_allocator(temp);
    data: [..] u8;
    put_zeros(*data, 3000); // More than TagLib's check of the contents reads
    put_bytes(*data, mp3_audio());
    path := tprint("%/zeros first.mp3", dir);
    require(write_bytes(path, data));
    file, error := open_tag_file(path);
    defer close(*file);
    require(expect_ok(error));
    expect_equal(file.format, Taglib_Format.MPEG);
} @test

// Cut off anywhere, a file is refused, or it can be saved and keeps all that was left of it.
a_cut_off_file_keeps_what_is_left :: (t: *Test) {
    dir := test_dir(t);
    push_allocator(temp);
    for f: AUDIO_FILES if f.format != .SHORTEN {
        whole := from_base64(f.base64);
        saved := 0;
        for twentieth: 1..19 {
            cut := view(whole, 0, whole.count * twentieth / 20);
            path := tprint("%/cut %", dir, f.name);
            require(write_bytes(path, cut));
            file, error := open_tag_file(path);
            defer close(*file);
            if error.kind {
                expect(error.kind == .INVALID_FILE || error.kind == .UNSUPPORTED_FORMAT, describe(f, error_text(error)));
                expect(same(read_bytes(path), cut), describe(f, "opening changed it"));
                continue;
            }
            expect_ok(set_title(*file, "A new title that is a little longer"));
            error = save(*file);
            on_disk := read_bytes(path);
            if error.kind {
                expect(same(on_disk, cut), describe(f, "a failed save changed it"));
                continue;
            }
            saved += 1;
            again, again_error := open_tag_memory(on_disk);
            defer close(*again);
            if expect(again_error.kind == .NONE, describe(f, error_text(again_error)))
                expect_equal(tags(again).title, "A new title that is a little longer", tprint("% cut at %", f.name, cut.count));
        }
        // These have their tags or an index at the end, or sizes that TagLib holds them to.
        strict := f.format == .MATROSKA || f.format == .DSF || f.format == .DSDIFF || f.name == "alac.m4a";
        if !strict expect(saved > 0, describe(f, "none could be saved"));
    }
} @test

// A WAV or AIFF whose audio says it's longer than the file: cut off, or written to a pipe by a program that couldn't go
// back. The tags have to come after the audio, for other programs too.
audio_that_claims_too_much_gets_its_size :: (t: *Test) {
    push_allocator(temp);
    whole := wav_file();
    for which: 0..2 {
        data: [..] u8;
        put_bytes(*data, whole);
        if which == 0 data.count -= 1001; // Odd, so that it needs padding
        if which == 1 for 40..43 data[it] = 0xFF; // As FFmpeg leaves it
        if which == 2 { for 4..7 data[it] = 0xFF; for 40..43 data[it] = 0xFF; }
        left := data.count - 44;
        file, error := open_tag_memory(data);
        defer close(*file);
        require(expect_ok(error));
        expect_ok(set_title(*file, "Found"));
        expect_ok(save(*file));
        chunks, ok := read_riff(t, bytes(file));
        if !expect(ok, tprint("case %", which)) continue;
        tag_chunks := 0;
        for chunks {
            if it.id == "data" expect_equal(it.data.count, left, "the audio's size");
            if it.id == "ID3 " || it.id == "LIST" tag_chunks += 1;
        }
        expect_equal(tag_chunks, 2, "tags that another program finds");
    }
    aiff := from_base64(PCM_AIFF);
    sound := find_bytes(aiff, "SSND");
    file, error := open_tag_memory(view(aiff, 0, sound + 500));
    defer close(*file);
    require(expect_ok(error));
    expect_ok(set_title(*file, "Found"));
    expect_ok(save(*file));
    c, ok := read_contents(t, .AIFF, bytes(file));
    require(expect(ok));
    expect_equal(texts_named(c, "TITLE"), string.["Found"]);
} @test

// No sizes at all, a tag of another kind after the last chunk, and odd audio without its padding byte.
a_wav_that_cannot_be_added_to_is_left_alone :: (t: *Test) {
    push_allocator(temp);
    plain := wav_file();
    for which: 0..2 {
        data: [..] u8;
        put_bytes(*data, plain);
        if which == {
            case 0; for 40..43 data[it] = 0; // The audio's size, as a recorder leaves it that has crashed
            case 1;
                put_text(*data, "TAG");
                put_text(*data, "Some title");
                put_zeros(*data, 115);
            case 2;
                data.count -= 1;
                for 40..43 data[it] = 0;
                data[40] = cast,no_check(u8) (data.count - 44);
                data[41] = cast,no_check(u8) ((data.count - 44) >> 8);
                put_text(*data, "cue ");
                put_le32(*data, 4);
                put_le32(*data, 0x0101_0101);
        }
        file, error := open_tag_memory(data);
        defer close(*file);
        require(expect_ok(error));
        expect_ok(set_title(*file, "Title"));
        error = save(*file);
        if error.kind {
            expect_kind(error, .INVALID_FILE);
            expect(same(bytes(file), data), tprint("case %: a failed save changed it", which));
        } else {
            expect(which == 2, tprint("case %: saved", which));
            saved := bytes(file);
            expect(same(view(saved, 12, data.count - 12), view(data, 12, data.count - 12)), "what was there changed");
        }
    }
} @test

// A size of 127, 16383 or 2097151 means "unknown" in Matroska if it's written in as few bytes as hold it, and TagLib 2.3.2
// does. The lengths here lead to such sizes at every level.
matroska_has_no_unknown_sizes :: (t: *Test) {
    push_allocator(temp);
    f := *AUDIO_FILES[0];
    for * AUDIO_FILES if it.name == "opus.mka" f = it;
    original := from_base64(f.base64);
    before := read_contents(t, .MATROSKA, original);
    letters: [200] u8;
    for * letters it.* = #char "x";
    for length: 1..200 {
        file, error := open_tag_memory(original);
        defer close(*file);
        require(expect_ok(error));
        title := string.{length, letters.data};
        expect_ok(set_title(*file, title));
        expect_ok(save(*file));
        c, ok := read_contents(t, .MATROSKA, bytes(file));
        if !expect(ok && same(c.audio, before.audio), tprint("a title of % letters", length)) break;
        expect_equal(texts_named(c, "TITLE"), string.[title]);
    }
    for size: int.[16383 - 60, 16383, 2097151] {
        file := open_tag_memory(original);
        defer close(*file);
        picture := fake_png(size);
        expect_ok(set_pictures(*file, .[.{data = picture, mime_type = "image/png"}]));
        expect_ok(save(*file));
        c, ok := read_contents(t, .MATROSKA, bytes(file));
        expect(ok && c.pictures.count == 1 && same(c.pictures[0], picture), tprint("a picture of % bytes", size));
    }
} @test

ogg_page :: (b: *[..] u8, serial: int, number: int, flags: int, data: [] u8) {
    start := b.count;
    put_text(b, "OggS");
    put_u8(b, 0);
    put_u8(b, flags);
    put_zeros(b, 8);
    put_le32(b, serial);
    put_le32(b, number);
    put_le32(b, 0);
    put_u8(b, 1);
    put_u8(b, data.count);
    put_bytes(b, data);
    crc := ogg_crc(view(b.*, start, b.count - start));
    for 0..3 b.data[start + 22 + it] = cast,no_check(u8) ((crc >> (8 * it)) & 0xFF);
}

// As in a video: a second stream, whose pages lie between those of the audio and have numbers of their own.
two_streams_in_an_ogg_keep_their_page_numbers :: (t: *Test) {
    push_allocator(temp);
    OTHER :: 0x1234;
    opus := from_base64(OPUS_OPUS);
    data: [..] u8;
    at, pages := 0;
    while at < opus.count {
        size := 27 + cast(int) opus[at + 26];
        for 0..cast(int) opus[at + 26] - 1 size += opus[at + 27 + it];
        put_bytes(*data, view(opus, at, size));
        at += size;
        ogg_page(*data, OTHER, pages, ifx !pages then 2 else ifx at == opus.count then 4 else 0, cast([] u8) "something else");
        pages += 1;
    }
    file, error := open_tag_memory(data);
    defer close(*file);
    require(expect_ok(error));
    expect_ok(set_pictures(*file, .[.{data = fake_png(150_000), mime_type = "image/png"}])); // Several pages more
    for 0..1 {
        expect_ok(save(*file));
        saved := bytes(file);
        // Apart again, and each read as a file of its own.
        numbers: [2] int;
        own: [..] u8;
        at = 0;
        while at < saved.count {
            size := 27 + cast(int) saved[at + 26];
            for i: 0..cast(int) saved[at + 26] - 1 size += saved[at + 27 + i];
            page := view(saved, at, size);
            which := ifx get_le32(page, 14) == OTHER then 1 else 0;
            expect_equal(get_le32(page, 18), numbers[which], tprint("page number in stream %", which));
            expect_equal(ogg_crc(page), get_le32(page, 22), "checksum");
            numbers[which] += 1;
            if !which put_bytes(*own, page);
            at += size;
        }
        expect_equal(numbers[1], pages, "the other stream's pages");
        before := read_contents(t, .OGG_OPUS, opus);
        after, ok := read_contents(t, .OGG_OPUS, own);
        expect(ok && same(before.audio, after.audio), "the audio changed");
        expect_ok(remove_pictures(*file));
    }
} @test

// FFmpeg writes positions of 8 bytes into the index at a fragmented file's end. Here they have 4, which is allowed too.
an_index_of_fragments_with_short_numbers_stays_right :: (t: *Test) {
    push_allocator(temp);
    original := from_base64(FRAGMENTS_M4A);
    index := find_bytes(original, "tfra") - 4;
    end := index + get_be32(original, index);
    require(expect(original[index + 8] == 1, "the index has short numbers already"));
    sizes := get_be32(original, index + 16);
    rest := ((sizes >> 4) & 3) + ((sizes >> 2) & 3) + (sizes & 3) + 3;
    count := get_be32(original, index + 20);
    data: [..] u8;
    put_bytes(*data, view(original, 0, index));
    put_be32(*data, 24 + count * (8 + rest));
    put_text(*data, "tfra");
    put_be32(*data, 0);
    put_bytes(*data, view(original, index + 12, 12));
    for 0..count - 1 {
        entry := index + 24 + it * (16 + rest);
        put_be32(*data, get_be32(original, entry + 4));
        put_be32(*data, get_be32(original, entry + 12));
        put_bytes(*data, view(original, entry + 16, rest));
    }
    put_bytes(*data, view(original, end, original.count - end));
    mfra := find_bytes(data, "mfra") - 4;
    size := data.count - mfra;
    for 0..3 data[mfra + it] = cast,no_check(u8) ((size >> (24 - 8 * it)) & 0xFF);

    before, before_ok := read_contents(t, .MP4, data); // Which checks the index
    require(expect(before_ok && count > 1));
    file, error := open_tag_memory(data);
    defer close(*file);
    require(expect_ok(error));
    expect_ok(set_pictures(*file, .[.{data = fake_png(3000), mime_type = "image/png"}]));
    expect_ok(save(*file));
    after, ok := read_contents(t, .MP4, bytes(file));
    expect(ok && same(before.audio, after.audio), "the audio changed");
} @test

// ---- Saves that fail ------------------------------------------------------------------------------------------------

every_format_refuses_to_save_a_read_only_file :: (t: *Test) {
    dir := test_dir(t);
    #if OS != .WINDOWS if P.geteuid() == 0 skip(t, "running as root, which may write any file");
    push_allocator(temp);
    for f: AUDIO_FILES {
        path := tprint("%/%", dir, f.name);
        original := from_base64(f.base64);
        require(write_bytes(path, original));
        if !set_read_only(path, true) skip(t, "can't make a read-only file here");
        defer set_read_only(path, false);
        file, error := open_tag_file(path);
        defer close(*file);
        if !expect(error.kind == .NONE, describe(f, error_text(error))) continue;
        expect(file.read_only, f.name);
        set_title(*file, "changed in memory");
        expect_kind(save(*file), .READ_ONLY);
        expect(same(read_bytes(path), original), describe(f, "the file changed"));
    }
} @test

#if OS != .WINDOWS {
    limits_libc :: #system_library "libc";
    File_Limit :: struct { current: u64; maximum: u64; }
    getrlimit :: (resource: s32, limit: *File_Limit) -> s32 #foreign limits_libc;
    setrlimit :: (resource: s32, limit: *File_Limit) -> s32 #foreign limits_libc;
    signal :: (number: s32, handler: *void) -> *void #foreign limits_libc;
    RLIMIT_FSIZE :: 1; // These three on Linux and macOS alike
    SIGXFSZ :: 25;
    SIG_IGN :: 1;
}

// No file may grow past a limit, which makes writes fail as a full disk does. edit_stream_test.cpp makes every write fail
// in turn, and the README says how a real full disk was tried.
no_room_to_grow_leaves_the_file_as_it_was :: (t: *Test) {
    #if OS == .WINDOWS {
        skip(t, "Windows has no limit on the size of a file that a test can set");
    } else {
        dir := test_dir(t);
        push_allocator(temp);
        signal(SIGXFSZ, cast(*void) SIG_IGN); // Else going past the limit ends the program
        old: File_Limit;
        require(getrlimit(RLIMIT_FSIZE, *old) == 0);
        for f: AUDIO_FILES if f.format != .SHORTEN {
            path := tprint("%/%", dir, f.name);
            original := from_base64(f.base64);
            before, read_ok := read_contents(t, f.format, original);
            if !expect(read_ok, f.name) continue;
            require(write_bytes(path, original));
            file, error := open_tag_file(path);
            defer close(*file);
            if !expect(error.kind == .NONE, describe(f, error_text(error))) continue;
            expect_ok(set_title(*file, "Longer than what is there"));
            expect_ok(set_property(*file, "COMPOSER", "Clara"));
            expect_ok(set_pictures(*file, .[.{data = fake_png(20_000), mime_type = "image/png"}]));

            limit := old;
            limit.current = xx (original.count + 700); // Some of it fits.
            if !expect(setrlimit(RLIMIT_FSIZE, *limit) == 0, "can't set the limit") continue;
            error = save(*file);
            setrlimit(RLIMIT_FSIZE, *old);
            expect(error.kind == .IO, describe(f, error_text(error)));
            expect(contains(error.message, "the file is as it was"), error.message);
            expect(same(read_bytes(path), original), describe(f, "a failed save changed the file"));

            // With room again, the same handle saves the same changes.
            expect_ok(save(*file));
            after, after_ok := read_contents(t, f.format, read_bytes(path));
            expect(after_ok && same(after.audio, before.audio), describe(f, "the audio changed"));
            expect_equal(texts_named(after, "TITLE"), string.["Longer than what is there"], f.name);
            expect_equal(texts_named(after, "COMPOSER"), string.["Clara"], f.name);
            expect(after.pictures.count == 1 && same(after.pictures[0], fake_png(20_000)), describe(f, "the picture"));
        }
    }
} @test

// After a save that failed for want of room, other and bigger tags are set through the same handle.
a_failed_save_leaves_nothing_behind :: (t: *Test) {
    #if OS == .WINDOWS {
        skip(t, "Windows has no limit on the size of a file that a test can set");
    } else {
        dir := test_dir(t);
        push_allocator(temp);
        signal(SIGXFSZ, cast(*void) SIG_IGN);
        old: File_Limit;
        require(getrlimit(RLIMIT_FSIZE, *old) == 0);
        for f: AUDIO_FILES if f.format != .SHORTEN {
            path := tprint("%/%", dir, f.name);
            original := from_base64(f.base64);
            before := read_contents(t, f.format, original);
            require(write_bytes(path, original));
            file, error := open_tag_file(path);
            defer close(*file);
            if !expect(error.kind == .NONE, describe(f, error_text(error))) continue;
            expect_ok(set_title(*file, "First"));
            expect_ok(set_year(*file, 2024));
            expect_ok(set_pictures(*file, .[.{data = fake_png(5000), mime_type = "image/png"}]));
            limit := old;
            limit.current = xx (original.count + 700);
            setrlimit(RLIMIT_FSIZE, *limit);
            error = save(*file);
            setrlimit(RLIMIT_FSIZE, *old);
            expect(error.kind == .IO, describe(f, error_text(error)));
            expect_equal(tags(file).title, "First", describe(f, "the changes are still in the handle"));

            big := fake_png(90_000);
            expect_ok(set_title(*file, "Second"));
            expect_ok(set_pictures(*file, .[.{data = big, mime_type = "image/png"}]));
            error = save(*file);
            if !expect(error.kind == .NONE, describe(f, error_text(error))) continue;
            after, ok := read_contents(t, f.format, read_bytes(path));
            expect(ok && same(after.audio, before.audio), describe(f, "the audio changed"));
            expect_equal(texts_named(after, "TITLE"), string.["Second"], f.name);
            expect_equal(tags(file).year, 2024, f.name);
            expect(after.pictures.count == 1 && same(after.pictures[0], big), describe(f, "the picture"));
        }
    }
} @test

// TagLib leaves out what's too big for FLAC, or cuts it down, and says that all went well.
what_is_too_big_is_refused_and_can_be_made_smaller :: (t: *Test) {
    push_allocator(temp);
    flac := flac_file(.["TITLE=Old"]);
    file, error := open_tag_memory(flac);
    defer close(*file);
    require(expect_ok(error));
    small := fake_png(300);
    expect_ok(set_pictures(*file, .[.{data = small, mime_type = "image/png"}]));
    expect_ok(save(*file));
    with_picture := bytes(file);
    expect_ok(set_pictures(*file, .[.{data = fake_png(17_000_000), mime_type = "image/png"}]));
    error = save(*file);
    expect_kind(error, .REJECTED);
    expect(contains(error.message, "a picture: it may be too large"), error.message);
    expect(same(bytes(file), with_picture), "a refused save changed the file");
    expect_ok(set_pictures(*file, .[.{data = fake_png(400), mime_type = "image/png"}]));
    expect_ok(save(*file));
    expect(same(pictures(file)[0].data, fake_png(400)), "the smaller picture");

    wma := open_tag_memory(from_base64(WMA_WMA));
    defer close(*wma);
    long := "é";
    for 1..16 long = join(long, long); // 65536 letters, and ASF's sizes have 16 bits.
    expect_ok(set_title(*wma, long));
    error = save(*wma);
    expect_kind(error, .REJECTED);
    expect(contains(error.message, "the title: it may be too large"), error.message);
    expect(same(bytes(wma), from_base64(WMA_WMA)), "a refused save changed the file");
    expect_ok(set_title(*wma, "Shorter"));
    expect_ok(save(*wma));
    c, ok := read_contents(t, .ASF, bytes(wma));
    expect(ok);
    expect_equal(texts_named(c, "TITLE"), string.["Shorter"]);
} @test

// An MP4 whose audio is just below 4 GB, and whose table of positions has 32 bits. The file has a hole of 4 GB, which takes
// no room on a disk of Linux or macOS.
positions_past_4_gb_are_refused :: (t: *Test) {
    #if OS == .WINDOWS {
        skip(t, "a file with a hole takes its full size on Windows");
    } else {
        path := tprint("%/big.m4a", test_dir(t));
        push_allocator(temp);
        original := from_base64(AAC_M4A); // moov, then the audio
        moov := find_bytes(original, "moov") - 4;
        after_moov := moov + get_be32(original, moov);
        table := find_bytes(original, "stco");
        last := get_be32(original, table + 8 + 4 * (get_be32(original, table + 8) - 1) + 4);
        gap := 0xFFFF_FFFF - 5000 - last; // A "free" box
        for 0..get_be32(original, table + 8) - 1 {
            at := table + 12 + it * 4;
            place := get_be32(original, at) + gap;
            for i: 0..3 original[at + i] = cast,no_check(u8) ((place >> (24 - 8 * i)) & 0xFF);
        }
        head: [..] u8;
        put_bytes(*head, view(original, 0, after_moov));
        put_be32(*head, 1);
        put_text(*head, "free");
        put_be32(*head, gap >> 32);
        put_be32(*head, gap & 0xFFFF_FFFF);
        out, opened := file_open(path, for_writing = true);
        require(expect(opened));
        file_write(*out, head.data, head.count);
        file_set_position(out, after_moov + gap);
        file_write(*out, original.data + after_moov, original.count - after_moov);
        file_close(*out);

        file, error := open_tag_file(path);
        defer close(*file);
        require(expect_ok(error));
        expect_ok(set_title(*file, "Fits"));
        expect_ok(save(*file));
        expect_ok(set_pictures(*file, .[.{data = fake_png(70_000), mime_type = "image/png"}]));
        error = save(*file);
        expect_kind(error, .IO);
        expect(contains(error.message, "past 4 GB"), error.message);
    }
} @test

// Many programs save by putting a new file in the old one's place. What's written to the old one is lost.
a_file_that_was_replaced_is_left_alone :: (t: *Test) {
    #if OS == .WINDOWS {
        skip(t, "Windows lets nobody replace the file while it's open");
    } else {
        dir := test_dir(t);
        push_allocator(temp);
        path := tprint("%/song.flac", dir);
        require(write_bytes(path, flac_file(.["TITLE=Old"])));
        file, error := open_tag_file(path);
        defer close(*file);
        require(expect_ok(error));
        theirs := flac_file(.["TITLE=Theirs"]);
        require(write_bytes(tprint("%/new", dir), theirs));
        require(file_move(tprint("%/new", dir), path));
        expect_ok(set_title(*file, "Mine"));
        error = save(*file);
        expect_kind(error, .IO);
        expect(contains(error.message, "replaced"), error.message);
        expect(same(read_bytes(path), theirs), "the other program's file changed");
        file_delete(path);
        expect_kind(save(*file), .IO);
    }
} @test

// TagLib remembers where things are. If something else has moved them, it mustn't write.
a_file_that_changed_meanwhile_is_left_alone :: (t: *Test) {
    #if OS == .WINDOWS {
        skip(t, "Windows lets nobody else write to the file while it's open");
    } else {
        path := tprint("%/shared.flac", test_dir(t));
        push_allocator(temp);
        require(write_bytes(path, flac_file(.["TITLE=Old"])));
        first, first_error := open_tag_file(path);
        defer close(*first);
        second, second_error := open_tag_file(path);
        defer close(*second);
        require(expect_ok(first_error) && expect_ok(second_error));
        expect_ok(set_title(*first, "From the first, which is longer"));
        expect_ok(save(*first));
        on_disk := read_bytes(path);
        expect_ok(set_title(*second, "From the second"));
        error := save(*second);
        expect_kind(error, .IO);
        expect(contains(error.message, "has changed since it was opened"), error.message);
        expect(same(read_bytes(path), on_disk), "the file changed");
        // The first one knows its own change.
        expect_ok(set_title(*first, "More"));
        expect_ok(save(*first));
    }
} @test

// ---- Tags beside the main one ---------------------------------------------------------------------------------------

// An APEv2 tag of text items, as mp3gain and others put at the end of an MP3.
ape_tag :: (items: [] string) -> [] u8 {
    body: [..] u8;
    i := 0;
    while i < items.count {
        put_le32(*body, items[i + 1].count);
        put_le32(*body, 0);
        put_text(*body, items[i]);
        put_u8(*body, 0);
        put_text(*body, items[i + 1]);
        i += 2;
    }
    put_text(*body, "APETAGEX");
    put_le32(*body, 2000);
    put_le32(*body, body.count + 32 - 12);
    put_le32(*body, items.count / 2);
    put_zeros(*body, 12);
    return body;
}

an_ape_tag_in_an_mp3_stays_in_step :: (t: *Test) {
    push_allocator(temp);
    data: [..] u8;
    frames: [..] u8;
    id3_text_utf8(*frames, "TIT2", "Old");
    id3_text_utf8(*frames, "TALB", "Old album");
    put_bytes(*data, id3_tag(frames));
    put_bytes(*data, mp3_audio());
    put_bytes(*data, ape_tag(.["Title", "Old", "Album", "Old album", "MP3GAIN_UNDO", "+004,+004,N"]));
    file, error := open_tag_memory(data);
    defer close(*file);
    require(expect_ok(error));
    expect_ok(set_property(*file, "TITLE", "New"));
    expect_ok(remove_property(*file, "ALBUM"));
    expect_ok(save(*file));

    saved := bytes(file);
    _, end, ok := read_id3v24(t, saved);
    require(ok);
    c: Contents;
    require(read_ape_tagged(t, view(saved, end, saved.count - end), *c));
    expect_equal(c.audio, mp3_audio());
    expect_equal(texts_named(c, "TITLE"), string.["New"]);
    expect_equal(texts_named(c, "ALBUM").count, 0);
    expect(find_bytes(saved, "+004,+004,N") > 0, "mp3gain's item is gone");
} @test

// Two tags one after the other, or zeros behind one. Less than a kilobyte, as TagLib looks no further if there's no name.
a_flac_behind_other_things_can_be_saved :: (t: *Test) {
    push_allocator(temp);
    flac := flac_file(.["TITLE=Old"]);
    frames: [..] u8;
    id3_text_utf8(*frames, "TALB", "From ID3v2");
    for which: 0..2 {
        data: [..] u8;
        put_bytes(*data, id3_tag(frames));
        if which == 1 put_bytes(*data, id3_tag(frames, 300));
        if which == 2 put_zeros(*data, 500);
        put_bytes(*data, flac);
        file, error := open_tag_memory(data);
        defer close(*file);
        require(expect_ok(error));
        expect_equal(file.format, Taglib_Format.FLAC);
        expect_ok(set_title(*file, "A new title that is longer"));
        error = save(*file);
        if !expect(error.kind == .NONE, tprint("case %: %", which, error_text(error))) continue;
        saved := bytes(file);
        start := find_bytes(saved, "fLaC");
        require(expect(start > 0));
        _, audio := read_flac(t, view(saved, start, saved.count - start));
        _, old_audio := read_flac(t, flac);
        expect(same(view(saved, start + audio, saved.count - start - audio), view(flac, old_audio, flac.count - old_audio)), tprint("case %: the audio changed", which));
        expect_equal(tags(file).title, "A new title that is longer");
    }
} @test

an_mp3_with_only_an_ape_tag_keeps_all_of_it :: (t: *Test) {
    push_allocator(temp);
    data: [..] u8;
    put_bytes(*data, mp3_audio());
    put_bytes(*data, ape_tag(.["Title", "Old", "Artist", "Ann", "Composer", "Clara", "MP3GAIN_UNDO", "+004,+004,N"]));
    file, error := open_tag_memory(data);
    defer close(*file);
    require(expect_ok(error));
    expect_equal(property(file, "ARTIST"), string.["Ann"]);
    expect_ok(set_title(*file, "New"));
    expect_ok(save(*file));
    expect_equal(property(file, "ARTIST"), string.["Ann"]);
    expect_equal(property(file, "COMPOSER"), string.["Clara"]);
    saved := bytes(file);
    frames, end, ok := read_id3v24(t, saved);
    require(ok);
    expect(find_frame(frames, "TPE1") != null && find_frame(frames, "TCOM") != null, "not in the ID3v2 tag");
    for frames expect(find_bytes(it.body, "MP3GAIN") < 0, "mp3gain's item is in the ID3v2 tag too");
    expect(find_bytes(saved, "+004,+004,N") > 0, "mp3gain's item is gone");
    c: Contents;
    require(read_ape_tagged(t, view(saved, end, saved.count - end), *c));
    expect_equal(c.audio, mp3_audio());
    expect_equal(texts_named(c, "TITLE"), string.["New"]);
} @test

dsdiff_has_no_mangled_text :: (t: *Test) {
    push_allocator(temp);
    file, error := open_tag_memory(from_base64(NOISE_DFF));
    defer close(*file);
    require(expect_ok(error));
    expect_ok(set_title(*file, "Latin é"));
    expect_ok(save(*file));
    expect(find_bytes(bytes(file), "DITI") > 0, "TagLib writes the title to DSDIFF's own chunk too");
    expect_ok(set_property(*file, "TITLE", "New"));
    expect_ok(save(*file));
    saved := bytes(file);
    expect_equal(text_at(saved, find_bytes(saved, "DITI") + 16, 3), "New");
    expect_ok(set_title(*file, "☃"));
    expect_ok(save(*file));
    expect_equal(find_bytes(bytes(file), "DITI"), -1, "a chunk that can't hold it");
    expect_equal(tags(file).title, "☃");
} @test

// TagLib would delete these, as they aren't numbers to it, when it saves the ID3v1 tag.
a_track_that_is_no_number_stays :: (t: *Test) {
    push_allocator(temp);
    frames: [..] u8;
    id3_text_utf8(*frames, "TIT2", "Old");
    id3_text_utf8(*frames, "TRCK", "A1");
    data: [..] u8;
    put_bytes(*data, id3_tag(frames));
    put_bytes(*data, mp3_audio());
    file, error := open_tag_memory(data);
    defer close(*file);
    require(expect_ok(error));
    for 1..2 {
        expect_ok(set_title(*file, tprint("New %", it)));
        expect_ok(save(*file));
    }
    saved, _, ok := read_id3v24(t, bytes(file));
    require(ok);
    track := find_frame(saved, "TRCK");
    if expect(track != null, "the track is gone") {
        _, values := text_frame_values(track);
        expect_equal(values, string.["A1"]);
    }
    expect_ok(set_property(*file, "TRACKNUMBER", "0"));
    expect_ok(save(*file));
    expect_equal(property(file, "TRACKNUMBER"), string.["0"]);
    // Two comments, which TagLib keeps in a frame of another kind, and the first one in the ID3v1 tag too.
    expect_ok(set_property(*file, "COMMENT", "one", "two"));
    expect_ok(save(*file));
    expect_equal(property(file, "COMMENT"), string.["one", "two"]);
} @test

several_values_in_a_wma_keep_their_order :: (t: *Test) {
    push_allocator(temp);
    file, error := open_tag_memory(from_base64(WMA_WMA));
    defer close(*file);
    require(expect_ok(error));
    composers := string.["Clara", "Dmitri", "Ana"];
    expect_ok(set_property(*file, "COMPOSER", ..composers));
    for 1..3 {
        expect_ok(set_title(*file, tprint("Title %", it)));
        expect_ok(save(*file));
        again := open_tag_memory(bytes(file));
        defer close(*again);
        expect_equal(property(again, "COMPOSER"), composers, tprint("after save %", it));
    }
} @test

// Files whose only tag is ID3v1, which has room for 30 letters of Latin-1.
an_old_tag_gets_a_main_one_beside_it :: (t: *Test) {
    push_allocator(temp);
    id3v1: [..] u8;
    put_text(*id3v1, "TAG");
    put_text(*id3v1, "Old title");
    put_zeros(*id3v1, 21);
    put_zeros(*id3v1, 30);
    put_text(*id3v1, "Old album");
    put_zeros(*id3v1, 21);
    put_text(*id3v1, "1999");
    put_zeros(*id3v1, 30);
    put_u8(*id3v1, 8); // Jazz
    long := "A title of more than thirty letters, and 曲 among them";
    for f: AUDIO_FILES if f.format == .WAVPACK || f.format == .APE || f.format == .MPC || f.format == .TRUE_AUDIO {
        before, ok := read_contents(t, f.format, from_base64(f.base64));
        if !expect(ok, f.name) continue;
        data: [..] u8;
        put_bytes(*data, before.audio);
        put_bytes(*data, id3v1);
        file, error := open_tag_memory(data);
        defer close(*file);
        if !expect(error.kind == .NONE, describe(f, error_text(error))) continue;
        expect_equal(tags(file).title, "Old title", f.name);
        expect_ok(set_title(*file, long));
        expect_ok(set_pictures(*file, .[.{data = fake_png(80)}]));
        error = save(*file);
        if !expect(error.kind == .NONE, describe(f, error_text(error))) continue;
        after, after_ok := read_contents(t, f.format, bytes(file));
        expect(after_ok && same(after.audio, before.audio), describe(f, "the audio changed"));
        expect_equal(texts_named(after, "TITLE"), string.[long], f.name);
        expect_equal(texts_named(after, "ALBUM"), string.["Old album"], f.name);
        expect_equal(texts_named(after, "DATE"), string.["1999"], f.name);
        expect_equal(after.pictures.count, 1, f.name);
    }
} @test

adding_a_picture_keeps_what_flac_says_of_the_others :: (t: *Test) {
    push_allocator(temp);
    flac := flac_file(.["TITLE=x"]);
    blocks, audio_start := read_flac(t, flac);
    picture: [..] u8;
    put_be32(*picture, 3);
    put_be32(*picture, 9);
    put_text(*picture, "image/png");
    put_be32(*picture, 0);
    put_be32(*picture, 640);
    put_be32(*picture, 480);
    put_be32(*picture, 24);
    put_be32(*picture, 0);
    put_be32(*picture, 50);
    put_bytes(*picture, fake_png(50));
    data: [..] u8;
    put_bytes(*data, view(flac, 0, 42));
    put_u8(*data, 6);
    put_be24(*data, picture.count);
    put_bytes(*data, picture);
    put_bytes(*data, view(flac, 42, flac.count - 42));

    file, error := open_tag_memory(data);
    defer close(*file);
    require(expect_ok(error));
    expect_ok(add_picture(*file, .{data = fake_png(60), mime_type = "image/png", picture_type = .BACK_COVER}));
    expect_ok(save(*file));
    after := read_flac(t, bytes(file));
    found := 0;
    for after if it.type == 6 {
        if found == 0 expect_equal(it.data, picture, "the first picture's block");
        found += 1;
    }
    expect_equal(found, 2);
} @test

a_new_artist_replaces_all_of_a_wmas :: (t: *Test) {
    push_allocator(temp);
    for with_property: 0..1 {
        file, error := open_tag_memory(from_base64(WMA_WMA));
        defer close(*file);
        require(expect_ok(error));
        expect_ok(ifx with_property then set_property(*file, "ARTIST", "X", "Y") else set_artist(*file, "X / Y"));
        expect_ok(save(*file));
        c, ok := read_contents(t, .ASF, bytes(file));
        require(ok);
        expect_equal(texts_named(c, "ARTIST"), string.["X / Y"]);
    }
} @test
