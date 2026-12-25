// The test procedures that this repository's tests use, for any Jai compiler: `#import "jai_libs_testing"`.
//
// It stands alone, rather than being part of libs/testkit, because testkit is built on it: testkit adds golden files, signal measurements and closeness to
// what's here, and only some tests want those, while every test wants this. One `Test` type for both needs one module that both import by the same name.
//
// It began as tests/official/libs/testing (branch ci/official-libs), which was written from scratch against how the test files call it. That one
// can be replaced by this one.
//
// Each test runs in a process of its own. `expect*` records a failure and carries on. `require*` and `skip` return from the procedure they're written
// in, so its `defer`s run; in a subtest they end the subtest only. A test that leaks memory fails, as does one that frees what isn't its own:
// see memory.jai.
//
// What it doesn't do, and Jacket's `Extensions/Testing` does: cases, properties, snapshots, and matchers other than those in numbers.jai.

#import "Basic";
#import "Math";
#import "File";
#import "Atomics";
#load "memory.jai";
#load "process.jai";
#load "numbers.jai";

// The running test or subtest.
Test :: struct {
    name: string;
    parent: *Test;         // null for a test, the test or subtest around it for a subtest
    temp_dir: string;      // of the test, not of its subtests
    skipped: bool;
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

// Checks that two values are equal: whole numbers by value whatever their types, floats by value, but never one with the other, strings by bytes, arrays and structs by what's in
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

// Checks that `got` is within `tolerance` of `want`. NaN is near nothing, and, as in Jacket's, nor is infinity.
expect_near :: (got: float64, want: float64, tolerance: float64, loc := #caller_location) -> bool {
    // A NaN is looked for by its bits, before any comparison of floats: see numbers.jai.
    near := false;
    difference := abs(got - want);      // a NaN if either is, and for two equal infinities
    if !is_nan(difference) && !is_nan(tolerance) {
        if difference <= tolerance near = true;
    }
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

// As [expect], but a failure returns from the procedure that this is written in.
require :: (condition: bool, message := "", loc := #caller_location) #expand {
    if !expect(condition, message, loc) return,invoker;
}

// As [expect_equal], but a failure returns from the procedure that this is written in.
require_equal :: (got: $T, want: $U, loc := #caller_location) #expand {
    if !expect_equal(got, want, "", loc) return,invoker;
}

// As [expect_not_null], but a failure returns from the procedure that this is written in.
require_not_null :: (pointer: *$T, loc := #caller_location) #expand {
    if !expect_not_null(pointer, loc) return,invoker;
}

// Fails the test, which carries on.
fail :: (t: *Test, message := "failed", loc := #caller_location) {
    record_failure(message, loc);
}

// Ends the test or subtest as skipped, or as failed if a check has already failed: returns from the procedure that this is written in.
skip :: (t: *Test, reason := "") #expand {
    mark_skipped(t, reason);
    return,invoker;
}

// Prints a line to the test's output, which is shown when it fails.
log :: (t: *Test, format: string, args: ..Any) {
    text := tprint(format, ..args);
    if at_compile_time() say(text);
    else print("%\n", text);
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
    t.cleanups.allocator = own_allocator;
    array_add(*t.cleanups, c);
}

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

// Whether the test is a @compile_time one, being run by the compiler now.
at_compile_time :: () -> bool { return reported != null; }

// ---- For the program that build_new.jai makes of the tests ----

// Reads the program's arguments: the test's name, a word that marks result lines as ours, the test's folder and the repository. Returns the name.
testing_begin :: () -> string {
    words := get_command_line_arguments();
    if words.count != 5 { print("usage: <program> <test> <mark> <folder> <repository>\n"); exit(2); }
    own_allocator = context.allocator;
    mark = copy_string(tprint("@@test % ", words[2]));
    top.name = copy_string(words[1]);
    top.temp_dir = copy_string(words[3]);
    repository = copy_string(words[4]);
    end_with_the_build();
    return top.name;
}

testing_no_such_test :: (name: string) {
    print("this program has no test called %\n", name);
    exit(2);
}

// Runs the test, prints its result and ends the process: exit code 0 if every check passed, 1 if not.
testing_run :: (body: (t: *Test)) {
    run_tracked(*top, body);
    print("\n%1%2\n", mark, result_text());
    if failures exit(1);
    exit(0);
}

// The same for an example of a doc comment. It may leak memory, as an example shows what it's about and not all that a program would do.
testing_example :: (body: (t: *Test)) {
    inner := context;
    push_context inner { body(*top); }
    run_cleanups(*top);
    print("\n%1%2\n", mark, result_text());
    if failures exit(1);
    exit(0);
}

// Runs a @compile_time test, in #run, and gives its result as text for [testing_replay]. It ends nothing: that would end the compiler.
testing_at_compile_time :: (name: string, body: (t: *Test)) -> string {
    own_allocator = context.allocator;
    log_lines: [..] string;
    reported = *log_lines;
    failures = 0;
    first_failure = "";
    top = .{};
    top.name = name;
    body(*top);
    run_cleanups(*top);
    reported = null;
    b: String_Builder;
    print_to_builder(*b, "%\n", result_text());
    for log_lines print_to_builder(*b, "%\n", it);
    failures = 0;
    return builder_to_string(*b);
}

// Reports what the compiler's run of a test said, and ends the process.
testing_replay :: (text: string) {
    line_end := 0;
    while line_end < text.count && text[line_end] != #char "\n" line_end += 1;
    result := text;
    result.count = line_end;
    // The failures get their mark here, as it isn't known when the compiler runs the test.
    rest := text;
    while rest.count {
        end := 0;
        while end < rest.count && rest[end] != #char "\n" end += 1;
        line := string.{end, rest.data};
        is_failure := line.count > FAILED_AT.count && string.{FAILED_AT.count, line.data} == FAILED_AT;
        print("%1%2\n", ifx is_failure then mark else "", line);
        skipped := ifx end < rest.count then end + 1 else end;
        rest.data += skipped;
        rest.count -= skipped;
    }
    print("%1%2\n", mark, ifx result.count then result else "fail 1 the compiler ran it, and gave no result");
    passed := result == "pass" || (result.count >= 5 && string.{5, result.data} == "skip ");
    if !passed exit(1);
    exit(0);
}

#scope_module

own_allocator: Allocator;   // what the program had to begin with: for what this module keeps, which is no leak of the test's
repository: string;

mark_skipped :: (t: *Test, reason: string) {
    t.skipped = true;
    if !t.parent skip_reason = copy_string(one_line(reason),, own_allocator);
    say(tprint("% skips: %", t.name, reason));
}

#scope_file

mark := "@@test unmarked ";
FAILED_AT :: "check failed at";   // after the mark, on a line for each failure: tests.jai looks there for the text of a @should_fail
top: Test;
failures: int;
first_failure: string;
skip_reason: string;
reported: *[..] string;     // what a test at compile time prints, for the program to print: null at run time

result_text :: () -> string {
    if failures    return tprint("fail % %", failures, first_failure);
    if top.skipped return tprint("skip %", skip_reason);
    return "pass";
}

say :: (text: string) {
    if reported {
        reported.allocator = own_allocator;
        array_add(reported, copy_string(one_line(text),, own_allocator));
    } else print("\n%\n", text);
}

run_tracked :: (t: *Test, body: (t: *Test)) {
    tracked := context;
    tracked.allocator = begin_tracking(own_allocator);
    push_context tracked {
        // The body may put something of its own in the context, which its cleanups then shouldn't run with.
        inner := context;
        push_context inner { body(t); }
        run_cleanups(t);
    }
    end_tracking();
}

begin_subtest :: (t: *Test, child: *Test, name: string) -> failed_before: int {
    child.name = copy_string(tprint("%/%", t.name, name),, own_allocator);
    child.parent = t;
    return failures;
}

end_subtest :: (child: *Test, failed_before: int) -> bool {
    run_cleanups(child);
    if failures > failed_before say(tprint("the subtest % failed", child.name));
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

#scope_module

record_failure :: (message: string, loc: Source_Code_Location) {
    failures += 1;
    // The file's name without its folder: nothing about the machine belongs in the report.
    file := loc.fully_pathed_filename;
    i := file.count;
    while i > 0 && file[i-1] != #char "/" && file[i-1] != #char "\\" i -= 1;
    file.data += i;
    file.count -= i;
    text := tprint("%:%: %", file, loc.line_number, one_line(message));
    if failures == 1 first_failure = copy_string(text,, own_allocator);
    say(tprint("%1%2 %3", ifx reported then "" else mark, FAILED_AT, text));
}

#scope_file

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
        if a_info.type == .FLOAT && b_info.type == .FLOAT {
            x := read_float(a, a_info);
            y := read_float(b, b_info);
            if is_nan(x) || is_nan(y) return false;
            return x == y;
        }
        // As Jacket's module has it. Made floats, 9007199254740993 and 9007199254740992.0 would be equal.
        if a_info.type == .FLOAT || b_info.type == .FLOAT return false;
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
