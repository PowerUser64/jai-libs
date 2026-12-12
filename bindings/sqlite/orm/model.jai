// Models: reading a struct's notes into columns, checking them, and writing the DDL.

#scope_export

// A value that may be NULL. The zero value is NULL; build one with [some] and read `.value` after checking `.has_value`.
Orm_Nullable :: struct(T: Type) {
    value: T;
    has_value: bool;
}

// An [Orm_Nullable] holding this value.
some :: (value: $T, $call := #caller_code) -> Orm_Nullable(T) #expand {
    #insert #run Json.constant_check_code(type_info(T), call, "some", "value", 0);
    return nullable_of(value);
} @UseResult

// The value inside, or `fallback` if it holds none.
or_else :: (n: Orm_Nullable($T), fallback: T) -> T {
    return ifx n.has_value then n.value else fallback;
} @UseResult

// A typed foreign key: the id of a row of `Target`. It holds the key and nothing else. Reading it never runs SQL.
// Self and mutual references are fine. Get one from a row with [id_of], or write `.{42}`. For a `Target` whose key is
// text, such as a UUID, write `Orm_Id(Target, string)`: the type can't be worked out from `Target`, since a model may
// refer to itself.
Orm_Id :: struct(Target: Type, Key: Type = s64) {
    value: Key;
}

operator == :: (a: Orm_Id($T, $K), b: Orm_Id(T, K)) -> bool { return a.value == b.value; }

// The `Orm_Id` of a stored row. With a text key it shares the row's string.
id_of :: (row: $T) -> Orm_Id(T, Orm_Key_Of(T).Key) #modify { ok, message := orm_id_modify(T); return ok, message; } {
    out: Orm_Id(T, Orm_Key_Of(T).Key);
    key := #insert #run tprint("row.%;", single_key_member(T));
    #if type_of(out.value) == s64 out.value = cast,no_check(s64) key;    // Of a u64, its bits, as they're stored.
    else                          out.value = cast(string) key;
    return out;
} @UseResult

// One stored column of a model, as the ORM sees it.
Model_Column :: struct {
    name: string;            // In SQL.
    member: string;          // Path from the struct: "stamps.created".
    short: string;           // What a filter may also write: "created", for a member reached through `using`.
    type: *Type_Info;        // As declared.
    value_type: *Type_Info;  // With Orm_Nullable removed.
    sql_type: string;        // INTEGER, REAL, TEXT or BLOB.
    class: Value_Class;
    nullable: bool;
    primary_key: bool;
    auto_key: bool;          // An integer rowid key: 0 means "assign one".
    unique: bool;
    default_sql: string;     // From @default, or empty.
    default_problem: string; // Why an @default without a value has none.
    db_default: string;      // From @db_default, or empty.
    target: *Type_Info_Struct;    // For Orm_Id(T).
    reference_table: string;
    reference_column: string;
    on_delete: string;       // SQL words, such as "CASCADE".
    on_update: string;
    as_text: bool;
    as_json: bool;
    inside_json: bool;       // Not a column, but a place in one with @json, as a filter sees it.
    json_enums: Json.Json_Enums;    // For that: how an enum there is stored.
    as_blob: bool;
    renamed_from: string;
    notes: [] string;
    offset: int;
}

// What kind of value a column holds, for filters and checks.
Value_Class :: enum u8 { NONE; BOOL; INT; FLOAT; TEXT; BLOB; ENUM; FLAGS; ID; SPECIAL; JSON; }

// The columns of a model, in order, in `context.allocator`. Use `,, temp` for a quick look.
model_columns :: (T: Type) -> [] Model_Column {
    out: [..] Model_Column;
    add_columns(*out, cast(*Type_Info_Struct) T, "", "", 0, false);
    take_defaults_from_initializers(cast(*Type_Info_Struct) T, out);
    return out;
} @UseResult

// The name of a model's table: @table, or the struct's name.
table_name :: (T: Type) -> string {
    if is_partial(T) {
        parent := partial_parent(T);
        return table_name(parent);
    }
    info := cast(*Type_Info_Struct) T;
    name, found := note_value(info.notes, "table");
    return ifx found then name else info.name;
} @UseResult

// Reports a broken model at this line. Every ORM call checks anyway, so this is only for finding out sooner:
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
// #run check_model(User);
// main :: () { }
// ```
check_model :: (T: Type, loc := #caller_location) {
    problem := model_problem(T);
    if problem compiler_report(problem, loc);
}

// What is wrong with a model, or "".
model_problem :: (T: Type) -> string {
    if (cast(*Type_Info) T).type != .STRUCT return tprint("% is not a struct, so it cannot be a model", T);
    info := cast(*Type_Info_Struct) T;

    partial := is_partial(T);
    if partial {
        parent, fields := partial_parent(T);
        if is_partial(parent) return "A Orm_Partial of an Orm_Partial isn't supported. Name the fields on the model";
        problem := partial_problem(parent, fields);
        if problem return problem;
        parent_problem := model_problem(parent);
        if parent_problem return parent_problem;
        return "";
    }

    for info.notes {
        word := note_word(it);
        if !array_find(STRUCT_NOTES, word) && !begins_with(word, "x_") {
            return tprint("%: unknown note @%. Struct notes are: table, primary_key, unique, index, without_rowid, not_strict", info.name, it);
        }
    }
    problem := check_member_notes(info);
    if problem return problem;
    problem = vector_problem(info);
    if problem return problem;

    columns := columns_for_checks(info);
    if !columns.count return tprint("%: a model needs at least one stored column", info.name);

    for columns {
        if codec_is_half_done(it.value_type) {
            return tprint("%.%: % needs sql_encode, sql_decode and SQL_TYPE to be a codec", info.name, it.member, type_text(it.value_type));
        }
        if !it.sql_type {
            return tprint("%.%: % has no SQL form. Use a supported type, or add @ignore, or @json", info.name, it.member, type_text(it.type));
        }
        bad_json := json_column_problem(info, it);
        if bad_json return bad_json;
        for other: columns {
            if it_index < 0 break;
            if *other != *it && other.name == it.name {
                return tprint("%.% and %.% are both named \"%\" in SQL", info.name, it.member, info.name, other.member, it.name);
            }
        }
        if it.class == .INT && is_u64(it.value_type) && !note_present(it.notes, "u64_bits") {
            return tprint("%.%: SQLite integers are signed, so a u64 is stored as its bit pattern, and one of 2^63 or more is a negative number there. Use s64, or add @u64_bits to have it compared with == and != but not ordered or added up", info.name, it.member);
        }
        if note_present(it.notes, "as_text") && it.class != .ENUM && it.class != .FLAGS {
            return tprint("%.%: @as_text needs an enum member", info.name, it.member);
        }
        if note_present(it.notes, "as_text") && it.class == .FLAGS {
            return tprint("%.%: @as_text needs a plain enum, and this is an enum_flags", info.name, it.member);
        }
        if it.default_problem return tprint("%.%: @default takes the initializer, and %", info.name, it.member, it.default_problem);
        if it.default_sql && it.db_default {
            return tprint("%.%: use @default or @db_default, not both", info.name, it.member);
        }
        for action: string.["on_delete", "on_update"] {
            word, has := note_value(it.notes, action);
            if has && !foreign_key_action(word) {
                return tprint("%.%: @%(%): the choices are cascade, restrict, set_null, set_default, no_action", info.name, it.member, action, word);
            }
        }
        if (note_present(it.notes, "on_delete") || note_present(it.notes, "on_update")) && !it.reference_table {
            return tprint("%.%: @on_delete and @on_update need a foreign key: use Orm_Id(T) or @references", info.name, it.member);
        }
        reference, has_reference := note_value(it.notes, "references");
        if has_reference {
            found, _, right := split_from_left(reference, #char ".");
            if !found || !right return tprint("%.%: @references(%) should be @references(table.column)", info.name, it.member, reference);
        }
        if it.target {
            key := single_key(it.target);
            if !key.name return tprint("%.%: Orm_Id(%) needs % to have a one-column key", info.name, it.member, it.target.name, it.target.name);
            key_is_id := key.class == .INT || key.class == .ID;
            key_is_text := key.class == .TEXT || (key.class == .ID && key.sql_type == "TEXT");
            if it.sql_type == "TEXT" {
                if !key_is_text return tprint("%.%: Orm_Id(%, string) needs a text key, but %.% is %", info.name, it.member, it.target.name, it.target.name, key.member, key.sql_type);
            } else {
                if key_is_text return tprint("%.%: Orm_Id(%) needs an integer key, but %.% is %. Write Orm_Id(%, string)", info.name, it.member, it.target.name, it.target.name, key.member, key.sql_type, it.target.name);
                if !key_is_id return tprint("%.%: Orm_Id(%) needs an integer key, but %.% is %", info.name, it.member, it.target.name, it.target.name, key.member, key.sql_type);
            }
        }
        mismatch := default_mismatch(info, it);
        if mismatch return mismatch;
    }

    keys := 0;
    for columns if it.primary_key keys += 1;
    composite, has_composite := note_value(info.notes, "primary_key");
    if has_composite {
        if keys return tprint("%: @primary_key on the struct and on a member: use one", info.name);
        names := split(composite, ",");
        if names.count < 2 return tprint("%: put @primary_key on the member for a one-column key", info.name);
        for names if !column_for_member(columns, it) return tprint("%: @primary_key(%): no stored member named %", info.name, composite, it);
    } else {
        if keys == 0 return tprint("%: a model needs exactly one @primary_key, and this has none. Mark a member, or use @primary_key(a,b) on the struct", info.name);
        if keys > 1 {
            return tprint("%: a model needs exactly one @primary_key, and this has %. Use @primary_key(a,b) on the struct for a composite key", info.name, keys);
        }
    }

    for note: info.notes {
        word := note_word(note);
        if word != "unique" && word != "index" continue;
        argument, has := note_value(info.notes, word);
        if !has || !argument return tprint("%: @% on a struct names its members: @%(a,b)", info.name, word, word);
        for split(note_argument(note), ",") if !column_for_member(columns, it) return tprint("%: @%: no stored member named %", info.name, note, it);
    }
    return "";
} @UseResult

// CREATE TABLE IF NOT EXISTS for a model, in `context.allocator`. Usable in #run: `SQL :: #run create_table_sql(User);`.
create_table_sql :: (T: Type, if_not_exists := true, name := "") -> string {
    info := cast(*Type_Info_Struct) T;
    columns := columns_for_checks(info);
    table := ifx name then name else table_name(T);

    b: String_Builder;
    b.allocator = temp;
    append(*b, ifx if_not_exists then "CREATE TABLE IF NOT EXISTS " else "CREATE TABLE ");
    append(*b, sql_name(table));
    append(*b, " (");
    for columns {
        if it_index append(*b, ", ");
        append_column_sql(*b, it, info);
    }
    composite, has_composite := note_value(info.notes, "primary_key");
    if has_composite {
        append(*b, ", PRIMARY KEY (");
        append_member_names(*b, columns, composite);
        append(*b, ")");
    }
    // Composite unique constraints: @unique(a,b) on the struct, or the same @unique(name) on several members.
    for note: info.notes {
        if note_word(note) != "unique" continue;
        append(*b, ", UNIQUE (");
        append_member_names(*b, columns, note_argument(note));
        append(*b, ")");
    }
    seen: [..] string;
    seen.allocator = temp;
    for columns {
        group := note_value(it.notes, "unique");
        if !group || array_find(seen, group) continue;
        array_add(*seen, group);
        append(*b, ", UNIQUE (");
        first := true;
        for other: columns {
            other_group := note_value(other.notes, "unique");
            if other_group != group continue;
            if !first append(*b, ", ");
            first = false;
            append(*b, sql_name(other.name));
        }
        append(*b, ")");
    }
    append(*b, ")");
    options := 0;
    if !note_present(info.notes, "not_strict") { append(*b, " STRICT"); options += 1; }
    if note_present(info.notes, "without_rowid") {
        if options append(*b, ",");
        append(*b, " WITHOUT ROWID");
    }
    return builder_to_string(*b,, context.allocator);
} @UseResult

// CREATE INDEX IF NOT EXISTS for each index a model declares, as statements ending in `;`, or "". In `context.allocator`.
create_indexes_sql :: (T: Type, table := "") -> string {
    info := cast(*Type_Info_Struct) T;
    columns := columns_for_checks(info);
    name_of_table := ifx table then table else table_name(T);

    b: String_Builder;
    b.allocator = temp;
    seen: [..] string;
    seen.allocator = temp;
    for columns {
        name, indexed := note_value(it.notes, "index");
        if !indexed continue;
        if name {
            if array_find(seen, name) continue;
            array_add(*seen, name);
        }
        index_name := ifx name then name else tprint("%_%_idx", name_of_table, it.name);
        print_to_builder(*b, "CREATE INDEX IF NOT EXISTS % ON % (", sql_name(index_name), sql_name(name_of_table));
        if name {
            first := true;
            for other: columns {
                if note_value(other.notes, "index") != name continue;
                if !first append(*b, ", ");
                first = false;
                append(*b, sql_name(other.name));
            }
        } else {
            append(*b, sql_name(it.name));
        }
        append(*b, ");\n");
    }
    for note: info.notes {
        if note_word(note) != "index" continue;
        argument := note_argument(note);
        print_to_builder(*b, "CREATE INDEX IF NOT EXISTS % ON % (", sql_name(tprint("%_%_idx", name_of_table, replace(argument, ",", "_"))), sql_name(name_of_table));
        append_member_names(*b, columns, argument);
        append(*b, ");\n");
    }
    return builder_to_string(*b,, context.allocator);
} @UseResult

// Creates a model's table and indexes, if they aren't there. It does not touch a table that exists with another shape:
// see [plan_schema] for that.
//
// A model with `@vector` members also gets their vec1 tables and the triggers keeping them in step, which needs vec1
// enabled on the connection: `enable_sqlite_vectors()` from `sqlite/vector`. Then it runs in one transaction.
create_table :: (db: $D, $T: Type) -> Sqlite_Error
#modify { ok, message := orm_model_modify(T, D); return ok, message; } {
    SQL :: #run -> string {
        return tprint("%1;\n%2%3", create_table_sql(T), create_indexes_sql(T), create_vectors_sql(T));
    };
    #if #run has_vectors(T) {
        conn := orm_conn(db);
        err := begin_vectors(conn);
        if err.kind return err;
        return end_vectors(conn, vector_hint(exec(conn.db, SQL)));
    } else {
        return exec(orm_db(db), SQL);
    }
}

// Creates every model's table and indexes in one transaction, parents first. Foreign keys that form a cycle are fine,
// because SQLite only resolves them when they are used.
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
// Org :: struct @table(orgs) { id: s64; @primary_key name: string; }
// Post :: struct @table(posts) {
//     id:     s64;      @primary_key
//     author: Orm_Id(User);
// }
// SCHEMA :: Type.[Org, User, Post];
//
// main :: () {
//     db := open_database(":memory:");
//     defer close(*db);
//     assert(create_tables(db, SCHEMA).kind == .NONE);
// }
// ```
create_tables :: (db: $D, $schema: [] Type, $call := #caller_code) -> Sqlite_Error
#modify { ok, message := orm_db_modify(D); return ok, message; } {
    SQL :: #run schema_sql(schema, call);
    conn := orm_db(db);
    if in_transaction(conn) {
        err := savepoint(conn, "orm_create_tables");
        if err.kind return err;
        err = vector_hint(exec(conn, SQL));
        if err.kind {
            rollback_to_savepoint(conn, "orm_create_tables");
            release_savepoint(conn, "orm_create_tables");
            return err;
        }
        return release_savepoint(conn, "orm_create_tables");
    }
    tx, err := begin(conn);
    if err.kind return err;
    defer rollback(*tx);
    err = vector_hint(exec(conn, SQL));
    if err.kind return err;
    return commit(*tx);
}

// The DDL of a whole schema, parents first, as one script.
schema_sql :: (schema: [] Type, call: Code = #code,null) -> string {
    b: String_Builder;
    b.allocator = temp;
    for ordered_schema(schema, call) {
        problem := model_problem(it);
        if problem {
            report_at_call(problem, call);
            return "";
        }
        print_to_builder(*b, "%1;\n%2%3", create_table_sql(it), create_indexes_sql(it), create_vectors_sql(it));
    }
    return builder_to_string(*b,, context.allocator);
} @UseResult

#scope_module

nullable_of :: (value: $T) -> Orm_Nullable(T) {
    out: Orm_Nullable(T);
    out.value = value;
    out.has_value = true;
    return out;
}

orm_table_name :: (T: Type) -> string { return table_name(T); }

STRUCT_NOTES :: string.["table", "primary_key", "unique", "index", "without_rowid", "not_strict"];
MEMBER_NOTES :: string.["primary_key", "unique", "index", "default", "db_default", "references", "on_delete", "on_update",
                        "ignore", "column", "renamed_from", "as_text", "as_blob", "json", "u64_bits", "flatten", "vector",
                        "vector_filter"];

// In `#modify`: is `T` a usable model, and `D` a connection?
orm_model_modify :: (T: Type, D: Type) -> bool, string {
    ok, message := orm_db_modify(D);
    if !ok return false, message;
    problem := model_problem(T);
    if problem return false, problem;
    return true, "";
}

orm_model_modify :: (T: Type) -> bool, string {
    problem := model_problem(T);
    if problem return false, problem;
    return true, "";
}

orm_db_modify :: (D: Type) -> bool, string {
    if D == Sqlite_Db || D == Orm_Database || D == *Orm_Database return true, "";
    return false, tprint("the first argument must be a Sqlite_Db or an Orm_Database, not %", D);
}

orm_id_modify :: (T: Type) -> bool, string {
    problem := model_problem(T);
    if problem return false, problem;
    key := single_key(cast(*Type_Info_Struct) T);
    if !key.name return false, tprint("id_of: % has a composite key, so a row has no single id", T);
    if key.class != .INT && key.class != .ID && key.class != .TEXT return false, tprint("id_of: %.% is not an integer or text key", T, key.member);
    return true, "";
}

// What an `Orm_Id` of a row of T holds. Anything but a text key is the plain integer form, and #modify rejects the rest.
orm_key_type :: (T: Type) -> Type {
    key := single_key(cast(*Type_Info_Struct) T);
    if key.sql_type == "TEXT" && (key.class == .TEXT || key.class == .ID) return string;
    return s64;
}

// The same for a return list, where the official compiler takes no #run.
Orm_Key_Of :: struct(T: Type) {
    Key :: #run orm_key_type(T);
}

single_key_member :: (T: Type) -> string {
    key := single_key(cast(*Type_Info_Struct) T);
    if key.class == .ID return tprint("%.value", key.member);
    return key.member;
}

// The columns of `info`. Memoized while compiling, since each call site would otherwise recompute them.
columns_for_checks :: (info: *Type_Info_Struct) -> [] Model_Column {
    if #compile_time {
        for compile_time_columns if it.info == info return it.columns;
        push_allocator(context.default_allocator);    // Kept for the whole compile, so not in what the caller may release, such as `temp`.
        out: [..] Model_Column;
        add_columns(*out, info, "", "", 0, false);
        take_defaults_from_initializers(info, out);
        entry: type_of(compile_time_columns[0]);
        entry.info = info;
        entry.columns = out;
        array_add(*compile_time_columns, entry);
        return out;
    } else {
        out: [..] Model_Column;
        out.allocator = temp;
        add_columns(*out, info, "", "", 0, false,, temp);
        take_defaults_from_initializers(info, out,, temp);
        return out;
    }
}

compile_time_columns: [..] struct { info: *Type_Info_Struct; columns: [] Model_Column; };

add_columns :: (out: *[..] Model_Column, info: *Type_Info_Struct, member_prefix: string, column_prefix: string, offset: int, via_using: bool) {
    for m: info.members {
        if m.flags & .CONSTANT continue;
        if note_present(m.notes, "ignore") continue;
        if note_present(m.notes, "vector") continue;    // Stored in a vec1 table of its own: see vectors.jai.
        path := ifx member_prefix then sprint("%.%", member_prefix, m.name) else m.name;
        is_using := (m.flags & .USING) != 0;
        if m.type.type == .STRUCT && (is_using || note_present(m.notes, "flatten")) {
            prefix := column_prefix;
            if !is_using prefix = sprint("%1%2_", column_prefix, m.name);
            add_columns(out, cast(*Type_Info_Struct) m.type, path, prefix, offset + m.offset_in_bytes, is_using);
            continue;
        }

        c: Model_Column;
        c.member = path;
        c.short = ifx via_using then m.name else path;
        c.notes = m.notes;
        c.offset = offset + m.offset_in_bytes;
        renamed, has_name := note_value(m.notes, "column");
        c.name = ifx has_name then renamed else sprint("%1%2", column_prefix, m.name);
        c.type = m.type;
        c.value_type = m.type;
        if is_poly(c.type, type_info(Orm_Nullable(int))) {
            c.nullable = true;
            c.value_type = (cast(*Type_Info_Struct) c.type).members[0].type;
        }
        c.primary_key = note_present(m.notes, "primary_key");
        c.unique = note_present(m.notes, "unique") && !note_value(m.notes, "unique");
        c.default_sql = note_value(m.notes, "default");
        c.db_default = note_value(m.notes, "db_default");
        c.renamed_from = note_value(m.notes, "renamed_from");
        c.as_text = note_present(m.notes, "as_text");
        c.as_json = note_present(m.notes, "json");
        c.as_blob = note_present(m.notes, "as_blob");

        classify(*c);

        if is_poly(c.value_type, type_info(Orm_Id(Orm_Nullable(int)))) {
            c.target = id_target(c.value_type);
            c.reference_table = table_name(type_of_info(c.target));
            key := single_key_name(c.target);
            c.reference_column = key;
        }
        reference, has_reference := note_value(m.notes, "references");
        if has_reference {
            found, left, right := split_from_left(reference, #char ".");
            if found {
                c.reference_table = left;
                c.reference_column = right;
            }
        }
        c.on_delete = foreign_key_action(note_value(m.notes, "on_delete"));
        c.on_update = foreign_key_action(note_value(m.notes, "on_update"));
        array_add(out, c);
    }

    // A one-column integer key is SQLite's rowid, so 0 can mean "assign one".
    if !member_prefix {
        for * out.* {
            if it.primary_key && it.class == .INT && !note_present(info.notes, "without_rowid") && !it.nullable it.auto_key = true;
        }
    }
}

classify :: (c: *Model_Column) {
    t := c.value_type;
    if c.as_json {
        c.sql_type = "TEXT";
        c.class = .JSON;
        return;
    }
    if is_poly(t, type_info(Orm_Id(Orm_Nullable(int)))) {
        key := id_key_type(t);
        c.class = .ID;
        // Anything else isn't a form SQLite's key can take, which leaves it with no SQL form, and that is an error.
        if key.type == .STRING c.sql_type = "TEXT";
        else if key == type_info(s64) c.sql_type = "INTEGER";
        return;
    }
    if t == type_info(Apollo_Time) {
        c.sql_type = "INTEGER";
        c.class = .SPECIAL;
        return;
    }
    while t.type == .VARIANT t = (cast(*Type_Info_Variant) t).variant_of;
    if t.type == {
        case .BOOL;
            c.sql_type = "INTEGER";
            c.class = .BOOL;
        case .INTEGER;
            c.sql_type = "INTEGER";
            c.class = .INT;
        case .FLOAT;
            c.sql_type = "REAL";
            c.class = .FLOAT;
        case .STRING;
            c.sql_type = "TEXT";
            c.class = .TEXT;
        case .ENUM;
            info := cast(*Type_Info_Enum) t;
            c.class = ifx info.enum_type_flags & .FLAGS then Value_Class.FLAGS else .ENUM;
            c.sql_type = ifx c.as_text then "TEXT" else "INTEGER";
        case .ARRAY;
            info := cast(*Type_Info_Array) t;
            element := info.element_type;
            if element == type_info(u8) && info.array_type != .RESIZABLE {
                c.sql_type = "BLOB";
                c.class = .BLOB;
            } else if c.as_blob && info.array_type == .FIXED && (element.type == .FLOAT || element.type == .INTEGER) {
                c.sql_type = "BLOB";
                c.class = .BLOB;
            }
        case .STRUCT;
            encoded := codec_storage(cast(*Type_Info_Struct) t);
            if encoded && !codec_is_half_done(t) {
                c.sql_type = encoded;
                c.class = .SPECIAL;
            }
    }
}

// A struct with `sql_encode` and `sql_decode` chooses its own storage, which it names in `SQL_TYPE`.
codec_storage :: (info: *Type_Info_Struct) -> string {
    if !find_constant(info, "sql_encode") return "";
    named := find_constant(info, "SQL_TYPE");
    if !named || named.type.type != .STRING return "";
    return (cast(*string) *info.constant_storage[named.offset_into_constant_storage]).*;
}

codec_is_half_done :: (t: *Type_Info) -> bool {
    while t.type == .VARIANT t = (cast(*Type_Info_Variant) t).variant_of;
    if t.type != .STRUCT return false;
    info := cast(*Type_Info_Struct) t;
    encode := find_constant(info, "sql_encode") != null;
    decode := find_constant(info, "sql_decode") != null;
    if !encode && !decode return false;
    return !encode || !decode || !find_constant(info, "SQL_TYPE");
}

find_constant :: (info: *Type_Info_Struct, name: string) -> *Type_Info_Struct_Member {
    for * info.members if (it.flags & .CONSTANT) && it.name == name return it;
    return null;
}

is_poly :: (t: *Type_Info, instance: *Type_Info) -> bool {
    if t.type != .STRUCT return false;
    source := (cast(*Type_Info_Struct) instance).polymorph_source_struct;
    return source && (cast(*Type_Info_Struct) t).polymorph_source_struct == source;
}

// What an Orm_Id type holds: s64 or string.
id_key_type :: (t: *Type_Info) -> *Type_Info {
    for (cast(*Type_Info_Struct) t).members if it.name == "value" return it.type;
    return null;
}

id_target :: (t: *Type_Info) -> *Type_Info_Struct {
    s := cast(*Type_Info_Struct) t;
    parameter := s.specified_parameters[0];
    return cast(*Type_Info_Struct) (cast(**Type_Info) *s.constant_storage[parameter.offset_into_constant_storage]).*;
}

// The one-column key of a target, found without building its columns, so that mutual Ids don't recurse.
single_key_name :: (info: *Type_Info_Struct) -> string {
    for info.members {
        if it.flags & .CONSTANT continue;
        if (it.flags & .USING) && it.type.type == .STRUCT {
            inner := single_key_name(cast(*Type_Info_Struct) it.type);
            if inner return inner;
            continue;
        }
        if note_present(it.notes, "primary_key") {
            name, has_name := note_value(it.notes, "column");
            return ifx has_name then name else it.name;
        }
    }
    return "";
}

single_key :: (info: *Type_Info_Struct) -> Model_Column {
    for columns_for_checks(info) if it.primary_key return it;
    return .{};
}

key_columns :: (info: *Type_Info_Struct) -> [] Model_Column {
    columns := columns_for_checks(info);
    out: [..] Model_Column;
    composite, has_composite := note_value(info.notes, "primary_key");
    if has_composite {
        for split(composite, ",") {
            c := column_for_member(columns, it);
            if c array_add(*out, c.*);
        }
        return out;
    }
    for columns if it.primary_key array_add(*out, it);
    return out;
}

column_for_member :: (columns: [] Model_Column, name: string) -> *Model_Column {
    for * columns if it.member == name || it.short == name return it;
    return null;
}

// "name", with any " inside doubled.
sql_name :: (name: string) -> string {
    return tprint("\"%\"", replace(name, "\"", "\"\"",, temp),, temp);
}

append_member_names :: (b: *String_Builder, columns: [] Model_Column, names: string) {
    for split(names, ",",, temp) {
        if it_index append(b, ", ");
        c := column_for_member(columns, it);
        append(b, sql_name(ifx c then c.name else it));
    }
}

append_column_sql :: (b: *String_Builder, c: Model_Column, info: *Type_Info_Struct) {
    print_to_builder(b, "% %", sql_name(c.name), c.sql_type);
    if c.primary_key {
        append(b, " PRIMARY KEY");
        if c.sql_type != "INTEGER" || note_present(info.notes, "without_rowid") append(b, " NOT NULL");
    } else if !c.nullable {
        append(b, " NOT NULL");
    }
    if c.unique append(b, " UNIQUE");
    if c.default_sql print_to_builder(b, " DEFAULT %", c.default_sql);
    if c.db_default print_to_builder(b, " DEFAULT (%)", c.db_default);
    if c.reference_table {
        print_to_builder(b, " REFERENCES %(%)", sql_name(c.reference_table), sql_name(c.reference_column));
        if c.on_delete print_to_builder(b, " ON DELETE %", c.on_delete);
        if c.on_update print_to_builder(b, " ON UPDATE %", c.on_update);
    }
    if c.as_json print_to_builder(b, " CHECK (json_valid(%))", sql_name(c.name));
    fixed := ifx c.as_json then 0 else fixed_blob_size(c.value_type);
    if fixed > 0 {
        column := sql_name(c.name);
        if c.nullable print_to_builder(b, " CHECK (% IS NULL OR length(%) = %)", column, column, fixed);
        else          print_to_builder(b, " CHECK (length(%) = %)", column, fixed);
    }
}

fixed_blob_size :: (t: *Type_Info) -> int {
    if t.type != .ARRAY return 0;
    info := cast(*Type_Info_Array) t;
    if info.array_type != .FIXED return 0;
    return info.array_count * info.element_type.runtime_size;
}

foreign_key_action :: (word: string) -> string {
    if word == {
        case "cascade";     return "CASCADE";
        case "restrict";    return "RESTRICT";
        case "set_null";    return "SET NULL";
        case "set_default"; return "SET DEFAULT";
        case "no_action";   return "NO ACTION";
    }
    return "";
}

// Parents before children, keeping the given order otherwise. A cycle keeps its members in the given order.
ordered_schema :: (schema: [] Type, call: Code) -> [] Type {
    out: [..] Type;
    done: [..] bool;
    array_resize(*done, schema.count);
    for 0..schema.count - 1 {
        for i: 0..schema.count - 1 add_after_parents(*out, schema, done, i);
    }
    return out;
}

add_after_parents :: (out: *[..] Type, schema: [] Type, done: [] bool, index: int) {
    if done[index] return;
    done[index] = true;
    for columns_for_checks(cast(*Type_Info_Struct) schema[index]) {
        if !it.target continue;
        for parent, parent_index: schema {
            if (cast(*Type_Info) parent) == it.target add_after_parents(out, schema, done, parent_index);
        }
    }
    array_add(out, schema[index]);
}

report_at_call :: (message: string, call: Code) {
    nodes := compiler_get_nodes(call);
    if nodes compiler_report(message, make_location(nodes));
    else     compiler_report(message);
}

check_member_notes :: (info: *Type_Info_Struct) -> string {
    for m: info.members {
        if m.flags & .CONSTANT continue;
        for m.notes {
            word := note_word(it);
            if array_find(MEMBER_NOTES, word) || begins_with(word, "x_") continue;
            return tprint("%.%: unknown note @%. Member notes are: %", info.name, m.name, it, join(..MEMBER_NOTES, ", "));
        }
        if m.type.type == .STRUCT && ((m.flags & .USING) || note_present(m.notes, "flatten")) {
            problem := check_member_notes(cast(*Type_Info_Struct) m.type);
            if problem return problem;
        }
    }
    return "";
}

// `@default` with nothing after it: the initializer, as `insert` stores it.
take_defaults_from_initializers :: (info: *Type_Info_Struct, columns: [] Model_Column) {
    initial: *u8;
    for * columns {
        if !note_present(it.notes, "default") || it.default_sql continue;
        if !initial {
            initial = NewArray(info.runtime_size, u8).data;    // No initializer at all means a zeroed struct.
            if info.initializer info.initializer(initial);
        }
        sql, problem := initializer_sql(it, initial + it.offset);    // In temporary storage.
        it.default_sql     = copy_string(sql);
        it.default_problem = copy_string(problem);
    }
    if initial free(initial);
}

initializer_sql :: (c: *Model_Column, member: *u8) -> sql: string, problem: string {
    if c.as_json return "", "what that is as JSON can't be worked out here. Write it, as in @default('[]')";
    p := member;    // An Orm_Nullable starts with its value.
    if c.nullable {
        for (cast(*Type_Info_Struct) c.type).members {
            if it.name == "value" p = member + it.offset_in_bytes;
            if it.name == "has_value" && !(cast(*bool) (member + it.offset_in_bytes)).* return "", "this one is empty. A column that may be NULL is NULL without a default";
        }
    }
    t := c.value_type;
    if t == type_info(Apollo_Time) return tprint("%", to_milliseconds((cast(*Apollo_Time) p).* - APOLLO_TIME_FOR_JAN_1_1970)), "";
    if c.class == .SPECIAL return "", "what a codec makes of it can't be worked out here. Write it, as in @default('x')";
    if c.class == .ID t = id_key_type(t);
    while t.type == .VARIANT t = (cast(*Type_Info_Variant) t).variant_of;
    if t.type == {
        case .BOOL;    return ifx (cast(*bool) p).* then "1" else "0", "";
        case .INTEGER; return tprint("%", stored_integer(p, cast(*Type_Info_Integer) t)), "";
        case .ENUM;
            enum_type := cast(*Type_Info_Enum) t;
            raw := stored_integer(p, enum_type.internal_type);
            if !c.as_text return tprint("%", raw), "";
            for enum_type.values if it == raw return tprint("'%'", enum_type.names[it_index]), "";
            return "", tprint("% is not a value of %, so it has no name to store", raw, type_text(c.value_type));
        case .FLOAT;
            value := ifx t.runtime_size == 4 then cast(float64) (cast(*float32) p).* else (cast(*float64) p).*;
            text, problem := Json.json_text(*value);
            if problem || text == "null" return "", "SQL has no literal for infinity or NaN";
            return text, "";
        case .STRING;
            text := (cast(*string) p).*;
            if find_index_from_left(text, 0) >= 0 return "", "SQL has no literal for text with a zero byte";
            return tprint("'%'", replace(text, "'", "''",, temp)), "";
        case .ARRAY;
            bytes: [] u8;
            array := cast(*Type_Info_Array) t;
            if array.array_type == .FIXED {
                bytes.data = p;
                bytes.count = t.runtime_size;
            } else {
                bytes = (cast(*[] u8) p).*;
            }
            b: String_Builder;
            append(*b, "x'");
            for bytes print_to_builder(*b, "%", formatInt(it, base = 16, minimum_digits = 2));
            append(*b, "'");
            return builder_to_string(*b), "";
    }
    return "", tprint("a % has no SQL literal", type_text(c.value_type));
}

// An integer as a column has it: one of 2^63 or more as the s64 of the same bits.
stored_integer :: (p: *void, t: *Type_Info_Integer) -> s64 {
    if t.signed {
        if t.runtime_size == {
            case 1; return (cast(*s8) p).*;
            case 2; return (cast(*s16) p).*;
            case 4; return (cast(*s32) p).*;
        }
    } else {
        if t.runtime_size == {
            case 1; return (cast(*u8) p).*;
            case 2; return (cast(*u16) p).*;
            case 4; return (cast(*u32) p).*;
        }
    }
    return (cast(*s64) p).*;
}

// Compares a literal @default with the Jai initializer, so the two can't silently disagree.
default_mismatch :: (info: *Type_Info_Struct, c: Model_Column) -> string {
    if !c.default_sql || c.nullable return "";
    // No initializer at all means a zeroed struct, which is what `insert` would write.
    buffer := NewArray(info.runtime_size, u8);
    defer array_free(buffer);
    if info.initializer info.initializer(buffer.data);
    a: Any;
    a.type = c.value_type;
    a.value_pointer = buffer.data + c.offset;
    t := c.value_type;
    if t == type_info(Apollo_Time) {
        time := (cast(*Apollo_Time) a.value_pointer).*;
        text := tprint("%", to_milliseconds(time - APOLLO_TIME_FOR_JAN_1_1970));
        if text == c.default_sql return "";
        hint := ifx c.default_sql == "0" then ". For 1970, write `= APOLLO_TIME_FOR_JAN_1_1970` in the struct. An Apollo_Time without an initializer is the moon landing" else "";
        return tprint("%.%: initializer is % in milliseconds since 1970, as `insert` stores it, but @default says %", info.name, c.member, text, tprint("%1%2", c.default_sql, hint));
    }
    while t.type == .VARIANT t = (cast(*Type_Info_Variant) t).variant_of;
    if t.type == {
        case .ENUM;
            enum_type := cast(*Type_Info_Enum) t;
            expected := tprint("%", stored_integer(a.value_pointer, enum_type.internal_type));
            if c.as_text {
                for enum_type.values if tprint("%", it) == expected { expected = tprint("'%'", enum_type.names[it_index]); break; }
            }
            if expected != c.default_sql return tprint("%.%: initializer is stored as % but @default says %", info.name, c.member, expected, c.default_sql);
        case .INTEGER;
            text := tprint("%", stored_integer(a.value_pointer, cast(*Type_Info_Integer) t));
            if text != c.default_sql return tprint("%.%: initializer is % but @default says %", info.name, c.member, text, c.default_sql);
        case .BOOL;
            value := (cast(*bool) a.value_pointer).*;
            if c.default_sql != (ifx value then "1" else "0") && to_lower_copy(c.default_sql,, temp) != (ifx value then "true" else "false") {
                return tprint("%.%: initializer is % but @default says %", info.name, c.member, value, c.default_sql);
            }
        case .FLOAT;
            expected := ifx t.runtime_size == 4 then cast(float64) (cast(*float32) a.value_pointer).* else (cast(*float64) a.value_pointer).*;
            parsed, ok := string_to_float64(c.default_sql);
            // Two conditions, as either may be a NaN: on the official compiler `a != b` beside `||` is false with one (official compiler probe report, round 12,
            // 2026-12-12, linux-x64), and `!(a == b)` as the whole condition is right (round 11).
            DIFFERS :: "%.%: initializer is % but @default says %";
            if !ok                   return tprint(DIFFERS, info.name, c.member, expected, c.default_sql);
            if !(parsed == expected) return tprint(DIFFERS, info.name, c.member, expected, c.default_sql);
        case .STRING;
            value := (cast(*string) a.value_pointer).*;
            quoted := tprint("'%'", replace(value, "'", "''",, temp));
            if quoted != c.default_sql return tprint("%.%: initializer is \"%\" but @default says %", info.name, c.member, value, c.default_sql);
    }
    return "";
}

// Why a @json member can't be stored, or "".
json_column_problem :: (info: *Type_Info_Struct, c: Model_Column) -> string {
    if !c.as_json return "";
    if note_value(c.notes, "json") return tprint("%.%: @json takes no options on a column. They go on the members of what it stores", info.name, c.member);
    return Json.json_problem(c.value_type, tprint("%.%", info.name, c.member));
}

// The type that some type info is of. A cast from `*Type_Info` to `Type` is refused by the official compiler, and what `*info` points at
// is the same thing as a Type.
type_of_info :: (t: *Type_Info) -> Type {
    info := t;
    return (cast(*Type) *info).*;
}

type_text :: (t: *Type_Info) -> string {
    return tprint("%", type_of_info(t));
}

// ---- Notes --------------------------------------------------------------------------------------------------------

// `index` from `index(a,b)`.
note_word :: (note: string) -> string {
    i := find_index_from_left(note, #char "(");
    if i < 0 return note;
    return slice(note, 0, i);
}

// `a,b` from `index(a,b)`, or "".
note_argument :: (note: string) -> string {
    i := find_index_from_left(note, #char "(");
    if i < 0 || note[note.count - 1] != #char ")" return "";
    return slice(note, i + 1, note.count - i - 2);
}

note_value :: (notes: [] string, name: string) -> string, found: bool {
    for notes if note_word(it) == name return note_argument(it), true;
    return "", false;
}

note_present :: (notes: [] string, name: string) -> bool {
    _, found := note_value(notes, name);
    return found;
}
