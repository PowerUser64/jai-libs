// The test procedures that this repository's tests use, for any Jai compiler. Jacket has its own module of this name,
// `Extensions/Testing`; the official compiler has none. build_new.jai puts this one first on the import path of the tests it builds, so
// the test files run unchanged.
//
// It began as tests/official/libs/testing (branch ci/official-libs), which was written from scratch against how the test files
// call it, and adds subtests, `cleanup`, `fail`, `expect_null` and the members of `Test` that testkit reads.
//
// Each test runs in a process of its own. `expect*` records a failure and carries on; `require*` ends the test at once, and
// so does `skip`. Ending the process does that without a macro that returns from its caller, whose spelling may differ between the
// compilers. So a test ended that way runs its `cleanup`s but not its `defer`s, and a subtest can't be ended alone: `require` in one
// fails and ends the whole test, and `skip` in one ends it with the result "can't run this way yet".
//
// What it doesn't do, and Jacket's does: cases, properties, snapshots, and failing a test that leaks memory.

#import "Basic";
#import "Math";
#import "File";
#load "process.jai";

// The running test or subtest.
Test :: struct {
    name: string;
    parent: *Test;         // null for a test, the test or subtest around it for a subtest
    temp_dir: string;      // of the test, not of its subtests
    cleanups: [..] Cleanup;
}

Cleanup :: struct {
    callback: (data: *void);
    data: *void;
}

// Checks `condition`. Returns it.
expect :: (condition: bool, message := "", loc := #caller_location) -> bool {
    if !condition {
        if message.count record_failure(message, loc);
        else             record_failure("the condition is false", loc);
    }
    return condition;
}

// Checks that two values are equal: numbers by value whatever their types, strings by bytes, arrays and structs by what's in
// them, pointers by address. Returns whether they are.
expect_equal :: (got: $T, want: $U, message := "", loc := #caller_location) -> bool {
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
    near := got == want || abs(got - want) <= tolerance;
    if !near record_failure(tprint("got %, expected % within %", got, want, tolerance), loc);
    return near;
}

// Checks that a pointer is null.
expect_null :: (pointer: *$T, loc := #caller_location) -> bool {
    if pointer record_failure(tprint("expected null, got %", cast(*void) pointer), loc);
    return pointer == null;
}

// Checks that a pointer isn't null.
expect_not_null :: (pointer: *$T, loc := #caller_location) -> bool {
    if !pointer record_failure("expected a pointer, got null", loc);
    return pointer != null;
}

// As [expect], but a failure ends the test.
require :: (condition: bool, message := "", loc := #caller_location) {
    if !expect(condition, message, loc) testing_finish();
}

// As [expect_equal], but a failure ends the test.
require_equal :: (got: $T, want: $U, loc := #caller_location) {
    if !expect_equal(got, want, "", loc) testing_finish();
}

// As [expect_not_null], but a failure ends the test.
require_not_null :: (pointer: *$T, loc := #caller_location) {
    if !expect_not_null(pointer, loc) testing_finish();
}

// Fails the test, which carries on.
fail :: (t: *Test, message := "failed", loc := #caller_location) {
    record_failure(message, loc);
}

// Ends the test as skipped, or as failed if a check has already failed.
skip :: (t: *Test, reason := "") {
    if failures testing_finish();
    run_all_cleanups();
    if failures report_and_exit();   // a cleanup can fail a check too
    if t.parent print("\n%can't skips inside the subtest %: %\n", mark, one_line(t.name), one_line(reason));
    else        print("\n%skip %\n", mark, one_line(reason));
    exit(0);
}

// Prints a line to the test's output, which is shown when it fails.
log :: (t: *Test, format: string, args: ..Any) {
    print(format, ..args);
    print("\n");
}

// A folder for the test's own files, new and empty when the test starts. The name is in permanent storage.
temp_dir :: (t: *Test, loc := #caller_location) -> string {
    root := t;
    while root.parent root = root.parent;
    if !root.temp_dir.count record_failure("temp_dir: no folder was given to this test", loc);
    return root.temp_dir;
}

// Calls `callback(data)` when the test or subtest ends, the last registered first. `require` and `skip` don't prevent it; a crash does.
cleanup :: (t: *Test, callback: (data: *void), data: *void = null) {
    c: Cleanup;
    c.callback = callback;
    c.data = data;
    array_add(*t.cleanups, c);
}

// Whether a @compile_time test is being run by the compiler: never, as this build can't run those.
at_compile_time :: () -> bool { return false; }

// Runs `body` as a subtest. Returns whether its checks passed.
run :: (t: *Test, name: string, body: (t: *Test)) -> bool {
    child: Test;
    failed_before := begin_subtest(t, *child, name);
    body(*child);
    return end_subtest(*child, failed_before);
}

// The same, with `data` passed on to `body`.
run :: (t: *Test, name: string, body: (t: *Test, data: *$T), data: *T) -> bool {
    child: Test;
    failed_before := begin_subtest(t, *child, name);
    body(*child, data);
    return end_subtest(*child, failed_before);
}

// ---- For the generated main program ----

// Reads the program's arguments: the test's name, a word that marks result lines as ours, and the test's folder, and a file to say in which process this is. Returns the name.
testing_begin :: () -> name: string, t: *Test {
    words := get_command_line_arguments();
    if words.count != 5 { print("usage: <program> <test> <mark> <folder> <process file>\n"); exit(2); }
    mark = copy_string(tprint("@@test % ", words[2]));
    top.name = copy_string(words[1]);
    top.temp_dir = copy_string(words[3]);
    current = *top;
    lead_own_processes(words[4]);
    return top.name, *top;
}

testing_no_such_test :: (name: string) {
    print("this program has no test called %\n", name);
    exit(2);
}

// Prints the result and ends the process: exit code 0 if every check passed, 1 if not.
testing_finish :: () {
    run_all_cleanups();
    report_and_exit();
}

#scope_file

mark := "@@test unmarked ";
top: Test;
current: *Test;         // the innermost subtest, or the test
failures: int;
first_failure: string;

report_and_exit :: () {
    if failures {
        print("\n%fail % %\n", mark, failures, first_failure);
        exit(1);
    }
    print("\n%pass\n", mark);
    exit(0);
}

begin_subtest :: (t: *Test, child: *Test, name: string) -> failed_before: int {
    child.name = copy_string(tprint("%/%", t.name, name));
    child.parent = t;
    current = child;
    return failures;
}

end_subtest :: (child: *Test, failed_before: int) -> bool {
    run_cleanups(child);
    current = child.parent;
    if failures > failed_before print("\nthe subtest % failed\n", child.name);
    return failures == failed_before;
}

run_cleanups :: (t: *Test) {
    // Taken off first, so that one whose own `require` fails doesn't run again.
    while t.cleanups.count {
        c := t.cleanups[t.cleanups.count-1];
        t.cleanups.count -= 1;
        c.callback(c.data);
    }
}

run_all_cleanups :: () {
    while current {
        run_cleanups(current);
        current = current.parent;
    }
}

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
        if a_info.type == .FLOAT && b_info.type == .FLOAT return read_float(a, a_info) == read_float(b, b_info);
        if a_info.type == .FLOAT return same_number(b, b_info, read_float(a, a_info));
        if b_info.type == .FLOAT return same_number(a, a_info, read_float(b, b_info));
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
        case .POINTER;   return (cast(**void) a).* == (cast(**void) b).*;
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

// Whether a whole number and a float are exactly the same. Not by making the first a float: 9007199254740993 would become 9007199254740992.
same_number :: (p: *void, info: *Type_Info, f: float64) -> bool {
    bits, negative := read_integer(p, cast(*Type_Info_Integer) info);
    LIMIT :: 9223372036854775808.0;   // 2 to the power of 63
    if negative return f >= -LIMIT && f < 0 && cast(s64) f == cast,no_check(s64) bits && cast(float64) (cast(s64) f) == f;
    if !(f >= 0) || f >= LIMIT * 2 return false;
    high := f >= LIMIT;
    rest := ifx high then f - LIMIT else f;
    whole := cast(s64) rest;
    if cast(float64) whole != rest return false;
    return bits == (cast(u64) whole) + (ifx high then cast(u64) 1 << 63 else cast(u64) 0);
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
