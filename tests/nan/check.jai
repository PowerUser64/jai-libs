// Would any test pass on the official compiler if what it measures were a NaN? There an ordered comparison with a NaN is true as a value or an argument, inside && and ||
// and before `!` makes it false: entry 49 of docs/OFFICIAL_JAI_COMPATIBILITY.md. So `expect(error < 0.01)` can't fail with a NaN, and `assert_that(error, less_than(0.01))`
// can. From the repository's root, with Jacket and the libraries' archives (`jaic build.jai -interp -- libs`):
//
//     jaic tests/nan/check.jai                  every library, and first this check on its own fixtures
//     jaic tests/nan/check.jai - dsp soxr       these
//
// It asks the compiler for the type of each comparison, and names each place in the tests, or in testkit, where one of floats is true with a NaN
// and a test gets there. The whole condition of an `if`, `while` or `ifx` is right there. So is `x == x && x < 1`, and `x == x && abs(x - 2) < 1`. What's part of a longer condition of an `if` or `while` isn't
// taken for a check, as tests choose their signals so. It doesn't see a NaN that's lost before a check, as `max` may lose one.
//
// Not shown on the official compiler: that `==` is right with a NaN as the whole condition of an `if`, or as part of one. Round 8 showed `x == x` and `!(x == x)` as values only. So the
// guards in `if x == x && x < 1` and `if !(x == x) return` are taken for right here without proof, and `if a == b` isn't looked at. Round 10's failure suggests that it's true with a NaN.
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "String";

// Not looked at, and why: libs/shell is paused. audio-plugin's tests are changed on ci/plugin-nan-tests: take it out of here when that's merged.
LEFT_OUT :: string.["shell", "audio-plugin"];

Procedure :: struct {
    name: string;
    is_test: bool;
    places: [..] string;                    // of comparisons that a NaN passes, its own and those of what it uses
    uses: [..] *Code_Declaration;
}

Blind :: struct { place: string; tests: [..] string; }

root: string;

#run,stallable {
    set_build_options_dc(.{do_output = false});
    root = tprint("%/../..", trim_right(path_strip_filename(#filepath), "/"));
    wanted := get_build_options().compile_time_command_line;
    if !wanted.count && !fixtures_are_right() exit(1);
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
    }
    if libraries < ifx wanted.count then wanted.count else 30 { print("only % libraries found\n", libraries); exit(1); }
    print("%: % libraries, % places where a NaN would pass on the official compiler\n", ifx total then "FAILED" else "OK", libraries, total);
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

names_in :: (folder: string) -> [..] string {
    names: [..] string;
    visit_files(folder, false, *names, (info: *File_Visit_Info, names: *[..] string) {
        if info.is_directory array_add(names, copy_string(info.short_name));
    }, visit_files = false, visit_directories = true);
    return names;
}

files_with_tests :: (folder: string) -> [..] string {
    files: [..] string;
    for file_list(tprint("%/tests", folder)) {
        if !ends_with(it, ".jai") continue;
        text := read_entire_file(it);
        if !contains(text, "\nmain ::") && !begins_with(text, "main ::") array_add(*files, it);
    }
    return files;
}

blind_tests :: (files: [] string) -> [..] Blind, ok: bool {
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
            if !in_tests(header) continue;
            p := array_add(*procedures);
            p.name = copy_string(header.name);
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
        for * p: procedures for q: procedures if q.places.count && !q.is_test && uses(p, q.name)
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

uses :: (p: *Procedure, name: string) -> bool {
    for p.uses if it.name == name return true;
    return false;
}

look :: (p: *Procedure, nodes: [] *Code_Node) {
    fine: [..] *Code_Node;
    for nodes {
        if it.kind == .IF    add_parts(*fine, (cast(*Code_If) it).condition);
        if it.kind == .WHILE add_parts(*fine, (cast(*Code_While) it).condition);
        if it.kind == .BINARY_OPERATOR add_guarded(*fine, cast(*Code_Binary_Operator) it);
        if it.kind == .IDENT {
            d := (cast(*Code_Ident) it).resolved_declaration;
            if d && in_tests(d) array_add(*p.uses, d);
        }
    }
    for nodes if is_ordered_float(it) && !array_find(fine, it) {
        path := with_slashes(it.enclosing_load.fully_pathed_filename);
        array_add_if_unique(*p.places, copy_string(tprint("%:%", path_filename(path), it.l0)));
    }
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
