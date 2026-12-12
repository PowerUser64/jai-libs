// Golden files: output compared with a file committed beside the test. A missing or different golden fails the test
// and leaves what the test made in `<golden>.actual`, beside it. A maintainer regenerates goldens by running the tests
// with TESTKIT_UPDATE_GOLDEN=1, which rewrites only those that fail; when CI is set too (GitHub Actions sets it), that
// is refused and the check fails, so CI never accepts its own output.
//
// So the name `<golden>.actual` belongs to these checks: a check that fails writes over a file of that name. One that
// passes leaves it.
//
// A relative path is relative to the folder of the test file the check is written in.

// The environment variable that makes the golden checks write the goldens that fail, rather than fail.
GOLDEN_UPDATE_VARIABLE :: "TESTKIT_UPDATE_GOLDEN";

// What the golden checks do with a golden that is missing or differs.
Testkit_Golden_Mode :: enum u8 {
    CHECK;   // fail, and write `<golden>.actual`
    UPDATE;  // write the golden, and pass
    REFUSED; // asked to update in CI: fail, writing nothing
    UNCLEAR; // the variable has a word that is neither a yes nor a no: every golden check fails, writing nothing
}

// The mode the environment asks for. TESTKIT_UPDATE_GOLDEN is 1, yes or true, in small or capital letters: UPDATE, or
// REFUSED when CI is set as well, to anything but 0 or false. It isn't set, or is empty, 0 or false: CHECK. With any
// other word, such as no, it's UNCLEAR, as overwriting a file is nothing to guess about.
golden_mode :: () -> Testkit_Golden_Mode {
    return golden_mode_for(environment_variable(GOLDEN_UPDATE_VARIABLE), environment_variable("CI"));
}

// [golden_mode] for the given values of TESTKIT_UPDATE_GOLDEN and CI, "" for unset.
//
// ```jai
// assert(golden_mode_for("", "") == .CHECK);
// assert(golden_mode_for("1", "") == .UPDATE);
// assert(golden_mode_for("1", "true") == .REFUSED);
// assert(golden_mode_for("0", "true") == .CHECK);
// assert(golden_mode_for("no", "") == .UNCLEAR);
// ```
golden_mode_for :: (update: string, ci: string) -> Testkit_Golden_Mode {
    if !is_set(update) return .CHECK;
    if !says_yes(update) return .UNCLEAR;
    if is_set(ci) return .REFUSED;
    return .UPDATE;
} @UseResult

// `path` as the golden checks resolve it: as it is when absolute, else relative to the folder of the file `loc` is
// in. In temporary storage.
golden_path :: (path: string, loc := #caller_location) -> string {
    if is_absolute(path) return path;
    file := loc.fully_pathed_filename;
    cut := last_separator(file);
    if cut < 0 return path;
    return tprint("%/%", string.{ cut, file.data }, path);
}

// Compares `got` with the golden file at `path` (absolute; see [golden_path]) byte for byte, acting on a difference as
// `mode` says. Reports nothing: returns whether it passed and, if not, why, in temporary storage.
check_golden_bytes :: (path: string, got: [] u8, mode: Testkit_Golden_Mode) -> ok: bool, message: string {
    stored, found, unusable := read_golden(path, mode);
    if unusable return false, unusable;
    if found && bytes_equal(cast([] u8) stored, got) return true, "";

    why := ifx found then describe_byte_difference(got, cast([] u8) stored) else "";
    ok, message := settle(path, cast(string) got, found, why, mode);
    return ok, message;
}

// [check_golden_bytes] for text. Carriage returns and line breaks at the end are ignored on both sides, so a golden
// checked out with another OS's line endings still matches.
check_golden_text :: (path: string, got: string, mode: Testkit_Golden_Mode) -> ok: bool, message: string {
    stored, found, unusable := read_golden(path, mode);
    if unusable return false, unusable;
    mine := normalized_text(got);
    if found && normalized_text(stored) == mine return true, "";

    why := "";
    if found {
        why = tprint("the text differs from line % on", first_different_line(mine, normalized_text(stored)));
    }

    ok, message := settle(path, tprint("%\n", mine), found, why, mode);
    return ok, message;
}

// [check_golden_bytes] for floats: the golden holds them as raw little-endian `T`, one after another (what NumPy's
// `tofile` writes), and they are compared with [compare_close] under `tolerance`. In UPDATE mode a golden is
// rewritten only when it is beyond tolerance, so regenerating doesn't churn goldens that still hold.
check_golden_floats :: (path: string, got: [] $T, tolerance: Testkit_Tolerance, mode: Testkit_Golden_Mode) -> ok: bool, message: string {
    #assert(T == float32 || T == float64) "check_golden_floats takes float32 or float64";
    stored, found, unusable := read_golden(path, mode);
    if unusable return false, unusable;
    why := "";

    if found {
        if stored.count % size_of(T) != 0 {
            why = tprint("the golden holds % bytes, which isn't a whole number of % (% bytes each)", stored.count, T, size_of(T));
        } else {
            want := NewArray(stored.count / size_of(T), T,, temp);
            memcpy(want.data, stored.data, stored.count);
            c := compare_close(got, want, tolerance);
            if closeness_ok(c) return true, "";
            why = describe_closeness(c, tolerance);
        }
    }

    if mode == .UPDATE && !closeness_ok(compare_close(got, got, tolerance)) {
        return false, tprint("the output for the golden % has a NaN, which would match nothing: it isn't written. A tolerance with nans_match allows it", path);
    }

    ok, message := settle(path, string.{ got.count * size_of(T), cast(*u8) got.data }, found, why, mode);
    return ok, message;
}

// Checks `got` against the golden file at `path`, byte for byte. See the top of this file for what happens when it
// differs.
//
// ```jai,ignore
// encodes_the_header :: (t: *Test) {
//     expect_golden_bytes("golden/header.bin", encode_header(.{ rate = 48000 }));
// } @test
// ```
expect_golden_bytes :: (path: string, got: [] u8, message := "", loc := #caller_location) -> bool {
    ok, why := check_golden_bytes(golden_path(path, loc), got, golden_mode());
    if ok return true;
    return expect(false, ifx message then tprint("%: %", message, why) else why, loc);
}

// Checks `got` against the golden text file at `path`; on a difference the failure shows a line diff.
//
// ```jai,ignore
// prints_the_report :: (t: *Test) {
//     expect_golden_text("golden/report.txt", report_text());
// } @test
// ```
expect_golden_text :: (path: string, got: string, message := "", loc := #caller_location) -> bool {
    full := golden_path(path, loc);
    ok, why := check_golden_text(full, got, golden_mode());
    if ok return true;

    stored, found, unusable := read_golden(full, .CHECK);
    // The texts can be equal and the check have failed all the same, as with a word that isn't known.
    if !found || unusable || normalized_text(got) == normalized_text(stored) return expect(false, ifx message then tprint("%: %", message, why) else why, loc);

    // The stdlib's string comparison gives the line diff.
    return expect_equal(normalized_text(got), normalized_text(stored), ifx message then tprint("%: %", message, why) else why, loc);
}

// Checks `got` against the golden file of raw little-endian floats at `path`, within `tolerance`.
//
// ```jai,ignore
// filters_like_scipy :: (t: *Test) {
//     expect_golden_floats("golden/lowpass_impulse.f64", impulse_response(filter, 256), .{ absolute = 1.0e-12 });
// } @test
// ```
expect_golden_floats :: (path: string, got: [] $T, tolerance: Testkit_Tolerance, message := "", loc := #caller_location) -> bool {
    ok, why := check_golden_floats(golden_path(path, loc), got, tolerance, golden_mode());
    if ok return true;
    return expect(false, ifx message then tprint("%: %", message, why) else why, loc);
}

#scope_module

says_yes :: (value: string) -> bool {
    small := copy_string(value,, temp);
    for * small if it.* >= #char "A" && it.* <= #char "Z" it.* += 32;
    return small == "1" || small == "yes" || small == "true";
}

is_set :: (value: string) -> bool {
    return value != "" && value != "0" && value != "false";
}

is_absolute :: (path: string) -> bool {
    if !path return false;
    if path[0] == #char "/" || path[0] == #char "\\" return true;
    return path.count >= 2 && path[1] == #char ":";
}

last_separator :: (path: string) -> s64 {
    i := path.count - 1;
    while i >= 0 {
        if path[i] == #char "/" || path[i] == #char "\\" return i;
        i -= 1;
    }
    return -1;
}

normalized_text :: (text: string) -> string {
    builder: String_Builder;
    builder.allocator = temp;
    for text if it != #char "\r" append(*builder, it);
    result := builder_to_string(*builder,, temp);
    while result.count > 0 && result[result.count - 1] == #char "\n" result.count -= 1;
    return result;
}

bytes_equal :: (a: [] u8, b: [] u8) -> bool {
    if a.count != b.count return false;
    for a if it != b[it_index] return false;
    return true;
}

// The number, from 1, of the first line that isn't the same in both texts, counting a line one text lacks.
first_different_line :: (a: string, b: string) -> s64 {
    line := 1;
    i := 0;
    while true {
        // Compare one line of each, up to its line break or the end.
        end_a := i;
        while end_a < a.count && a[end_a] != #char "\n" end_a += 1;
        end_b := i;
        while end_b < b.count && b[end_b] != #char "\n" end_b += 1;
        if end_a != end_b return line;
        for i..end_a - 1 if a[it] != b[it] return line;
        if end_a >= a.count || end_b >= b.count return ifx a.count == b.count then line else line + 1;
        i = end_a + 1;
        line += 1;
    }
    return line;
}

actual_path :: (path: string) -> string {
    return tprint("%.actual", path);
}

// What's in the golden at `path`, in temporary storage. `unusable` says why it can't be compared with anything: then it isn't overwritten either.
read_golden :: (path: string, mode: Testkit_Golden_Mode) -> contents: string, found: bool, unusable: string {
    if mode == .UNCLEAR return "", false, tprint("% is set to a word that isn't known. 1, yes or true writes the goldens that differ, and it's only checked if the variable is 0, false or not set", GOLDEN_UPDATE_VARIABLE);
    if is_directory(path) return "", false, tprint("the golden % is a folder", path);
    if !file_exists(path) return "", false, "";
    contents, ok := read_entire_file(path, log_errors = false,, temp);
    if !ok return "", false, tprint("the golden % is there, but can't be read", path);
    return contents, true, "";
}

// What to do with a golden that is missing (`!found`) or differs (`why`).
settle :: (path: string, contents: string, found: bool, why: string, mode: Testkit_Golden_Mode) -> bool, string {
    problem := ifx found then tprint("the golden % differs: %", path, why) else tprint("there is no golden %", path);

    if mode == .REFUSED {
        return false, tprint("%; % is set, but so is CI: goldens are regenerated by a maintainer, never in CI", problem, GOLDEN_UPDATE_VARIABLE);
    }

    if mode == .UPDATE {
        if !make_folder_for(path) || !write_entire_file(path, contents) return false, tprint("%; can't write %", problem, path);
        // The output that was left for review has become the golden. A file of that name with anything else in it stays.
        actual := actual_path(path);
        if file_exists(actual) && !is_directory(actual) {
            left, ok := read_entire_file(actual, log_errors = false,, temp);
            if ok && left == contents file_delete(actual);
        }
        return true, "";
    }

    actual := actual_path(path);
    if !make_folder_for(path) || !write_entire_file(actual, contents) return false, tprint("%\nthe output couldn't be written to %", problem, actual);
    return false, tprint("%\nthe output is in %; check it, then `%=1 jacket test` writes it as the golden", problem, actual, GOLDEN_UPDATE_VARIABLE);
}

make_folder_for :: (path: string) -> bool {
    cut := last_separator(path);
    if cut <= 0 return true;
    return make_directory_if_it_does_not_exist(string.{ cut, path.data }, recursive = true);
}

describe_byte_difference :: (got: [] u8, want: [] u8) -> string {
    shorter := min(got.count, want.count);
    first := -1;
    differing := 0;
    for i: 0..shorter - 1 {
        if got[i] == want[i] continue;
        if first < 0 first = i;
        differing += 1;
    }

    builder: String_Builder;
    builder.allocator = temp;
    if got.count != want.count print_to_builder(*builder, "got % bytes, the golden %; ", got.count, want.count);

    if first < 0 {
        print_to_builder(*builder, "the first % agree", shorter);
    } else {
        print_to_builder(*builder, "% of the first % bytes differ, the first at offset % (got 0x%, want 0x%)", differing, shorter, first, formatInt(got[first], base = 16, minimum_digits = 2), formatInt(want[first], base = 16, minimum_digits = 2));
    }

    return builder_to_string(*builder,, temp);
}
