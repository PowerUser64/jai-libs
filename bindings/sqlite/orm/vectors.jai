// Vector members. A `[N] float32` member noted `@vector(N,cos)` or `@vector(N,l2)` isn't a column of the model's table:
// it lives in a vec1 table of its own, `<table>_<member>`, whose rowid is the row's integer key. The ORM writes both in
// one transaction, a trigger deletes the vector with its row, reads join it back, and [nearest_models] searches it.
//
// vec1 must be enabled on the connection first, with `enable_sqlite_vectors()` from `sqlite/vector`.

#scope_export

// One result of [nearest_models]: a row, and its distance from the query by the member's metric. L2 is the squared
// Euclidean distance; cosine is 1 minus the cosine similarity.
Orm_Neighbor :: struct(T: Type) {
    row: T;
    distance: float64;
}

// The `k` rows whose vector `member` is nearest to `query`, nearest first, that match `where`, as [select] would read
// them, with their distances. `member` names a `@vector` member: `.embedding`, or `#code it.embedding`. In
// `context.allocator`: free them with `free_rows`, or pass `,, temp` or a pool.
//
// The distances are always computed from the stored vectors, so they're exact. The search itself is exact on the
// default flat index. If the vector table has been trained for approximate search (`train_vector_index` from
// `sqlite/vector`, on [vector_table_name]), this fetches `candidates` rows from the index, 10 * k by default, and keeps
// the k nearest, searching `nprobe` of its buckets (a fraction below 1, a count from 1; 0 keeps vec1's 0.05). Measure
// what that misses with `vector_recall`.
//
// `where` filters on the model's own columns, after vec1 proposes rows, which it keeps doing until k pass.
//
// ```jai
// #import "Basic";
// #import "sqlite";
// #import "sqlite/orm";
// #import "sqlite/vector";
//
// Doc :: struct @table(docs) {
//     id:        s64;         @primary_key
//     title:     string;
//     year:      int;
//     embedding: [3] float32; @vector(3,cos)
// }
//
// main :: () {
//     assert(enable_sqlite_vectors().kind == .NONE);
//     db := open_database(":memory:");
//     defer close(*db);
//     assert(create_table(db, Doc).kind == .NONE);
//     insert_id(db, Doc.{title = "cats", year = 2020, embedding = .[1, 0, 0]});
//     insert_id(db, Doc.{title = "dogs", year = 2024, embedding = .[0.8, 0.6, 0]});
//
//     query := float32.[1, 0.1, 0];
//     hits, err := nearest_models(db, Doc, .embedding, query, k = 1);
//     defer free_rows(hits);
//     assert(err.kind == .NONE && hits[0].row.title == "cats" && hits[0].row.embedding[0] == 1);
//
//     since := 2022;
//     recent := nearest_models(db, Doc, .embedding, query, k = 1, where = (#code it.year >= since),, temp);
//     assert(recent[0].row.title == "dogs");
// }
// ```
nearest_models :: (db: $D, $T: Type, $member: Code, query: [] float32, k := 10, $where: Code = ALL_ROWS, candidates := 0, nprobe: float64 = 0, $call := #caller_code) -> [] Orm_Neighbor(T), Sqlite_Error
#modify { return orm_model_modify(T, D); }
#expand {
    conn := orm_conn(db);
    #insert #run nearest_models_code(T, member, where, call);
    rows, last := collect_neighbors(*s, T, err, conn, COMPANION, query, k, candidates, nprobe, FILTERED, LIMIT_PARAMETER);
    return rows, last;
} @UseResult

// The name of the vec1 table holding a vector member, as a constant: `vector_table_name(Doc, .embedding)` is
// "docs_embedding". For `train_vector_index` and `vector_recall` from `sqlite/vector`, and your own SQL.
vector_table_name :: ($T: Type, $member: Code, $call := #caller_code) -> string #expand {
    NAME :: #run -> string {
        vector := vector_member_for(T, member, call);
        return ifx vector then vector.table else "";
    };
    return NAME;
} @UseResult

#scope_module

// A `@vector` member.
Vector_Member :: struct {
    member: string;         // Its name in the struct.
    table: string;          // Its vec1 table: <table>_<member>.
    dimensions: int;
    metric: string;         // vec1's word: "cos" or "l2".
    index: string;          // "flat" or "none".
    type: *Type_Info;
}

has_vectors :: (T: Type) -> bool {
    return vector_members(cast(*Type_Info_Struct) T).count > 0;
}

// The `@vector` members of a model, top level only. Memoized while compiling, like its columns.
vector_members :: (info: *Type_Info_Struct) -> [] Vector_Member {
    if #compile_time {
        for compile_time_vectors if it.info == info return it.members;
    }
    allocator := ifx #compile_time then context.allocator else temp;
    out: [..] Vector_Member;
    out.allocator = allocator;
    table := table_name(xx info);
    for m: info.members {
        if m.flags & .CONSTANT continue;
        argument, has := note_value(m.notes, "vector");
        if !has continue;
        v: Vector_Member;
        v.member = m.name;
        v.table = sprint("%_%", table, m.name,, allocator);
        v.type = m.type;
        v.metric = "cos";
        v.index = "flat";
        parts := split(argument, ",",, temp);
        if parts.count >= 1 v.dimensions = string_to_int(trim(parts[0]));
        if parts.count >= 2 v.metric = trim(parts[1]);
        if parts.count >= 3 v.index = trim(parts[2]);
        array_add(*out, v);
    }
    if #compile_time {
        entry: type_of(compile_time_vectors[0]);
        entry.info = info;
        entry.members = out;
        array_add(*compile_time_vectors, entry);
    }
    return out;
}

compile_time_vectors: [..] struct { info: *Type_Info_Struct; members: [] Vector_Member; };

// What's wrong with a model's `@vector` notes, or "".
vector_problem :: (info: *Type_Info_Struct) -> string {
    for m: info.members {
        if m.flags & .CONSTANT continue;
        if (m.flags & .USING) || note_present(m.notes, "flatten") {
            if m.type.type == .STRUCT && nested_vector(cast(*Type_Info_Struct) m.type) {
                return tprint("%.%: @vector works on a member of the model itself, not inside a `using` or @flatten struct", info.name, m.name);
            }
            continue;
        }
        argument, has := note_value(m.notes, "vector");
        if !has continue;
        name := tprint("%.%", info.name, m.name);
        array := cast(*Type_Info_Array) m.type;
        if m.type.type != .ARRAY || array.array_type != .FIXED || array.element_type != type_info(float32) {
            return tprint("%: @vector needs a [N] float32, and this is a %", name, type_text(m.type));
        }
        parts := split(argument, ",",, temp);
        if !argument || parts.count < 2 || parts.count > 3 {
            return tprint("%: write @vector(%,cos) or @vector(%,l2), with the length and the metric, and optionally flat or none after them", name, array.array_count, array.array_count);
        }
        dimensions, ok := string_to_int(trim(parts[0]));
        if !ok || dimensions != array.array_count {
            return tprint("%: @vector(%) says % floats, and the member holds %", name, argument, trim(parts[0]), array.array_count);
        }
        if dimensions < 2 || dimensions > 4096 return tprint("%: vec1 takes vectors of 2 to 4096 floats, and this has %", name, dimensions);
        metric := trim(parts[1]);
        if metric != "cos" && metric != "l2" return tprint("%: @vector(%): the metric is cos or l2, not %", name, argument, metric);
        if parts.count == 3 {
            index := trim(parts[2]);
            if index != "flat" && index != "none" return tprint("%: @vector(%): the index is flat or none, not %", name, argument, index);
        }
        for m.notes {
            word := note_word(it);
            if word == "vector" || begins_with(word, "x_") continue;
            return tprint("%: @% doesn't go with @vector, which stores the member in a table of its own", name, word);
        }
        key := single_key(info);
        if !key.primary_key || key.class != .INT || key.nullable || note_present(info.notes, "without_rowid") || note_present(info.notes, "primary_key") {
            return tprint("%: @vector needs the model to have an integer @primary_key, which its vector table uses as its rowid", name);
        }
    }
    return "";
}

nested_vector :: (info: *Type_Info_Struct) -> bool {
    for info.members {
        if note_present(it.notes, "vector") return true;
        if it.type.type == .STRUCT && ((it.flags & .USING) || note_present(it.notes, "flatten")) && nested_vector(cast(*Type_Info_Struct) it.type) return true;
    }
    return false;
}

// The DDL for a model's vector tables, after its own: each vec1 table, its index and metric (only when the table is
// new, so a trained index is never replaced), a trigger deleting the vector with its row, and one moving it when the
// key changes. Statements end in `;`.
create_vectors_sql :: (T: Type) -> string {
    info := cast(*Type_Info_Struct) T;
    vectors := vector_members(info);
    if !vectors.count return "";
    table := sql_name(table_name(T));
    key := sql_name(single_key(info).name);
    b: String_Builder;
    b.allocator = temp;
    for vectors {
        name := sql_name(it.table);
        print_to_builder(*b, "CREATE VIRTUAL TABLE IF NOT EXISTS % USING vec1(vector);\n", name);
        print_to_builder(*b, "INSERT INTO %1(cmd, arg) SELECT 'rebuild', '{index:\"%2\", distance:\"%3\"}' WHERE NOT EXISTS (SELECT 1 FROM %4);\n",
                         name, it.index, it.metric, sql_name(tprint("%_model", it.table)));
        print_to_builder(*b, "CREATE TRIGGER IF NOT EXISTS %1 AFTER DELETE ON %2 BEGIN DELETE FROM %3 WHERE rowid = old.%4; END;\n",
                         sql_name(tprint("%_delete", it.table)), table, name, key);
        print_to_builder(*b, "CREATE TRIGGER IF NOT EXISTS %1 AFTER UPDATE OF %4 ON %2 WHEN new.%4 IS NOT old.%4 BEGIN UPDATE %3 SET rowid = new.%4 WHERE rowid = old.%4; END;\n",
                         sql_name(tprint("%_key", it.table)), table, name, key);
    }
    return builder_to_string(*b,, context.allocator);
}

// The column list's part for vectors: each one read from its table by the row's key, named after its member.
vector_columns_sql :: (T: Type) -> string {
    info := cast(*Type_Info_Struct) T;
    b: String_Builder;
    b.allocator = temp;
    table := sql_name(table_name(T));
    for vector_members(info) {
        key := sql_name(single_key(info).name);
        print_to_builder(*b, ", (SELECT vector FROM % WHERE rowid = %.%) AS %", sql_name(it.table), table, key, sql_name(it.member));
    }
    return builder_to_string(*b,, context.allocator);
}

// The code reading vectors after a model's columns, if the statement has them: RETURNING doesn't, and the caller fills
// them in from what it wrote.
read_vectors_code :: (T: Type, first: int) -> string {
    vectors := vector_members(cast(*Type_Info_Struct) T);
    if !vectors.count return "";
    b: String_Builder;
    print_to_builder(*b, "if column_count(s) >= % {\n", first + vectors.count);
    for vectors {
        label := tprint("%.%", orm_table_name(T), it.member);
        print_to_builder(*b, "    err = read_vector(s, %, *out.%, %, %); if err.kind return err;\n", first + it_index, it.member, quoted(label), quoted(it.table));
    }
    append(*b, "}\n");
    return builder_to_string(*b);
}

read_vector :: (s: Sqlite_Stmt, index: int, out: *$V, label: string, table: string) -> Sqlite_Error {
    if column_type(s, index) == .NULL {
        return orm_error(.MISMATCH, tprint("%: this row has no vector in %, which happens when it was written without the ORM", label, table));
    }
    return read_value(s, index, out, label);
}

// The code copying vectors from what was written into what was read back.
copy_vectors_code :: (T: Type, from: string, to: string) -> string {
    b: String_Builder;
    for vector_members(cast(*Type_Info_Struct) T) print_to_builder(*b, "%1.%3 = %2.%3;\n", to, from, it.member);
    return builder_to_string(*b);
}

// How [write_vectors] treats a vector already stored under the rowid.
Vector_Write :: enum u8 {
    INSERT;     // There's none: the row is new.
    REPLACE;    // Overwrite it, or add one if there's none.
    KEEP;       // Leave it, or add one if there's none.
}

// Writes a row's vectors under its rowid.
write_vectors :: (conn: Orm_Conn, value: *$T, rowid: s64, mode: Vector_Write) -> Sqlite_Error {
    err: Sqlite_Error;
    #insert #run -> string {
        b: String_Builder;
        for vector_members(cast(*Type_Info_Struct) T) {
            name := sql_name(it.table);
            print_to_builder(*b, "err = write_vector(conn, %, %, %, rowid, value.%, mode, %); if err.kind return err;\n",
                             quoted(tprint("INSERT INTO %(rowid, vector) VALUES (?, ?)", name)),
                             quoted(tprint("UPDATE % SET vector = ? WHERE rowid = ?", name)),
                             quoted(tprint("SELECT count(*) FROM % WHERE rowid = ?", name)), it.member,
                             quoted(tprint("%.%", orm_table_name(T), it.member)));
        }
        return builder_to_string(*b);
    };
    return .{};
}

write_vector :: (conn: Orm_Conn, insert_sql: string, update_sql: string, exists_sql: string, rowid: s64, vector: [] float32, mode: Vector_Write, label: string) -> Sqlite_Error {
    if mode == .REPLACE {
        s, err := orm_prepare(conn, update_sql);
        if err.kind return err;
        defer orm_release(*s);
        err = bind(s.stmt, 1, vector);
        if !err.kind err = bind(s.stmt, 2, rowid);
        if !err.kind err = orm_run(*s);
        if err.kind return labelled(err, label);
        if changes(conn.db) > 0 return .{};
    } else if mode == .KEEP {
        s, err := orm_prepare(conn, exists_sql);
        if err.kind return err;
        defer orm_release(*s);
        err = bind(s.stmt, 1, rowid);
        has_row: bool;
        if !err.kind has_row, err = step(s.stmt);
        if err.kind return labelled(err, label);
        if has_row && column(s.stmt, 0, int) > 0 return .{};
    }
    s, err := orm_prepare(conn, insert_sql);
    if err.kind return err;
    defer orm_release(*s);
    err = bind(s.stmt, 1, rowid);
    if !err.kind err = bind(s.stmt, 2, vector);
    if !err.kind err = orm_run(*s);
    return labelled(err, label);
}

// Reads a row's vectors from their tables into `out`.
read_vectors_back :: (conn: Orm_Conn, out: *$T, rowid: s64) -> Sqlite_Error {
    err: Sqlite_Error;
    #insert #run -> string {
        b: String_Builder;
        for vector_members(cast(*Type_Info_Struct) T) {
            label := tprint("%.%", orm_table_name(T), it.member);
            print_to_builder(*b, "{\n    s, prepare_err := orm_prepare(conn, %);\n", quoted(tprint("SELECT vector FROM % WHERE rowid = ?", sql_name(it.table))));
            append(*b, "    if prepare_err.kind return prepare_err;\n    defer orm_release(*s);\n");
            append(*b, "    err = bind(s.stmt, 1, rowid);\n    has_row: bool;\n    if !err.kind has_row, err = step(s.stmt);\n    if err.kind return err;\n");
            print_to_builder(*b, "    if !has_row return orm_error(.MISMATCH, %);\n", quoted(tprint("%: the row has no vector in %", label, it.table)));
            print_to_builder(*b, "    err = read_vector(s.stmt, 0, *out.%, %, %);\n    if err.kind return err;\n}\n", it.member, quoted(label), quoted(it.table));
        }
        return builder_to_string(*b);
    };
    return .{};
}

// Says what to do when vec1 isn't enabled on the connection.
vector_hint :: (err: Sqlite_Error) -> Sqlite_Error {
    if !err.kind || !contains(err.message, "no such module: vec1") return err;
    out := err;
    out.message = tprint("%. A model with @vector needs vec1: call enable_sqlite_vectors() from sqlite/vector before opening the connection", err.message);
    return out;
}

labelled :: (err: Sqlite_Error, label: string) -> Sqlite_Error {
    if !err.kind return err;
    out := err;
    out.message = tprint("%: %", label, err.message);
    return out;
}

// A write of a model with vectors happens inside this savepoint, so the row and its vectors are stored together or
// not at all, in a transaction of yours or on their own.
VECTOR_SAVEPOINT :: "orm_vectors";

begin_vectors :: (conn: Orm_Conn) -> Sqlite_Error {
    return savepoint(conn.db, VECTOR_SAVEPOINT);
}

// Keeps the writes if `err` is OK, and otherwise undoes them, returning `err`.
end_vectors :: (conn: Orm_Conn, err: Sqlite_Error) -> Sqlite_Error {
    if err.kind {
        rollback_to_savepoint(conn.db, VECTOR_SAVEPOINT);
        release_savepoint(conn.db, VECTOR_SAVEPOINT);
        return err;
    }
    return release_savepoint(conn.db, VECTOR_SAVEPOINT);
}

// The code assigning a row's key to `rowid`.
rowid_code :: (T: Type, from: string) -> string {
    return tprint("rowid := cast(s64) %.%;\n", from, single_key(cast(*Type_Info_Struct) T).member);
}

// The vector member a `.name` or `it.name` names, or null with the problem reported at `call`.
vector_member_for :: (T: Type, member: Code, call: Code) -> *Vector_Member {
    root := code_root(member);
    name := "";
    if root && root.kind == .BINARY_OPERATOR {
        op := cast(*Code_Binary_Operator) root;
        left_ok := !op.left || (op.left.kind == .IDENT && (cast(*Code_Ident) op.left).name == "it");
        if op.operator_type == #char "." && left_ok && op.right && op.right.kind == .IDENT name = (cast(*Code_Ident) op.right).name;
    } else if root && root.kind == .IDENT {
        name = (cast(*Code_Ident) root).name;
    }
    info := cast(*Type_Info_Struct) T;
    if !name {
        report_at_call(tprint("name a @vector member of % as .member or #code it.member", info.name), call);
        return null;
    }
    for * vector_members(info) if it.member == name return it;
    report_at_call(tprint("%.% is not a @vector member", info.name, name), call);
    return null;
}

nearest_models_code :: (T: Type, member: Code, where: Code, call: Code) -> string {
    vector := vector_member_for(T, member, call);
    if !vector return "";
    w := new_walk(T);
    condition := walk_filter(*w, where, "", "");
    if w.problem {
        report_walk(*w, call);
        return "";
    }
    table := sql_name(orm_table_name(T));
    key := sql_name(single_key(w.info).name);
    distance := ifx vector.metric == "cos" then "vec1_cos_distance" else "vec1_l2_distance";
    // Parameter 1 is the query and 2 vec1's settings; the filter's come next, then the two limits. vec1 proposes rows
    // nearest first, and with a filter it keeps going (streaming) until enough of them pass it. The outer query keeps
    // the nearest by true distance.
    //
    // vec1 ignores streaming on an index of "none", so with a filter there this compares every row instead, which is
    // what that index does anyway. ?2 is still bound, so that the parameters number the same.
    scan := condition && vector.index == "none";
    inner: String_Builder;
    if scan {
        print_to_builder(*inner, "SELECT %1, %2(?1, v.vector) AS orm_distance FROM %3 AS v CROSS JOIN %4 WHERE ?2 IS NOT NULL AND %4.%5 = v.rowid",
                         column_list_sql(T), distance, sql_name(vector.table), table, key);
    } else {
        print_to_builder(*inner, "SELECT %1, %2(?1, v.vector) AS orm_distance FROM %3(?1, ?2) AS v CROSS JOIN %4 WHERE %4.%5 = v.rowid",
                         column_list_sql(T), distance, sql_name(vector.table), table, key);
    }
    if condition print_to_builder(*inner, " AND (%)", condition);
    if scan append(*inner, " ORDER BY orm_distance");
    append(*inner, " LIMIT ?");
    sql := tprint("SELECT * FROM (%) ORDER BY orm_distance LIMIT ?", builder_to_string(*inner));
    b: String_Builder;
    print_to_builder(*b, "COMPANION :: %;\n", quoted(vector.table));
    print_to_builder(*b, "FILTERED :: %;\n", ifx scan then "false" else ifx condition then "true" else "false");
    print_to_builder(*b, "LIMIT_PARAMETER :: %;\n", 3 + w.parameters.count);
    append(*b, statement_code(*w, sql, first_parameter = 3));
    return builder_to_string(*b);
}

collect_neighbors :: (s: *Orm_Stmt, $T: Type, first_error: Sqlite_Error, conn: Orm_Conn, companion: string, query: [] float32, k: int, candidates: int, nprobe: float64, filtered: bool, limit_parameter: int) -> [] Orm_Neighbor(T), Sqlite_Error {
    defer orm_release(s);
    out: [..] Orm_Neighbor(T);
    if first_error.kind return out, first_error;
    if k < 1 return out, orm_error(.RANGE, "nearest_models: k must be at least 1");
    approximate, exhaustive, err := vector_table_kind(conn.db, companion);
    if err.kind return out, err;
    if filtered && exhaustive {
        // Built for a flat index, and the table has since been changed to "none", where vec1 can't stream.
        return out, orm_error(.MISUSE, tprint("nearest_models: % has an index of \"none\", which can't be searched with a filter this way. Note the member @vector(N,metric,none), or rebuild the table with a flat index", companion));
    }
    fetch := k;
    if approximate fetch = ifx candidates > 0 then candidates else 10 * k;
    else if candidates > k fetch = candidates;
    fetch = max(fetch, k);

    err = bind(s.stmt, 1, query);
    probe := ifx nprobe > 0 then tprint(", nprobe:%", formatFloat(nprobe, trailing_width = 6, zero_removal = .YES)) else "";
    if !err.kind err = bind(s.stmt, 2, tprint("{K:%1%2%3}", fetch, probe, ifx filtered then ", streaming:1" else ""));
    if !err.kind err = bind(s.stmt, limit_parameter, fetch);
    if !err.kind err = bind(s.stmt, limit_parameter + 1, k);
    if err.kind return out, err;
    distance_column := -1;
    while true {
        has_row, step_err := step(s.stmt);
        if step_err.kind {
            err = with_sql(step_err, sql_text(s.stmt));
            break;
        }
        if !has_row break;
        if distance_column < 0 distance_column = column_count(s.stmt) - 1;
        item: Orm_Neighbor(T);
        err = read_model(s.stmt, *item.row);
        if err.kind break;
        item.distance = column(s.stmt, distance_column, float64);
        copy_members(*item.row);
        array_add(*out, item);
    }
    if err.kind {
        free_rows(cast([] Orm_Neighbor(T)) out);
        empty: [] Orm_Neighbor(T);
        return empty, err;
    }
    return out, .{};
}

// Whether a vec1 table's index holds compressed codes, so that its own distances are estimates, and whether it's an
// index of "none", which can't stream.
vector_table_kind :: (db: Sqlite_Db, table: string) -> approximate: bool, exhaustive: bool, Sqlite_Error {
    SQL :: "SELECT (json_extract(model, '$.index') = 'trained' AND coalesce(json_extract(model, '$.codesize'), 0) > 0) | (json_extract(model, '$.index') = 'none') << 1 FROM vec1cat WHERE database = 'main' AND name = ?";
    answer, err := query_value(db, int, SQL, table);
    if err.kind == .DONE {
        // vec1cat lists the tables this connection has opened, and preparing a query on it opens it.
        _, open_err := query_value(db, int, tprint("SELECT count(*) FROM (SELECT rowid FROM % LIMIT 0)", sql_name(table)));
        if open_err.kind return false, false, open_err;
        answer, err = query_value(db, int, SQL, table);
    }
    if err.kind return false, false, err;
    return (answer & 1) != 0, (answer & 2) != 0, .{};
}
