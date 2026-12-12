// The test procedures that jai-libs' test files use, for any Jai compiler. Jacket has its own module of this name,
// `Extensions/Testing`; the official compiler has none. This one was written from scratch, against how the test files
// call it. The kit puts it on the import path as `Extensions/Testing`, so the files run unchanged (see ../README.md).
//
// Each test runs in a process of its own. `expect*` records a failure and carries on; `require*` ends the test at once, and
// so does `skip`. Ending the process does that without a macro that returns from its caller, whose spelling differs
// between compiler versions. A test ended that way doesn't run its `defer`s.
//
// What it doesn't do, and Jacket's does: subtests, cases, properties, snapshots, and failing a test that leaks memory.

#import "Basic";
#import "Math";
#import "File";

// Passed to tests that take one. testkit reads the last two.
Test :: struct {
    name: string;
    parent: *Test;
    temp_dir: string;
}

// Says which module answered `#import "Extensions/Testing"`: Jacket's has no such name.
JAI_LIBS_TESTING :: "jai-libs tests/official/libs/testing";

// Checks `condition`. Returns it.
expect :: (condition: bool, message := "", loc := #caller_location) -> bool {
    uses |= .CONDITION;
    if !condition {
        if message.count record_failure(message, loc);
        else             record_failure("the condition is false", loc);
    }
    return condition;
}

// Checks that two values are equal: integers by value whatever their types, and floats too, but never one with the other; strings by bytes, arrays and structs by what's in
// them, pointers by address. Returns whether they are.
expect_equal :: (got: $T, want: $U, message := "", loc := #caller_location) -> bool {
    uses |= .EQUAL;
    g := got;
    w := want;
    same := values_equal(*g, type_info(T), *w, type_info(U));
    if !same {
        text := tprint("got %, expected %", got, want);
        if message.count text = tprint("%: %", message, text);
        record_failure(text, loc);
    }
    return same;
}

// Checks that `got` is within `tolerance` of `want`. NaN is near nothing.
expect_near :: (got: float64, want: float64, tolerance: float64, loc := #caller_location) -> bool {
    uses |= .NEAR;
    // A NaN is found by its bits, with integers, before any comparison of floats. On the official compiler `a < b` with a NaN is true as a value and inside && and ||
    // (rounds 8 and 9), and `if a == b`, which this had in round 10, is most likely true too: the probes nan_form_* ask. The difference is a NaN if either
    // number is, and for two equal infinities, which aren't near each other in Jacket's module either.
    near := false;
    difference := got - want;
    if !is_nan(difference) && !is_nan(tolerance) {
        if difference < 0 difference = -difference;
        if difference <= tolerance near = true;
    }
    if !near record_failure(tprint("got %, expected % within %", got, want, tolerance), loc);
    return near;
}

// What [assert_that] wants of a value.
Matcher :: struct {
    kind: enum { LESS; AT_MOST; GREATER; AT_LEAST; };
    limit: float64;
}

less_than    :: (limit: $T) -> Matcher { return .{.LESS,     number_of(limit)}; }
at_most      :: (limit: $T) -> Matcher { return .{.AT_MOST,  number_of(limit)}; }
greater_than :: (limit: $T) -> Matcher { return .{.GREATER,  number_of(limit)}; }
at_least     :: (limit: $T) -> Matcher { return .{.AT_LEAST, number_of(limit)}; }

// Checks a number: `assert_that(error, less_than(0.01))`. A NaN fails each of them, on every compiler, which it doesn't in
// `expect(error < 0.01)`: on the official compiler that argument is true for a NaN. For numbers that a float64 holds.
assert_that :: (value: $T, matcher: Matcher, loc := #caller_location) -> bool {
    v := number_of(value);
    limit := matcher.limit;
    uses |= .THAT;
    holds := false;
    words := "";
    if matcher.kind == {
        case .LESS;     words = "less than";    if v < limit  holds = true;
        case .AT_MOST;  words = "at most";      if v <= limit holds = true;
        case .GREATER;  words = "greater than"; if v > limit  holds = true;
        case .AT_LEAST; words = "at least";     if v >= limit holds = true;
    }
    if is_nan(v)     holds = false;  // by its bits, as in expect_near
    if is_nan(limit) holds = false;
    if !holds record_failure(tprint("got %, expected % %", v, words, limit), loc);
    return holds;
}

// As [expect], but a failure ends the test.
require :: (condition: bool, message := "", loc := #caller_location) {
    if !expect(condition, message, loc) testing_finish();
}

// As [expect_equal], but a failure ends the test.
require_equal :: (got: $T, want: $U, loc := #caller_location) {
    if !expect_equal(got, want, "", loc) testing_finish();
}

// Records a failure.
fail :: (t: *Test, message := "failed", loc := #caller_location) {
    record_failure(message, loc);
}

// Checks that a pointer is null. Returns whether it is.
expect_null :: (pointer: *$T, loc := #caller_location) -> bool {
    if pointer record_failure("expected null, got a pointer", loc);
    return pointer == null;
}

// As `expect(pointer != null)`, but a failure ends the test.
require_not_null :: (pointer: *$T, loc := #caller_location) {
    if pointer return;
    record_failure("expected a pointer, got null", loc);
    testing_finish();
}

// Runs `body` as part of this test. Jacket's counts it as a test of its own; here it's only more checks.
run :: (t: *Test, name: string, body: (t: *Test)) -> bool {
    before := failures;
    body(t);
    return failures == before;
}

run :: (t: *Test, name: string, body: (t: *Test, data: *$T), data: *T) -> bool {
    before := failures;
    body(t, data);
    return failures == before;
}

// Ends the test as skipped, or as failed if a check has already failed.
skip :: (t: *Test, reason := "") {
    if !failures {
        print("\n%skip %\n", RESULT, one_line(reason));
        exit(0);
    }
    testing_finish();
}

// Whether this test runs in the compiler. Never here: the kit leaves out tests noted `@compile_time`.
at_compile_time :: () -> bool { return false; }

// Prints a line to the test's output.
log :: (t: *Test, format: string, args: ..Any) {
    print(format, ..args);
    print("\n");
}

// A folder for the test's own files, empty when the kit starts the test. The name is in permanent storage.
temp_dir :: (t: *Test, loc := #caller_location) -> string {
    make_directory_if_it_does_not_exist(scratch);
    return scratch;
}

// Calls `body` with `data` when the test ends, the last one given first.
cleanup :: (t: *Test, body: (data: *void), data: *void = null) {
    array_add(*cleanups, .{body, data});
}

// ---- For the generated main program ----

// Call before the test. `folder` is what [temp_dir] gives.
testing_begin :: (folder: string) {
    scratch = copy_string(folder);
}

// Prints the result and ends the process: exit code 0 if every check passed, 1 if not.
testing_finish :: () {
    while cleanups.count {
        last := cleanups[cleanups.count-1];
        cleanups.count -= 1;
        last.body(last.data);
    }
    // Which checks this test went through. When the kit's check of itself fails for one of them, that says which results are in doubt.
    print("\n%", USED);
    if uses & .CONDITION print(" expect");
    if uses & .EQUAL     print(" expect_equal");
    if uses & .NEAR      print(" expect_near");
    if uses & .THAT      print(" assert_that");
    if failures {
        print("\n%fail % %\n", RESULT, failures, first_failure);
        exit(1);
    }
    print("\n%pass\n", RESULT);
    exit(0);
}

#scope_file

RESULT :: "@@lib result ";
USED   :: "@@lib used";

Uses :: enum_flags u32 { CONDITION; EQUAL; NEAR; THAT; }
uses: Uses;

Cleanup :: struct { body: (data: *void); data: *void; }
cleanups: [..] Cleanup;
failures: int;
first_failure: string;
scratch: string;

record_failure :: (message: string, loc: Source_Code_Location) {
    failures += 1;
    // The file's name without its folder: nothing about the machine belongs in the report.
    file := loc.fully_pathed_filename;
    i := file.count;
    while i > 0 && file[i-1] != #char "/" && file[i-1] != #char "\\" i -= 1;
    file.data += i;
    file.count -= i;
    text := tprint("%:%: %", file, loc.line_number, one_line(message));
    if failures == 1 first_failure = copy_string(text);
    print("\ncheck failed at %\n", text);
}

one_line :: (text: string) -> string {
    result := talloc_string(text.count);
    for i: 0..text.count-1 {
        c := text[i];
        if c == #char "\n" || c == #char "\r" c = #char " ";
        result[i] = c;
    }
    return result;
}

values_equal :: (a: *void, a_type: *Type_Info, b: *void, b_type: *Type_Info) -> bool {
    a_info := without_wrapping(a_type);
    b_info := without_wrapping(b_type);

    if is_number(a_info) && is_number(b_info) {
        // As in Jacket's module, an integer equals no float: made floats, 9007199254740993 and 9007199254740992.0 would be equal.
        if a_info.type != b_info.type return false;
        if a_info.type == .FLOAT {
            a_float := read_float(a, a_info);
            b_float := read_float(b, b_info);
            if is_nan(a_float) || is_nan(b_float) return false;  // a NaN equals nothing
            return a_float == b_float;
        }
        a_bits, a_negative := read_integer(a, cast(*Type_Info_Integer) a_info);
        b_bits, b_negative := read_integer(b, cast(*Type_Info_Integer) b_info);
        return a_bits == b_bits && a_negative == b_negative;
    }
    if a_info.type == .ARRAY && b_info.type == .ARRAY {
        a_array := cast(*Type_Info_Array) a_info;
        b_array := cast(*Type_Info_Array) b_info;
        a_count, a_data := array_contents(a, a_array);
        b_count, b_data := array_contents(b, b_array);
        if a_count != b_count return false;
        for i: 0..a_count-1 {
            a_item := a_data + i * a_array.element_type.runtime_size;
            b_item := b_data + i * b_array.element_type.runtime_size;
            if !values_equal(a_item, a_array.element_type, b_item, b_array.element_type) return false;
        }
        return true;
    }
    if a_info.type != b_info.type {
        assert(false, "expect_equal can't compare these two types");
        return false;
    }
    if a_info.type == {
        case .BOOL;    return (cast(*bool) a).* == (cast(*bool) b).*;
        case .STRING;  return (cast(*string) a).* == (cast(*string) b).*;
        case .POINTER; return (cast(**void) a).* == (cast(**void) b).*;
        case .PROCEDURE; return (cast(**void) a).* == (cast(**void) b).*;
        case .STRUCT;
            if a_info != b_info {
                assert(false, "expect_equal can't compare two different struct types");
                return false;
            }
            for member: (cast(*Type_Info_Struct) a_info).members {
                if member.flags & .CONSTANT continue;
                at_a := cast(*u8) a + member.offset_in_bytes;
                at_b := cast(*u8) b + member.offset_in_bytes;
                if !values_equal(at_a, member.type, at_b, member.type) return false;
            }
            return true;
    }
    assert(false, "expect_equal can't compare values of this type");
    return false;
}

// An enum's integer type, or a distinct type's own.
without_wrapping :: (info: *Type_Info) -> *Type_Info {
    result := info;
    while true {
        if result.type == .ENUM         result = (cast(*Type_Info_Enum) result).internal_type;
        else if result.type == .VARIANT result = (cast(*Type_Info_Variant) result).variant_of;
        else break;
    }
    return result;
}

is_number :: (info: *Type_Info) -> bool {
    return info.type == .INTEGER || info.type == .FLOAT;
}

number_of :: (value: $T) -> float64 {
    v := value;
    info := without_wrapping(type_info(T));
    assert(is_number(info), "this isn't a number");
    return read_float(*v, info);
}

// By the bits, with integers alone: the exponent is all ones, and the fraction isn't zero.
is_nan :: (x: float64) -> bool {
    y := x;
    bits := (cast(*u64) *y).*;
    return (bits & 0x7fff_ffff_ffff_ffff) > 0x7ff0_0000_0000_0000;
}

read_float :: (p: *void, info: *Type_Info) -> float64 {
    if info.type == .FLOAT {
        if info.runtime_size == 4 return (cast(*float32) p).*;
        return (cast(*float64) p).*;
    }
    bits, negative := read_integer(p, cast(*Type_Info_Integer) info);
    if negative return cast(float64) (cast,no_check(s64) bits);
    return cast(float64) bits;
}

// The value sign-extended to 64 bits, and whether it's below zero.
read_integer :: (p: *void, info: *Type_Info_Integer) -> bits: u64, negative: bool {
    if info.signed {
        value: s64;
        if info.runtime_size == {
            case 1; value = (cast(*s8) p).*;
            case 2; value = (cast(*s16) p).*;
            case 4; value = (cast(*s32) p).*;
            case;   value = (cast(*s64) p).*;
        }
        return cast,no_check(u64) value, value < 0;
    }
    value: u64;
    if info.runtime_size == {
        case 1; value = (cast(*u8) p).*;
        case 2; value = (cast(*u16) p).*;
        case 4; value = (cast(*u32) p).*;
        case;   value = (cast(*u64) p).*;
    }
    return value, false;
}

array_contents :: (p: *void, info: *Type_Info_Array) -> count: int, data: *u8 {
    if info.array_type == .FIXED return info.array_count, cast(*u8) p;
    view := cast(*[] u8) p;  // views and resizable arrays both start with their count and their data pointer
    return view.count, view.data;
}
