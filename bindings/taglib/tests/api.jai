// The wrapper's own promises: errors of the right kind, the zero value, cleanup, memory, and the C++ runtime inside.
C :: #import "taglib/c";

version_is_the_one_built :: (t: *Test) {
    expect_equal(taglib_version(), "2.3.2");
} @test

cpp_exceptions_and_rtti_work_inside_the_archive :: (t: *Test) {
    expect_equal(C.taglib_shim_runtime_check(), 1);
} @test

kinds_match_the_shim :: (t: *Test) {
    expect_equal(cast(int) Taglib_Format.MATROSKA, cast(int) C.TAGLIB_SHIM_FORMAT.MATROSKA);
    expect_equal(cast(int) Taglib_Format.WAV, cast(int) C.TAGLIB_SHIM_FORMAT.WAV);
    expect_equal(cast(int) Taglib_Read_Style.ACCURATE, cast(int) C.TAGLIB_SHIM_READ.ACCURATE);
} @test

the_zero_value_fails_clearly :: (t: *Test) {
    file: Taglib_File;
    _, e1 := tags(file);
    expect_kind(e1, .NOT_OPEN);
    _, e2 := properties(file);
    expect_kind(e2, .NOT_OPEN);
    _, e3 := pictures(file);
    expect_kind(e3, .NOT_OPEN);
    _, e4 := audio_properties(file);
    expect_kind(e4, .NOT_OPEN);
    _, e5 := bytes(file);
    expect_kind(e5, .NOT_OPEN);
    _, e6 := property(file, "TITLE");
    expect_kind(e6, .NOT_OPEN);
    expect_kind(save(*file), .NOT_OPEN);
    expect_kind(set_title(*file, "x"), .NOT_OPEN);
    expect_kind(set_year(*file, 1), .NOT_OPEN);
    expect_kind(set_property(*file, "A", "b"), .NOT_OPEN);
    expect_kind(set_properties(*file, .[]), .NOT_OPEN);
    expect_kind(add_picture(*file, .{}), .NOT_OPEN);
    expect_kind(remove_pictures(*file), .NOT_OPEN);
    expect(begins_with(e1.message, "taglib.tags: "), e1.message);
    close(*file);
    close(*file);
} @test

closing_twice_and_after_failure_is_safe :: (t: *Test) {
    file, error := open_tag_memory(mp3_audio(,, temp));
    require(expect_ok(error));
    expect(file.handle != null);
    close(*file);
    expect(file.handle == null && file.format == .UNKNOWN);
    close(*file);
    _, after := tags(file);
    expect_kind(after, .NOT_OPEN);

    failed, failure := open_tag_memory(cast([] u8) "not audio");
    expect_kind(failure, .UNSUPPORTED_FORMAT);
    expect(failed.handle == null);
    close(*failed);
    close(*failed);
} @test

error_text_reads_well :: (t: *Test) {
    expect_equal(error_text(.{}), "no error");
    _, error := open_tag_memory(cast([] u8) "hello");
    expect_equal(error_text(error), "UNSUPPORTED_FORMAT: taglib.open_tag_memory: the data is not in a format TagLib reads");
} @test

garbage_is_unsupported :: (t: *Test) {
    push_allocator(temp);
    samples: [3] [] u8;
    samples[0] = .[];
    samples[1] = cast([] u8) "This is a text file, as it happens, with nothing of audio about it at all.";
    noise: [..] u8;
    for 0..4095 put_u8(*noise, (it * 37 + 11) & 0x7F); // No 0xFF, so nothing like an MPEG sync
    samples[2] = noise;
    for samples {
        file, error := open_tag_memory(it);
        defer close(*file);
        expect_kind(error, .UNSUPPORTED_FORMAT);
        expect(file.handle == null);
    }
} @test

damaged_files_are_invalid :: (t: *Test) {
    push_allocator(temp);
    flac := flac_file(.["TITLE=x"]);
    cases :: struct { name: string; data: [] u8; };
    for cases.[
        .{"FLAC cut inside STREAMINFO", view(flac, 0, 20)},
        .{"FLAC cut inside its comment block", view(flac, 0, 60)},
        .{"FLAC with only its marker", view(flac, 0, 4)},
    ] {
        file, error := open_tag_memory(it.data);
        defer close(*file);
        expect(error.kind == .INVALID_FILE, tprint("%: %", it.name, error_text(error)));
        expect(contains(error.message, "damaged or truncated"), error.message);
    }
} @test

bad_arguments_are_refused :: (t: *Test) {
    push_allocator(temp);
    file, error := open_tag_memory(mp3_audio());
    defer close(*file);
    require(expect_ok(error));
    expect_kind(set_year(*file, -1), .INVALID_ARGUMENT);
    expect_kind(set_track(*file, 0x1_0000_0000), .INVALID_ARGUMENT);
    expect_ok(set_track(*file, 0xFFFF_FFFF));
    expect_kind(set_property(*file, "", "x"), .INVALID_ARGUMENT);
    expect_kind(set_property(*file, "A\0B", "x"), .INVALID_ARGUMENT);
    expect_kind(set_property(*file, "A", "x\0y"), .INVALID_ARGUMENT);
    expect_kind(set_title(*file, "x\0y"), .INVALID_ARGUMENT);
    expect_kind(set_pictures(*file, .[.{picture_type = cast(Taglib_Picture_Type) 21}]), .INVALID_ARGUMENT);
    expect_kind(set_properties(*file, .[.{"", .["x"]}]), .INVALID_ARGUMENT);
    // Nothing above changed the tag.
    basic := tags(file);
    expect_equal(basic.title, "");
    expect_equal(basic.track, 0xFFFF_FFFF);
} @test

results_come_from_context_allocator_and_free_cleanly :: (t: *Test) {
    // The test allocator fails the test on a leak or a bad free, so freeing as documented is the check here.
    data := flac_file(.["TITLE=t", "ARTIST=a", "ARTIST=b"],, temp);
    file, error := open_tag_memory(data);
    defer close(*file);
    require(expect_ok(error));
    expect_ok(add_picture(*file, .{data = fake_png(,, temp), mime_type = "image/png"}));

    basic := tags(file);
    expect_equal(basic.allocator.proc, context.allocator.proc);
    free_tags(*basic);
    free_tags(*basic);

    map := properties(file);
    expect_equal(map.entries.count, 2);
    free_properties(*map);
    free_properties(*map);

    values := property(file, "ARTIST");
    expect_equal(values, string.["a", "b"]);
    array_free(values);

    pics := pictures(file);
    expect_equal(pics.count, 1);
    array_free(pics);

    copy := bytes(file);
    expect_equal(copy, data);
    array_free(copy);

    empty := tags(open_tag_memory(mp3_audio(,, temp),, temp),, temp); // An empty tag still frees cleanly
    expect_equal(empty.title, "");

    // A Taglib_Tags freed under a different allocator than it came from.
    other := tags(file);
    push_allocator(temp);
    free_tags(*other);
} @test

files_on_disk_open_by_path :: (t: *Test) {
    push_allocator(temp);
    path := tprint("%/song.mp3", temp_dir(t));
    require(write_bytes(path, hand_made_mp3()));
    file, error := open_tag_file(path);
    defer close(*file);
    require(expect_ok(error));
    expect(!file.in_memory && !file.read_only);
    _, bytes_error := bytes(file);
    expect_kind(bytes_error, .NOT_AVAILABLE);

    expect_ok(set_title(*file, "Saved to disk"));
    expect_ok(save(*file));
    close(*file);

    on_disk, read_ok := read_bytes(path);
    require(read_ok);
    frames, end, ok := read_id3v24(t, on_disk);
    require(ok);
    title := find_frame(frames, "TIT2");
    if expect(title != null) {
        _, values := text_frame_values(title);
        expect_equal(values, string.["Saved to disk"]);
    }
    // Then the audio, unchanged, then the ID3v1 tag TagLib adds by default: 128 bytes.
    audio := mp3_audio();
    expect_equal(view(on_disk, end, audio.count), audio);
    expect_equal(on_disk.count, end + audio.count + 128);
} @test

non_ascii_paths_work :: (t: *Test) {
    push_allocator(temp);
    folder := tprint("%/Ördner ☃", temp_dir(t));
    make_directory_if_it_does_not_exist(folder);
    path := tprint("%/Ünïcødé 曲 🎵.flac", folder);
    require(write_bytes(path, flac_file(.["TITLE=Before"])));
    file, error := open_tag_file(path);
    defer close(*file);
    require(expect_ok(error));
    expect_equal(file.format, Taglib_Format.FLAC); // Found by the name's extension, which needs the name intact
    expect_equal(tags(file).title, "Before");
    expect_ok(set_title(*file, "After"));
    expect_ok(save(*file));
    close(*file);

    again, again_error := open_tag_file(path);
    defer close(*again);
    expect_ok(again_error);
    expect_equal(tags(again).title, "After");
} @test

missing_and_unreadable_paths_have_their_own_kinds :: (t: *Test) {
    // temp_dir(t)'s name is in temporary storage that the test runner has already reset (Jacket 0.44.0), so the next
    // temporary allocation would overwrite it: copy it out first, as faust's and git2's tests do.
    dir := copy_string(temp_dir(t));
    defer free(dir);
    push_allocator(temp);
    cases :: struct { path: string; kind: Taglib_Error_Kind; };
    text_named_flac := tprint("%/not really.flac", dir);
    write_entire_file(text_named_flac, "Just some text.");
    truncated_flac := tprint("%/cut.flac", dir);
    write_bytes(truncated_flac, view(flac_file(.["A=b"]), 0, 20));
    for cases.[
        .{tprint("%/no such file.mp3", dir), .NOT_FOUND},
        .{tprint("%/no such folder/x.mp3", dir), .NOT_FOUND},
        .{dir, .IO},
        .{text_named_flac, .UNSUPPORTED_FORMAT},
        .{truncated_flac, .INVALID_FILE},
        .{"", .INVALID_ARGUMENT},
    ] {
        file, error := open_tag_file(it.path);
        defer close(*file);
        expect(error.kind == it.kind, tprint("%: expected %, got %", it.path, it.kind, error_text(error)));
        expect(file.handle == null);
    }
} @test

#if OS == .WINDOWS {
    kernel32 :: #system_library "kernel32";
    SetFileAttributesW :: (path: *u16, attributes: u32) -> s32 #foreign kernel32;
    FILE_ATTRIBUTE_READONLY :: 0x1;
    FILE_ATTRIBUTE_NORMAL :: 0x80;

    // ASCII paths only, which the test's temporary folder is, apart from the name given here.
    set_read_only :: (path: string, read_only: bool) -> bool {
        wide := NewArray(path.count + 1, u16,, temp);
        for i: 0..path.count - 1 {
            if path[i] >= 0x80 return false;
            wide[i] = path[i];
        }
        return SetFileAttributesW(wide.data, ifx read_only then FILE_ATTRIBUTE_READONLY else FILE_ATTRIBUTE_NORMAL) != 0;
    }
} else {
    P :: #import "POSIX";
    set_read_only :: (path: string, read_only: bool) -> bool {
        return P.chmod(temp_c_string(path), xx ifx read_only then 0x124 else 0x1A4) == 0; // 0444 or 0644
    }
}

read_only_files_read_but_refuse_to_save :: (t: *Test) {
    push_allocator(temp);
    path := tprint("%/locked.mp3", temp_dir(t));
    require(write_bytes(path, hand_made_mp3()));
    if !set_read_only(path, true) skip(t, "can't make a read-only file here");
    defer set_read_only(path, false);
    #if OS != .WINDOWS if P.geteuid() == 0 skip(t, "running as root, which may write any file");

    file, error := open_tag_file(path);
    defer close(*file);
    require(expect_ok(error));
    expect(file.read_only, "file.read_only");
    expect_equal(tags(file).genre, "Jazz");
    expect_ok(set_title(*file, "changed in memory"));
    expect_equal(tags(file).title, "changed in memory");
    expect_kind(save(*file), .READ_ONLY);

    on_disk := read_bytes(path);
    expect_equal(on_disk, hand_made_mp3(), "the file changed");
} @test

unreadable_files_are_permission_denied :: (t: *Test) {
    #if OS == .WINDOWS {
        skip(t, "Windows has no portable way to take away read permission from a test");
    } else {
        push_allocator(temp);
        if P.geteuid() == 0 skip(t, "running as root, which may read any file");
        path := tprint("%/secret.mp3", temp_dir(t));
        require(write_bytes(path, hand_made_mp3()));
        require(P.chmod(temp_c_string(path), 0) == 0);
        defer P.chmod(temp_c_string(path), 0x1A4);
        file, error := open_tag_file(path);
        defer close(*file);
        expect_kind(error, .PERMISSION_DENIED);
    }
} @test
