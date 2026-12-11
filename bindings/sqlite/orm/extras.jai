// Projections, JSON columns, interpolated raw SQL.

#scope_export

// A real struct holding some of a model's members, with their notes: select only what you need, and `update` only
// those columns. Its table is the parent's, and a filter or order can use any column of it.
//
// ```jai
// #import "Basic";
// #import "sqlite";
// #import "sqlite/orm";
//
// User :: struct @table(users) {
//     id:    s64;    @primary_key
//     email: string; @unique
//     age:   int = 18;
// }
//
// Contact :: Orm_Partial(User, "id, email");
// SCHEMA :: Type.[User];
//
// main :: () {
//     db := open_database(":memory:");
//     defer close(*db);
//     create_tables(db, SCHEMA);
//     insert_id(db, User.{email = "a@x", age = 40});
//     rows, err := select(db, Contact, #code it.id > 0);
//     defer free_rows(rows);
//     assert(err.kind == .NONE && rows[0].email == "a@x");
//     err = update(db, Contact.{id = 1, email = "new"});    // Leaves the other columns alone.
//     assert(err.kind == .NONE);
//     assert(query_value(db, int, "select age from users where email = 'new'") == 40);
// }
// ```
Orm_Partial :: struct(T: Type, fields: string) {
    #insert #run partial_body(T, fields);
}

// Raw SQL with its values written where they go, as real code:
//
// ```jai
// #import "Basic";
// #import "sqlite";
// #import "sqlite/orm";
//
// User :: struct @table(users) {
//     id:    s64;    @primary_key
//     email: string; @unique
//     age:   int = 18;
// }
//
// SCHEMA :: Type.[User];
//
// main :: () {
//     db := open_database(":memory:");
//     defer close(*db);
//     create_tables(db, SCHEMA);
//     insert_id(db, User.{email = "a@x", age = 40});
//     min := 30;
//     who := "a%";
//     rows, err := query(db, User, "select * from users where age > %min and email like %who");
//     defer free_rows(rows);
//     assert(err.kind == .NONE && rows.count == 1);
//     more, err2 := query(db, User, "select * from users where age > %(min + 10)");
//     defer free_rows(more);
//     assert(err2.kind == .NONE && more.count == 0);
// }
// ```
//
// A hole is `%name`, with any `.member` and `[index]` after it, or `%(expression)`. Without holes, `%` or `?` takes the next
// argument after the SQL; holes and such arguments don't mix.
//
// Each hole becomes a bound parameter, so a value can't change the SQL. `%%` is a percent sign, so SQL's modulo is
// written `age %% 2`; inside '...' a `%` is just text. A program can bake a schema to check the SQL while compiling, as
// with [fetch_checked]: `q :: #bake_arguments query(schema = SCHEMA);`.
query :: (db: $D, $T: Type, $sql: string, args: ..Any, $schema: [] Type = .[], $allow_extra := false, $call := #caller_code) -> [] T, Sqlite_Error
#modify { return fetch_modify(T, D); }
#expand {
    SQL :: #run holes_to_parameters(sql);
    #if schema.count #run check_query(schema, T, SQL, allow_extra, call, count_arguments = false);
    #insert #run query_code(sql, call); // rows, err := fetch(...), with the holes' values
    return rows, err;
}

#scope_module

partial_problem :: (T: Type, fields: string) -> string {
    info := cast(*Type_Info_Struct) T;
    for name: split(fields, ",",, temp) {
        trimmed := trim(name);
        found := false;
        for info.members if it.name == trimmed found = true;
        if !found return tprint("Orm_Partial(%): % has no member `%`", info.name, info.name, trimmed);
    }
    return "";
} @UseResult

// A typo leaves that member out, and is reported where the Orm_Partial is used: a struct has no call to report at.
partial_body :: (T: Type, fields: string) -> string {
    info := cast(*Type_Info_Struct) T;
    b: String_Builder;
    for name: split(fields, ",") {
        trimmed := trim(name);
        for m: info.members {
            if m.name != trimmed continue;
            print_to_builder(*b, "%1: type_of(T.%1);", m.name);
            for m.notes print_to_builder(*b, " @%", it);
            append(*b, "\n");
        }
    }
    return builder_to_string(*b);
}

is_partial :: (T: Type) -> bool {
    return is_poly(cast(*Type_Info) T, type_info(Orm_Partial(Partial_Probe, "id")));
}

Partial_Probe :: struct { id: s64; }

partial_parent :: (T: Type) -> Type, fields: string {
    s := cast(*Type_Info_Struct) T;
    first := s.specified_parameters[0];
    second := s.specified_parameters[1];
    parent := (cast(*Type) *s.constant_storage[first.offset_into_constant_storage]).*;
    fields := (cast(*string) *s.constant_storage[second.offset_into_constant_storage]).*;
    return parent, fields;
}

// One `%` of a query: `text` is its expression, or "" for a plain `%`, which takes an argument.
Query_Hole :: struct {
    start: int;         // in the SQL, of the `%`
    end: int;
    text: string;
    text_start: int;
    is_hole: bool;
}

// The `%`s of `sql` outside quotes and comments, and not doubled.
query_holes :: (sql: string) -> [..] Query_Hole {
    holes: [..] Query_Hole;
    i := 0;
    while i < sql.count {
        next := after_quote_or_comment(sql, i);
        if next > i {
            i = next;
        } else if sql[i] != #char "%" {
            i += 1;
        } else if i + 1 < sql.count && sql[i + 1] == #char "%" {
            i += 2;
        } else {
            hole := query_hole_at(sql, i);
            array_add(*holes, hole);
            i = hole.end;
        }
    }
    return holes;
}

// Where the quoted text or comment starting at `i` ends, or `i` if none starts there.
after_quote_or_comment :: (sql: string, i: int) -> int {
    c := sql[i];
    j := i;
    if c == #char "'" || c == #char "\"" {
        j += 1;
        while j < sql.count && sql[j] != c j += 1;
        return min(j + 1, sql.count);
    }
    if i + 1 >= sql.count return i;
    if c == #char "-" && sql[i + 1] == #char "-" {
        while j < sql.count && sql[j] != #char "\n" j += 1;
        return j;
    }
    if c == #char "/" && sql[i + 1] == #char "*" {
        j += 2;
        while j + 1 < sql.count && !(sql[j] == #char "*" && sql[j + 1] == #char "/") j += 1;
        return min(j + 2, sql.count);
    }
    return i;
}

query_hole_at :: (sql: string, start: int) -> Query_Hole {
    starts_name :: (c: u8) -> bool { return is_alpha(c) || c == #char "_" || c >= 0x80; }
    continues_name :: (c: u8) -> bool { return is_alnum(c) || c == #char "_" || c >= 0x80; }

    first := start + 1;
    plain := Query_Hole.{start = start, end = first};
    if first >= sql.count return plain;
    if sql[first] == #char "(" {
        end := after_bracket(sql, first);
        if end < 0 return plain;
        return .{start, end, slice(sql, first + 1, end - first - 2), first + 1, true};
    }
    if !starts_name(sql[first]) return plain;
    end := first;
    while end < sql.count && continues_name(sql[end]) end += 1;
    while end < sql.count {
        if sql[end] == #char "." && end + 1 < sql.count && starts_name(sql[end + 1]) {
            end += 1;
            while end < sql.count && continues_name(sql[end]) end += 1;
        } else if sql[end] == #char "[" {
            close := after_bracket(sql, end);
            if close < 0 break;
            end = close;
        } else break;
    }
    return .{start, end, slice(sql, first, end - first), first, true};
}

// Where the bracket opening at `i` closes, past it, or -1. Brackets inside string literals don't count.
after_bracket :: (text: string, i: int) -> int {
    depth := 0;
    j := i;
    while j < text.count {
        c := text[j];
        if c == {
            case #char "("; #through;
            case #char "["; #through;
            case #char "{"; depth += 1;
            case #char ")"; #through;
            case #char "]"; #through;
            case #char "}";
                depth -= 1;
                if depth == 0 return j + 1;
            case #char "\"";
                j += 1;
                while j < text.count && text[j] != #char "\"" {
                    if text[j] == #char "\\" j += 1;
                    j += 1;
                }
        }
        j += 1;
    }
    return -1;
}

// The SQL with each `%` as SQLite's `?`, and `%%` outside quotes and comments as `%`.
holes_to_parameters :: (sql: string) -> string {
    b: String_Builder;
    holes := query_holes(sql);
    hole := 0;
    i := 0;
    while i < sql.count {
        next := after_quote_or_comment(sql, i);
        if next > i {
            append(*b, slice(sql, i, next - i));
            i = next;
        } else if hole < holes.count && holes[hole].start == i {
            append(*b, "?");
            i = holes[hole].end;
            hole += 1;
        } else {
            append(*b, sql[i]);
            i += ifx sql[i] == #char "%" then 2 else 1;
        }
    }
    return builder_to_string(*b);
}

// The body of [query]: each hole's expression, evaluated once in the caller's scope, becomes an argument of `fetch`.
query_code :: (sql: string, call: Code) -> string {
    holes := query_holes(sql);
    named := 0;
    for holes if it.is_hole named += 1;
    if !named return "rows, err := fetch(db, T, SQL, ..args, allow_extra = allow_extra);";

    root := compiler_get_nodes(call);
    loc := make_location(root);
    literal: *Code_Node;
    arguments := 0;
    if root.kind == .PROCEDURE_CALL for (cast(*Code_Procedure_Call) root).arguments_unsorted {
        if !it.name || it.name.name == "db" || it.name.name == "T" || it.name.name == "sql" arguments += 1;
        if it.expression.kind == .LITERAL && (cast(*Code_Literal) it.expression).value_type == .STRING && !literal literal = it.expression;
    }
    if named != holes.count || arguments > 3 {
        compiler_report("sqlite/orm.query: holes and arguments after the SQL don't mix: write every value as a hole, or pass them all as arguments", loc);
        return "";
    }

    b: String_Builder;
    for holes {
        at := loc;
        // Exact for a literal on one line with no escapes before the hole.
        if literal {
            at = make_location(literal);
            at.character_number += 1 + it.text_start;
        }
        if !trim(it.text) {
            compiler_report("sqlite/orm.query: an empty hole", at);
            return "";
        }
        name := it.text;
        for c: name if !(is_alnum(c) || c == #char "_" || c >= 0x80) { name.count = it_index; break; }
        if it.text_start == it.start + 1 {
            print_to_builder(*b, "#if !#insert,scope(call) %1 #run compiler_report(%2, %3, %4, %5);\n", quoted(tprint("#exists(%)", name)),
                             quoted(at.fully_pathed_filename), at.line_number, at.character_number, quoted(tprint("Unknown name `%` in this query", name)));
        }
        print_to_builder(*b, "HOLE_% := (#insert,scope(call) %);\n", it_index, quoted(it.text));
    }
    append(*b, "rows, err := fetch(db, T, SQL");
    for holes print_to_builder(*b, ", HOLE_%", it_index);
    append(*b, ", allow_extra = allow_extra);");
    return builder_to_string(*b);
}

// ---- @json ---------------------------------------------------------------------------------------------------------

// A @json member decodes into temporary storage, as the nearest thing to borrowing, so an `each` loop leaves no garbage.
// `copy_members` then gives it a deep copy in the caller's allocator, which `free_row` frees. These import the JSON module only when a model
// uses @json, since it costs compile time.
read_json :: (s: Sqlite_Stmt, index: int, out: *$V, label: string) -> Sqlite_Error {
    Json :: #import "Extensions/Json";
    #if #run is_poly(type_info(V), type_info(Orm_Nullable(int))) {
        if column_type(s, index) == .NULL {
            out.has_value = false;
            return .{};
        }
        out.has_value = true;
        return read_json(s, index, *out.value, label);
    } else {
        stored := column_type(s, index);
        if stored == .NULL return null_error(label);
        if stored != .TEXT return storage_error(label, stored, "JSON text");
        text := column(s, index, string);
        value, error := Json.from_json(V, text,, temp);
        if error.kind != .NONE {
            return orm_error(.MISMATCH, tprint("%: the JSON could not be read as a %: %", label, V, error.message));
        }
        out.* = value;
        return .{};
    }
}

bind_json :: (s: Sqlite_Stmt, index: int, value: $V) -> Sqlite_Error {
    Json :: #import "Extensions/Json";
    #if #run is_poly(type_info(V), type_info(Orm_Nullable(int))) {
        if !value.has_value return bind(s, index, SQL_NULL);
        return bind_json(s, index, value.value);
    } else {
        return bind(s, index, Json.to_json(value,, temp));
    }
}

copy_json_member :: (member: *$V) {
    Json :: #import "Extensions/Json";
    #if #run is_poly(type_info(V), type_info(Orm_Nullable(int))) {
        if member.has_value copy_json_member(*member.value);
    } else {
        text := Json.to_json(member.*,, temp);
        value, _ := Json.from_json(V, text);
        member.* = value;
    }
}
