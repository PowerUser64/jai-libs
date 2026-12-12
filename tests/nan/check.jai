// Would any test pass if what it measures were a NaN? From the repository's root, with Jacket and the libraries' archives (`jaic build.jai -interp -- libs`):
//
//     jaic tests/nan/check.jai                  every library, tests/integration and tests/demo, and first this check on its own fixtures
//     jaic tests/nan/check.jai - dsp demo       these
//
// It asks the compiler for the type of each comparison, and names each place in the tests, or in testkit, that a test gets to, where one of floats goes wrong.
// On the official compiler, by entry 49 of docs/OFFICIAL_JAI_COMPATIBILITY.md (rounds 8 to 11):
//
//     a < b, and <=, > and >=   true with a NaN as a value or an argument, beside && and ||, and under `!`. Right as the whole condition of an if, while or ifx. So `expect(error < 0.01)`
//                               can't fail with a NaN, and `assert_that(error, less_than(0.01))` can. Right too: `x == x && x < 1`, and `x == x && abs(x - 2) < 1`.
//                               Each number needs its own: `!(x == x) || x > y` is true if only y is a NaN (round 13), and so is `x == x && x < y`.
//     a == b                    true with a NaN as a whole condition. Right as a value or an argument, and as `!(a == b)`.
//     a != b                    false with a NaN as a value or an argument, and beside && and ||, in a condition too (round 12). Right as a whole condition. Write `!(a == b)` elsewhere.
//                               **Looked for in the libraries' own code too,** and in the examples that are one file: there a NaN would be taken for the number it's compared with.
//
// On every compiler:
//
//     if error > 0.01 expect(false);     a NaN isn't greater. Also with `fail`, `require`, `check` and `return` of a constant but true, and, for `if abs(...) > limit` only, with `break`,
//                                        `= true`, `= false` and `+=`.
//     worst = max(worst, error);         loses a NaN, or everything before it. testkit's `max_or_nan` and `min_or_nan` keep it.
//
// Where no NaN can come, the line says so and why, as `// no NaN: a count`. That's accepted for the last two, and for `if a == b` and `a != b`.
//
// What it doesn't see:
//
//     - An ordered comparison in a longer condition of an `if` or `while`, except as above: tests choose their signals so.
//     - A NaN that's lost in another way, as in `if x > highest highest = x;`, in a sum that leaves it out, or in a library's own code.
//     - `if x > limit wrong += 1;` and `if x > limit break;` without `abs`, as crossings are counted and loops left so.
//     - `if !(x < 2) fail(t);`, which a NaN passes on the official compiler, and `ifx !(x > 2) then true else false`, which it passes on Jacket.
//     - What's called in another way than by its plain name: a helper in a module with a name, `Helper.check(x)`, a procedure in a struct, and a lambda in a local variable. `B.max(worst, x)` too.
//     - What a macro or an #insert of a string makes.
//     - Floats of a distinct type, and an overloaded `<`.
//     - In a library's own code, all but `!=`, and `!=` in a procedure with $T that neither the library nor its tests use, and outside procedures. The raw C modules, libs/uniform/upstream.
//     - A check made by a procedure that a macro's or a module's code outside the tests calls.
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "Hash_Table";
#import "String";

// Folders that aren't looked at: none now.
LEFT_OUT :: string.[];

// Programs that check many libraries together, without tests: what main gets to is looked at.
PROGRAMS :: string.["integration", "tests/integration/all_bindings.jai", "demo", "tests/demo/demo.jai"];

Procedure :: struct {
    name: string;
    at: string;                             // where it's declared: see place_of
    is_test: bool;
    places: [..] string;                    // of comparisons that a NaN passes, its own and those of what it uses
    uses: [..] string;                      // places of declarations
}

Blind :: struct { place: string; tests: [..] string; }

root: string;

#run,stallable {
    set_build_options_dc(.{do_output = false});
    root = tprint("%/../..", trim_right(path_strip_filename(#filepath), "/"));
    wanted := get_build_options().compile_time_command_line;
    if !wanted.count && (!fixtures_are_right() || !example_library_is_right()) exit(1);
    excused.count = 0;      // without those of the fixtures
    total, libraries := 0;
    for group: string.["bindings", "libs", "ports"] for names_in(tprint("%/%", root, group)) {
        folder := tprint("%/%/%", root, group, it);
        if !file_exists(tprint("%/jai-libs.toml", folder)) continue;
        if ifx wanted.count then !array_find(wanted, it) else array_find(LEFT_OUT, it) continue;
        libraries += 1;
        found, ok := blind_tests(files_with_tests(folder));
        if !ok { print("%: its tests don't compile\n", it); exit(1); }
        for f: found print("%: a NaN passes at %, in % (% tests)\n", it, f.place, f.tests[0], f.tests.count);
        total += found.count;
        add_files_of(folder);
    }
    if modules && !look_at_library_code() { print("the libraries' own code doesn't compile\n"); exit(1); }
    for in_library print("%: a NaN is taken for another number\n", it);
    total += in_library.count;
    programs := 0;
    for PROGRAMS {
        if it_index % 2 || (wanted.count && !array_find(wanted, it)) continue;
        programs += 1;
        file: [1] string;
        file[0] = tprint("%/%", root, PROGRAMS[it_index + 1]);
        found, ok := blind_tests(file, program = true);
        if !ok { print("%: it doesn't compile\n", it); exit(1); }
        for f: found print("%: a NaN passes at %\n", it, f.place);
        total += found.count;
    }
    if libraries + programs < ifx wanted.count then wanted.count else 30 { print("only % libraries and programs found\n", libraries + programs); exit(1); }
    print("%: % libraries and % programs, % places where a NaN would pass. % places say that none can come\n", ifx total then "FAILED" else "OK", libraries, programs, total, excused.count);
    if total exit(1);
}

// fixtures.jai says in each test's name what should be found.
fixtures_are_right :: () -> bool {
    files: [1] string;
    files[0] = tprint("%/tests/nan/fixtures.jai", root);
    found, ok := blind_tests(files);
    if !ok { print("FAILED: the fixtures don't compile\n"); return false; }
    text := read_entire_file(files[0]);
    wrong, expected := 0;
    for line: split(text, "\n") {
        blind := begins_with(line, "blind_");
        if !blind && !begins_with(line, "sees_") continue;
        name := split(line, " ")[0];
        expected += 1;
        is_found := false;
        for found if array_find(it.tests, name) is_found = true;
        if is_found != blind { wrong += 1; print("fixture %: %\n", name, ifx blind then "not found" else "found, and a NaN fails it"); }
    }
    print("%: % fixtures, % wrong\n", ifx wrong then "FAILED" else "ok", expected, wrong);
    return wrong == 0 && expected >= 10;
}

// example_library/module.jai says on each line whether it should be found.
example_library_is_right :: () -> bool {
    file := tprint("%/tests/nan/example_library/module.jai", root);
    array_add(*modules, file);
    if !look_at_library_code() { print("FAILED: the example library doesn't compile\n"); return false; }
    wrong, expected := 0;
    for line: split(read_entire_file(file), "\n") {
        should := ends_with(trim_right(line, "\r"), "// FOUND");
        expected += cast(int) should;
        is_found := array_find(in_library, tprint("tests/nan/example_library/module.jai:%", it_index + 1));
        if is_found != should { wrong += 1; print("example library, line %: %\n", it_index + 1, ifx should then "not found" else "found, and it's right"); }
    }
    print("%: % lines of the example library, % wrong\n", ifx wrong then "FAILED" else "ok", expected, wrong);
    modules.count = 0;
    in_library.count = 0;
    return wrong == 0 && expected >= 8;
}

names_in :: (folder: string) -> [..] string {
    names: [..] string;
    visit_files(folder, false, *names, (info: *File_Visit_Info, names: *[..] string) {
        if info.is_directory array_add(names, copy_string(info.short_name));
    }, visit_files = false, visit_directories = true);
    return names;
}

has_main :: (text: string) -> bool { return contains(text, "\nmain ::") || begins_with(text, "main ::"); }

files_with_tests :: (folder: string) -> [..] string {
    files: [..] string;
    for file_list(tprint("%/tests", folder)) {
        if !ends_with(it, ".jai") continue;
        text := read_entire_file(it);
        if !has_main(text) array_add(*files, it);
    }
    return files;
}

blind_tests :: (files: [] string, program := false) -> [..] Blind, ok: bool {
    found: [..] Blind;
    if !files.count return found, true;
    w := compiler_create_workspace("nan");
    o := get_build_options(w);
    o.output_type = .NO_OUTPUT;
    o.dead_code_elimination = .MODULES_ONLY;
    o.compile_time_command_line = .[];
    paths: [..] string;
    for string.["bindings", "libs", "ports"] array_add(*paths, tprint("%/%", root, it));
    array_add(*paths, ..o.import_path);
    o.import_path = paths;
    set_build_options(o, w);
    compiler_begin_intercept(w);
    for files add_build_file(it, w);
    procedures: [..] Procedure;
    good := false;
    while true {
        message := compiler_wait_for_message();
        if message.workspace != w continue;
        if message.kind == .COMPLETE { good = (cast(*Message_Complete) message).error_code == .NONE; break; }
        if message.kind != .TYPECHECKED continue;
        for (cast(*Message_Typechecked) message).procedure_bodies {
            header := it.expression.header;
            if !program && in_library_code(header) look_for_not_equal(it.subexpressions);
            if !in_tests(header) continue;
            p := array_add(*procedures);
            p.name = copy_string(header.name);
            p.at = place_of(header, header.name);
            p.is_test = program && header.name == "main";
            for header.notes if it.text == "test" p.is_test = true;
            look(p, it.subexpressions);
        }
    }
    compiler_end_intercept(w);
    if !good return found, false;

    // What a procedure uses, it's as blind as.
    changed := true;
    while changed {
        changed = false;
        for * p: procedures for q: procedures if q.places.count && !q.is_test && array_find(p.uses, q.at)
            for q.places if !array_find(p.places, it) { array_add(*p.places, it); changed = true; }
    }
    for p: procedures if p.is_test for place: p.places {
        f: *Blind;
        for * found if it.place == place f = it;
        if !f { f = array_add(*found); f.place = place; }
        array_add_if_unique(*f.tests, p.name);
    }
    return found, true;
}

in_library: [..] string;        // places of != in the library's own code

modules, examples: [..] string;     // files of the libraries asked for

// They don't compile for another system, and nothing imports them there.
FOR_MACOS :: string.["libs/audio-plugin/au/module.jai"];

add_files_of :: (folder: string) {
    modules_of(folder, *modules);
    for file_list(tprint("%/examples", folder)) if ends_with(it, ".jai") && has_main(read_entire_file(it)) array_add(*examples, copy_string(it));
}

modules_of :: (folder: string, modules: *[..] string) {
    if file_exists(tprint("%/module.jai", folder)) array_add(modules, copy_string(tprint("%/module.jai", folder)));
    for names_in(folder) if !array_find(string.["c", "tests", "examples", "tools", "vendor", "upstream", "benches", "target", "lib", "data", ".build"], it) modules_of(tprint("%/%", folder, it), modules);
}

// All the modules, for each system, and the examples for this one, whether something uses a procedure or not. What has a $T is seen where it's used, as in the tests. It's one program for each
// system, which imports each file under a name of its own: the compiler keeps the memory of every workspace, and one for each library took over 34 GB.
look_at_library_code :: () -> bool {
    for system: Operating_System_Tag.[.LINUX, .WINDOWS, .MACOS] {
        b: String_Builder;
        for modules if system == .MACOS || !array_find(FOR_MACOS, below_root(it)) print_to_builder(*b, "Module_% :: #import,file \"%\";\n", it_index, it);
        if system == OS for examples print_to_builder(*b, "Example_% :: #import,file \"%\";\n", it_index, it);
        append(*b, "main :: () {}\n");
        w := compiler_create_workspace("nan library");
        o := get_build_options(w);
        o.output_type = .NO_OUTPUT;
        o.dead_code_elimination = .NONE;
        o.compile_time_command_line = .[];
        o.os_target = system;
        paths: [..] string;
        for string.["bindings", "libs", "ports"] array_add(*paths, tprint("%/%", root, it));
        array_add(*paths, ..o.import_path);
        o.import_path = paths;
        set_build_options(o, w);
        compiler_begin_intercept(w);
        add_build_string(builder_to_string(*b), w);
        good := false;
        while true {
            message := compiler_wait_for_message();
            if message.workspace != w continue;
            if message.kind == .COMPLETE { good = (cast(*Message_Complete) message).error_code == .NONE; break; }
            if message.kind == .TYPECHECKED for (cast(*Message_Typechecked) message).procedure_bodies
                if in_library_code(it.expression.header) look_for_not_equal(it.subexpressions);
        }
        compiler_end_intercept(w);
        if !good { print("for %:\n", system); return false; }
    }
    return true;
}

in_library_code :: (n: *Code_Node) -> bool {
    if !n.enclosing_load return false;
    path := below_root(n.enclosing_load.fully_pathed_filename);
    if path == "tests/nan/example_library/module.jai" return true;
    if !begins_with(path, "bindings/") && !begins_with(path, "libs/") && !begins_with(path, "ports/") return false;
    for LEFT_OUT if contains(path, tprint("/%/", it)) return false;
    for string.["/c/", "/tests/", "/upstream/"] if contains(path, it) return false;
    return true;
}

// "libs/dsp/module.jai", or "" for a file that isn't in this repository.
below_root :: (file: string) -> string {
    path := with_slashes(get_absolute_path(file));
    start := tprint("%/", with_slashes(get_absolute_path(root)));
    if !begins_with(path, start) return "";
    return advance(path, start.count);
}

look_for_not_equal :: (nodes: [] *Code_Node) {
    whole: [..] *Code_Node;
    for nodes {
        if it.kind == .IF    array_add(*whole, (cast(*Code_If) it).condition);
        if it.kind == .WHILE array_add(*whole, (cast(*Code_While) it).condition);
    }
    for nodes if it.kind == .BINARY_OPERATOR {
        b := cast(*Code_Binary_Operator) it;
        if operator_to_string(b.operator_type) != "!=" || !(is_float(b.left) || is_float(b.right)) || array_find(whole, it) continue;
        if !can_be_nan(b.left, .[]) && !can_be_nan(b.right, .[]) continue;
        if is_excused(it) continue;
        array_add_if_unique(*in_library, copy_string(tprint("%:%", below_root(it.enclosing_load.fully_pathed_filename), it.l0)));
    }
}

in_tests :: (n: *Code_Node) -> bool {
    if !n.enclosing_load return false;
    path := with_slashes(n.enclosing_load.fully_pathed_filename);
    return contains(path, "/tests/") || contains(path, "/libs/testkit/");
}

with_slashes :: (path: string) -> string {
    r := copy_string(path);
    for * cast([] u8) r if it.* == #char "\\" it.* = #char "/";
    return r;
}

// A procedure and a name that refers to it have this in common. By name only, a local variable would do for a procedure elsewhere.
place_of :: (n: *Code_Node, name: string) -> string {
    if !n.enclosing_load return "";
    return copy_string(tprint("%:%:%", with_slashes(n.enclosing_load.fully_pathed_filename), n.l0, name));
}

excused: [..] string;       // places whose line says "no NaN:"

// Whether the line that the comparison is on says that no NaN can come there.
is_excused :: (n: *Code_Node) -> bool {
    path := n.enclosing_load.fully_pathed_filename;
    known, text := table_find(*sources, path);
    if !known { text = read_entire_file(path); table_add(*sources, copy_string(path), text); }
    line: s32 = 1;
    start := 0;
    for i: 0..text.count-1 {
        if line == n.l0 { start = i; break; }
        if text[i] == #char "\n" line += 1;
    }
    end := start;
    while end < text.count && text[end] != #char "\n" end += 1;
    the_line := string.{end - start, text.data + start};
    at := find_index_from_left(the_line, "// no NaN: ");
    if at < 0 || at + "// no NaN: ".count >= the_line.count return false;
    array_add_if_unique(*excused, copy_string(tprint("%:%", path, n.l0)));
    return true;
}

sources: Table(string, string);

look :: (p: *Procedure, nodes: [] *Code_Node) {
    fine, whole: [..] *Code_Node;
    for nodes {
        condition: *Code_Node;
        if it.kind == .IF    condition = (cast(*Code_If) it).condition;
        if it.kind == .WHILE condition = (cast(*Code_While) it).condition;
        if condition { add_parts(*fine, condition); array_add(*whole, condition); }
        if it.kind == .IF look_at_failure(p, cast(*Code_If) it);
        if it.kind == .BINARY_OPERATOR add_guarded(*fine, cast(*Code_Binary_Operator) it);
        if it.kind == .IDENT {
            d := (cast(*Code_Ident) it).resolved_declaration;
            if d && in_tests(d) array_add(*p.uses, place_of(d, d.name));
        }
    }
    for nodes if it.kind == .BINARY_OPERATOR {
        b := cast(*Code_Binary_Operator) it;
        op := operator_to_string(b.operator_type);
        if is_ordered_float(it) && !array_find(fine, it) add_place(p, it);
        if op == "=" && keeps_the_larger(b) && !is_excused(it) add_place(p, it);
        if (op == "==" || op == "!=") && (is_float(b.left) || is_float(b.right)) && (can_be_nan(b.left, .[]) || can_be_nan(b.right, .[])) {
            is_whole := array_find(whole, it);
            if op == "==" &&  is_whole && !is_excused(it) add_place(p, it);
            if op == "!=" && !is_whole && !is_excused(it) add_place(p, it);
        }
    }
}

add_place :: (p: *Procedure, n: *Code_Node) {
    path := with_slashes(n.enclosing_load.fully_pathed_filename);
    array_add_if_unique(*p.places, copy_string(tprint("%:%", path_filename(path), n.l0)));
}

// `worst = max(worst, x)`, or with min, of floats.
keeps_the_larger :: (b: *Code_Binary_Operator) -> bool {
    if !b.right || b.right.kind != .PROCEDURE_CALL || !(is_float(b.left) || is_float(b.right)) return false;
    call := cast(*Code_Procedure_Call) b.right;
    name := name_of(call.procedure_expression);
    if name != "max" && name != "min" return false;
    for call.arguments_unsorted if can_be_nan(it.expression, .[]) return true;
    return false;
}

// `if x > limit expect(false)`.
look_at_failure :: (p: *Procedure, i: *Code_If) {
    if i.if_flags & (.IS_IFX | .IS_SWITCH_STATEMENT | .IS_STATIC) return;
    fails, counts := body_fails(i.then_block);
    if !fails && !counts return;
    guarded: [..] string;
    missed: [..] *Code_Node;
    add_missed(*missed, *guarded, i.condition, only_of_abs = !fails);
    for missed if !is_excused(it) add_place(p, it);
}

// The ordered comparisons whose being false is what lets the test go on. In `!(x == x) || x > 1` and `is_nan(x) || x > 1` a NaN has been found before.
add_missed :: (missed: *[..] *Code_Node, guarded: *[..] string, n: *Code_Node, only_of_abs: bool) {
    if !n return;
    if is_ordered_float(n) {
        b := cast(*Code_Binary_Operator) n;
        if !can_be_nan(b.left, guarded.*) && !can_be_nan(b.right, guarded.*) return;
        if only_of_abs {
            op := operator_to_string(b.operator_type);
            larger := ifx op == ">" || op == ">=" then b.left else b.right;
            if !is_call_of_abs(larger) return;
        }
        array_add(missed, n);
        return;
    }
    if n.kind == .BINARY_OPERATOR {
        b := cast(*Code_Binary_Operator) n;
        op := operator_to_string(b.operator_type);
        if op != "&&" && op != "||" return;
        add_missed(missed, guarded, b.left, only_of_abs);
        if op == "||" add_found_nans(guarded, b.left);
        add_missed(missed, guarded, b.right, only_of_abs);
    }
}

add_found_nans :: (guarded: *[..] string, n: *Code_Node) {
    if !n return;
    if n.kind == .UNARY_OPERATOR && operator_to_string((cast(*Code_Unary_Operator) n).operator_type) == "!" add_guards(guarded, (cast(*Code_Unary_Operator) n).subexpression);
    if n.kind == .PROCEDURE_CALL {
        call := cast(*Code_Procedure_Call) n;
        if name_of(call.procedure_expression) == "is_nan" && call.arguments_unsorted.count == 1 {
            name := name_of(call.arguments_unsorted[0].expression);
            if name array_add(guarded, name);
        }
    }
    if n.kind == .BINARY_OPERATOR && operator_to_string((cast(*Code_Binary_Operator) n).operator_type) == "||" {
        add_found_nans(guarded, (cast(*Code_Binary_Operator) n).left);
        add_found_nans(guarded, (cast(*Code_Binary_Operator) n).right);
    }
}

is_call_of_abs :: (n: *Code_Node) -> bool {
    return n && n.kind == .PROCEDURE_CALL && name_of((cast(*Code_Procedure_Call) n).procedure_expression) == "abs";
}

// Whether it says that the test fails, or only writes down something that may mean so.
body_fails :: (s: *Code_Node) -> fails: bool, counts: bool {
    if !s return false, false;
    fails, counts := false;
    if s.kind == .BLOCK for (cast(*Code_Block) s).statements {
        f, c := body_fails(it);
        fails |= f;
        counts |= c;
    }
    if s.kind == .PROCEDURE_CALL {
        call := cast(*Code_Procedure_Call) s;
        name := name_of(call.procedure_expression);
        if name == "fail" fails = true;
        if (name == "expect" || name == "require" || name == "check") && call.arguments_unsorted.count fails = is_false(call.arguments_unsorted[0].expression);
    }
    if s.kind == .RETURN for (cast(*Code_Return) s).arguments_unsorted if is_constant_but_true(it.expression) fails = true;
    if s.kind == .LOOP_CONTROL && (cast(*Code_Loop_Control) s).control_type == .BREAK counts = true;
    if s.kind == .BINARY_OPERATOR {
        b := cast(*Code_Binary_Operator) s;
        op := operator_to_string(b.operator_type);
        counts = op == "+=" || (op == "=" && b.right && b.right.type && b.right.type.type == .BOOL);
    }
    return fails, counts;
}

// `return 0` and `return false`. `if x < limit return true` is how a right check goes.
is_constant_but_true :: (n: *Code_Node) -> bool {
    if !n || n.kind != .LITERAL return false;
    return (cast(*Code_Literal) n).value_type != .BOOLEAN || is_false(n);
}

is_false :: (n: *Code_Node) -> bool {
    if !n || n.kind != .LITERAL return false;
    l := cast(*Code_Literal) n;
    return l.value_type == .BOOLEAN && l._u64 == 0;
}

is_ordered_float :: (n: *Code_Node) -> bool {
    if n.kind != .BINARY_OPERATOR return false;
    b := cast(*Code_Binary_Operator) n;
    op := operator_to_string(b.operator_type);
    return (op == "<" || op == ">" || op == "<=" || op == ">=") && (is_float(b.left) || is_float(b.right));
}

is_float :: (n: *Code_Node) -> bool { return n && n.type && n.type.type == .FLOAT; }

// The condition itself, and the sides of each && and || in it. `ifx` is an IF node too.
add_parts :: (parts: *[..] *Code_Node, n: *Code_Node) {
    if !n return;
    array_add(parts, n);
    if n.kind == .UNARY_OPERATOR  add_parts(parts, (cast(*Code_Unary_Operator) n).subexpression);
    if n.kind == .BINARY_OPERATOR { b := cast(*Code_Binary_Operator) n; add_parts(parts, b.left); add_parts(parts, b.right); }
}

// In `x == x && x < 1`, with a name for x, a NaN doesn't get to the second part. It may still get there as another operand, as y does in `x == x && x < y`.
add_guarded :: (parts: *[..] *Code_Node, n: *Code_Binary_Operator) {
    if operator_to_string(n.operator_type) != "&&" return;
    guarded: [..] string;
    add_guards(*guarded, n.left);
    if !guarded.count return;
    terms: [..] *Code_Node;
    add_parts(*terms, n.right);
    for terms if is_ordered_float(it) {
        b := cast(*Code_Binary_Operator) it;
        if !can_be_nan(b.left, guarded) && !can_be_nan(b.right, guarded) array_add(parts, it);
    }
}

// Whether a number can be a NaN where each of `guarded` isn't one. Where it isn't known, yes. Of two numbers that aren't constants, neither a NaN, the difference can be one: infinity less infinity.
can_be_nan :: (n: *Code_Node, guarded: [] string) -> bool {
    if !n || !n.type return true;
    if n.type.type == .INTEGER return false;
    if is_constant_number(n) return false;
    if n.kind == .IDENT {
        d := (cast(*Code_Ident) n).resolved_declaration;
        if d && d.type && d.type.type == .INTEGER return false;     // the name itself has the type that it's turned into
        return !array_find(guarded, name_of(n));
    }
    if n.kind == .CAST return can_be_nan((cast(*Code_Cast) n).expression, guarded);
    if n.kind == .UNARY_OPERATOR return can_be_nan((cast(*Code_Unary_Operator) n).subexpression, guarded);
    if n.kind == .BINARY_OPERATOR {
        b := cast(*Code_Binary_Operator) n;
        op := operator_to_string(b.operator_type);
        if op != "+" && op != "-" return true;
        if !is_constant_number(b.left) && !is_constant_number(b.right) return true;
        return can_be_nan(b.left, guarded) || can_be_nan(b.right, guarded);
    }
    if n.kind == .PROCEDURE_CALL {
        call := cast(*Code_Procedure_Call) n;
        if name_of(call.procedure_expression) != "abs" || call.arguments_unsorted.count != 1 return true;
        return can_be_nan(call.arguments_unsorted[0].expression, guarded);
    }
    return true;
}

// A finite number, written out. Of a constant's name the compiler doesn't tell the value here, and it could be a NaN.
is_constant_number :: (n: *Code_Node) -> bool {
    if !n return false;
    if n.kind == .LITERAL {
        l := cast(*Code_Literal) n;
        if l.value_type != .NUMBER return false;
        if !is_float(n) return true;
        return l._float64 - l._float64 == 0;        // not of a NaN or an infinity
    }
    if n.kind == .UNARY_OPERATOR return is_constant_number((cast(*Code_Unary_Operator) n).subexpression);
    return false;
}

add_guards :: (names: *[..] string, n: *Code_Node) {
    if !n || n.kind != .BINARY_OPERATOR return;
    b := cast(*Code_Binary_Operator) n;
    op := operator_to_string(b.operator_type);
    if op == "&&" { add_guards(names, b.left); add_guards(names, b.right); }
    if op == "==" && name_of(b.left).count && name_of(b.left) == name_of(b.right) array_add(names, name_of(b.left));
}

name_of :: (n: *Code_Node) -> string {
    if n && n.kind == .IDENT return (cast(*Code_Ident) n).name;
    return "";
}
