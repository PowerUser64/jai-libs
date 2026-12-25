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

// With Jacket. Below is the same for a compiler without `@Interpolates`: see "Holes without @Interpolates" further down.
#if #exists(BUILD_OS) && !ORM_TEST_OWN_HOLES {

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
// argument after the SQL; holes and such arguments don't mix. Holes need the SQL written in the call to `query` itself: with
// Jacket, they don't work in a constant, or through `#bake_arguments`.
//
// Each hole becomes a bound parameter, so a value can't change the SQL. `%%` is a percent sign, so SQL's modulo is
// written `age %% 2`; inside '...' a `%` is just text. Give it `schema = SCHEMA` to check the SQL while compiling, as
// [fetch_checked] does, and `migrations` and `functions` as there.
query :: (db: $D, $T: Type, $sql: string, args: ..Any, $schema: [] Type = .[], $allow_extra := false, $migrations: [] Orm_Migration = .[], $functions: [] Orm_Function = .[], $call := #caller_code) -> [] T, Sqlite_Error
#modify { ok, message := fetch_modify(T, D); return ok, message; }
#expand {
    SQL :: #run holes_to_parameters(sql);
    #if schema.count || migrations.count #run check_query(schema, T, SQL, allow_extra, call, count_arguments = false, migrations = migrations, functions = functions);
    rows, err := fetch(db, T, SQL, ..args, allow_extra = allow_extra);
    return rows, err;
} @Interpolates("sql")

} else {

// [query] with the holes expanded here.
query :: (db: $D, $T: Type, $sql: string, args: ..Any, $schema: [] Type = .[], $allow_extra := false, $migrations: [] Orm_Migration = .[], $functions: [] Orm_Function = .[], $call := #caller_code) -> [] T, Sqlite_Error
#modify { ok, message := fetch_modify(T, D); return ok, message; }
#expand {
    SQL :: #run own_holes_to_parameters(sql);
    #if schema.count || migrations.count #run check_query(schema, T, SQL, allow_extra, call, count_arguments = false, migrations = migrations, functions = functions);
    #insert #run query_code(sql, call); // rows, err := fetch(...), with the holes' values
    return rows, err;
}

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

// `%` to `?`, outside quotes and comments, and `%%` to `%`.
holes_to_parameters :: (sql: string) -> string {
    b: String_Builder;
    i := 0;
    while i < sql.count {
        c := sql[i];
        if c == #char "'" || c == #char "\"" {
            j := i + 1;
            while j < sql.count && sql[j] != c j += 1;
            append(*b, slice(sql, i, j + 1 - i));
            i = j + 1;
        } else if c == #char "-" && i + 1 < sql.count && sql[i + 1] == #char "-" {
            j := i;
            while j < sql.count && sql[j] != #char "\n" j += 1;
            append(*b, slice(sql, i, j - i));
            i = j;
        } else if c == #char "/" && i + 1 < sql.count && sql[i + 1] == #char "*" {
            j := i + 2;
            while j + 1 < sql.count && !(sql[j] == #char "*" && sql[j + 1] == #char "/") j += 1;
            append(*b, slice(sql, i, j + 2 - i));
            i = j + 2;
        } else if c == #char "%" {
            if i + 1 < sql.count && sql[i + 1] == #char "%" {
                append(*b, #char "%");
                i += 2;
            } else {
                append(*b, #char "?");
                i += 1;
            }
        } else {
            append(*b, c);
            i += 1;
        }
    }
    return builder_to_string(*b);
}

// ---- Holes without @Interpolates -----------------------------------------------------------------------------------

// Jacket turns the holes into arguments itself, for `@Interpolates`, and its errors point into the SQL. A compiler without
// that gets the ORM's own expansion, whose errors only name the query's line. BUILD_OS is a name only Jacket declares.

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
own_holes_to_parameters :: (sql: string) -> string {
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
    if named != holes.count || passes_arguments(root, sql) {
        compiler_report("sqlite/orm.query: holes and arguments after the SQL don't mix: write every value as a hole, or pass them all as arguments", loc);
        return "";
    }

    file := loc.fully_pathed_filename;
    slash := max(find_index_from_right(file, #char "/"), find_index_from_right(file, #char "\\"));
    if slash >= 0 file = slice(file, slash + 1, file.count - slash - 1);

    b: String_Builder;
    for holes {
        if !trim(it.text) {
            compiler_report("sqlite/orm.query: an empty hole", loc);
            return "";
        }
        // An error in the expression shows this text, so it says where the query is. It ends in a semicolon for the official
        // compiler, on a line of its own for an expression that ends in a `//` comment. `#line` in a hole is the line in this
        // text, not the query's.
        text := tprint("/* a hole of the query at %:% */ %\n;", file, loc.line_number, it.text);
        print_to_builder(*b, "HOLE_%1 := (#insert,scope(call) %2);\n", it_index, quoted(text));
        // With Jacket only: see check_parameter_of. There a hole without a value is an error in its own words.
        print_to_builder(*b, "#if #exists(BUILD_OS) { #assert type_of(HOLE_%1) != void %2; }\n", it_index, quoted(tprint("the hole `%` in the query at %:% has no value", it.text, file, loc.line_number)));
    }
    // passes_arguments can't see every argument: one after SQL in a constant, where `T` is baked in, only shows here.
    append(*b, "rows: [] T;\nerr: Sqlite_Error;\n");
    append(*b, "if args.count err = orm_error(.RANGE, \"holes and arguments after the SQL don't mix\");\n");
    append(*b, "else rows, err = fetch(db, T, SQL");
    for holes print_to_builder(*b, ", HOLE_%", it_index);
    append(*b, ", allow_extra = allow_extra);");
    return builder_to_string(*b);
}

// Whether the call passes anything for `args`, as far as its syntax shows. Parameters baked in aren't in the call, so the SQL
// is found by its text. Where it isn't a literal, only more arguments than `db`, `T` and `sql` can be told from them.
passes_arguments :: (root: *Code_Node, sql: string) -> bool {
    if !root || root.kind != .PROCEDURE_CALL return false;
    unnamed := 0;
    after_sql := false;
    for (cast(*Code_Procedure_Call) root).arguments_unsorted {
        if it.expression.node_flags & .EXPRESSION_IS_SPREAD return true;
        if it.name {
            if it.name.name == "args" return true;
            if it.name.name == "db" || it.name.name == "T" || it.name.name == "sql" unnamed += 1;
            continue;
        }
        if after_sql return true;
        unnamed += 1;
        if it.expression.kind == .LITERAL {
            literal := cast(*Code_Literal) it.expression;
            if literal.value_type == .STRING && literal.values._string == sql after_sql = true;
        }
    }
    return unnamed > 3;
}

#scope_export

// Any JSON, for a `@json` member, or a part of one, whose shape the program doesn't know. The zero value is `null`.
//
// ```jai
// #import "Basic";
// #import "sqlite";
// #import "sqlite/orm";
//
// Event :: struct @table(events) {
//     id:   s64;      @primary_key
//     data: Orm_Json; @json
// }
//
// main :: () {
//     db := open_database(":memory:");
//     defer close(*db);
//     create_table(db, Event);
//
//     data, problem := parse_json("{\"user\": {\"name\": \"Ada\"}, \"tries\": 2}");
//     defer free_row(*data);
//     assert(!problem);
//     json_put(*data, "user.city", "London");
//     stored, err := insert(db, Event.{data = data});
//     defer free_row(*stored);
//
//     name := json_find(*stored.data, "user.name");
//     assert(name && name.text == "Ada");
//     tries := json_as(json_find(*stored.data, "tries").*, int);
//     assert(tries == 2);
//     n := count(db, Event, #code it.data.user.city == "London");
//     assert(n == 1);
// }
// ```
Orm_Json :: Json.Orm_Json;
Orm_Json_Kind :: Json.Orm_Json_Kind;
make_json      :: Json.make_json;
parse_json     :: Json.parse_json;
json_to_string :: Json.json_to_string;
json_find      :: Json.json_find;
json_as        :: Json.json_as;
json_put       :: Json.json_put;
json_drop      :: Json.json_drop;

#scope_module

// ---- @json ---------------------------------------------------------------------------------------------------------

// A @json member decodes into temporary storage, as the nearest thing to borrowing, so an `each` loop leaves no garbage.
// `copy_members` then gives it a deep copy in the caller's allocator, which `free_row` frees. The JSON itself is in `json/`.
read_json :: (s: Sqlite_Stmt, index: int, out: *$V, label: string) -> Sqlite_Error {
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
        value: V;
        problem := Json.json_read(column(s, index, string), *value, column_of_label(label));
        if problem return orm_error(.MISMATCH, tprint("%: the JSON could not be read as a %: %", label, V, problem));
        out.* = value;
        return .{};
    }
}

bind_json :: (s: Sqlite_Stmt, index: int, value: $V, label: string) -> Sqlite_Error {
    #if #run is_poly(type_info(V), type_info(Orm_Nullable(int))) {
        if !value.has_value return bind(s, index, SQL_NULL);
        return bind_json(s, index, value.value, label);
    } else {
        copy := value;
        text, problem := Json.json_text(*copy, column_of_label(label));
        if problem return orm_error(.MISMATCH, tprint("%: the % can't be stored as JSON: %", label, V, problem));
        return bind(s, index, text);
    }
}

// The column in a label such as "profiles.prefs".
column_of_label :: (label: string) -> string {
    dot := find_index_from_left(label, #char ".");
    return slice(label, dot + 1, label.count - dot - 1);
}

// Copies what a @json member holds, its defaults too: they are literals, and `free_row` frees everything it finds. So the copy
// is the binding's own, which goes the same way through a type as `free_row` does.
copy_json_member :: (member: *$V) {
    Holder :: struct { value: V; }
    holder := cast(*Holder) member;
    holder.* = copy_row(holder.*);
}
