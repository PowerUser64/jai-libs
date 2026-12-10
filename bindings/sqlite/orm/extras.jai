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
// Each hole becomes a bound parameter, so a value can't change the SQL. `%%` is a percent sign, so SQL's modulo is
// written `age %% 2`; inside '...' a `%` is just text. A program can bake a schema to check the SQL while compiling, as
// with [fetch_checked]: `q :: #bake_arguments query(schema = SCHEMA);`.
query :: (db: $D, $T: Type, $sql: string, args: ..Any, $schema: [] Type = .[], $allow_extra := false, $call := #caller_code) -> [] T, Sqlite_Error
#modify { return fetch_modify(T, D); }
#expand {
    SQL :: #run holes_to_parameters(sql);
    #if schema.count #run check_query(schema, T, SQL, allow_extra, call, count_arguments = false);
    rows, err := fetch(db, T, SQL, ..args, allow_extra = allow_extra);
    return rows, err;
} @Interpolates("sql")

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
