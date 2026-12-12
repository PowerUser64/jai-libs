// The filter walker. It turns the syntax tree of a `#code it.age > min` into constant SQL and a list of parameters, and
// checks its types as it goes, so that a mistake is reported on the line where it was written. It knows the type of
// each column; the type of each parameter is checked by a #run placed after the parameter's local in the generated
// code, using the same rules.
//
// Some lines here, in `mentions_it` and the walker's small helpers, are the same as in Jacket's
// stdlib/Extensions/Postgres/orm.jai, whether copied or arrived at alike. That file is available under the MIT License,
// Copyright (c) 2026 Matthew Polak (stdlib/LICENSE.md, stdlib/LICENSE-MIT).

#scope_module

// What an operand is.
Operand_Kind :: enum u8 {
    BAD;
    VALUE;         // Has `class`, and a `column` if it is a plain column.
    PARAMETER;     // A value from the caller's scope; its type is checked later.
    NULL;          // The `null` literal.
    ENUM_LITERAL;  // `.NAME`: its value depends on the other side.
    ANY;           // sql(...): trust the writer.
}

Operand :: struct {
    kind: Operand_Kind;
    class: Value_Class;
    column: *Model_Column;
    parameter: int = -1;
    text: string;
    node: *Code_Node;
    integer_literal: bool;
    huge_literal: bool;        // An integer of 2^63 or more, which SQLite has no integer for.
    bits: bool;                // An integer that stands for its bits, such as `it.n & mask`, so that 2^64-1 and -1 are the same.
    unsigned_bits: bool;       // Such an integer that comes from a u64 column, so one below zero in SQLite is 2^63 or more.
    never_negative: bool;      // An integer that is never below zero, such as `it.n & 7`, so as a number and as bits it's the same.
    was_unsigned: bool;        // It comes from a u64 column by a mask, so what `~`, `<<` or `|` makes of it are a u64's bits again.
    any_json: string;          // It comes from an Orm_Json, so whatever its class says, it may be anything. Its JSON, where `text` is its value.
    derived: bool;             // Not `column` itself but made from it, as in `coalesce(it.state, x)`: an enum stored in the same way.
    json: *Model_Column;       // For a value inside a @json column: what it is.
    single: Single;            // For a float32: what SQLite has of it.
    is_number: bool;           // A number written here, or the minus of one, and which.
    number: float64;
}

// SQLite has no float32, so one is stored as a float64, and not as the same one everywhere: 0.1 is 0.10000000149011612 in a column, which
// is the float32 exactly. In JSON it's 0.1, the shortest decimal that is nearer to it than to any other float32.
Single :: enum u8 {
    NO;
    EXACT;
    JSON;
}

Parameter_Binding :: enum u8 {
    VALUE;
    LIST;
    ENUM_TEXT;
    JSON;       // A whole @json column's value, for an assignment.
    VECTOR;     // Written to a vector table, not bound here.
}

// What an integer parameter is for, which says what becomes of a u64 of 2^63 or more. SQLite's integers end below that.
Integer_Use :: enum u8 {
    COMPARED;    // Compared as the number it is: no integer in a column equals it, and all are below it.
    BITS;        // Bound as its bits: for a @u64_bits column, for `&` and `|`, and for raw SQL.
    COUNTED;     // Part of a sum and the like, so it has to fit an s64.
    ASSIGNED;    // Written to a column, so it has to fit the member's type.
}

// What a parameter must be, for the check that runs when its type is known.
Filter_Parameter :: struct {
    text: string;           // Jai text, evaluated in the caller's scope.
    node: *Code_Node;
    names: [..] string;     // Names it uses, checked with #exists so a typo lands on the user's line.
    binding: Parameter_Binding;
    expected: Value_Class;
    use: Integer_Use;
    unsigned: bool;         // Compared with a u64's bits, or written to them, so one below zero isn't any of them, though it has bits.
    must_fit: bool;         // For that: it may be stored or given back, so one below zero is an error.
    numeric: bool;          // Any number will do, for arithmetic. For text: any bytes, for a length.
    column: *Model_Column;
    nullable_allowed: bool;
    context_text: string;
    json_type: *Type_Info;  // Compared with a value of this type inside JSON.
    single: Single;         // Compared with a float32, or written to one.
    stays_single: bool;     // It may be the result, as in `coalesce(it.ratio, x)`, so it has to be a float32 too.
    vector: *Vector_Member;    // For VECTOR: the member it's assigned to.
}

Filter_Walk :: struct {
    info: *Type_Info_Struct;
    columns: [] Model_Column;
    parameters: [..] Filter_Parameter;
    problem: string;
    problem_node: *Code_Node;
    allow_excluded: bool;
    assigning: bool;           // In what an update stores.
    table_prefix: string;      // Put before each column, as `"docs".`.
    vector_alias: string;      // Put before a @vector_filter column instead, to read the vector table's copy: `v.`.
    allow_vector_sets: bool;   // Whether an assignment may set a @vector member, as update_where's may.
    vector_sets: [..] int;     // The parameters such assignments use, of binding VECTOR.
}

fail :: (w: *Filter_Walk, node: *Code_Node, message: string) -> Operand {
    if !w.problem {
        w.problem = message;
        w.problem_node = node;
    }
    return .{kind = .BAD, node = node};
}

code_root :: (code: Code) -> *Code_Node {
    root := compiler_get_nodes(code);
    while root && root.kind == .DIRECTIVE_CODE root = (cast(*Code_Directive_Code) root).expression;
    return root;
}

expression_text :: (node: *Code_Node) -> string {
    b: String_Builder;
    Print.print_expression(*b, node);
    return builder_to_string(*b);
}

// A tidier form of the same, for messages: the printer parenthesizes everything. The parentheses of a call stay.
display_text :: (node: *Code_Node) -> string {
    text := expression_text(node);
    b: String_Builder;
    keep: [..] bool;
    for i: 0..text.count - 1 {
        c := text[i];
        if c == #char "(" {
            is_call := i > 0 && is_word_character(text[i - 1]);
            array_add(*keep, is_call);
            if is_call append(*b, c);
        } else if c == #char ")" {
            if keep.count {
                if keep[keep.count - 1] append(*b, c);
                keep.count -= 1;
            }
        } else {
            append(*b, c);
        }
    }
    return builder_to_string(*b);
}

is_it :: (node: *Code_Node) -> bool {
    return node && node.kind == .IDENT && (cast(*Code_Ident) node).name == "it";
}

mentions_it :: (node: *Code_Node) -> bool {
    if !node return false;
    if node.kind == {
        case .IDENT;
            return is_it(node);
        case .LITERAL;
            literal := cast(*Code_Literal) node;
            if literal.value_type == .ARRAY && literal.array_literal_info {
                for literal.array_literal_info.array_members if mentions_it(it) return true;
            }
            if literal.value_type == .STRUCT && literal.struct_literal_info {
                for literal.struct_literal_info.arguments if mentions_it(it) return true;
            }
            return false;
        case .BINARY_OPERATOR;
            b := cast(*Code_Binary_Operator) node;
            // Only the left of a `.` can be `it`: `x.it` is a member called it.
            if b.operator_type == #char "." return mentions_it(b.left);
            return mentions_it(b.left) || mentions_it(b.right);
        case .UNARY_OPERATOR;
            return mentions_it((cast(*Code_Unary_Operator) node).subexpression);
        case .PROCEDURE_CALL;
            call := cast(*Code_Procedure_Call) node;
            for call.arguments_unsorted if mentions_it(it.expression) return true;
            return false;
        case .CAST;
            return mentions_it((cast(*Code_Cast) node).expression);
    }
    // Anything else, look at the words.
    return text_mentions_it(expression_text(node));
}

text_mentions_it :: (text: string) -> bool {
    for i: 0..text.count - 2 {
        if text[i] == #char "i" && text[i + 1] == #char "t" {
            before := i == 0 || !is_word_character(text[i - 1]);
            after := i + 2 >= text.count || !is_word_character(text[i + 2]);
            if before && after return true;
        }
    }
    return false;
}

is_word_character :: (c: u8) -> bool {
    return (c >= #char "a" && c <= #char "z") || (c >= #char "A" && c <= #char "Z") || (c >= #char "0" && c <= #char "9") || c == #char "_" || c == #char ".";
}

// "age" from it.age, "a.b" from it.a.b, or "" if it isn't such a path.
it_path :: (node: *Code_Node) -> string {
    if node.kind != .BINARY_OPERATOR return "";
    b := cast(*Code_Binary_Operator) node;
    if b.operator_type != #char "." || !b.right || b.right.kind != .IDENT return "";
    name := (cast(*Code_Ident) b.right).name;
    if is_it(b.left) return name;
    if !b.left return "";
    left := it_path(b.left);
    if !left return "";
    return tprint("%.%", left, name);
}

find_column :: (w: *Filter_Walk, path: string) -> *Model_Column {
    for * w.columns if it.member == path || it.short == path return it;
    return null;
}

walk :: (w: *Filter_Walk, node: *Code_Node) -> Operand {
    if w.problem return .{kind = .BAD, node = node};
    if !node return fail(w, node, "an empty expression");

    call_name := sql_call_name(node);
    if !call_name && !mentions_it(node) {
        return walk_constant(w, node);
    }
    if node.kind == {
        case .BINARY_OPERATOR;
            b := cast(*Code_Binary_Operator) node;
            if b.operator_type == #char "." || b.operator_type == .ARRAY_SUBSCRIPT return walk_column(w, node);
            return walk_binary(w, b);
        case .UNARY_OPERATOR;
            return walk_unary(w, cast(*Code_Unary_Operator) node);
        case .PROCEDURE_CALL;
            return walk_call(w, cast(*Code_Procedure_Call) node);
        case .IDENT;
            return fail(w, node, "`it` alone is the whole row. Name a column: it.age");
    }
    return fail(w, node, tprint("`%` has no SQL form", display_text(node)));
}

walk_column :: (w: *Filter_Walk, node: *Code_Node) -> Operand {
    path := it_path(node);
    if !path {
        inside, is_inside := walk_into_json(w, node);
        if is_inside return inside;
        return fail(w, node, tprint("`%` has no SQL form", display_text(node)));
    }

    column := find_column(w, path);
    if column return column_operand(w, column, node);

    // A nullable or Orm_Id member can be reached through its own field.
    for suffix: string.[".value"] {
        if ends_with(path, suffix) {
            inner := find_column(w, slice(path, 0, path.count - suffix.count));
            if inner && (inner.nullable || inner.class == .ID) {
                out := column_operand(w, inner, node);
                if inner.class == .ID out.class = ifx inner.sql_type == "TEXT" then Value_Class.TEXT else .INT;
                return out;
            }
        }
    }

    inside, is_inside := walk_into_json(w, node);
    if is_inside return inside;

    if find_vector_member(w.info, path) {
        return fail(w, node, tprint("%.% is a @vector member, kept in a vec1 table of its own, so a filter can't compare it. Search it with nearest_models", w.info.name, path));
    }
    member := find_struct_member(w.info, path);
    if member && note_present(member.notes, "ignore") {
        return fail(w, node, tprint("%.% is @ignore, so it is not stored and a filter cannot use it", w.info.name, path));
    }
    message := tprint("% has no column `%`", w.info.name, path);
    similar := closest_column(w, path);
    if similar message = tprint("%. Did you mean `%`?", message, similar);
    return fail(w, node, message);
}

column_operand :: (w: *Filter_Walk, column: *Model_Column, node: *Code_Node) -> Operand {
    out: Operand;
    out.kind = .VALUE;
    out.class = column.class;
    out.column = column;
    out.text = column_text(w, column);
    out.node = node;
    if column.class == .FLOAT && is_float32(column.value_type) out.single = .EXACT;
    if column.class == .INT && is_u64(column.value_type) out.unsigned_bits = true;
    return out;
}

// A column as SQL, with the walk's prefix.
column_text :: (w: *Filter_Walk, column: *Model_Column) -> string {
    if w.vector_alias && note_present(column.notes, "vector_filter") return tprint("%1%2", w.vector_alias, sql_name(column.name));
    return tprint("%1%2", w.table_prefix, sql_name(column.name));
}

// `it.prefs.font_size`, `it.limits["cpu"]` or `it.sizes[0]` on a @json member. The type of what is there comes from the member's, and its
// keys from the notes there. False if the column isn't such a member.
walk_into_json :: (w: *Filter_Walk, node: *Code_Node) -> Operand, is_inside: bool {
    steps: [..] Json.Json_Path_Step;
    bad_index := steps_from_it(*steps, node);
    column: *Model_Column;
    used := 0;
    for * w.columns {
        if !it.as_json continue;
        for name: string.[it.member, it.short] {
            names := split(name, ".");
            if names.count >= steps.count continue;
            same := true;
            for part, i: names if steps[i].kind != .NAME || steps[i].name != part same = false;
            if !same continue;
            column = it;
            used = names.count;
        }
    }
    if !column return .{}, false;
    if bad_index return fail(w, bad_index, tprint("`%` has to be a number or a text written here. For anything else, use sql(\"...\")", display_text(bad_index))), true;

    inside: [] Json.Json_Path_Step;
    inside.data = steps.data + used;
    inside.count = steps.count - used;
    sql_path, found, enums, problem := Json.json_sql_path(column.value_type, inside);
    if problem return fail(w, node, problem), true;
    path := display_text(node);
    if begins_with(path, "it.") path = slice(path, 3, path.count - 3);
    out := json_operand(column_text(w, column), sql_path, found, enums, path, node);
    if out.json return out, true;
    return fail(w, node, tprint("`%` is a %, which a filter cannot compare", path, type_text(found))), true;
}

// What is at `sql_path` in a @json column, or in other SQL that is one, such as `excluded."prefs"`. Without a type for `found` it's inside an Orm_Json, and can be anything. Without `json` in the
// result, it's a type that a filter can't compare.
json_operand :: (json: string, sql_path: string, found: *Type_Info, enums: Json.Json_Enums, member: string, node: *Code_Node) -> Operand {
    probe := New(Model_Column);
    probe.member = member;
    probe.inside_json = true;
    out: Operand;
    out.text = tprint("(% ->> '%')", json, sql_path);
    out.node = node;
    if !found || found == type_info(Json.Orm_Json) {
        probe.value_type = type_info(Json.Orm_Json);
        out.kind = .ANY;
        out.json = probe;
        out.any_json = tprint("(% -> '%')", json, sql_path);
        return out;
    }
    probe.type = found;
    probe.value_type = found;
    classify(probe);
    out.kind = .VALUE;
    out.class = probe.class;
    if probe.class == .BLOB || probe.class == .SPECIAL {    // Inside JSON these are an array and an object.
        out.class = .NONE;
        return out;
    }
    if probe.class == .NONE return out;
    if probe.class == .ID out.text = tprint("(% ->> '%.value')", json, sql_path);    // A struct there, with that member.
    out.json = probe;
    out.never_negative = probe.class == .INT && is_small_unsigned(found);
    // An enum's values depend on its type, and it's stored by name unless a note says otherwise.
    probe.json_enums = enums;
    probe.as_text = probe.class == .ENUM && enums != .NUMBERS;
    if probe.class == .ENUM || probe.class == .FLAGS || probe.class == .ID out.column = probe;
    if probe.class == .FLOAT && is_float32(found) out.single = .JSON;
    return out;
}

// `.prefs`, `.limits` and `["cpu"]` from `it.prefs.limits["cpu"]`. None if it doesn't start at `it`. Returns an index that isn't a literal.
steps_from_it :: (steps: *[..] Json.Json_Path_Step, node: *Code_Node) -> bad_index: *Code_Node {
    if !node || node.kind != .BINARY_OPERATOR return null;
    b := cast(*Code_Binary_Operator) node;
    bad: *Code_Node;
    step: Json.Json_Path_Step;
    if b.operator_type == #char "." {
        if !b.right || b.right.kind != .IDENT return null;
        step.name = (cast(*Code_Ident) b.right).name;
    } else if b.operator_type == .ARRAY_SUBSCRIPT {
        literal := cast(*Code_Literal) b.right;
        if b.right.kind == .LITERAL && literal.value_type == .STRING {
            step.kind = .KEY;
            step.name = literal._string;
        } else if b.right.kind == .LITERAL && literal.value_type == .NUMBER && !(literal.value_flags & .FLOAT) && literal._s64 >= 0 {
            step.kind = .INDEX;
            step.index = literal._s64;
        } else {
            step.kind = .INDEX;
            bad = b.right;
        }
    } else {
        return null;
    }
    if !is_it(b.left) {
        before := steps.count;
        earlier := steps_from_it(steps, b.left);
        if steps.count == before return null;
        if earlier bad = earlier;
    }
    array_add(steps, step);
    return bad;
}

// A whole @json column in a comparison. If it holds one number, text, bool or enum, that's what is compared, as it can be told from the
// JSON around it. Anything larger can't be compared, since the same content may be written in many ways.
as_scalar :: (w: *Filter_Walk, o: *Operand) -> bool {
    if w.problem return false;
    if o.kind != .VALUE || o.class != .JSON return true;
    if scalar_of_json(o) return true;
    fail(w, o.node, tprint("`%` is JSON, and a filter can't compare all of it. Compare a value inside it", display_text(o.node)));
    return false;
}

// The value of a whole @json column in place of its text, if it holds a single one.
scalar_of_json :: (o: *Operand) -> bool {
    if o.kind != .VALUE || o.class != .JSON || !o.column return false;
    out := json_operand(o.text, "$", o.column.value_type, .NAMES, o.column.member, o.node);
    if !out.json return false;
    o.* = out;
    return true;
}

// What a query reads, as in `select_values(db, string, T, #code it.name)`. A whole @json column that holds one value is that value, and
// anything larger is its JSON text.
read_operand :: (w: *Filter_Walk, o: *Operand) {
    if !w.problem && o.class == .JSON && o.column && o.column.value_type != type_info(Json.Orm_Json) scalar_of_json(o);
}

find_struct_member :: (info: *Type_Info_Struct, path: string) -> *Type_Info_Struct_Member {
    for * info.members {
        if it.flags & .CONSTANT continue;
        if it.name == path return it;
        if (it.flags & .USING) && it.type.type == .STRUCT {
            inner := find_struct_member(cast(*Type_Info_Struct) it.type, path);
            if inner return inner;
        }
    }
    return null;
}

walk_constant :: (w: *Filter_Walk, node: *Code_Node) -> Operand {
    out: Operand;
    out.node = node;
    if node.kind == .LITERAL {
        literal := cast(*Code_Literal) node;
        if literal.value_type == {
            case .POINTER;
                out.kind = .NULL;
                out.text = "NULL";
                return out;
            case .NUMBER;
                out.kind = .VALUE;
                out.is_number = true;
                if literal.value_flags & .FLOAT {
                    out.class = .FLOAT;
                    out.number = literal._float64;
                    out.text = float_literal_sql(literal._float64);
                } else {
                    out.class = .INT;
                    out.integer_literal = true;
                    out.number = cast(float64) literal._s64;
                    out.huge_literal = literal._s64 < 0 && !begins_with(expression_text(node), "-");
                    out.text = tprint("%", literal._s64);
                }
                return out;
            case .STRING;
                // A NUL can't be written in SQL text, so that one goes as a parameter.
                if find_index_from_left(literal._string, 0) < 0 {
                    out.kind = .VALUE;
                    out.class = .TEXT;
                    out.text = tprint("'%'", replace(literal._string, "'", "''"));
                    return out;
                }
            case .BOOLEAN;
                out.kind = .VALUE;
                out.class = .BOOL;
                out.text = ifx literal._s64 != 0 then "1" else "0";
                return out;
        }
    }
    bare := dot_name(node);
    if bare {
        out.kind = .ENUM_LITERAL;
        out.text = bare;
        return out;
    }
    if node.kind == .UNARY_OPERATOR {
        // -3 is often a literal under a unary operator. Keep it in the SQL.
        u := cast(*Code_Unary_Operator) node;
        if u.operator_type == #char "-" && u.subexpression.kind == .LITERAL {
            inner := walk_constant(w, u.subexpression);
            if inner.kind == .VALUE && (inner.class == .INT || inner.class == .FLOAT) {
                inner.text = tprint("-%", inner.text);
                inner.number = -inner.number;
                return inner;
            }
        }
    }
    return new_parameter(w, node);
}

float_literal_sql :: (value: float64) -> string {
    return tprint("%", formatFloat(value, mode = .SCIENTIFIC, trailing_width = 17, zero_removal = .NO));
}

new_parameter :: (w: *Filter_Walk, node: *Code_Node) -> Operand {
    p: Filter_Parameter;
    p.text = expression_text(node);
    p.node = node;
    collect_names(*p.names, node);
    array_add(*w.parameters, p);
    out: Operand;
    out.kind = .PARAMETER;
    out.parameter = w.parameters.count - 1;
    out.text = "?";
    out.node = node;
    return out;
}

// The names a parameter expression needs. `a.b.c` is one name, since #exists takes the path.
collect_names :: (names: *[..] string, node: *Code_Node) {
    if !node || dot_name(node) return;    // `.NAME` isn't a name by itself.
    if node.kind == {
        case .IDENT;
            array_add(names, (cast(*Code_Ident) node).name);
        case .BINARY_OPERATOR;
            b := cast(*Code_Binary_Operator) node;
            if b.operator_type == #char "." {
                if b.left {
                    path := dotted_path(node);
                    // The official compiler refuses `#exists(Status.BANNED)` of an enum (official compiler trial report, round 13, 2026-12-12, linux-x64).
                    // Of the first name it's asked there. What is wrong after it is the compiler's own error.
                    #if !#exists(BUILD_OS) { if path path = first_name(path); }
                    if path array_add(names, path);
                    else    collect_names(names, b.left);
                }
            } else {
                collect_names(names, b.left);
                collect_names(names, b.right);
            }
        case .UNARY_OPERATOR;
            collect_names(names, (cast(*Code_Unary_Operator) node).subexpression);
        case .PROCEDURE_CALL;
            c := cast(*Code_Procedure_Call) node;
            collect_names(names, c.procedure_expression);
            for c.arguments_unsorted collect_names(names, it.expression);
    }
}

first_name :: (path: string) -> string {
    dot := find_index_from_left(path, #char ".");
    return ifx dot < 0 then path else slice(path, 0, dot);
}

dotted_path :: (node: *Code_Node) -> string {
    if node.kind == .IDENT return (cast(*Code_Ident) node).name;
    if node.kind != .BINARY_OPERATOR return "";
    b := cast(*Code_Binary_Operator) node;
    if b.operator_type != #char "." || !b.left || !b.right || b.right.kind != .IDENT return "";
    left := dotted_path(b.left);
    if !left return "";
    return tprint("%.%", left, (cast(*Code_Ident) b.right).name);
}

// Binary operators. `==` on two columns, on a column and a parameter, and so on. Each side is walked first; then each
// tells the other what it should be, which is how `.NAME` gets its value and a parameter gets its expected type.
walk_binary :: (w: *Filter_Walk, b: *Code_Binary_Operator) -> Operand {
    op := b.operator_type;
    if op == {
        case .LOGICAL_AND; #through;
        case .LOGICAL_OR;
            left := walk(w, b.left);
            right := walk(w, b.right);
            word := ifx op == .LOGICAL_AND then "AND" else "OR";
            if !need_condition(w, *left, word) || !need_condition(w, *right, word) return .{kind = .BAD};
            return condition(tprint("(% % %)", left.text, word, right.text), b);

        case .IS_EQUAL; #through;
        case .IS_NOT_EQUAL;
            return walk_equality(w, b);

        case #char "<"; #through;
        case #char ">"; #through;
        case .LESS_OR_EQUAL; #through;
        case .GREATER_OR_EQUAL;
            left := walk(w, b.left);
            right := walk(w, b.right);
            if !unify(w, *left, *right, b) return .{kind = .BAD};
            if left.kind == .NULL || right.kind == .NULL {
                return fail(w, b, "Comparing with null this way matches nothing in SQL. Use == null or != null");
            }
            sides := *left;
            for 0..1 {
                if sides.class == .BOOL return fail(w, b, tprint("`%` cannot be ordered", display_text(sides.node)));
                if !need_order(w, sides, b, true) return .{kind = .BAD};
                sides = *right;
            }
            return condition(tprint("(% % %)", left.text, operator_text(op), right.text), b);

        case #char "+"; #through;
        case #char "-"; #through;
        case #char "*"; #through;
        case #char "/";
            return walk_arithmetic(w, b, false);

        case #char "%"; #through;
        case #char "&"; #through;
        case #char "|"; #through;
        case .SHIFT_LEFT; #through;
        case .SHIFT_RIGHT;
            return walk_arithmetic(w, b, true);

        case #char "=";
            return fail(w, b, "`=` assigns. In a filter, use ==");
    }
    return fail(w, b, tprint("SQL has no form of the operator in `%`", display_text(b)));
}

operator_text :: (op: Operator_Type) -> string {
    if op == {
        case #char "<"; return "<";
        case #char ">"; return ">";
        case .LESS_OR_EQUAL; return "<=";
        case .GREATER_OR_EQUAL; return ">=";
        case #char "+"; return "+";
        case #char "-"; return "-";
        case #char "*"; return "*";
        case #char "/"; return "/";
        case #char "%"; return "%";
        case #char "&"; return "&";
        case #char "|"; return "|";
        case .SHIFT_LEFT; return "<<";
        case .SHIFT_RIGHT; return ">>";
    }
    return "?";
}

condition :: (text: string, node: *Code_Node) -> Operand {
    out: Operand;
    out.kind = .VALUE;
    out.class = .BOOL;
    out.text = text;
    out.node = node;
    return out;
}

walk_equality :: (w: *Filter_Walk, b: *Code_Binary_Operator) -> Operand {
    left := walk(w, b.left);
    right := walk(w, b.right);
    if w.problem return .{kind = .BAD};
    equal := b.operator_type == .IS_EQUAL;

    if left.kind == .NULL || right.kind == .NULL {
        other := ifx left.kind == .NULL then right else left;
        if other.kind == .NULL return fail(w, b, "null compared with null is always the same. Remove it");
        if other.kind == .PARAMETER return fail(w, b, tprint("`%` is not a column, so comparing it with null says nothing about the row", display_text(other.node)));
        if other.column && !other.derived && !other.column.nullable {
            return fail(w, b, tprint("%.% is not Orm_Nullable, so it is never null", w.info.name, other.column.member));
        }
        return condition(tprint("(% %)", other.text, ifx equal then "IS NULL" else "IS NOT NULL"), b);
    }
    if !unify(w, *left, *right, b) return .{kind = .BAD};
    // `x = NULL` matches nothing, so an Orm_Nullable parameter would hide a bug here.
    if left.kind == .PARAMETER w.parameters[left.parameter].context_text = display_text(b);
    if right.kind == .PARAMETER w.parameters[right.parameter].context_text = display_text(b);
    return condition(tprint("(% % %)", left.text, ifx equal then "=" else "<>", right.text), b);
}

walk_arithmetic :: (w: *Filter_Walk, b: *Code_Binary_Operator, integers_only: bool) -> Operand {
    left := walk(w, b.left);
    right := walk(w, b.right);
    if !as_scalar(w, *left) || !as_scalar(w, *right) return .{kind = .BAD};

    // (it.flags & .C) and (it.flags & mask): flags with flags.
    if b.operator_type == #char "&" || b.operator_type == #char "|" {
        if left.class == .FLAGS || right.class == .FLAGS {
            if !unify(w, *left, *right, b) return .{kind = .BAD};
            out := ifx left.class == .FLAGS then left else right;
            out.text = tprint("(% % %)", left.text, operator_text(b.operator_type), right.text);
            no_longer_the_column(*out);
            out.node = b;
            return out;
        }
    }
    if !need_number(w, *left, integers_only, b) || !need_number(w, *right, integers_only, b) return .{kind = .BAD};
    by_bits := b.operator_type == #char "&" || b.operator_type == #char "|";
    for side: 0..1 {
        one   := ifx side == 0 then *left else *right;
        other := ifx side == 0 then *right else *left;
        if by_bits || holds_bits(other) {
            if one.kind == .PARAMETER w.parameters[one.parameter].use = .BITS;
        } else if one.huge_literal && !other.json {
            return fail(w, one.node, huge_literal_problem(one.node, display_text(other.node)));
        }
    }
    if !by_bits && b.operator_type != .SHIFT_LEFT && (left.unsigned_bits || right.unsigned_bits) {
        return fail(w, b, unsigned_bits_problem(ifx left.unsigned_bits then *left else *right, "what this gives would be wrong"));
    }
    json_problem := unsafe_in_json(*left, *right);
    if json_problem return fail(w, b, json_problem);
    for side: 0..1 {
        one := ifx side == 0 then *left else *right;
        if counts_wrongly(one) return fail(w, b, counting_problem(one));
    }
    if left.kind == .PARAMETER  && right.json w.parameters[left.parameter].json_type = right.json.value_type;
    if right.kind == .PARAMETER && left.json  w.parameters[right.parameter].json_type = left.json.value_type;

    out: Operand;
    out.kind = .VALUE;
    out.class = ifx left.class == .FLOAT || right.class == .FLOAT then Value_Class.FLOAT else .INT;
    out.json = ifx left.json then left.json else right.json;    // A sum of such a value is as hard to compare.
    out.bits = by_bits || b.operator_type == .SHIFT_LEFT || holds_bits(*left) || holds_bits(*right);
    out.unsigned_bits = left.unsigned_bits || right.unsigned_bits;
    out.was_unsigned = out.unsigned_bits || left.was_unsigned || (right.was_unsigned && b.operator_type != .SHIFT_LEFT && b.operator_type != .SHIFT_RIGHT);
    one, other := is_never_negative(*left), is_never_negative(*right);
    if (b.operator_type == #char "&" && (one || other)) || (b.operator_type == #char "|" && one && other) {    // Without the top bit it's a number like any other.
        out.never_negative = true;
        out.bits = false;
        out.unsigned_bits = false;
    } else if by_bits || b.operator_type == .SHIFT_LEFT {
        out.unsigned_bits = out.was_unsigned;
    }
    out.text = tprint("(% % %)", left.text, operator_text(b.operator_type), right.text);
    out.node = b;
    return out;
}

walk_unary :: (w: *Filter_Walk, u: *Code_Unary_Operator) -> Operand {
    inner := walk(w, u.subexpression);
    if w.problem return .{kind = .BAD};
    if u.operator_type == {
        case #char "!";
            if !need_condition(w, *inner, "!") return .{kind = .BAD};
            return condition(tprint("(NOT %)", inner.text), u);
        case #char "-"; #through;
        case #char "~";
            if !need_number(w, *inner, u.operator_type == #char "~", u) return .{kind = .BAD};
            if counts_wrongly(*inner) return fail(w, u, counting_problem(*inner));
            out := inner;
            out.bits = holds_bits(*inner) || u.operator_type == #char "~";
            if out.bits && inner.kind == .PARAMETER w.parameters[inner.parameter].use = .BITS;
            out.column = null;
            out.is_number = false;
            out.never_negative = false;
            if u.operator_type == #char "~" && out.was_unsigned out.unsigned_bits = true;
            out.derived = true;
            out.text = tprint("(% %)", ifx u.operator_type == #char "-" then "-" else "~", inner.text);
            out.node = u;
            return out;
    }
    return fail(w, u, tprint("SQL has no form of the operator in `%`", display_text(u)));
}

need_condition :: (w: *Filter_Walk, a: *Operand, word: string) -> bool {
    if !as_scalar(w, a) return false;
    if a.kind == .ANY return true;
    if a.kind == .PARAMETER {
        w.parameters[a.parameter].expected = .BOOL;
        return true;
    }
    if a.kind == .VALUE && a.class == .BOOL return true;
    fail(w, a.node, tprint("`%` is %, and % needs true or false", display_text(a.node), class_text(a.class), word));
    return false;
}

need_number :: (w: *Filter_Walk, a: *Operand, integers_only: bool, node: *Code_Node) -> bool {
    if !as_scalar(w, a) return false;
    if a.kind == .ANY {
        need_number_in_json(w, a);
        return true;
    }
    if a.kind == .PARAMETER {
        p := *w.parameters[a.parameter];
        p.numeric = true;
        p.use = .COUNTED;
        p.expected = ifx integers_only then Value_Class.INT else .FLOAT;
        return true;
    }
    if a.kind == .VALUE && (a.class == .INT || (a.class == .ID && !is_text_id(a)) || (a.class == .FLOAT && !integers_only)) return true;
    wanted := ifx integers_only then "an integer" else "a number";
    fail(w, node, tprint("`%` is %, and this needs %", display_text(a.node), class_text(a.class), wanted));
    return false;
}

// SQLite counts with a text as 0, or as the number it starts with. What would be stored then is an error, if it comes from an Orm_Json.
need_number_in_json :: (w: *Filter_Walk, a: *Operand) {
    if !w.assigning || !a.any_json return;
    a.text = error_where(a.text, "typeof(orm_x) NOT IN ('integer', 'real', 'null')", display_text(a.node), "is no number to count with");
    a.derived = true;
}

// For sum, avg and abs, which take anything that is stored as a number. Of text, SQLite would make a 0.
need_stored_number :: (w: *Filter_Walk, a: *Operand, node: *Code_Node, name: string) -> bool {
    if !as_scalar(w, a) return false;
    if a.kind == .ANY {
        need_number_in_json(w, a);
        return true;
    }
    if counts_wrongly(a) {
        fail(w, node, counting_problem(a));
        return false;
    }
    if a.unsigned_bits {
        fail(w, node, unsigned_bits_problem(a, "what this gives would be wrong"));
        return false;
    }
    if a.kind == .VALUE {
        if a.class == .INT || a.class == .FLOAT || a.class == .BOOL || (a.class == .ID && !is_text_id(a)) return true;
        if (a.class == .ENUM || a.class == .FLAGS) && a.column && !a.column.as_text && !has_top_bit(a.column.value_type) return true;
        if a.class == .SPECIAL && a.column && (a.column.sql_type == "INTEGER" || a.column.sql_type == "REAL") return true;
    }
    stored := class_text(a.class);
    if (a.class == .ENUM || a.class == .FLAGS) && a.column stored = ifx a.column.as_text then "an enum stored by its name" else "an enum with a value of 2^63 or more";
    if a.kind != .VALUE fail(w, node, tprint("%: takes something from the row, and `%` isn't", name, display_text(a.node)));
    else fail(w, node, tprint("%: needs a number, and `%` is %", name, display_text(a.node), stored));
    return false;
}

// For `<`, between, min, max and an order: is the order SQLite has the one the values have? `compared`: with another value, where a u64 in
// JSON is right, as what that can be is checked.
need_order :: (w: *Filter_Walk, a: *Operand, node: *Code_Node, compared := false) -> bool {
    if !as_scalar(w, a) return false;
    if a.kind != .VALUE return true;
    what := display_text(a.node);
    problem := "";
    if (a.class == .ENUM || a.class == .FLAGS) && a.column {
        if a.column.as_text problem = tprint("`%` is an enum stored by its name, so SQLite would order it by the alphabet. Compare it with == and !=, store it as a number, or use sql(\"...\")", what);
        else if has_top_bit(a.column.value_type) problem = tprint("`%` has a value of 2^63 or more, which SQLite has as a negative number, so its order would be wrong. Compare it with == and !=, or use sql(\"...\")", what);
    }
    if !compared && a.json && is_u64(a.json.value_type) {
        problem = tprint("`%` is a u64 inside JSON, and SQLite takes those of 2^63 or more for the nearest float, so their order would be wrong. Make it an s64, or use sql(\"...\")", what);
    }
    if a.unsigned_bits {
        problem = unsigned_bits_problem(a, "its order would be wrong");
        if !compared && a.column problem = tprint("%. To order by it: .[sql(\"%(%) < 0\"), sql(\"%(%)\")]", problem, "%", what, "%", what);
    }
    if problem fail(w, node, problem);
    return !problem;
}

// Beside a u64's bits: could this be a number below zero, which has the bits of a large one?
may_be_negative :: (o: *Operand) -> bool {
    if o.unsigned_bits || o.never_negative return false;
    if o.class == .FLOAT return true;
    if o.class == .ID {    // The key of a row, which may be a u64 itself.
        if !o.column || !o.column.target return true;
        return !is_u64(single_key(o.column.target).value_type);
    }
    if o.class != .INT return false;
    if o.bits || !o.column return !o.bits;
    low := integer_range(o.column.value_type);
    return low < 0;
}

// Of an integer: can it be no number below zero, and no bits of one of 2^63 or more?
is_never_negative :: (o: *Operand) -> bool {
    if o.never_negative return true;
    if o.kind != .VALUE || o.class != .INT return false;
    if o.integer_literal return !o.huge_literal && o.number >= 0;
    return o.column && !o.derived && !o.json && is_small_unsigned(o.column.value_type);
}

is_small_unsigned :: (t: *Type_Info) -> bool {
    low := integer_range(t);
    return low == 0;
}

unsigned_bits_problem :: (o: *Operand, so: string) -> string {
    return tprint("`%` is a u64 stored as its bits, which are a negative number in SQLite from 2^63 on, so %. Compare it with == and !=, make it an s64, or use sql(\"...\")", display_text(o.node), so);
}

// A number that is written here, beside a float32. One that a float32 is written as, such as 0.1, or that is one, such as 16777216, becomes
// that float32 in the form the other side is stored in. Any other is a float64 for Jai too. A column's float32 can be compared with it
// exactly. What is in JSON can't, since it isn't exactly the float32.
make_single :: (w: *Filter_Walk, literal: *Operand, single: Single) -> bool {
    value := cast(float32) literal.number;
    in_json := Json.float32_in_json(value);
    exact := cast(float64) value;
    is_one := literal.number == exact && (!literal.integer_literal || (literal.number < 9007199254740992.0 && literal.number > -9007199254740992.0));
    if !is_one && (literal.integer_literal || literal.number != in_json) {
        if single == .EXACT return true;
        fail(w, literal.node, tprint("`%` isn't a float32, so it can't be compared with one inside JSON. The nearest is %", display_text(literal.node), value));
        return false;
    }
    if literal.integer_literal && single == .EXACT return true;
    literal.text = float_literal_sql(ifx single == .JSON then in_json else exact);
    return true;
}

is_float :: (t: *Type_Info) -> bool {
    base := t;
    while base.type == .VARIANT base = (cast(*Type_Info_Variant) base).variant_of;
    return base.type == .FLOAT;
}

is_float32 :: (t: *Type_Info) -> bool {
    base := t;
    while base.type == .VARIANT base = (cast(*Type_Info_Variant) base).variant_of;
    return base.type == .FLOAT && base.runtime_size == 4;
}

class_text :: (class: Value_Class) -> string {
    if class == {
        case .BOOL;    return "a bool";
        case .INT;     return "an integer";
        case .FLOAT;   return "a float";
        case .TEXT;    return "text";
        case .BLOB;    return "a blob";
        case .ENUM;    return "an enum";
        case .FLAGS;   return "enum_flags";
        case .ID;      return "an Orm_Id";
        case .SPECIAL; return "a custom type";
        case .JSON;    return "JSON";
    }
    return "null";
}

// Two sides of a comparison must be comparable. Fills in what a parameter or `.NAME` should be from the other side.
unify :: (w: *Filter_Walk, a: *Operand, b: *Operand, node: *Code_Node) -> bool {
    if w.problem return false;
    if !as_scalar(w, a) || !as_scalar(w, b) return false;
    if (a.kind == .ANY && !a.json) || (b.kind == .ANY && !b.json) return true;    // sql(...)
    json_problem := unsafe_in_json(a, b);
    if json_problem {
        fail(w, node, json_problem);
        return false;
    }
    for side: 0..1 {
        one   := ifx side == 0 then a else b;
        other := ifx side == 0 then b else a;
        if other.unsigned_bits && one.integer_literal && !one.huge_literal && one.number < 0 {
            fail(w, node, tprint("`%` is below zero, and `%` is a u64, so it can't be one", display_text(one.node), display_text(other.node)));
            return false;
        }
        if other.unsigned_bits && one.kind == .VALUE && !one.is_number && may_be_negative(one) {
            fail(w, node, tprint("`%` is a u64 stored as its bits, and `%` isn't one, so from 2^63 on the two would be taken for each other. Make both the same type, or use sql(\"...\")", display_text(other.node), display_text(one.node)));
            return false;
        }
        if one.huge_literal && other.kind != .PARAMETER && other.kind != .NULL && !holds_bits(other) {
            fail(w, node, huge_literal_problem(one.node, display_text(other.node)));
            return false;
        }
    }
    for side: 0..1 {
        one   := ifx side == 0 then a else b;
        other := ifx side == 0 then b else a;
        if one.single == .NO || other.kind == .PARAMETER continue;
        if other.is_number {
            if !make_single(w, other, one.single) return false;
        } else if one.single == .JSON && other.kind == .VALUE && other.class != .TEXT && other.single != .JSON {
            fail(w, node, tprint("`%` is a float32 inside JSON, where it's stored as its shortest decimal, such as 0.1. In `%` the same number is another one, such as 0.10000000149011612, so they can't be compared. Use float64 for both, or sql(\"...\")", display_text(one.node), display_text(other.node)));
            return false;
        } else if one.single == .EXACT && other.kind == .ANY {
            fail(w, node, tprint("`%` is a float32, which is 0.10000000149011612 for 0.1, and `%` has what is written in the JSON, so they can't be compared. Use a float64, or sql(\"...\")", display_text(one.node), display_text(other.node)));
            return false;
        }
    }
    if a.kind == .ENUM_LITERAL && b.kind == .ENUM_LITERAL {
        fail(w, node, "both sides are bare enum values, so neither says which enum they are from");
        return false;
    }
    if a.kind == .ENUM_LITERAL return resolve_enum_literal(w, a, b);
    if b.kind == .ENUM_LITERAL return resolve_enum_literal(w, b, a);
    if a.kind == .NULL || b.kind == .NULL return true;
    if a.kind == .ANY && b.kind != .PARAMETER return true;
    if b.kind == .ANY && a.kind != .PARAMETER return true;

    if a.kind == .PARAMETER && b.kind == .PARAMETER return true;
    if a.kind == .PARAMETER { expect_like(w, a, b); return true; }
    if b.kind == .PARAMETER { expect_like(w, b, a); return true; }

    if comparable(a, b) return true;
    if a.class == .ENUM && b.class == .ENUM && a.column.value_type == b.column.value_type {
        fail(w, node, tprint("`%` and `%` are the same enum, but stored differently, as % and as %, so they would never be equal", display_text(a.node), display_text(b.node),
                             storage_text(a.column), storage_text(b.column)));
        return false;
    }
    fail(w, node, tprint("`%` is % and `%` is %, so they cannot be compared", display_text(a.node), class_text(a.class), display_text(b.node), class_text(b.class)));
    return false;
}

// Does this integer stand for its bits, as in a @u64_bits column?
holds_bits :: (o: *Operand) -> bool {
    return o.bits || (o.column && (o.class == .FLAGS || is_u64(o.column.value_type)));
}

huge_literal_problem :: (literal: *Code_Node, other: string) -> string {
    return tprint("`%` is 2^63 or more, which SQLite has no integer for, so `%` can't be one. For the bits of a number, use a @u64_bits member", display_text(literal), other);
}

// SQLite takes an integer of 2^63 or more from JSON as a float, which is too coarse for it, and has other bits.
counts_wrongly :: (o: *Operand) -> bool {
    return o.json && is_u64(o.json.value_type);
}

counting_problem :: (o: *Operand) -> string {
    return tprint("`%` is a u64 inside JSON, and SQLite has no integers of 2^63 or more, so it would count wrongly with one. Compare it as it is, make it an s64, or use sql(\"...\")", display_text(o.node));
}

// SQLite reads an integer of 2^63 or more in JSON as a float, and an integer of its own never gets there, so what such a comparison finds
// depends on rounding, or on a sign. Parameters are looked at in parameter_problem, when their types are known.
unsafe_in_json :: (a: *Operand, b: *Operand) -> string {
    for side: 0..1 {
        one   := ifx side == 0 then a else b;
        other := ifx side == 0 then b else a;
        if !one.json continue;
        what := display_text(one.node);
        if other.huge_literal return tprint("SQLite has no integers of 2^63 or more, so `%` can't be compared with one: what it found would be wrong", what);
        if (is_u64(one.json.value_type) || one.json.value_type == type_info(Json.Orm_Json)) && ((other.json && is_u64(other.json.value_type)) || (other.column && is_u64(other.column.value_type))) {
            verb := ifx is_u64(one.json.value_type) then "are" else "can be";
            return tprint("`%` and `%` % u64, and SQLite can't compare values of 2^63 or more inside JSON: what it found would be wrong", what, display_text(other.node), verb);
        }
        if huge_enum_in_json(one) return huge_enum_problem(one);
    }
    return "";
}

// An enum that is stored in JSON as its number, which may be 2^63 or more. Its names are no trouble.
huge_enum_in_json :: (o: *Operand) -> bool {
    if !o.json || (o.class != .FLAGS && o.class != .ENUM) return false;
    which := ifx o.json.value_type == type_info(Json.Orm_Json) then o.column else o.json;    // After `coalesce(it.data.x, it.size)` the column says which enum.
    return (o.class == .FLAGS || !which.as_text) && has_top_bit(which.value_type);
}

huge_enum_problem :: (o: *Operand) -> string {
    what := display_text(o.node);
    if o.class == .FLAGS return tprint("`%` is enum_flags with a value of 2^63, and SQLite can't take such a number from JSON apart: what it found would be wrong", what);
    return tprint("`%` is an enum with a value of 2^63 or more, stored in JSON as its number, and SQLite has no integers that large: what it found would be wrong. Store it by its name, without as_number", what);
}

storage_text :: (c: *Model_Column) -> string {
    storage := enum_storage(c);
    if storage == .NUMBERS return "a number";
    if storage == .NAMES   return "its name";
    return "its name in another case";
}

is_u64 :: (t: *Type_Info) -> bool {
    base := t;
    while base.type == .VARIANT base = (cast(*Type_Info_Variant) base).variant_of;
    return base.type == .INTEGER && base.runtime_size == 8 && !(cast(*Type_Info_Integer) base).signed;
}

has_top_bit :: (t: *Type_Info) -> bool {
    info := enum_info(t);
    if info.internal_type.signed || info.internal_type.runtime_size < 8 return false;
    for info.values if it < 0 return true;
    return false;
}

is_text_id :: (o: *Operand) -> bool {
    return o.class == .ID && o.column && o.column.sql_type == "TEXT";
}

comparable :: (a: *Operand, b: *Operand) -> bool {
    if a.class == b.class {
        if a.column && b.column && a.class == .SPECIAL return a.column.value_type == b.column.value_type;
        if a.column && b.column && a.class == .ID return a.column.value_type == b.column.value_type;
        if a.column && b.column && (a.class == .ENUM || a.class == .FLAGS) {
            return a.column.value_type == b.column.value_type && (a.class == .FLAGS || enum_storage(a.column) == enum_storage(b.column));
        }
        return true;
    }
    numeric :: (o: *Operand) -> bool { return o.class == .INT || o.class == .FLOAT; }
    if numeric(a) && numeric(b) return true;
    // A column's Orm_Id against a plain integer or, for a text key, text; and (flags & x) against 0.
    if a.class == .ID && b.class == (ifx is_text_id(a) then Value_Class.TEXT else .INT) return true;
    if b.class == .ID && a.class == (ifx is_text_id(b) then Value_Class.TEXT else .INT) return true;
    if (a.class == .FLAGS && b.integer_literal) || (b.class == .FLAGS && a.integer_literal) return true;
    return false;
}

// How an enum is stored: as Json_Enums has it, for a column too.
enum_storage :: (c: *Model_Column) -> Json.Json_Enums {
    if c.inside_json return c.json_enums;
    return ifx c.as_text then Json.Json_Enums.NAMES else .NUMBERS;
}

expect_like :: (w: *Filter_Walk, parameter: *Operand, other: *Operand) {
    p := *w.parameters[parameter.parameter];
    p.expected = other.class;
    p.column = other.column;
    p.single = other.single;
    if holds_bits(other) p.use = .BITS;
    p.unsigned = other.unsigned_bits;
    if w.vector_alias && other.unsigned_bits p.must_fit = true;    // vec1 takes a float for another number.
    else if w.vector_alias && other.column && note_present(other.column.notes, "vector_filter") p.use = .COUNTED;    // vec1 takes such a float for another number.
    if other.json p.json_type = other.json.value_type;
    if other.column && other.column.as_text p.binding = .ENUM_TEXT;
    if p.binding == .ENUM_TEXT parameter.text = "?";
}

resolve_enum_literal :: (w: *Filter_Walk, literal: *Operand, other: *Operand) -> bool {
    if other.kind == .ANY {
        fail(w, literal.node, tprint("`.%` needs an enum column beside it to say which enum it is from", literal.text));
        return false;
    }
    if (other.class != .ENUM && other.class != .FLAGS) || !other.column {
        fail(w, literal.node, tprint("`.%` needs an enum column on the other side, and `%` is %", literal.text, display_text(other.node), class_text(other.class)));
        return false;
    }
    info := enum_info(other.column.value_type);
    for info.names {
        if it != literal.text continue;
        literal.kind = .VALUE;
        literal.class = other.class;
        literal.text = ifx other.column.as_text then tprint("'%'", it) else tprint("%", info.values[it_index]);
        if other.column.as_text && other.column.inside_json literal.text = tprint("'%'", Json.json_enum_name(it, other.column.json_enums));
        return true;
    }
    fail(w, literal.node, tprint("% has no value %", info.name, literal.text));
    return false;
}

enum_info :: (t: *Type_Info) -> *Type_Info_Enum {
    base := t;
    while base.type == .VARIANT base = (cast(*Type_Info_Variant) base).variant_of;
    return cast(*Type_Info_Enum) base;
}

// The name of a call the walker treats as SQL. These names always mean SQL in a filter, even with no column in them.
sql_call_name :: (node: *Code_Node) -> string {
    if node.kind != .PROCEDURE_CALL return "";
    call := cast(*Code_Procedure_Call) node;
    if call.procedure_expression.kind != .IDENT return "";
    name := (cast(*Code_Ident) call.procedure_expression).name;
    if array_find(SQL_CALLS, name) return name;
    return "";
}

SQL_CALLS :: string.["like", "glob", "contains_text", "in", "not_in", "between", "lower", "upper", "length", "abs", "coalesce", "is_same", "sql", "count", "sum", "avg", "min", "max", "excluded"];

walk_call :: (w: *Filter_Walk, call: *Code_Procedure_Call) -> Operand {
    name := sql_call_name(call);
    if !name {
        return fail(w, call, tprint("`%` has no SQL form here. A filter can call: %, and a raw sql(\"...\") fragment", display_text(call), join(..SQL_CALLS, ", ")));
    }
    args := call.arguments_unsorted;
    argument_count :: (w: *Filter_Walk, call: *Code_Procedure_Call, name: string, wanted: int) -> bool {
        if call.arguments_unsorted.count == wanted return true;
        fail(w, call, tprint("%: takes % argument%, and this has %", name, wanted, ifx wanted == 1 then "" else "s", call.arguments_unsorted.count));
        return false;
    }
    if name == {
        case "like"; #through;
        case "glob";
            if !argument_count(w, call, name, 2) return .{kind = .BAD};
            left := walk(w, args[0].expression);
            right := walk(w, args[1].expression);
            if !need_text(w, *left, call) || !need_text(w, *right, call) return .{kind = .BAD};
            return condition(tprint("(% % %)", left.text, ifx name == "like" then "LIKE" else "GLOB", right.text), call);

        case "contains_text";
            if !argument_count(w, call, name, 2) return .{kind = .BAD};
            left := walk(w, args[0].expression);
            right := walk(w, args[1].expression);
            if !need_text(w, *left, call) || !need_text(w, *right, call) return .{kind = .BAD};
            return condition(contains_text_sql(left.text, right.text), call);

        case "in"; #through;
        case "not_in";
            if !argument_count(w, call, name, 2) return .{kind = .BAD};
            left := walk(w, args[0].expression);
            right := walk(w, args[1].expression);
            if w.problem return .{kind = .BAD};
            if right.kind != .PARAMETER {
                return fail(w, args[1].expression, tprint("%: the list must be an array from your code, such as `ids` or `int.[1,2,3]`", name));
            }
            if !as_scalar(w, *left) return .{kind = .BAD};
            if huge_enum_in_json(*left) return fail(w, call, huge_enum_problem(*left));
            if left.kind == .VALUE || left.json expect_like(w, *right, *left);
            p := *w.parameters[right.parameter];
            if p.binding == .ENUM_TEXT return fail(w, call, tprint("%: a list of @as_text enums is not supported. Use `||`, or raw SQL", name));
            p.binding = .LIST;
            return condition(tprint("(% % (SELECT value FROM json_each(?)))", left.text, ifx name == "in" then "IN" else "NOT IN"), call);

        case "between";
            if !argument_count(w, call, name, 3) return .{kind = .BAD};
            value := walk(w, args[0].expression);
            low := walk(w, args[1].expression);
            high := walk(w, args[2].expression);
            if value.is_number || value.kind == .ENUM_LITERAL {
                // It's written for each end, in the form that this one is stored in.
                again := value;
                if !unify(w, *value, *low, call) || !unify(w, *again, *high, call) return .{kind = .BAD};
                for Operand.[value, again, low, high] if !need_order(w, *it, call, true) return .{kind = .BAD};
                return condition(tprint("(% >= % AND % <= %)", value.text, low.text, again.text, high.text), call);
            }
            if value.kind == .PARAMETER {
                // It's bound once, so both ends have to be stored in the same way, and one that isn't just a number has the last word.
                if !unify(w, *low, *high, call) return .{kind = .BAD};
                if holds_bits(*low) != holds_bits(*high) && !low.is_number && !high.is_number {
                    return fail(w, call, tprint("between: `%` would be compared with the bits of one of `%` and `%`, and with the number of the other. Write two comparisons", display_text(value.node), display_text(low.node), display_text(high.node)));
                }
                if high.is_number {
                    if !unify(w, *value, *high, call) || !unify(w, *value, *low, call) return .{kind = .BAD};
                } else {
                    if !unify(w, *value, *low, call) || !unify(w, *value, *high, call) return .{kind = .BAD};
                }
            } else if !unify(w, *value, *low, call) || !unify(w, *value, *high, call) {
                return .{kind = .BAD};
            }
            if !need_order(w, *value, call, true) || !need_order(w, *low, call, true) || !need_order(w, *high, call, true) return .{kind = .BAD};
            return condition(tprint("(% BETWEEN % AND %)", value.text, low.text, high.text), call);

        case "lower"; #through;
        case "upper";
            if !argument_count(w, call, name, 1) return .{kind = .BAD};
            inner := walk(w, args[0].expression);
            if !need_text(w, *inner, call) return .{kind = .BAD};
            out: Operand;
            out.kind = .VALUE;
            out.class = .TEXT;
            out.text = tprint("%(%)", name, inner.text);
            out.node = call;
            return out;

        case "length"; #through;
        case "count";
            if name == "count" && args.count == 0 {
                out: Operand;
                out.kind = .VALUE;
                out.class = .INT;
                out.text = "count(*)";
                out.node = call;
                return out;
            }
            if !argument_count(w, call, name, 1) return .{kind = .BAD};
            inner := walk(w, args[0].expression);
            if w.problem return .{kind = .BAD};
            if name == "length" && !need_length(w, *inner, call) return .{kind = .BAD};
            out: Operand;
            out.kind = .VALUE;
            out.class = .INT;
            out.never_negative = true;
            out.text = tprint("%(%)", name, inner.text);
            if name == "length" && inner.class != .BLOB && (inner.kind != .ANY || inner.json) out.text = checked_length(inner.text, display_text(call));
            out.node = call;
            return out;

        case "abs"; #through;
        case "sum"; #through;
        case "avg"; #through;
        case "min"; #through;
        case "max";
            if !argument_count(w, call, name, 1) return .{kind = .BAD};
            inner := walk(w, args[0].expression);
            if w.problem return .{kind = .BAD};
            ordered := name == "min" || name == "max";
            allowed := ifx ordered then need_order(w, *inner, call) else need_stored_number(w, *inner, call, name);
            if !allowed return .{kind = .BAD};
            out := inner;
            out.bits = holds_bits(*inner);
            if !inner.json || inner.kind != .ANY out.kind = .VALUE;    // What's in an Orm_Json is still anything.
            no_longer_the_column(*out);
            if !ordered && (out.class == .BOOL || out.class == .ENUM || out.class == .FLAGS || out.class == .ID) {    // A number made from it.
                out.class = .INT;
                out.column = null;
            }
            if name == "avg" {
                out.class = .FLOAT;
                out.column = null;
            }
            if name == "avg" || name == "sum" out.single = .NO;
            out.text = tprint("%(%)", name, inner.text);
            out.node = call;
            return out;

        case "coalesce";
            if !argument_count(w, call, name, 2) return .{kind = .BAD};
            left := walk(w, args[0].expression);
            right := walk(w, args[1].expression);
            if !unify(w, *left, *right, call) return .{kind = .BAD};
            if left.kind == .PARAMETER && right.kind == .PARAMETER return fail(w, call, "coalesce: neither of these is from the row, so work it out before the call");
            // What is written out says less of itself than what it stands beside.
            out := ifx left.kind == .VALUE || right.kind == .PARAMETER then left else right;
            if left.kind == .VALUE && right.kind != .PARAMETER && right.kind != .NULL && is_written_out(left.node) out = right;
            no_longer_the_column(*out);
            // Either may be what is given, so of two in JSON the one that needs more care: a u64, then what may be anything.
            out.json = ifx left.json then left.json else right.json;
            if left.json && right.json && !is_u64(left.json.value_type) && (is_u64(right.json.value_type) || right.any_json) out.json = right.json;
            out.bits = holds_bits(*left) || holds_bits(*right);
            out.unsigned_bits = left.unsigned_bits || right.unsigned_bits;
            out.single = ifx left.kind == .VALUE && !left.is_number then left.single else right.single;
            if left.kind == .VALUE && right.kind == .VALUE && !left.is_number && !right.is_number && left.single != right.single out.single = .NO;
            for side: 0..1 {
                one := ifx side == 0 then left else right;
                if one.kind == .PARAMETER w.parameters[one.parameter].stays_single = true;
                if one.kind == .PARAMETER w.parameters[one.parameter].must_fit = true;
                if one.kind == .PARAMETER && !out.bits w.parameters[one.parameter].use = .COUNTED;    // It may be what is stored.
            }
            out.never_negative = is_never_negative(*left) && is_never_negative(*right);
            out.was_unsigned = left.was_unsigned || right.was_unsigned;
            if !out.any_json out.any_json = ifx left.any_json then left.any_json else right.any_json;
            out.text = tprint("coalesce(%, %)", left.text, right.text);
            out.node = call;
            return out;

        case "is_same";
            if !argument_count(w, call, name, 2) return .{kind = .BAD};
            left := walk(w, args[0].expression);
            right := walk(w, args[1].expression);
            if !unify(w, *left, *right, call) return .{kind = .BAD};
            if left.kind == .PARAMETER w.parameters[left.parameter].nullable_allowed = true;
            if right.kind == .PARAMETER w.parameters[right.parameter].nullable_allowed = true;
            return condition(tprint("(% IS %)", left.text, right.text), call);

        case "excluded";
            if !w.allow_excluded return fail(w, call, "excluded(...) only means something in the `set` of an upsert");
            if !argument_count(w, call, name, 1) return .{kind = .BAD};
            inner := walk(w, args[0].expression);
            if w.problem return .{kind = .BAD};
            if !inner.column || inner.derived || inner.json return fail(w, call, "excluded(...) takes a column");
            out := inner;
            out.text = tprint("excluded.%", sql_name(inner.column.name));
            out.node = call;
            return out;

        case "sql";
            return walk_raw_sql(w, call);
    }
    return fail(w, call, tprint("`%` has no SQL form here", name));
}

// As LIKE has it for ASCII letters, but with every character as itself, and not stopping at a zero byte.
contains_text_sql :: (text: string, part: string) -> string {
    return tprint("(instr(lower(%), lower(%)) > 0)", text, part);
}

// SQLite's length stops at a zero byte. Nothing in SQL counts on from there, so a text with one is an error. One that is as long in bytes has none,
// which saves most rows the search, but not in a UTF-16 database. `instr` compares texts as UTF-8 in both.
checked_length :: (text: string, label: string) -> string {
    message := replace(tprint("%: a text with a zero byte, where its length ends for SQLite. Use a [] u8, or sql()", label), "'", "''",, temp);
    return tprint("(SELECT CASE WHEN length(orm_x) <> octet_length(orm_x) AND instr(orm_x, char(0)) THEN json_extract('{}', 'orm: ' || substr('%', 1 + 0 * length(orm_x))) ELSE length(orm_x) END FROM (SELECT % AS orm_x))", message, text);
}

no_longer_the_column :: (o: *Operand) {
    o.derived = true;
    o.integer_literal = false;
    o.is_number = false;
    // Of an enum it says which one, and whether its name or its number is stored. Of a custom type or a blob, which one.
    if o.class != .ENUM && o.class != .FLAGS && o.class != .SPECIAL && o.class != .BLOB o.column = null;
}

// SQLite gives the length of a number's digits too, and of an array's bytes or JSON.
need_length :: (w: *Filter_Walk, a: *Operand, node: *Code_Node) -> bool {
    if a.kind == .VALUE && a.class == .JSON && !scalar_of_json(a) {
        fail(w, node, tprint("length: `%` is JSON, and this would be the length of its text. For an array's count, use sql(\"json_array_length(%(it.%))\")", display_text(a.node), "%", a.column.member));
        return false;
    }
    if a.kind == .ANY return true;
    if a.kind == .PARAMETER {
        w.parameters[a.parameter].expected = .TEXT;
        w.parameters[a.parameter].numeric = true;
        return true;
    }
    if a.kind == .VALUE {
        if a.class == .TEXT || is_text_id(a) return true;
        if a.class == .SPECIAL && a.column && (a.column.sql_type == "TEXT" || a.column.sql_type == "BLOB") return true;
        if a.class == .BLOB && a.column {
            if a.column.value_type.type != .ARRAY return true;
            if (cast(*Type_Info_Array) a.column.value_type).element_type.runtime_size == 1 return true;
            fail(w, node, tprint("length: `%` is a %, and SQLite would count its bytes, not its items", display_text(a.node), type_text(a.column.value_type)));
            return false;
        }
        if a.class == .BLOB return true;
    }
    fail(w, node, tprint("length: needs text or bytes, and `%` is %", display_text(a.node), class_text(a.class)));
    return false;
}

need_text :: (w: *Filter_Walk, a: *Operand, node: *Code_Node) -> bool {
    if !as_scalar(w, a) return false;
    if a.kind == .ANY return true;
    if a.kind == .PARAMETER {
        w.parameters[a.parameter].expected = .TEXT;
        return true;
    }
    if a.kind == .VALUE && a.class == .TEXT return true;
    fail(w, node, tprint("`%` is %, and this needs text", display_text(a.node), class_text(a.class)));
    return false;
}

// sql("lower(%(it.name)) = %who"): raw SQL with holes. %(it.col) is a column, %name and %(expr) are parameters, and
// %% is a percent sign. This is the escape hatch, so its type is taken on trust.
walk_raw_sql :: (w: *Filter_Walk, call: *Code_Procedure_Call) -> Operand {
    args := call.arguments_unsorted;
    if args.count != 1 || args[0].expression.kind != .LITERAL || (cast(*Code_Literal) args[0].expression).value_type != .STRING {
        return fail(w, call, "sql(...) takes one string literal");
    }
    text := (cast(*Code_Literal) args[0].expression)._string;
    b: String_Builder;
    i := 0;
    while i < text.count {
        c := text[i];
        if c == #char "'" {
            // A string in the SQL: copied as it is.
            j := i + 1;
            while j < text.count && text[j] != #char "'" j += 1;
            append(*b, slice(text, i, j + 1 - i));
            i = j + 1;
            continue;
        }
        if c != #char "%" {
            append(*b, c);
            i += 1;
            continue;
        }
        i += 1;
        if i >= text.count return fail(w, call, "sql(...): a % at the end. Write %% for a percent sign");
        if text[i] == #char "%" {
            append(*b, #char "%");
            i += 1;
            continue;
        }
        expression: string;
        if text[i] == #char "(" {
            depth := 1;
            start := i + 1;
            i += 1;
            while i < text.count && depth > 0 {
                if text[i] == #char "(" depth += 1;
                if text[i] == #char ")" depth -= 1;
                i += 1;
            }
            if depth != 0 return fail(w, call, "sql(...): a %( that is never closed");
            expression = slice(text, start, i - 1 - start);
        } else {
            start := i;
            while i < text.count && is_word_character(text[i]) i += 1;
            if start == i return fail(w, call, "sql(...): % must be followed by a name or (expression). Write %% for a percent sign");
            expression = slice(text, start, i - start);
        }
        if begins_with(expression, "it.") {
            path := slice(expression, 3, expression.count - 3);
            column := find_column(w, path);
            if !column {
                message := tprint("% has no column `%`", w.info.name, path);
                similar := closest_column(w, path);
                if similar message = tprint("%. Did you mean `%`?", message, similar);
                return fail(w, call, message);
            }
            append(*b, column_text(w, column));
        } else {
            p: Filter_Parameter;
            p.text = expression;
            p.use = .BITS;
            p.node = call;
            p.nullable_allowed = true;
            if is_plain_path(expression) array_add(*p.names, expression);
            array_add(*w.parameters, p);
            append(*b, "?");
        }
    }
    out: Operand;
    out.kind = .ANY;
    out.text = tprint("(%)", builder_to_string(*b));
    out.node = call;
    return out;
}

is_plain_path :: (text: string) -> bool {
    if !text.count return false;
    for 0..text.count - 1 if !is_word_character(text[it]) return false;
    return true;
}

closest_column :: (w: *Filter_Walk, path: string) -> string {
    best := "";
    best_distance := 3;
    for w.columns {
        distance := edit_distance(path, it.short);
        if distance < best_distance {
            best = it.short;
            best_distance = distance;
        }
    }
    return best;
}

edit_distance :: (a: string, b: string) -> int {
    row := NewArray(b.count + 1, int,, temp);
    for j: 0..b.count row[j] = j;
    for i: 1..a.count {
        previous := row[0];
        row[0] = i;
        for j: 1..b.count {
            current := row[j];
            cost := ifx a[i - 1] == b[j - 1] then 0 else 1;
            row[j] = min(min(row[j] + 1, row[j - 1] + 1), previous + cost);
            previous = current;
        }
    }
    return row[b.count];
}

// ---- Parameter checks: these run in the generated code, where the parameter's type is known ------------------------

// One check, called from a `#run` in the generated code.
// Whether a `from` can be given where a `to` is wanted, losing nothing.
fits :: (from: *Type_Info, to: *Type_Info) -> bool {
    if from == to return true;
    if from.type == .ARRAY && to.type == .ARRAY {
        a := cast(*Type_Info_Array) from;
        b := cast(*Type_Info_Array) to;
        return b.array_type == .VIEW && a.element_type == b.element_type;
    }
    if from.type != .INTEGER || to.type != .INTEGER return false;
    a := cast(*Type_Info_Integer) from;
    b := cast(*Type_Info_Integer) to;
    if a.signed == b.signed return a.runtime_size <= b.runtime_size;
    return !a.signed && a.runtime_size < b.runtime_size;
}

wanted_enum :: (class: Value_Class) -> bool { return class == .ENUM || class == .FLAGS; }

// Types that generated code refers to by number, since not every one has a name it could use.
types_in_filters: [..] *Type_Info;

type_number :: (type: *Type_Info) -> int {
    if !type return -1;
    for types_in_filters if it == type return it_index;
    push_allocator(context.default_allocator);    // Kept: see columns_for_checks.
    array_add(*types_in_filters, type);
    return types_in_filters.count - 1;
}

check_parameter :: (actual: *Type_Info, T: Type, column_member: string, expected: Value_Class, numeric: bool, nullable_allowed: bool, list: bool, file: string, line: int, character: int, text: string, context_text: string, json_type: int, single: Single, stays_single: bool) {
    column: *Model_Column;
    if column_member {
        // By name, since a filter on an Orm_Partial can name a column of the whole table.
        for * columns_for_checks(cast(*Type_Info_Struct) T) if it.member == column_member column = it;
        if !column && is_partial(T) {
            parent := partial_parent(T);
            for * columns_for_checks(cast(*Type_Info_Struct) parent) if it.member == column_member column = it;
        }
    }
    problem := parameter_problem(actual, column, expected, numeric, nullable_allowed, list, text, context_text, ifx json_type >= 0 then types_in_filters[json_type], single, stays_single);
    if problem compiler_report(file, line, character, problem);
}

// `-5`, or a cast: what says itself that it's a negative number.
says_its_sign :: (node: *Code_Node) -> bool {
    if node.kind == .CAST return true;
    if node.kind == .UNARY_OPERATOR return (cast(*Code_Unary_Operator) node).operator_type == #char "-";
    return node.kind == .LITERAL && begins_with(expression_text(node), "-");
}

// An untyped constant, of which all that's left is its bits. `signed`: it's written as `~5`, which is -6 where an s64 is wanted.
check_constant :: (value: s64, below_zero: bool, why: string, signed: bool, says_its_sign: bool, file: string, line: int, character: int, text: string, context_text: string) {
    if value >= 0 || signed return;
    // On the official compiler, 2^63 is below zero here (probe constant_too_large, official compiler probe report, round 11, 2026-12-12, linux-x64).
    // So there, a constant that doesn't say that it's negative is taken for one that's too large.
    #if #exists(BUILD_OS) { if below_zero return; } else { if says_its_sign return; }
    place := ifx context_text then tprint("In `%`, ", context_text) else "";
    number := cast,no_check(u64) value;
    hint := ifx value >= -0x8000_0000 then tprint(". If % is what is meant, write that, or cast(s64)", value) else "";
    compiler_report(file, line, character, tprint("%1`%2` is %3, and %4%5", place, text, number, why, hint));
}

check_not_below_zero :: (below_zero: bool, file: string, line: int, character: int, text: string) {
    if below_zero compiler_report(file, line, character, tprint("`%` is below zero, and this is compared with a u64 or written to one, so it can't be one. For its bits, use a u64: cast,no_check(u64)", text));
}

parameter_problem :: (actual: *Type_Info, column: *Model_Column, expected: Value_Class, numeric: bool, nullable_allowed: bool, list: bool, text: string, context_text: string, json: *Type_Info, single: Single, stays_single: bool) -> string {
    a := actual;
    if expected == .JSON {
        // The value of a whole @json column.
        if is_poly(a, type_info(Orm_Nullable(int))) && column.nullable a = (cast(*Type_Info_Struct) a).members[0].type;
        if fits(a, column.value_type) return "";
        return tprint("`%` is a %, and `%` is a %", text, type_text(actual), column.member, type_text(column.type));
    }
    if list {
        if a.type != .ARRAY return tprint("`%` is a %, and a list here must be an array", text, type_text(a));
        a = (cast(*Type_Info_Array) a).element_type;
    }
    if is_poly(a, type_info(Orm_Nullable(int))) {
        if !nullable_allowed {
            what := ifx context_text then tprint("In `%`, ", context_text) else "";
            return tprint("%`%` is an Orm_Nullable, and SQL's `= NULL` matches nothing, so an empty one would never find the NULL rows. Use is_same(a, b) for that, or compare with .value", what, text);
        }
        a = (cast(*Type_Info_Struct) a).members[0].type;
    }

    wanted := expected;
    if expected == .NONE && !json return "";

    described := ifx column then tprint("`%` (%)", column.member, type_text(column.value_type)) else class_text(expected);

    mismatch :: (text: string, a: *Type_Info, described: string) -> string {
        return tprint("`%` is a %, which cannot be compared with %", text, type_text(a), described);
    }

    base := a;
    while base.type == .VARIANT base = (cast(*Type_Info_Variant) base).variant_of;

    if json {
        if base.type == .INTEGER && is_u64(base) {
            return tprint("`%` is a u64, and SQLite has no integers of 2^63 or more, so comparing one with a value inside JSON could find the wrong rows. If it's smaller, use cast(s64)", text);
        }
        if (wanted_enum(expected) || expected == .ID) && a != json && !(expected == .FLAGS && base.type == .INTEGER) && !(expected == .ID && !is_poly(a, type_info(Orm_Id(Orm_Nullable(int))))) {
            return mismatch(text, a, type_text(json));
        }
        if expected == .ID {
            text_key := id_key_type(json).type == .STRING;
            if a == json || base.type == (ifx text_key then Type_Info_Tag.STRING else .INTEGER) return "";
            return mismatch(text, a, type_text(json));
        }
    }

    if expected == .NONE {
        // A value in an Orm_Json, which can be anything. What an enum is there, its name or its number, isn't known.
        if base.type == .INTEGER || base.type == .BOOL || base.type == .STRING return "";
        if base.type == .FLOAT return ifx base.runtime_size == 4 then float32_for_any_json_message(text) else "";
        return tprint("`%` is a %, and a value in an Orm_Json is compared with a number, a text or a bool", text, type_text(a));
    }

    // A column of a special type wants that exact type.
    if column && column.class == .SPECIAL {
        if a != column.value_type return mismatch(text, a, described);
        return "";
    }

    if wanted == {
        case .INT;
            if numeric && base.type == .FLOAT {
                // Fine for arithmetic: (it.age + x), unless it can't be exact.
                if base.runtime_size == 4 return float32_message(text);
                return "";
            }
            if base.type == .INTEGER return "";
            if is_poly(a, type_info(Orm_Id(Orm_Nullable(int)))) && id_key_type(a).type != .STRING return "";
            return mismatch(text, a, described);
        case .FLOAT;
            if single == .JSON && (base.type == .FLOAT || base.type == .INTEGER) {
                if base.type == .FLOAT && base.runtime_size == 4 return "";
                if base.type == .INTEGER && base.runtime_size <= 2 return "";    // Each is a float32.
                return tprint("`%` is a %, and it's compared with a float32 inside JSON, which is stored as its shortest decimal, such as 0.1. Give it a float32", text, type_text(a));
            }
            if base.type == .INTEGER return "";
            if base.type == .FLOAT {
                if single == .EXACT && stays_single && base.runtime_size != 4 return tprint("`%` is a %, and what it takes the place of is a float32. Give it one of those", text, type_text(a));
                if base.runtime_size == 4 && single != .EXACT return float32_message(text);
                return "";
            }
            return mismatch(text, a, described);
        case .BOOL;
            if base.type == .BOOL return "";
            return mismatch(text, a, described);
        case .TEXT;
            if base.type == .STRING return "";
            if is_poly(a, type_info(Orm_Id(Orm_Nullable(int)))) && id_key_type(a).type == .STRING return "";
            if numeric && base.type == .ARRAY && (cast(*Type_Info_Array) base).element_type == type_info(u8) return "";
            return mismatch(text, a, described);
        case .BLOB;
            if base.type == .ARRAY && (cast(*Type_Info_Array) base).element_type.type != .STRUCT return "";
            return mismatch(text, a, described);
        case .ID;
            if column && a == column.value_type return "";
            if column && column.sql_type == "TEXT" {
                if base.type == .STRING return "";
            } else {
                if base.type == .INTEGER return "";
            }
            return mismatch(text, a, described);
        case .ENUM; #through;
        case .FLAGS;
            if column {
                if a == column.value_type return "";
                if wanted == .FLAGS && base.type == .INTEGER return "";
                return mismatch(text, a, described);
            }
            if base.type == .ENUM || base.type == .INTEGER return "";
            return mismatch(text, a, described);
    }
    return "";
}

float32_message :: (text: string) -> string {
    return tprint("`%` is a float32, and it would be compared as a float64, so 0.1 would not equal 0.1. Use cast(float64), or declare it float64", text);
}

float32_for_any_json_message :: (text: string) -> string {
    return tprint("`%` is a float32. In an Orm_Json, a float32 of 0.1 was stored as 0.1, and as a float64 this is 0.10000000149011612, so it wouldn't be found. Declare it float64", text);
}

// ---- What the macros insert ----------------------------------------------------------------------------------------

report_walk :: (w: *Filter_Walk, fallback: Code) {
    if w.problem_node compiler_report(w.problem, make_location(w.problem_node));
    else report_at_call(w.problem, fallback);
}

// Walks a filter. "" sql means there is no WHERE. `required` is the name of the bulk call that refuses to run with no
// filter, and `all_name` is what to use instead.
walk_filter :: (w: *Filter_Walk, where: Code, required: string, all_name: string) -> string {
    root := code_root(where);
    if swallowed_context_argument(w, root) return "";
    if is_literal_true(root) {
        if required {
            fail(w, root, tprint("% with `true` would touch every row. Say so with %", required, all_name));
        }
        return "";
    }
    if !mentions_it(root) && !sql_call_name(root) {
        fail(w, root, tprint("This filter never mentions `it`, so it says nothing about the row. Write it.column, as in `it.age > 3`"));
        return "";
    }
    result := walk(w, root);
    if w.problem || !as_scalar(w, *result) return "";
    if result.kind == .ANY return result.text;
    if result.kind != .VALUE || result.class != .BOOL {
        fail(w, root, tprint("A filter must be true or false, and `%` is %", display_text(root), class_text(result.class)));
        return "";
    }
    return result.text;
}

// `#code it.age > 3,, temp` parses with the `,,` inside the #code, and only the `temp` comes through. There's nothing to
// recover, so say what to write instead of complaining about the `temp`.
swallowed_context_argument :: (w: *Filter_Walk, root: *Code_Node) -> bool {
    is_temp := root && root.kind == .IDENT && (cast(*Code_Ident) root).name == "temp";
    is_assignment := root && root.kind == .BINARY_OPERATOR && (cast(*Code_Binary_Operator) root).operator_type == #char "=" && (cast(*Code_Binary_Operator) root).left.kind == .IDENT;
    if !is_temp && !is_assignment return false;
    fail(w, root, "`,,` right after a #code goes inside the #code, and the filter is lost. Put the #code in parentheses: select(db, T, (#code it.age > 3),, temp)");
    return true;
}

is_literal_true :: (node: *Code_Node) -> bool {
    if !node || node.kind != .LITERAL return false;
    literal := cast(*Code_Literal) node;
    return literal.value_type == .BOOLEAN && literal._s64 != 0;
}

is_no_order :: (node: *Code_Node) -> bool {
    return !node || (node.kind == .LITERAL && (cast(*Code_Literal) node).value_type == .POINTER);
}

// `it.age`, `desc(it.age)`, or an array of those, as ORDER BY terms. `descending` flips the ones that don't say.
walk_order :: (w: *Filter_Walk, order_by: Code, descending: bool) -> string {
    root := code_root(order_by);
    if is_no_order(root) return "";
    if swallowed_context_argument(w, root) return "";
    terms: [..] *Code_Node;
    if root.kind == .LITERAL && (cast(*Code_Literal) root).value_type == .ARRAY {
        for (cast(*Code_Literal) root).array_literal_info.array_members array_add(*terms, it);
    } else {
        array_add(*terms, root);
    }
    b: String_Builder;
    for term: terms {
        if it_index append(*b, ", ");
        node := term;
        direction := ifx descending then " DESC" else "";
        if node.kind == .PROCEDURE_CALL {
            call := cast(*Code_Procedure_Call) node;
            name := "";
            if call.procedure_expression.kind == .IDENT name = (cast(*Code_Ident) call.procedure_expression).name;
            if name == "desc" || name == "asc" {
                if call.arguments_unsorted.count != 1 {
                    fail(w, node, tprint("%: takes one column", name));
                    return "";
                }
                direction = ifx name == "desc" then " DESC" else " ASC";
                node = call.arguments_unsorted[0].expression;
            }
        }
        if !mentions_it(node) && !sql_call_name(node) {
            fail(w, node, tprint("`%` does not mention `it`. Order by a column, as in `it.age`", display_text(node)));
            return "";
        }
        operand := walk(w, node);
        if w.problem || !need_order(w, *operand, node) return "";
        print_to_builder(*b, "%1%2", operand.text, direction);
    }
    return builder_to_string(*b);
}

// The right side of `it.prefs = ...`, where it is a whole @json column: another such column, or a value from the caller's code, which
// is bound as its JSON text. A literal is too, since SQL's own spelling of it isn't JSON.
json_assignment :: (w: *Filter_Walk, target: Operand, assign: *Code_Binary_Operator, compound: string) -> string {
    if compound {
        fail(w, assign, tprint("%.% is JSON: set it with =", w.info.name, target.column.member));
        return "";
    }
    if mentions_it(assign.right) || sql_call_name(assign.right) {
        value := walk(w, assign.right);
        if w.problem return "";
        if value.kind == .ANY && !value.any_json return value.text;    // sql(...): the writer's own.
        if value.any_json && !value.derived && target.column.value_type == type_info(Json.Orm_Json) return value.any_json;    // Not its value: that of "a" is a, which isn't JSON.
        if value.class == .JSON && value.column && value.column.value_type == target.column.value_type && (target.column.nullable || !value.column.nullable) return value.text;
        fail(w, assign.right, tprint("%.% is JSON, so it can be set to a value from your code or to another @json column of its type, and `%` is neither", w.info.name, target.column.member, display_text(assign.right)));
        return "";
    }
    value := new_parameter(w, assign.right);
    p := *w.parameters[value.parameter];
    p.binding = .JSON;
    p.expected = .JSON;
    p.column = target.column;
    p.nullable_allowed = true;
    return "?";
}

// `it.age = x;` or a block of them, or `it.age += x`, as the body of UPDATE SET.
walk_assignments :: (w: *Filter_Walk, set: Code) -> string {
    root := code_root(set);
    statements: [..] *Code_Node;
    if root.kind == .BLOCK {
        for (cast(*Code_Block) root).statements array_add(*statements, it);
    } else {
        array_add(*statements, root);
    }
    b: String_Builder;
    written := 0;
    for statement: statements {
        if statement.kind != .BINARY_OPERATOR {
            fail(w, statement, tprint("`%` is not an assignment. Write `it.column = value`", display_text(statement)));
            return "";
        }
        assign := cast(*Code_Binary_Operator) statement;
        op := assign.operator_type;
        compound := "";
        if op == {
            case #char "=";
            case .PLUS_ASSIGN;  compound = "+";
            case .MINUS_ASSIGN; compound = "-";
            case .TIMES_ASSIGN; compound = "*";
            case .DIV_ASSIGN;   compound = "/";
            case;
                fail(w, statement, tprint("`%` is not an assignment. Write `it.column = value`", display_text(statement)));
                return "";
        }
        vector := find_vector_member(w.info, it_path(assign.left));
        if vector {
            if !w.allow_vector_sets {
                fail(w, assign.left, tprint("%.% is a @vector member, and only update_where and update_all can set one. upsert writes the vector of the row given", w.info.name, vector.member));
                return "";
            }
            if op != #char "=" {
                fail(w, statement, tprint("%.% is a vector: set it with =", w.info.name, vector.member));
                return "";
            }
            if mentions_it(assign.right) || sql_call_name(assign.right) {
                fail(w, assign.right, tprint("%.% can only be set to a value from your code, a [%] float32", w.info.name, vector.member, vector.dimensions));
                return "";
            }
            value := new_parameter(w, assign.right);
            w.parameters[value.parameter].binding = .VECTOR;
            w.parameters[value.parameter].vector = vector;
            array_add(*w.vector_sets, value.parameter);
            continue;
        }
        target := walk_column(w, assign.left);
        if w.problem return "";
        if !target.column || target.json {
            fail(w, assign.left, "Only a whole column can be assigned here");
            return "";
        }
        if target.class == .JSON && !is_no_order(assign.right) {
            value := json_assignment(w, target, assign, compound);
            if w.problem return "";
            if written append(*b, ", ");
            written += 1;
            print_to_builder(*b, "% = %", target.text, value);
            continue;
        }
        if compound == "/" && target.unsigned_bits {
            fail(w, statement, unsigned_bits_problem(*target, "what this gives would be wrong"));
            return "";
        }
        w.assigning = true;
        value := walk(w, assign.right);
        if compound && value.kind == .ANY need_number_in_json(w, *value);
        w.assigning = false;
        if w.problem return "";
        if value.kind == .NULL {
            if !target.column.nullable {
                fail(w, statement, tprint("%.% is not Orm_Nullable, so it cannot be set to null", w.info.name, target.column.member));
                return "";
            }
        } else {
            if compound target.unsigned_bits = false;    // `it.n += -5` is right in bits.
            if !unify(w, *target, *value, statement) return "";
            if value.kind == .PARAMETER {
                p := *w.parameters[value.parameter];
                p.nullable_allowed = true;
                p.must_fit = true;
                if p.use != .BITS p.use = ifx compound then Integer_Use.COUNTED else .ASSIGNED;
            }
            if value.is_number && target.single == .EXACT value.text = float_literal_sql(cast(float64) cast(float32) value.number);
            if value.integer_literal && !compound && ((target.class == .INT && !is_u64(target.column.value_type)) || target.class == .FLAGS) {
                low, high := stored_range(target.column);
                number := (cast(*Code_Literal) value.node)._s64;
                if number < low || number > high {
                    fail(w, statement, tprint("% doesn't fit in %.%, a %, so the row couldn't be read again", number, w.info.name, target.column.member, type_text(target.column.value_type)));
                    return "";
                }
            }
        }
        if written append(*b, ", ");
        written += 1;
        text := value.text;
        if compound text = tprint("(% % %)", target.text, compound, value.text);
        if target.single == .EXACT && (compound || (value.kind == .VALUE && value.single != .EXACT && !value.is_number)) text = rounded_to_single(text);
        if !compound && (value.any_json || (value.json && target.class == .ENUM)) {    // The ORM itself stores an enum without a name in JSON as its number.
            text = checked_any_json(w, *target, text, statement);
            if w.problem return "";
        } else if needs_a_look(*target, *value, compound.count > 0) text = checked_for_member(text, target.column, tprint("%.%", table_name(type_of_info(w.info)), target.column.name));
        print_to_builder(*b, "% = %", target.text, text);
    }
    return builder_to_string(*b);
}

// The nearest float32 to a float64, in SQL, which has only those. Without it, `it.ratio = it.ratio / 3` would store a number that no float32 is
// equal to, so nothing would find it, not even the value that is read from it. This is Veltkamp's splitting: 2^29 + 1 leaves 24 bits.
// Below 1.2e-38, where a float32 has fewer, it leaves too many. Of infinity it would make a NULL.
// What is too large for a float32 is infinity there, as it is when it's read.
rounded_to_single :: (text: string) -> string {
    ROUNDED :: "coalesce(orm_x * 536870913.0 - (orm_x * 536870913.0 - orm_x), orm_x)";
    return tprint("(SELECT CASE WHEN abs(orm_x) >= 3.40282356779733661e+38 THEN orm_x * 9e999 ELSE % END FROM (SELECT % AS orm_x))", ROUNDED, text);
}

// Could what is assigned be a number that the member can't hold, so that the row couldn't be read again? Parameters and what is written out are
// looked at elsewhere.
needs_a_look :: (target: *Operand, value: *Operand, compound: bool) -> bool {
    if target.class != .INT && target.class != .ID && target.class != .FLAGS return false;
    if is_text_id(target) return false;
    if target.class == .FLAGS {
        if enum_info(target.column.value_type).internal_type.runtime_size == 8 return false;
        return value.kind == .VALUE && value.derived;    // `it.flags | 256`
    }
    if compound return true;
    if value.kind != .VALUE || value.is_number return false;
    if value.class != .INT || !value.column || value.derived || value.json return !(value.class == .ID && !value.derived && target.class == .ID);
    low, high := integer_range(target.column.value_type);
    least, most := integer_range(value.column.value_type);
    if is_u64(target.column.value_type) low = S64_MIN;    // A u64, or a smaller one that is never below zero: see may_be_negative.
    return least < low || most > high;
}

checked_for_member :: (text: string, c: *Model_Column, label: string) -> string {
    low, high := stored_range(c);
    outside := "orm_x <> CAST(orm_x AS INTEGER)";
    if low != S64_MIN || high != S64_MAX outside = tprint("% OR orm_x < % OR orm_x > %", outside, low, high);
    why := tprint("does not fit in a %", type_text(c.value_type));
    if c.class == .INT && is_u64(c.value_type) why = "is outside SQLite''s integers, which it counts with for a u64 stored as its bits too";
    return error_where(text, outside, label, why);
}

// SQLite has no way to raise an error in an UPDATE but a function that fails, and the path of a JSON function is in its message: see with_sql.
// `why` is SQL text already.
error_where :: (text: string, bad: string, label: string, why: string) -> string {
    message := replace(tprint("%: the value ", label), "'", "''",, temp);
    return tprint("(SELECT CASE WHEN % THEN json_extract('{}', 'orm: %' || orm_x || ' %') ELSE orm_x END FROM (SELECT % AS orm_x))", bad, message, why, text);
}

// What an Orm_Json holds, for a column: it may be any number or text, and the row has to be readable afterwards. NULL is the column's own matter.
checked_any_json :: (w: *Filter_Walk, target: *Operand, text: string, statement: *Code_Node) -> string {
    c := target.column;
    bad := "";
    if c.class == {
        case .TEXT; return text;    // Of a number or an object, its text.
        case .FLOAT; bad = "typeof(orm_x) NOT IN ('integer', 'real', 'null')";
        case .INT; #through;
        case .FLAGS; #through;
        case .ID;
            if c.class == .ID && c.sql_type == "TEXT" return text;
            low, high := stored_range(c);
            bad = "typeof(orm_x) NOT IN ('integer', 'real', 'null') OR orm_x <> CAST(orm_x AS INTEGER)";
            if low != S64_MIN || high != S64_MAX bad = tprint("% OR orm_x < % OR orm_x > %", bad, low, high);
        case .BOOL; bad = "orm_x NOT IN (0, 1)";
        case .ENUM;
            b: String_Builder;
            append(*b, "orm_x NOT IN (");
            info := enum_info(c.value_type);
            for info.names {
                if it_index append(*b, ", ");
                if c.as_text print_to_builder(*b, "'%'", it);
                else         print_to_builder(*b, "%", info.values[it_index]);
            }
            append(*b, ")");
            bad = builder_to_string(*b);
        case .SPECIAL;
            if c.value_type == type_info(Apollo_Time) bad = "typeof(orm_x) NOT IN ('integer', 'real', 'null') OR orm_x <> CAST(orm_x AS INTEGER)";
    }
    if !bad {
        fail(w, statement, tprint("%.% is a %, and what an Orm_Json holds can't be checked to be one. Read it, and set the column to a value from your code, or use sql(\"...\")", w.info.name, c.member, type_text(c.value_type)));
        return "";
    }
    return error_where(text, bad, tprint("%.%", table_name(type_of_info(w.info)), c.name), tprint("does not fit in a %", type_text(c.value_type)));
}

// What a column of this member may hold. Of enum_flags, what their integer may.
stored_range :: (c: *Model_Column) -> low: s64, high: s64 {
    if c.class == .FLAGS {
        low, high := integer_range(enum_info(c.value_type).internal_type);
        return low, high;
    }
    low, high := integer_range(c.value_type);
    return low, high;
}

// A Jai string literal holding `text`.
quoted :: (text: string) -> string {
    b: String_Builder;
    append(*b, "\"");
    for i: 0..text.count - 1 {
        c := text[i];
        if c == {
            case #char "\""; append(*b, "\\\"");
            case #char "\\"; append(*b, "\\\\");
            case #char "\n"; append(*b, "\\n");
            case #char "\r"; append(*b, "\\r");
            case #char "\t"; append(*b, "\\t");
            case 0;          append(*b, "\\0");
            case;            append(*b, c);
        }
    }
    append(*b, "\"");
    return builder_to_string(*b);
}

// Inserts: the SQL, the parameters as locals evaluated once in the caller's scope, a compile-time check of each, a
// prepared statement in `s` with its bindings done, and `err`.
statement_code :: (w: *Filter_Walk, sql: string, conn := "conn", first_parameter := 1) -> string {
    b: String_Builder;
    print_to_builder(*b, "SQL :: %;\n", quoted(sql));
    for w.parameters append_parameter(*b, it, it_index, w);
    print_to_builder(*b, "s, err := orm_prepare(%, SQL);\n", conn);
    append_binds(*b, w, 0, w.parameters.count, first_parameter);
    return builder_to_string(*b);
}

// Binds parameters `from` to `to - 1`, but not the VECTOR ones, which aren't in the SQL, numbering from `first`.
append_binds :: (b: *String_Builder, w: *Filter_Walk, from: int, to: int, first: int) {
    position := first;
    for i: from..to - 1 {
        p := w.parameters[i];
        if p.binding == .VECTOR continue;
        append_bind(b, w, p, i, position);
        position += 1;
    }
}

// `5`, `-5`, `"text"`, `.NAME`, `.[1, 2]`: what takes its type from where it stands.
is_written_out :: (node: *Code_Node) -> bool {
    if node.kind == .LITERAL return true;
    if dot_name(node) return true;
    if node.kind == .UNARY_OPERATOR return is_written_out((cast(*Code_Unary_Operator) node).subexpression);
    if node.kind != .BINARY_OPERATOR return false;
    b := cast(*Code_Binary_Operator) node;
    if b.operator_type == #char "." return !b.left;
    return b.operator_type == #char "|" && is_written_out(b.left) && is_written_out(b.right);
}

// `~5`, where it isn't for a u64 or a float, which would make 2^64-6 of it.
is_signed_complement :: (p: Filter_Parameter) -> bool {
    if p.node.kind != .UNARY_OPERATOR || (cast(*Code_Unary_Operator) p.node).operator_type != #char "~" return false;
    type := p.json_type;
    if !type && p.column type = p.column.value_type;
    if type && (is_u64(type) || is_float(type)) return false;
    return p.expected != .FLOAT || p.numeric;
}

// What checks a parameter's type does it here, where the type has a name. In the inserted code itself, the official compiler says of `P0` in
// `#run f(type_of(P0))` and `#assert type_of(P0)` that it's used before its declaration (official compiler library trial report, round 12, 2026-12-12,
// linux-x64).
check_parameter_of :: inline (value: *$V, $T: Type, $column_member: string, $expected: Value_Class, $numeric: bool, $nullable_allowed: bool, $list: bool, $file: string, $line: int, $character: int, $text: string, $context_text: string, $json_type: int, $single: Single, $stays_single: bool) {
    #run check_parameter(type_info(V), T, column_member, expected, numeric, nullable_allowed, list, file, line, character, text, context_text, json_type, single, stays_single);
}

check_vector_parameter_of :: inline (value: *$V, $dimensions: int, $member: string, $file: string, $line: int, $character: int, $text: string) {
    #run check_vector_parameter(type_info(V), dimensions, member, file, line, character, text);
}

// For a whole @json column: what was given, as the member's type. If it isn't one, check_parameter says so.
take_json_value :: inline (out: *$M, given: *$G) {
    NULLABLE :: #run is_poly(type_info(M), type_info(Orm_Nullable(int)));
    #if M == G {
        out.* = given.*;
    } else #if NULLABLE {
        FITS :: #run fits(type_info(G), type_info(type_of(out.value)));
        #if FITS { out.value = given.*; out.has_value = true; }
    } else {
        FITS :: #run fits(type_info(G), type_info(M));
        #if FITS out.* = given.*;
    }
}

// `.NAME`, with nothing before the dot: its name. How the syntax tree holds one isn't the same on both compilers.
dot_name :: (node: *Code_Node) -> string {
    if !node return "";
    if node.kind == .BINARY_OPERATOR {
        b := cast(*Code_Binary_Operator) node;
        if b.operator_type != #char "." || b.left || !b.right || b.right.kind != .IDENT return "";
        return (cast(*Code_Ident) b.right).name;
    }
    text := trim(expression_text(node), "() \n");
    if text.count < 2 || text[0] != #char "." return "";
    name := slice(text, 1, text.count - 1);
    for i: 0..name.count - 1 {
        if !is_word_character(name[i]) || name[i] == #char "." return "";
        if !i && name[i] >= #char "0" && name[i] <= #char "9" return "";    // `.5`
    }
    return name;
}

append_parameter :: (b: *String_Builder, p: Filter_Parameter, index: int, w: *Filter_Walk) {
    location := make_location(p.node);
    file := location.fully_pathed_filename;
    for p.names {
        print_to_builder(b, "#if #insert,scope(call) %1 {} else { #run compiler_report(%2, %3, %4, %5); }\n",
                         quoted(tprint("#exists(%);", it)), quoted(file), location.line_number, location.character_number,
                         quoted(tprint("Unknown name `%` in this filter", it)));
    }
    // Text given to #insert ends in a semicolon for the official compiler, also where it's an expression.
    value := quoted(tprint("%;", p.text));
    literal := p.binding == .JSON && is_written_out(p.node);
    if literal {
        // Its type is the member's, as it would be in a struct literal.
        print_to_builder(b, "P%1: type_of((cast(*T) null).%2%3) = (#insert,scope(call) %4);\n", index, p.column.member, ifx p.column.nullable then ".value" else "", value);
    } else if p.binding == .JSON {
        // An Orm_Nullable as it is, and anything else as the member's type, so that an array can be given for a view.
        member := tprint("(cast(*T) null).%", p.column.member);
        print_to_builder(b, "GIVEN%1 := (#insert,scope(call) %2);\nP%1: type_of(%3);\ntake_json_value(*P%1, *GIVEN%1);\n", index, value, member);
    } else {
        print_to_builder(b, "P%1 := (#insert,scope(call) %2);\n", index, value);
    }
    if p.binding == .VECTOR {
        print_to_builder(b, "check_vector_parameter_of(*P%1, %2, %3, %4, %5, %6, %7);\n", index, p.vector.dimensions,
                         quoted(tprint("%.%", w.info.name, p.vector.member)), quoted(file), location.line_number, location.character_number, quoted(display_text(p.node)));
        return;
    }
    // A constant of 2^63 or more, such as `1 << 63`, turns into a negative s64 as soon as it has a type. Before that it isn't below zero.
    // For bits that's what is wanted, but not in JSON, where a number has none.
    counts := p.use != .BITS && p.binding != .VECTOR && (p.expected == .INT || p.expected == .FLOAT || p.expected == .ID);
    stored_json := p.binding == .JSON && p.column.value_type.type == .INTEGER && !is_u64(p.column.value_type);
    if p.json_type || counts || stored_json {
        why := "SQLite has no integers of 2^63 or more, so nothing here can be one. For the bits of a number, use a @u64_bits member";
        if p.json_type why = "SQLite has no integers of 2^63 or more, so a value inside JSON can't be compared with one: what it found would be wrong";
        if stored_json why = tprint("`%` is a %, so it can't be one", p.column.member, type_text(p.column.value_type));
        print_to_builder(b, "#if is_constant(#insert,scope(call) %2) { CONSTANT_%1 :: (#insert,scope(call) %2);\n#if type_of(CONSTANT_%1) == s64 { #run check_constant(cast,no_check(s64) (#insert,scope(call) %2), (#insert,scope(call) %2) < 0, ", index, value);
        print_to_builder(b, "%, %, %, %, %, %, %, %); } }\n", quoted(why), is_signed_complement(p), says_its_sign(p.node), quoted(file), location.line_number, location.character_number, quoted(display_text(p.node)), quoted(p.context_text));
    }
    if p.unsigned && p.binding != .LIST {
        print_to_builder(b, "IS_CONSTANT_%1 :: is_constant(#insert,scope(call) %2);\n#if IS_CONSTANT_%1 { UNSIGNED_%1 :: (#insert,scope(call) %2);\n#if type_of(UNSIGNED_%1) == s64 { #run check_not_below_zero((#insert,scope(call) %2) < 0, ", index, value);
        print_to_builder(b, "%, %, %, %); } }\n", quoted(file), location.line_number, location.character_number, quoted(display_text(p.node)));
    }
    column_member := ifx p.column then p.column.member else "";
    if p.column && p.column.inside_json column_member = "";    // Not a column of its own.
    print_to_builder(b, "check_parameter_of(*%1, T, %2, .%3, %4, %5, %6, %7, %8, %9, ",
                     ifx p.binding == .JSON && !literal then tprint("GIVEN%", index) else tprint("P%", index), quoted(column_member), p.expected, p.numeric, p.nullable_allowed, p.binding == .LIST, quoted(file), location.line_number, location.character_number);
    print_to_builder(b, "%, %, %, .%, %);\n", quoted(display_text(p.node)), quoted(p.context_text), type_number(p.json_type), p.single, p.stays_single);
}

append_bind :: (b: *String_Builder, w: *Filter_Walk, p: Filter_Parameter, index: int, position: int) {
    if p.binding == {
        case .VALUE;
            if p.single == .JSON || (p.single == .EXACT && p.use == .ASSIGNED) {
                print_to_builder(b, "if !err.kind err = bind_single(s, %1, P%2, .%3, %4, %5);\n", position, index, p.single, p.use == .ASSIGNED, quoted(display_text(p.node)));
                return;
            }
            if p.column && p.column.inside_json && (p.expected == .ENUM || p.expected == .FLAGS) {
                print_to_builder(b, "if !err.kind err = bind_enum_in_json(s, %1, P%2, %3);\n", position, index, quoted(display_text(p.node)));
                return;
            }
            if p.unsigned {
                print_to_builder(b, "if !err.kind err = bind_for_bits(s, %1, P%2, %3, IS_CONSTANT_%2, %4);\n", position, index, p.must_fit, quoted(display_text(p.node)));
                return;
            }
            if p.expected == .FLAGS && p.must_fit {
                low, high := stored_range(p.column);
                print_to_builder(b, "if !err.kind err = bind_number(s, %1, P%2, .ASSIGNED, %3, %4, %5);\n", position, index, integer_text(low), high, quoted(tprint("%.%", table_name(type_of_info(w.info)), p.column.name)));
                return;
            }
            if p.use == .BITS || (p.expected != .INT && p.expected != .FLOAT && p.expected != .ID) {
                compared := p.use != .ASSIGNED && (p.json_type || p.expected != .NONE);    // The rest is in raw SQL, which is the writer's own.
                if compared print_to_builder(b, "if !err.kind err = bind_compared(s, %1, P%2, %3);\n", position, index, quoted(display_text(p.node)));
                else        print_to_builder(b, "if !err.kind err = bind_value(s, %1, P%2);\n", position, index);
                return;
            }
            low: s64 = S64_MIN;
            high: s64 = S64_MAX;
            label := display_text(p.node);
            if p.use == .ASSIGNED {
                label = tprint("%.%", table_name(type_of_info(w.info)), p.column.name);
                if p.expected == .INT || p.expected == .FLAGS low, high = stored_range(p.column);
            }
            print_to_builder(b, "if !err.kind err = bind_number(s, %1, P%2, .%3, %4, %5, %6);\n", position, index, p.use, integer_text(low), high, quoted(label));
        case .LIST;      print_to_builder(b, "if !err.kind err = bind_list(s, %1, P%2, %3, %4, %5);\n", position, index, p.use == .BITS, p.json_type != null, p.unsigned);
        case .ENUM_TEXT;
            if p.column && p.column.inside_json print_to_builder(b, "if !err.kind err = bind_json_enum(s, %1, P%2, .%3);\n", position, index, p.column.json_enums);
            else                                print_to_builder(b, "if !err.kind err = bind_enum_text(s, %1, P%2);\n", position, index);
        case .JSON;      print_to_builder(b, "if !err.kind err = bind_json(s, %1, P%2, %3);\n", position, index, quoted(tprint("%.%", table_name(type_of_info(w.info)), p.column.name)));
    }
}

// An integer for a u64's bits. A constant has them right by now: an untyped one of 2^63 or more is the negative s64 of its bits, and one
// below zero was refused. A variable below zero is no u64, and -0.5 is what no integer equals.
bind_for_bits :: (s: Sqlite_Stmt, index: int, value: $V, $must_fit: bool, $constant: bool, label: string) -> Sqlite_Error {
    SHAPE :: #run shape_of(type_info(V));
    #if SHAPE == .NULLABLE {
        if value.has_value return bind_for_bits(s, index, value.value, must_fit, constant, label);
    } else #if (SHAPE == .INT || SHAPE == .VARIANT) && !constant {
        if is_below_zero(value) {
            #if must_fit return orm_error(.MISMATCH, tprint("`%` is %, and a u64 is never below zero", label, value));
            return bind(s, index, -0.5);
        }
    }
    return bind_compared(s, index, value, label);
}

is_below_zero :: (value: $V) -> bool {
    SIGNED :: #run is_signed_integer(type_info(V));
    #if SIGNED return (cast(s64) value) < 0;
    else       return false;
}

is_signed_integer :: (t: *Type_Info) -> bool {
    base := t;
    while base.type == .VARIANT base = (cast(*Type_Info_Variant) base).variant_of;
    return base.type == .INTEGER && (cast(*Type_Info_Integer) base).signed;
}

// A number beside a float32: as the float that one is stored as.
bind_single :: (s: Sqlite_Stmt, index: int, value: $V, $single: Single, $assigned: bool, label: string) -> Sqlite_Error {
    SHAPE :: #run shape_of(type_info(V));
    #if SHAPE == .NULLABLE {
        if value.has_value return bind_single(s, index, value.value, single, assigned, label);
    } else #if SHAPE == .VARIANT {
        Base :: #run base_type(type_info(V));
        return bind_single(s, index, cast(Base) value, single, assigned, label);
    } else #if V == float32 && single == .JSON {
        #if !assigned { if is_not_a_number(value) return nan_error(label); }
        return bind(s, index, Json.float32_in_json(value));
    } else #if SHAPE == .FLOAT || SHAPE == .INT {
        #if !assigned { if is_not_a_number(value) return nan_error(label); }
        return bind(s, index, cast(float64) cast(float32) value);
    }
    return bind_value(s, index, value);
}

// SQLite has no NaN, and takes one for NULL. Beside a NULL `!=` and `!(a < b)` aren't true, as they are with a NaN. In an assignment it's NULL, as in an insert.
is_not_a_number :: (value: $V) -> bool {
    SHAPE :: #run shape_of(type_info(V));
    #if SHAPE == .FLOAT {
        if !(value == value) return true;
        return false;
    } else #if SHAPE == .VARIANT {
        Base :: #run base_type(type_info(V));
        return is_not_a_number(cast(Base) value);
    } else #if SHAPE == .NULLABLE {
        if value.has_value return is_not_a_number(value.value);
        return false;
    } else {
        return false;
    }
}

nan_error :: (label: string) -> Sqlite_Error {
    return orm_error(.MISMATCH, tprint("`%` is NaN, which SQLite has no number for, so nothing can be compared or worked out with it", label));
}

bind_compared :: (s: Sqlite_Stmt, index: int, value: $V, label: string) -> Sqlite_Error {
    if is_not_a_number(value) return nan_error(label);
    return bind_value(s, index, value);
}

// An enum that is stored in JSON as its number. One of 2^63 or more has a name if [has_top_bit] saw it, and is refused while compiling.
bind_enum_in_json :: (s: Sqlite_Stmt, index: int, value: $V, label: string) -> Sqlite_Error {
    SHAPE :: #run shape_of(type_info(V));
    #if SHAPE == .NULLABLE {
        if value.has_value return bind_enum_in_json(s, index, value.value, label);
    } else {
        if is_huge_enum(value) return huge_enum_error(label, cast,no_check(u64) value);
    }
    return bind_value(s, index, value);
}

is_huge_enum :: (value: $V) -> bool {
    #if #run is_unsigned_enum(type_info(V)) return cast,no_check(s64) value < 0;
    else return false;
}

is_unsigned_enum :: (t: *Type_Info) -> bool {
    base := t;
    while base.type == .VARIANT base = (cast(*Type_Info_Variant) base).variant_of;
    return base.type == .ENUM && !(cast(*Type_Info_Enum) base).internal_type.signed && base.runtime_size == 8;
}

huge_enum_error :: (label: string, value: u64) -> Sqlite_Error {
    return orm_error(.MISMATCH, tprint("`%` is %, which can't be compared with what is in JSON: SQLite's integers end at 2^63-1", label, value));
}

S64_MAX :: 0x7fff_ffff_ffff_ffff;
S64_MIN :: -S64_MAX - 1;

// `-9223372036854775808` as a literal is the minus of a number that doesn't fit.
integer_text :: (value: s64) -> string {
    return ifx value == S64_MIN then "S64_MIN" else tprint("%", value);
}

// The least and the largest of an integer type, as far as SQLite has integers for them.
integer_range :: (type: *Type_Info) -> low: s64, high: s64 {
    t := type;
    while t.type == .VARIANT t = (cast(*Type_Info_Variant) t).variant_of;
    if t.type != .INTEGER || t.runtime_size == 8 return S64_MIN, S64_MAX;
    bits := 8 * t.runtime_size;
    if (cast(*Type_Info_Integer) t).signed return -(1 << (bits - 1)), (1 << (bits - 1)) - 1;
    return 0, (1 << bits) - 1;
}

// Binds an integer for what it's used for, where its bits wouldn't do. Anything else as [bind_value] does.
bind_number :: (s: Sqlite_Stmt, index: int, value: $V, $use: Integer_Use, $low: s64, $high: s64, label: string) -> Sqlite_Error {
    SHAPE :: #run shape_of(type_info(V));
    #if SHAPE == .NULLABLE {
        if value.has_value return bind_number(s, index, value.value, use, low, high, label);
    } else #if SHAPE == .VARIANT {
        Base :: #run base_type(type_info(V));
        return bind_number(s, index, cast(Base) value, use, low, high, label);
    } else #if SHAPE == .INT {
        #if V == u64 {
            if value > cast(u64) S64_MAX {
                // Of the numbers from 2^63 on, SQLite has the floats, and it compares those with integers exactly.
                #if use == .COMPARED return bind(s, index, cast(float64) value);
                return orm_error(.MISMATCH, ifx use == .ASSIGNED
                    then tprint("%: the value % does not fit in SQLite's integers, which end at 2^63-1", label, value)
                    else tprint("`%` is %, which can't be used here: SQLite's integers end at 2^63-1", label, value));
            }
        }
        #if use == .ASSIGNED && (low != S64_MIN || high != S64_MAX) {
            number := cast(s64) value;
            if number < low || number > high return orm_error(.MISMATCH, tprint("%: the value % does not fit in the member, which goes from % to %", label, value, low, high));
        }
    } else #if SHAPE == .FLOAT && use != .ASSIGNED {
        if is_not_a_number(value) return nan_error(label);
    }
    return bind_value(s, index, value);
}

// An array as JSON, for `IN (SELECT value FROM json_each(?))`: one parameter however long the list is.
bind_list :: (s: Sqlite_Stmt, index: int, list: $L, $by_bits: bool, $in_json: bool, $unsigned: bool) -> Sqlite_Error {
    b: String_Builder;
    b.allocator = temp;
    append(*b, "[");
    for list {
        if is_not_a_number(it) return nan_error("a list");
        if it_index append(*b, ",");
        #if in_json {
            UNSIGNED_ENUM :: #run is_unsigned_enum(type_info(type_of(it)));
            #if UNSIGNED_ENUM { if is_huge_enum(it) return huge_enum_error("a list", cast,no_check(u64) it); }
        }
        #if unsigned { if is_below_zero(it) { append(*b, "-0.5"); continue; } }    // As in bind_for_bits.
        append_json_value(*b, it, by_bits, in_json);
    }
    append(*b, "]");
    return bind(s, index, builder_to_string(*b,, temp));
}

// With `by_bits`, a u64 is written as the s64 of the same bits, which is how a @u64_bits column has it.
append_json_value :: (b: *String_Builder, value: $V, $by_bits := false, $in_json := false) {
    SHAPE :: #run shape_of(type_info(V));
    #if SHAPE == .STRING {
        append_json_string(b, value);
    } else #if SHAPE == .ID {
        append_json_value(b, value.value);
    } else #if SHAPE == .BOOL {
        append(b, ifx value then "1" else "0");
    } else #if SHAPE == .ENUM || SHAPE == .FLAGS {
        raw: s64 = cast,no_check(s64) value;
        print_to_builder(b, "%", raw);
    } else #if SHAPE == .FLOAT {
        #if V == float32 && in_json number := Json.float32_in_json(value);
        else                        number := cast(float64) value;
        print_to_builder(b, "%", formatFloat(number, mode = .SCIENTIFIC, trailing_width = 17, zero_removal = .NO));
    } else #if SHAPE == .VARIANT {
        Base :: #run base_type(type_info(V));
        append_json_value(b, cast(Base) value, by_bits, in_json);
    } else #if SHAPE == .INT {
        #if by_bits number := cast,no_check(s64) value;
        else        number := value;
        print_to_builder(b, "%", number);
    } else {
        #run compiler_report(tprint("sqlite/orm: a list of % cannot be used in a filter", V));
    }
}

append_json_string :: (b: *String_Builder, value: string) {
    append(b, "\"");
    for i: 0..value.count - 1 {
        c := value[i];
        if c == #char "\"" || c == #char "\\" {
            append(b, #char "\\");
            append(b, c);
        } else if c < 0x20 {
            print_to_builder(b, "\\u%", formatInt(c, base = 16, minimum_digits = 4));
        } else {
            append(b, c);
        }
    }
    append(b, "\"");
}
