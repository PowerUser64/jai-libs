// The test folder, skips, and reading oracle data. The .npy files are built here byte by byte from NumPy's format
// description (magic, version, a little-endian header length, a Python dict padded to 64 bytes, then the data).
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Extensions/Testing";
#import "testkit";

the_folder_survives_temporary_allocations :: (t: *Test) {
    dir := test_dir(t);
    require(dir != "");
    kept := copy_string(dir);
    defer free(kept);

    // Fill temporary storage from its start, where the runner left the folder's name.
    for 1..200 _ = tprint("% overwriting %", it, "temporary storage from the start");

    expect_equal(test_dir(t), kept);
    expect_equal(temp_dir(t), kept, "the stdlib's temp_dir gives the kept copy too");
    expect(is_directory(test_dir(t)), test_dir(t));
    path := test_path(t, "a.txt");
    expect(write_entire_file(path, "hello"));
    expect_equal(path, tprint("%/a.txt", kept));
    text, ok := read_entire_file(path,, temp);
    expect(ok && text == "hello");
} @test

subtests_share_the_folder :: (t: *Test) {
    dir := copy_string(test_dir(t));
    defer free(dir);
    run(t, "inner", (t: *Test) {
        expect(write_entire_file(test_path(t, "from_inner.txt"), "x"));
    });
    expect(file_exists(tprint("%/from_inner.txt", dir)));
} @test

the_message_is_standard :: (t: *Test) {
    expect_equal(missing_message("the model", "models/a.onnx", "fetch models with tools/fetch_model.jai"), "needs the model at models/a.onnx, which isn't there; fetch models with tools/fetch_model.jai");
    expect_equal(missing_message("upstream's test data", ".build/data", ""), "needs upstream's test data at .build/data, which isn't there");
    expect_equal(missing_message("a server", "", "set X to provide it"), "needs a server, which isn't there; set X to provide it");
} @test

reached_after_skip: [6] bool;

a_missing_file_skips_the_rest :: (t: *Test) {
    passed := run(t, "missing", (t: *Test) {
        skip_unless_exists(t, "/surely/not/here/testkit", "the data");
        reached_after_skip[0] = true;
    });
    expect(passed);
    expect(!reached_after_skip[0], "skip_unless_exists went on past a missing file");

    run(t, "model", (t: *Test) {
        skip_unless_model(t, "/surely/not/here/model.onnx");
        reached_after_skip[1] = true;
    });
    expect(!reached_after_skip[1], "skip_unless_model went on past a missing model");

    run(t, "archive", (t: *Test) {
        skip_unless_archive(t, "/surely/not/here/libx.a", "run tools/build_libs.jai");
        reached_after_skip[2] = true;
    });
    expect(!reached_after_skip[2], "skip_unless_archive went on past a missing archive");

    run(t, "present", (t: *Test) {
        skip_unless_exists(t, tprint("%files.jai", #filepath), "this file");
        reached_after_skip[3] = true;
    });
    expect(reached_after_skip[3], "skip_unless_exists skipped though the file exists");
} @test

an_unset_variable_skips_the_rest :: (t: *Test) {
    run(t, "unset", (t: *Test) {
        _ = env_or_skip(t, "TESTKIT_SURELY_UNSET_VARIABLE", "a value");
        reached_after_skip[4] = true;
    });
    expect(!reached_after_skip[4], "env_or_skip went on with an unset variable");

    run(t, "set", (t: *Test) {
        value := env_or_skip(t, "PATH", "a search path");
        expect(value != "");
        reached_after_skip[5] = true;
    });
    expect(reached_after_skip[5], "env_or_skip skipped though PATH is set");

    expect_equal(env_or("TESTKIT_SURELY_UNSET_VARIABLE", "fallback"), "fallback");
    expect(env_or("PATH", "fallback") != "fallback");
} @test

#if OS == .WINDOWS {
    Utf8 :: #import "Windows_Utf8";
    test_kernel32 :: #system_library "kernel32";
    SetEnvironmentVariableW :: (name: *u16, value: *u16) -> s32 #foreign test_kernel32;
    set_variable :: (name: string, value: string) { SetEnvironmentVariableW(Utf8.utf8_to_wide(name,, temp), Utf8.utf8_to_wide(value,, temp)); }
} else {
    test_libc :: #system_library "libc";
    test_setenv :: (name: *u8, value: *u8, overwrite: s32) -> s32 #foreign test_libc "setenv";
    test_getenv :: (name: *u8) -> *u8 #foreign test_libc "getenv";
    set_variable :: (name: string, value: string) { test_setenv(temp_c_string(name), temp_c_string(value), 1); }
}

variables_come_back_whole :: (t: *Test) {
    NAME :: "TESTKIT_TEST_VARIABLE";
    set_variable(NAME, "a b=c");
    expect_equal(env_or(NAME, "fallback"), "a b=c");
    #if OS != .WINDOWS {
        // A copy: writing over the environment's own text doesn't change it.
        first := env_or(NAME, "fallback");
        test_getenv(temp_c_string(NAME))[0] = #char "Z";
        expect_equal(env_or(NAME, "fallback"), "Z b=c");
        expect_equal(first, "a b=c");
    }
    set_variable(NAME, "héllo ☃");
    expect_equal(env_or(NAME, "fallback"), "héllo ☃");
    long := NewArray(5000, u8,, temp);
    for * long it.* = #char "x";
    set_variable(NAME, cast(string) long);
    expect_equal(env_or(NAME, "fallback"), cast(string) long);
    set_variable(NAME, "");
    expect_equal(env_or(NAME, "fallback"), "fallback");
} @test

raw_floats_round_trip :: (t: *Test) {
    dir := test_dir(t);
    path := tprint("%/nested/values.f32", dir);
    expect(save_floats(path, float32.[1, -2.5, 3.25]));
    text, ok := read_entire_file(path,, temp);
    expect(ok);
    // 1.0f is 0x3f800000, -2.5f is 0xc0200000, 3.25f is 0x40500000, each little-endian.
    expect_equal(text, "\x00\x00\x80\x3f\x00\x00\x20\xc0\x00\x00\x50\x40");

    values, loaded := load_floats(path, float32);
    defer array_free(values);
    expect(loaded);
    expect_equal(values, float32.[1, -2.5, 3.25]);

    _, as_double := load_floats(path, float64);
    expect(!as_double, "12 bytes aren't a whole number of float64");
    _, nothing := load_floats(tprint("%/missing.f32", dir), float32);
    expect(!nothing);
    _, from_folder := load_floats(dir, float32);
    expect(!from_folder, "a folder has no floats");
    _, from_no_name := load_floats("", float32);
    expect(!from_no_name, "nor has no name");
} @test

// A version 1 .npy: the header padded with spaces and a newline so data starts at a multiple of 64.
npy :: (descr: string, shape: string, data: string, fortran := "False", version: u8 = 1, at_least := 0) -> [] u8 {
    dict := tprint("{'descr': '%', 'fortran_order': %, 'shape': %, }", descr, fortran, shape);
    prefix := ifx version == 1 then 10 else 12;
    padded := dict.count + 1;
    while (prefix + padded) % 64 || padded < at_least padded += 1;
    builder: String_Builder;
    builder.allocator = temp;
    append(*builder, "\x93NUMPY");
    append(*builder, version);
    append(*builder, cast(u8) 0);
    append(*builder, cast(u8) (padded & 0xff));
    append(*builder, cast(u8) ((padded >> 8) & 0xff));
    if version != 1 { append(*builder, cast(u8) (padded >> 16)); append(*builder, cast(u8) 0); }
    append(*builder, dict);
    for 1..padded - dict.count - 1 append(*builder, " ");
    append(*builder, "\n");
    append(*builder, data);
    return cast([] u8) builder_to_string(*builder,, temp);
}

npy_files_load :: (t: *Test) {
    dir := test_dir(t);
    // 1.0, 2.0, ..., 6.0 as little-endian float64: 0x3ff0..., 0x4000..., 0x4008..., 0x4010..., 0x4014..., 0x4018...
    doubles := "\0\0\0\0\0\0\xf0\x3f\0\0\0\0\0\0\x00\x40\0\0\0\0\0\0\x08\x40\0\0\0\0\0\0\x10\x40\0\0\0\0\0\0\x14\x40\0\0\0\0\0\0\x18\x40";
    values, shape, error := parse_npy(npy("<f8", "(2, 3)", doubles), float64);
    defer { array_free(values); array_free(shape); }
    expect_equal(error, "");
    expect_equal(shape, s64.[2, 3]);
    expect_equal(values, float64.[1, 2, 3, 4, 5, 6]);

    // Read into the other width.
    narrow, narrow_shape, narrow_error := parse_npy(npy("<f8", "(6,)", doubles), float32);
    defer { array_free(narrow); array_free(narrow_shape); }
    expect_equal(narrow_error, "");
    expect_equal(narrow_shape, s64.[6]);
    expect_equal(narrow, float32.[1, 2, 3, 4, 5, 6]);

    // Version 2 has a four-byte header length; float32 data.
    singles, single_shape, single_error := parse_npy(npy("<f4", "(3,)", "\x00\x00\x80\x3f\x00\x00\x20\xc0\x00\x00\x50\x40", version = 2), float32);
    defer { array_free(singles); array_free(single_shape); }
    expect_equal(single_error, "");
    expect_equal(singles, float32.[1, -2.5, 3.25]);

    // A header whose length needs its second byte: 310 is 0x136. And its third: 70004 is 0x11174.
    for version: u8.[1, 2] {
        wide, wide_shape, wide_error := parse_npy(npy("<f8", "(6,)", doubles, version = version, at_least = 300), float64);
        defer { array_free(wide); array_free(wide_shape); }
        expect_equal(wide_error, "");
        expect_equal(wide, float64.[1, 2, 3, 4, 5, 6]);
    }
    widest, widest_shape, widest_error := parse_npy(npy("<f8", "(6,)", doubles, version = 2, at_least = 70000), float64);
    defer { array_free(widest); array_free(widest_shape); }
    expect_equal(widest_error, "");
    expect_equal(widest, float64.[1, 2, 3, 4, 5, 6]);

    // No elements, whatever the other counts are.
    for string.["(0,)", "(0, 4294967296, 4294967296)", "(4294967296, 4294967296, 0)"] {
        nothing, nothing_shape, nothing_error := parse_npy(npy("<f8", it, ""), float64);
        defer { array_free(nothing); array_free(nothing_shape); }
        expect_equal(nothing_error, "", it);
        expect_equal(nothing.count, 0, it);
    }
    // One number without dimensions.
    one, one_shape, one_error := parse_npy(npy("<f8", "()", "\0\0\0\0\0\0\xf0\x3f"), float64);
    defer { array_free(one); array_free(one_shape); }
    expect_equal(one_error, "");
    expect_equal(one, float64.[1]);
    expect_equal(one_shape.count, 0);

    // Python's other ways to write the header.
    spaced := npy("<f8', 'x' : '", "( 2 , 3 )", doubles);
    also, also_shape, also_error := parse_npy(spaced, float64);
    defer { array_free(also); array_free(also_shape); }
    expect_equal(also_error, "");
    expect_equal(also_shape, s64.[2, 3]);
    header := "{'descr' : '<f8', 'fortran_order' :False, 'shape': (1,) }\n";
    b: String_Builder;
    b.allocator = temp;
    append(*b, "\x93NUMPY\x01\x00");
    append(*b, cast(u8) header.count);
    append(*b, cast(u8) 0);
    append(*b, header);
    append(*b, "\0\0\0\0\0\0\xf0\x3f");
    wider, wider_shape, wider_error := parse_npy(cast([] u8) builder_to_string(*b,, temp), float64);
    defer { array_free(wider); array_free(wider_shape); }
    expect_equal(wider_error, "");
    expect_equal(wider, float64.[1]);

    // From a file.
    path := tprint("%/a.npy", dir);
    expect(write_entire_file(path, cast(string) npy("<f8", "(1,)", "\0\0\0\0\0\0\xf0\x3f")));
    from_file, file_shape, file_error := load_npy(path, float64);
    defer { array_free(from_file); array_free(file_shape); }
    expect_equal(file_error, "");
    expect_equal(from_file, float64.[1]);
} @test

bad_npy_files_say_why :: (t: *Test) {
    test_dir(t);   // before the files use temporary storage
    one := "\0\0\0\0\0\0\xf0\x3f";
    expect_error :: (bytes: [] u8, part: string, loc := #caller_location) {
        values, shape, error := parse_npy(bytes, float64);
        defer { array_free(values); array_free(shape); }
        expect(contains(error, part), tprint("wanted an error with \"%\", got \"%\"", part, error), loc = loc);
        expect_equal(values.count, 0, loc = loc);
    }
    expect_error(cast([] u8) "not numpy at all", "not a .npy file");
    expect_error(npy(">f8", "(1,)", one), "not little-endian float32 or float64");
    expect_error(npy("<i8", "(1,)", one), "not little-endian float32 or float64");
    expect_error(npy("<f8", "(1,)", one, fortran = "True"), "Fortran order");
    expect_error(npy("<f8", "(2,)", one), "should hold 2 values of 8 bytes");
    expect_error(npy("<f8", "(0,)", one), "should hold 0 values of 8 bytes");
    expect_error(npy("<f8", "(1,)", one, version = 9), "version 9 isn't supported");
    // Each product is 0 in 64 bits, as is the number of bytes of the last two.
    expect_error(npy("<f8", "(4294967296, 4294967296)", ""), "more values than there can be");
    expect_error(npy("<f8", "(4611686018427387904, 2, 2)", ""), "more values than there can be");
    expect_error(npy("<f8", "(2305843009213693952,)", ""), "more values than there can be");
    expect_error(npy("<f4", "(4611686018427387904,)", ""), "more values than there can be");
    expect_error(npy("<f8", "(1, x)", one), "can't read the .npy shape");
    expect_error(npy("<f8", "(99999999999999999999,)", one), "can't read the .npy shape");
    cut := npy("<f8", "(1,)", one);
    cut.count = 50;
    expect_error(cut, "the .npy header is cut short");
    cut = npy("<f8", "(1,)", one, version = 2);
    cut.count = 11;
    expect_error(cut, "the .npy header is cut short");
    for string.["(2 3)", "(1)", "(1", "1,", "(,)", "(1,,)", "(1,) x", "(1, 1 1)"] expect_error(npy("<f8", it, one), "can't read the .npy shape");
    no_colon := npy("<f8", "(1,)", one);
    for * no_colon if it.* == #char ":" { it.* = #char " "; break; }   // the one after 'descr'
    expect_error(no_colon, "holds no descr");
    _, _, folder := load_npy(test_dir(t), float64);
    expect(contains(folder, "which is a folder"), folder);
    _, _, missing := load_npy("/surely/not/here.npy", float64);
    expect(contains(missing, "can't read"), missing);
} @test
