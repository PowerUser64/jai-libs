// Raw SQL that keeps the model's mapping: any query, into any struct, with the ORM's rules about NULL and ownership.

#scope_export

// Runs any SQL, reading every row into `T` by column name, once per statement. Members follow `@column`. NULL into a
// plain member is an error, as is a result column with no member or a member with no column: `allow_extra = true`
// ignores extra columns, and members marked @ignore never count. Results are in `context.allocator`: free with
// `free_rows`.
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
//     Row :: struct { email: string; doubled: int; }
//     rows, err := fetch(db, Row, "select email, age * 2 as doubled from users");
//     defer free_rows(rows);
//     assert(err.kind == .NONE && rows[0].doubled == 80);
//
//     min := 30;
//     users, err2 := fetch(db, User, "select * from users where age > ?", min);
//     defer free_rows(users);
//     assert(err2.kind == .NONE && users.count == 1);
// }
// ```
fetch :: (db: $D, $T: Type, sql: string, args: ..Any, allow_extra := false) -> [] T, Sqlite_Error
#modify { ok, message := fetch_modify(T, D); return ok, message; } {
    out: [..] T;
    s, err := orm_prepare(orm_conn(db), sql);
    if err.kind return out, err;
    defer orm_release(*s);
    err = bind_arguments(s.stmt, args);
    if err.kind return out, err;
    FIELDS :: #run field_count(T);
    map: [FIELDS] s32 = ---;
    err = map_fields(s.stmt, T, map, allow_extra, sql);
    if err.kind return out, err;
    while true {
        has_row, step_err := step(s.stmt);
        if step_err.kind {
            free_rows(cast([] T) out);
            empty: [] T;
            return empty, with_sql(step_err, sql);
        }
        if !has_row break;
        item: T;
        err = read_mapped(s.stmt, *item, map);
        if err.kind {
            free_rows(cast([] T) out);
            empty: [] T;
            return empty, err;
        }
        copy_members(s.stmt, *item);
        array_add(*out, item);
    }
    return out, .{};
} @UseResult

// The first row of any SQL into `T`, by the rules of [fetch]. Not found is not an error.
fetch_one :: (db: $D, $T: Type, sql: string, args: ..Any, allow_extra := false) -> T, found: bool, Sqlite_Error
#modify { ok, message := fetch_modify(T, D); return ok, message; } {
    s, err := orm_prepare(orm_conn(db), sql);
    if err.kind return no_row(T), false, err;
    defer orm_release(*s);
    err = bind_arguments(s.stmt, args);
    if err.kind return no_row(T), false, err;
    FIELDS :: #run field_count(T);
    map: [FIELDS] s32 = ---;
    err = map_fields(s.stmt, T, map, allow_extra, sql);
    if err.kind return no_row(T), false, err;
    has_row, step_err := step(s.stmt);
    if step_err.kind return no_row(T), false, with_sql(step_err, sql);
    if !has_row return no_row(T), false, .{};
    out: T;
    err = read_mapped(s.stmt, *out, map);
    if err.kind return no_row(T), false, err;
    copy_members(s.stmt, *out);
    return out, true, .{};
} @UseResult

// The first column of the first row. A string or blob is in `context.allocator`. A query with no rows gives `.DONE`, as
// with `query_value`.
fetch_value :: (db: $D, $V: Type, sql: string, args: ..Any) -> V, Sqlite_Error
#modify { ok, message := orm_db_modify(D); return ok, message; } {
    out: V;
    s, err := orm_prepare(orm_conn(db), sql);
    if err.kind return out, err;
    defer orm_release(*s);
    err = bind_arguments(s.stmt, args);
    if err.kind return out, err;
    has_row, step_err := step(s.stmt);
    if step_err.kind return out, with_sql(step_err, sql);
    if !has_row return out, orm_error(.DONE, "the query returned no rows");
    err = read_value(s.stmt, 0, *out, column_name(s.stmt, 0));
    if err.kind return out, err;
    own_value(s.stmt, *out);
    return out, .{};
} @UseResult

// The first column of every row, as an array in `context.allocator`. Free it with [free_values]. A query returning more
// than one column is an error, since the rest would be thrown away.
//
// ```jai
// #import "Basic";
// #import "sqlite";
// #import "sqlite/orm";
//
// main :: () {
//     db := open_database(":memory:");
//     defer close(*db);
//     exec(db, "create table t(n int); insert into t values (1), (2)");
//     ns, err := fetch_values(db, int, "select n * ? from t order by n", 10);
//     defer free_values(ns);
//     assert(err.kind == .NONE && ns[1] == 20);
// }
// ```
fetch_values :: (db: $D, $V: Type, sql: string, args: ..Any) -> [] V, Sqlite_Error
#modify { ok, message := orm_db_modify(D); return ok, message; } {
    empty: [] V;
    s, err := orm_prepare(orm_conn(db), sql);
    if err.kind {
        orm_release(*s);
        return empty, err;
    }
    if !err.kind err = bind_arguments(s.stmt, args);
    if !err.kind && column_count(s.stmt) != 1 {
        err = orm_error(.MISMATCH, tprint("fetch_values reads one column, and this SQL returns % (in: %)", column_count(s.stmt), sql));
    }
    values, last := collect_values(*s, V, err);
    return values, last;
} @UseResult

#scope_module

fetch_modify :: (T: Type, D: Type) -> bool, string {
    ok, message := orm_db_modify(D);
    if !ok return false, message;
    if (cast(*Type_Info) T).type != .STRUCT return false, tprint("% is not a struct. For one value, use fetch_value, and for one from each row, fetch_values", T);
    for columns_for_checks(cast(*Type_Info_Struct) T) {
        if !it.sql_type return false, tprint("%.%: % has no SQL form. Use a supported type, or add @ignore", T, it.member, type_text(it.type));
        bad_json := json_column_problem(cast(*Type_Info_Struct) T, it);
        if bad_json return false, bad_json;
    }
    return true, "";
}

field_count :: (T: Type) -> int {
    return fetch_columns(cast(*Type_Info_Struct) T).count;
}

// What `fetch` fills: the model's columns, then its `@vector` members, each from a result column named as its column
// would be: `embedding`, or `meta_embedding` through @flatten.
fetch_columns :: (info: *Type_Info_Struct) -> [] Model_Column {
    columns := columns_for_checks(info);
    vectors := vector_members(info);
    if !vectors.count return columns;
    out: [..] Model_Column;
    out.allocator = ifx #compile_time then context.allocator else temp;
    array_add(*out, ..columns);
    for vectors {
        c: Model_Column;
        c.name = it.column;
        c.member = it.member;
        c.short = it.short;
        c.type = it.type;
        c.value_type = it.type;
        c.sql_type = "BLOB";
        c.class = .BLOB;
        array_add(*out, c);
    }
    return out;
}

// Anything [bind_value] takes, through Any. The binding's own `bind_any` doesn't know Orm_Nullable, Orm_Id or distinct types.
// The count must match, since SQLite would silently read a missing parameter as NULL.
bind_arguments :: (s: Sqlite_Stmt, args: [] Any) -> Sqlite_Error {
    wanted := parameter_count(s);
    if wanted != args.count {
        return orm_error(.RANGE, tprint("this SQL takes % parameter%, and the call passes % (in: %)", wanted, ifx wanted == 1 then "" else "s", args.count, sql_text(s)));
    }
    for args {
        err := bind_argument(s, it_index + 1, it);
        if err.kind return err;
    }
    return .{};
}

bind_argument :: (s: Sqlite_Stmt, index: int, a: Any) -> Sqlite_Error {
    t := a.type;
    p := a.value_pointer;
    while t.type == .VARIANT {
        if t == type_info(Apollo_Time) return bind_value(s, index, (cast(*Apollo_Time) p).*);
        t = (cast(*Type_Info_Variant) t).variant_of;
    }
    if t.type == .STRUCT {
        if t == type_info(Apollo_Time) return bind_value(s, index, (cast(*Apollo_Time) p).*);
        if is_poly(t, type_info(Orm_Id(Orm_Nullable(int)))) {
            if id_key_type(t).type == .STRING return bind(s, index, (cast(*string) p).*);
            return bind(s, index, (cast(*s64) p).*);
        }
        if is_poly(t, type_info(Orm_Nullable(int))) {
            info := cast(*Type_Info_Struct) t;
            has_value := (cast(*bool) ((cast(*u8) p) + info.members[1].offset_in_bytes)).*;
            if !has_value return bind(s, index, SQL_NULL);
            inner: Any;
            inner.type = info.members[0].type;
            inner.value_pointer = p;
            return bind_argument(s, index, inner);
        }
    }
    plain: Any;
    plain.type = t;
    plain.value_pointer = p;
    return bind_all_from(s, index, plain);
}

// bind_all always starts at parameter 1, so walk one value through a one-element call on the right index.
bind_all_from :: (s: Sqlite_Stmt, index: int, a: Any) -> Sqlite_Error {
    p := a.value_pointer;
    t := a.type;
    if t.type == {
        case .INTEGER;
            if t.runtime_size == {
                case 1; return bind(s, index, ifx (cast(*Type_Info_Integer) t).signed then cast(int) (cast(*s8) p).* else cast(int) (cast(*u8) p).*);
                case 2; return bind(s, index, ifx (cast(*Type_Info_Integer) t).signed then cast(int) (cast(*s16) p).* else cast(int) (cast(*u16) p).*);
                case 4; return bind(s, index, ifx (cast(*Type_Info_Integer) t).signed then cast(int) (cast(*s32) p).* else cast(int) (cast(*u32) p).*);
            }
            return bind(s, index, (cast(*s64) p).*);
        case .FLOAT;
            if t.runtime_size == 4 return bind(s, index, cast(float64) (cast(*float32) p).*);
            return bind(s, index, (cast(*float64) p).*);
        case .BOOL;
            return bind(s, index, (cast(*bool) p).*);
        case .STRING;
            return bind(s, index, (cast(*string) p).*);
        case .ENUM;
            info := (cast(*Type_Info_Enum) t).internal_type;
            plain: Any;
            plain.type = info;
            plain.value_pointer = p;
            return bind_all_from(s, index, plain);
        case .ARRAY;
            info := cast(*Type_Info_Array) t;
            if info.element_type == type_info(u8) {
                view: [] u8;
                if info.array_type == .FIXED {
                    view.data = p;
                    view.count = info.array_count;
                } else {
                    view = (cast(*[] u8) p).*;
                }
                return bind(s, index, view);
            }
            if info.element_type == type_info(float32) {    // A vector, as `sqlite` binds one.
                floats: [] float32;
                if info.array_type == .FIXED {
                    floats.data = p;
                    floats.count = info.array_count;
                } else {
                    floats = (cast(*[] float32) p).*;
                }
                return bind(s, index, floats);
            }
        case .POINTER;
            if !(cast(**void) p).* return bind(s, index, SQL_NULL);
        case .STRUCT;
            if t == type_info(Sql_Null) return bind(s, index, SQL_NULL);
            if t == type_info(Sqlite_Value) return bind(s, index, (cast(*Sqlite_Value) p).*);
    }
    return orm_error(.MISMATCH, tprint("cannot bind parameter % of type %", index, t.type));
}

// For each member, the index of the result column of that name.
map_fields :: (s: Sqlite_Stmt, $T: Type, map: [] s32, allow_extra: bool, sql: string) -> Sqlite_Error {
    columns := fetch_columns(cast(*Type_Info_Struct) T);
    count := column_count(s);
    for * map it.* = -1;
    for i: 0..count - 1 {
        name := column_name(s, i);
        found := false;
        for columns {
            if !equal_ignoring_case(it.name, name) continue;
            map[it_index] = cast(s32) i;
            found = true;
            break;
        }
        if !found && !allow_extra {
            return orm_error(.MISMATCH, tprint("the result column \"%\" has no member in %. Use allow_extra = true to ignore it (in: %)", name, T, sql));
        }
    }
    for columns {
        if map[it_index] < 0 return orm_error(.MISMATCH, tprint("%.% has no column in the result, which would need to be named \"%\" (in: %)", T, it.member, it.name, sql));
    }
    return .{};
}

read_mapped :: (s: Sqlite_Stmt, out: *$T, map: [] s32) -> Sqlite_Error {
    err: Sqlite_Error;
    #insert #run -> string {
        b: String_Builder;
        for fetch_columns(cast(*Type_Info_Struct) T) {
            reader := "read_value";
            if it.as_text reader = "read_enum_text";
            if it.as_json reader = "read_json";
            print_to_builder(*b, "err = %(s, map[%], *out.%, %); if err.kind return err;\n", reader, it_index, it.member, quoted(label_of(T, it)));
        }
        return builder_to_string(*b);
    };
    return .{};
}
