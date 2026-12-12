// A test's own folder, skipping when something a test needs isn't there, and reading oracle data.

// The folder `jacket test` gave this test (or the test this subtest belongs to), safe to use all through the test.
//
// Jacket 0.44.0 makes the name `temp_dir(t)` returns in temporary storage and then resets that storage before the
// test starts, so the name is overwritten by the test's first temporary allocation. This copies the name into memory
// of its own the first time it's called, and later calls (and `temp_dir(t)` itself) return that copy. Call it before
// anything else in the test uses temporary storage; if that already happened, the test fails saying so, because the
// name is no longer a folder.
//
// ```jai,ignore
// writes_a_file :: (t: *Test) {
//     dir := test_dir(t);
//     expect(write_entire_file(tprint("%/out.txt", dir), "hi"));
//     expect(file_exists(tprint("%/out.txt", dir))); // still the right folder after other tprints
// } @test
// ```
test_dir :: (t: *Test, loc := #caller_location) -> string {
    root := t;
    while root.parent root = root.parent;

    if root.temp_dir.data == pinned_name.data return root.temp_dir;

    name := temp_dir(root, loc); // reports a test run without `jacket test`, which gives no folder
    if !name return "";

    if name.count > pinned_name.count {
        expect(false, tprint("the test's folder name is % bytes long, more than test_dir keeps", name.count), loc);
        return "";
    }

    memcpy(pinned_name.data, name.data, name.count);
    copy := string.{ name.count, pinned_name.data };

    if !is_directory(copy) {
        expect(false, "call test_dir(t) first in the test: something before it used temporary storage, which overwrote the name of the test's folder (Jacket 0.44.0)", loc);
        return "";
    }

    root.temp_dir = copy;
    return copy;
}

// `name` inside [test_dir], in temporary storage. Like [test_dir], call it (or [test_dir]) first in the test.
//
// ```jai,ignore
// round_trips_a_file :: (t: *Test) {
//     path := test_path(t, "notes.txt");
//     expect(write_entire_file(path, "hello"));
// } @test
// ```
test_path :: (t: *Test, name: string, loc := #caller_location) -> string {
    dir := test_dir(t, loc);
    return tprint("%/%", dir, name);
}

// The standard message for a test skipped because something is missing, in temporary storage.
//
// ```jai
// assert(missing_message("the model", "models/vad.onnx", "fetch it with tools/fetch_model.jai") == "needs the model at models/vad.onnx, which isn't there; fetch it with tools/fetch_model.jai");
// assert(missing_message("git", "", "") == "needs git, which isn't there");
// ```
//
// - what: what is missing, as a noun phrase: "the model", "upstream's test data".
// - path: where it was looked for, or "".
// - how_to_get: how to provide it, or "".
missing_message :: (what: string, path: string, how_to_get: string) -> string {
    where := ifx path then tprint(" at %", path) else "";
    how := ifx how_to_get then tprint("; %", how_to_get) else "";
    return tprint("needs %1%2, which isn't there%3", what, where, how);
}

// Skips the test, with [missing_message], unless a file or folder exists at `path`.
//
// ```jai,ignore
// transcribes_a_clip :: (t: *Test) {
//     folder := model_path("sherpa-onnx-zipformer-small-en");
//     skip_unless_exists(t, folder, "the model", "fetch models with tools/fetch_model.jai");
//     ...
// } @test
// ```
skip_unless_exists :: (t: *Test, path: string, what: string, how_to_get := "") #expand {
    if !file_exists(path) skip(t, missing_message(what, path, how_to_get));
}

// [skip_unless_exists] for a model file or folder, calling it "the model". For this repository's own tests, whose models are fetched by a library's
// tools/fetch_model.jai. Elsewhere, [skip_unless_exists] says the same with words of your own.
skip_unless_model :: (t: *Test, path: string, how_to_get := "") #expand {
    if !file_exists(path) skip(t, missing_message("the model", path, how_to_get));
}

// [skip_unless_exists] for an archive or something unpacked from one, calling it "the archive". For this repository's own tests, whose archives and
// upstream's test data are in a library's `lib/` and `.build/`. Elsewhere, use [skip_unless_exists].
skip_unless_archive :: (t: *Test, path: string, how_to_get := "") #expand {
    if !file_exists(path) skip(t, missing_message("the archive", path, how_to_get));
}

// The value of the environment variable `name`, in temporary storage; skips the test when it isn't set or is empty.
//
// ```jai,ignore
// talks_to_the_server :: (t: *Test) {
//     url := env_or_skip(t, "GIT2_TEST_SERVER", "a git server to clone from");
//     ...
// } @test
// ```
env_or_skip :: (t: *Test, name: string, what: string) -> string #expand {
    value := environment_variable(name);
    if !value skip(t, missing_message(what, "", tprint("set % to provide it", name)));
    return value;
}

// The value of the environment variable `name`, or `fallback` when it isn't set or is empty. In temporary storage
// when it comes from the environment.
//
// ```jai
// assert(env_or("TESTKIT_SURELY_UNSET_VARIABLE", "models") == "models");
// ```
env_or :: (name: string, fallback: string) -> string {
    value := environment_variable(name);
    return ifx value then value else fallback;
} @UseResult

// Reads a file of raw little-endian `T` (what NumPy's `tofile` writes), from `context.allocator`. Fails when the file
// can't be read or isn't a whole number of `T`.
//
// ```jai,ignore
// want, ok := load_floats("tests/data/hann_64.f64", float64);
// defer array_free(want);
// ```
load_floats :: (path: string, $T: Type) -> [] T, ok: bool {
    #assert(T == float32 || T == float64) "load_floats reads float32 or float64";
    if is_directory(path) return .[], false;   // reading one gives no bytes, and no error, on Linux
    data, found := read_entire_file(path, log_errors = false,, temp);
    if !found || data.count % size_of(T) != 0 return .[], false;
    values := NewArray(data.count / size_of(T), T);
    memcpy(values.data, data.data, data.count);
    return values, true;
}

// Writes `values` as raw little-endian floats, creating the folders above `path`. Returns whether it worked.
save_floats :: (path: string, values: [] $T) -> bool {
    #assert(T == float32 || T == float64) "save_floats writes float32 or float64";
    if !make_folder_for(path) return false;
    return write_entire_file(path, string.{ values.count * size_of(T), cast(*u8) values.data });
}

// Reads a NumPy `.npy` file (versions 1 to 3, C order, little-endian float32 or float64, as `numpy.save` writes) as
// `T`, converting when the file holds the other width. The values and the shape come from `context.allocator`; the
// error is "" on success, else says what is wrong, in temporary storage.
//
// ```jai,ignore
// values, shape, error := load_npy("tests/data/mel_filters.npy", float32);
// defer { array_free(values); array_free(shape); }
// ```
load_npy :: (path: string, $T: Type) -> values: [] T, shape: [] s64, error: string {
    #assert(T == float32 || T == float64) "load_npy reads into float32 or float64";
    if is_directory(path) return .[], .[], tprint("can't read %, which is a folder", path);
    data, found := read_entire_file(path, log_errors = false,, temp);
    if !found return .[], .[], tprint("can't read %", path);
    values, shape, error := parse_npy(cast([] u8) data, T);
    return values, shape, error;
}

// [load_npy] on the bytes of a `.npy` file already in memory.
parse_npy :: (bytes: [] u8, $T: Type) -> values: [] T, shape: [] s64, error: string {
    MAGIC :: "\x93NUMPY";
    if bytes.count < 10 || string.{ 6, bytes.data } != MAGIC return .[], .[], "not a .npy file";

    major := bytes[6];
    header_length, start: s64;
    if major == 1 {
        header_length = little_endian(bytes, 8, 2);
        start = 10;
    } else if major == 2 || major == 3 {
        if bytes.count < 12 return .[], .[], "the .npy header is cut short";
        header_length = little_endian(bytes, 8, 4);
        start = 12;
    } else {
        return .[], .[], tprint(".npy version % isn't supported", major);
    }

    if start + header_length > bytes.count return .[], .[], "the .npy header is cut short";
    header := string.{ header_length, bytes.data + start };

    descr := dict_value(header, "descr");
    width := 0;
    if descr == "'<f4'" width = 4;
    else if descr == "'<f8'" width = 8;
    else return .[], .[], tprint("the .npy holds %, not little-endian float32 or float64", ifx descr then descr else "no descr");

    if dict_value(header, "fortran_order") != "False" return .[], .[], "the .npy is in Fortran order";

    shape_text := dict_value(header, "shape");
    if !shape_text return .[], .[], "the .npy has no shape";
    unclear := tprint("can't read the .npy shape %", shape_text);
    if shape_text.count < 2 || shape_text[0] != #char "(" || shape_text[shape_text.count - 1] != #char ")" return .[], .[], unclear;

    dims: [..] s64;
    dims.allocator = temp;
    rest := string.{ shape_text.count - 2, shape_text.data + 1 };
    while rest {
        rest = trim(rest);
        if !rest break;
        number_end := 0;
        while number_end < rest.count && rest[number_end] >= #char "0" && rest[number_end] <= #char "9" number_end += 1;
        if number_end == 0 return .[], .[], unclear;
        value, ok := string_to_int(string.{ number_end, rest.data }, 10, s64);
        if !ok return .[], .[], unclear;
        array_add(*dims, value);
        rest = trim(string.{ rest.count - number_end, rest.data + number_end });
        // A comma comes between two, and after one alone, as in Python.
        if rest && rest[0] == #char "," rest = string.{ rest.count - 1, rest.data + 1 };
        else if rest || dims.count == 1 return .[], .[], unclear;
    }

    total := 1;
    for dims if it == 0 total = 0;
    if total for dims {
        if total > S64_MAX / width / it return .[], .[], tprint("the .npy shape % has more values than there can be", shape_text);
        total *= it;
    }

    body := start + header_length;
    if bytes.count - body != total * width return .[], .[], tprint("the .npy should hold % values of % bytes after its header, but holds % bytes", total, width, bytes.count - body);

    values := NewArray(total, T);
    for i: 0..total - 1 {
        at := bytes.data + body + i * width;
        if width == 4 values[i] = cast(T) (cast(*float32) at).*;
        else values[i] = cast(T) (cast(*float64) at).*;
    }

    shape := NewArray(dims.count, s64);
    for dims shape[it_index] = it;

    return values, shape, "";
}

#scope_module

// Where test_dir keeps the name of the test's folder: never freed, so the tracking allocator sees nothing.
pinned_name: [4096] u8;

// `count` bytes from `at` on as a number, the lowest first.
little_endian :: (bytes: [] u8, at: s64, count: s64) -> s64 {
    value, unit := 0, 1;
    for i: 0..count - 1 {
        value += cast(s64) bytes[at + i] * unit;
        unit *= 256;
    }
    return value;
}

// The text after `'key':` in a NumPy header dict, up to the next top-level comma or the closing brace, trimmed.
dict_value :: (header: string, key: string) -> string {
    needle := tprint("'%'", key);
    at := find_index_from_left(header, needle);
    if at < 0 return "";
    rest := trim(string.{ header.count - at - needle.count, header.data + at + needle.count });
    if !rest || rest[0] != #char ":" return "";
    rest = string.{ rest.count - 1, rest.data + 1 };
    depth := 0;
    end := 0;
    while end < rest.count {
        c := rest[end];
        if c == #char "(" depth += 1;
        else if c == #char ")" depth -= 1;
        else if depth == 0 && (c == #char "," || c == #char "}") break;
        end += 1;
    }
    return trim(string.{ end, rest.data });
}
