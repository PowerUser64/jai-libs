// Typed reads and writes. Macros hold only the constant SQL, the parameter locals and the binds; rows are read by one
// procedure per model, so a program with many call sites does not repeat the row loop.

#scope_export

// ---- One row ------------------------------------------------------------------------------------------------------

// Inserts a row and returns it as stored, through RETURNING: its assigned key and @db_default columns included. An
// integer key of 0 means "assign one". The returned strings and blobs are in `context.allocator`, so free it with
// `free_row`, or call [insert_id] if all you want is the key.
insert :: (db: $D, value: $T) -> T, Sqlite_Error
#modify { ok, message := orm_whole_model_modify(T, D); return ok, message; } {
    conn := orm_conn(db);
    #if #run has_vectors(T) {
        err := begin_vectors(conn);
        if err.kind return no_row(T), err;
        out:, err = insert_row(conn, *value);
        if !err.kind {
            #insert #run rowid_code(T, "out");
            err = write_vectors(conn, *value, rowid, .INSERT);
            #insert #run copy_vectors_code(T, "value", "out");
        }
        err = end_vectors(conn, err);
        if err.kind {
            free_row(*out);
            return no_row(T), err;
        }
        return out, .{};
    } else {
        out, err := insert_row(conn, *value);
        return out, err;
    }
}

// Inserts a row and returns its key, allocating nothing. A text key is the given row's own string, not a copy, so a key
// the database makes for itself with `@db_default` is a compile error here: use [insert], which reads the row back.
insert_id :: (db: $D, value: $T) -> Orm_Id(T, Orm_Key_Of(T).Key), Sqlite_Error
#modify {
    ok, message := orm_whole_model_modify(T, D);
    if !ok return false, message;
    ok, message = orm_id_modify(T);
    if !ok return false, message;
    key := single_key(cast(*Type_Info_Struct) T);
    if key.db_default && !key.auto_key return false, tprint("insert_id: %.% is made by the database, so this call has no key to return. Use insert, which reads the stored row back", T, key.member);
    return true, "";
} {
    conn := orm_conn(db);
    #if #run has_vectors(T) {
        err := begin_vectors(conn);
        if err.kind return .{}, err;
        out:, err = insert_id_row(conn, *value);
        if !err.kind err = write_vectors(conn, *value, out.value, .INSERT);
        err = end_vectors(conn, err);
        if err.kind return .{}, err;
        return out, .{};
    } else {
        out, err := insert_id_row(conn, *value);
        return out, err;
    }
}

#scope_module

insert_row :: (conn: Orm_Conn, value: *$T) -> T, Sqlite_Error {
    SQL :: #run insert_sql(T, returning = true);
    s, err := orm_prepare(conn, SQL);
    if err.kind return no_row(T), err;
    defer orm_release(*s);
    err = bind_insert(s, value);
    if err.kind return no_row(T), err;
    has_row:, err = step(s.stmt);
    if err.kind return no_row(T), with_sql(err, SQL);
    out: T;
    err = read_model(s.stmt, *out);
    if err.kind return no_row(T), err;
    copy_members(s.stmt, *out);
    return out, .{};
}

insert_id_row :: (conn: Orm_Conn, value: *$T) -> Orm_Id(T, Orm_Key_Of(T).Key), Sqlite_Error {
    SQL :: #run insert_sql(T, returning = false);
    out: Orm_Id(T, Orm_Key_Of(T).Key);
    s, err := orm_prepare(conn, SQL);
    if err.kind return out, err;
    defer orm_release(*s);
    err = bind_insert(s, value);
    if err.kind return out, err;
    err = orm_run(*s);
    if err.kind return out, err;
    AUTO_KEY :: #run has_auto_key(T);
    #if AUTO_KEY {
        out.value = last_insert_rowid(conn.db);
    } else {
        // The key was given, and a rowid alias is the only key last_insert_rowid speaks for.
        out = id_of(value.*);
    }
    return out, .{};
}

#scope_export

// Inserts many rows in one transaction with one prepared statement, or none if any fails. Inside a transaction of
// yours it joins it, and rolls back only its own rows.
insert_many :: (db: $D, values: [] $T) -> Sqlite_Error
#modify { ok, message := orm_model_modify(T, D); return ok, message; } {
    SQL :: #run insert_sql(T, returning = false);
    conn := orm_conn(db);
    outer := in_transaction(conn.db);
    err: Sqlite_Error;
    if outer err = savepoint(conn.db, "orm_insert_many");
    else     err = exec(conn.db, "BEGIN IMMEDIATE");
    if err.kind return err;

    s:, err = orm_prepare(conn, SQL);
    defer orm_release(*s);
    if !err.kind {
        for * value: values {
            err = bind_insert(s, value);
            if err.kind break;
            err = exec(s.stmt);
            if err.kind {
                err = with_sql(err, SQL);
                break;
            }
            #if #run has_vectors(T) {
                #insert #run rowid_code(T, "value");
                if rowid == 0 rowid = last_insert_rowid(conn.db);
                err = write_vectors(conn, value, rowid, .INSERT);
                if err.kind break;
            }
        }
    }
    if err.kind {
        if outer {
            rollback_to_savepoint(conn.db, "orm_insert_many");
            release_savepoint(conn.db, "orm_insert_many");
        } else if in_transaction(conn.db) {
            exec(conn.db, "ROLLBACK");
        }
        return err;
    }
    if outer return release_savepoint(conn.db, "orm_insert_many");
    err = exec(conn.db, "COMMIT");
    if err.kind && in_transaction(conn.db) exec(conn.db, "ROLLBACK");
    return err;
}

// Inserts each row unless one with the same key or unique column is already there, and returns how many went in, in one
// transaction, or none if something else fails: a NULL in a `NOT NULL` column or a missing foreign key is still an error.
//
// ```jai
// #import "Basic";
// #import "sqlite";
// #import "sqlite/orm";
//
// Tag :: struct @table(tags) {
//     id:   s64;    @primary_key
//     name: string; @unique
// }
//
// main :: () {
//     db := open_database(":memory:");
//     defer close(*db);
//     create_table(db, Tag);
//     n, err := insert_or_ignore(db, Tag.[.{name = "a"}, .{name = "b"}]);
//     assert(err.kind == .NONE && n == 2);
//     n, err = insert_or_ignore(db, Tag.[.{name = "b"}, .{name = "c"}]);
//     assert(err.kind == .NONE && n == 1);
// }
// ```
insert_or_ignore :: (db: $D, values: [] $T) -> inserted: int, Sqlite_Error
#modify {
    ok, message := orm_whole_model_modify(T, D);
    if !ok return false, message;
    if has_vectors(T) return false, tprint("insert_or_ignore: % has a @vector member, and a row that was ignored must keep its own vector. Check first, or use upsert", T);
    return true, "";
} {
    SQL :: #run tprint("% ON CONFLICT DO NOTHING", insert_sql(T, returning = false));
    conn := orm_conn(db);
    outer := in_transaction(conn.db);
    err: Sqlite_Error;
    if outer err = savepoint(conn.db, "orm_insert_many");
    else     err = exec(conn.db, "BEGIN IMMEDIATE");
    if err.kind return 0, err;

    inserted := 0;
    s:, err = orm_prepare(conn, SQL);
    defer orm_release(*s);
    if !err.kind {
        for * value: values {
            err = bind_insert(s, value);
            if err.kind break;
            err = exec(s.stmt);
            if err.kind {
                err = with_sql(err, SQL);
                break;
            }
            inserted += changes(conn.db);
        }
    }
    if err.kind {
        if outer {
            rollback_to_savepoint(conn.db, "orm_insert_many");
            release_savepoint(conn.db, "orm_insert_many");
        } else if in_transaction(conn.db) {
            exec(conn.db, "ROLLBACK");
        }
        return 0, err;
    }
    if outer err = release_savepoint(conn.db, "orm_insert_many");
    else     err = exec(conn.db, "COMMIT");
    if err.kind {
        // A COMMIT that failed leaves the transaction open, and nothing later would ever make it permanent.
        if !outer && in_transaction(conn.db) exec(conn.db, "ROLLBACK");
        return 0, err;
    }
    return inserted, .{};
}

// The row with this key. Not found is not an error: `found` is false and the error is OK.
find :: (db: $D, $T: Type, key: $K, $call := #caller_code) -> T, found: bool, Sqlite_Error
#modify {
    ok, message := orm_model_modify(T, D);
    if !ok return false, message;
    ok, message = key_type_check(T, K);
    return ok, message;
}
#expand {
    #insert #run key_constant_check(T, K, call, "find");
    row, found, last := find_row(orm_conn(db), T, key, KEY_HAS_ITS_BITS);
    return row, found, last;
} @UseResult

#scope_module

find_row :: (conn: Orm_Conn, $T: Type, key: $K, $has_its_bits: bool) -> T, found: bool, Sqlite_Error {
    SQL :: #run find_sql(T);
    s, err := orm_prepare(conn, SQL);
    if err.kind return no_row(T), false, err;
    defer orm_release(*s);
    err = bind_lookup_key(s, key, #run key_use(T), has_its_bits);
    if err.kind return no_row(T), false, err;
    has_row:, err = step(s.stmt);
    if err.kind return no_row(T), false, with_sql(err, SQL);
    if !has_row return no_row(T), false, .{};
    out: T;
    err = read_model(s.stmt, *out);
    if err.kind return no_row(T), false, err;
    copy_members(s.stmt, *out);
    return out, true, .{};
}

bind_lookup_key :: (s: Orm_Stmt, key: $K, $use: Integer_Use, $has_its_bits: bool) -> Sqlite_Error {
    #if use == .BITS return bind_for_bits(s, 1, key, false, has_its_bits, "");
    else             return bind_number(s, 1, key, use, S64_MIN, S64_MAX, "");
}

// An untyped constant of 2^63 or more is a negative s64 by the time it gets to a procedure, and so another row's key. For a u64 key its bits are
// right, and one below zero isn't. Declares KEY_HAS_ITS_BITS, whether a negative s64 is such a constant.
key_constant_check :: (T: Type, K: Type, call: Code, procedure: string) -> string {
    NO :: "KEY_HAS_ITS_BITS :: false;\n";
    if key_use(T) != .BITS return join(NO, Json.constant_check_code(cast(*Type_Info) K, call, procedure, "key", 2));
    argument := Json.argument_of(call, "key", 2);
    if K != s64 || !argument return NO;
    b: String_Builder;
    location := make_location(argument);
    print_to_builder(*b, "KEY_HAS_ITS_BITS :: is_constant(#insert,scope(call) %1);\n#if KEY_HAS_ITS_BITS { #run check_not_below_zero((#insert,scope(call) %1) < 0, ", quoted(tprint("%;", expression_text(argument))));
    print_to_builder(*b, "%, %, %, %); }\n", quoted(location.fully_pathed_filename), location.line_number, location.character_number, quoted(display_text(argument)));
    return builder_to_string(*b);
}

#scope_export

// The row an Orm_Id points at: `org, found, err := find(db, user.org);`.
find :: (db: $D, id: Orm_Id($T, $K)) -> T, found: bool, Sqlite_Error
#modify { ok, message := orm_model_modify(T, D); return ok, message; } {
    a, b, c := find_row(orm_conn(db), T, id.value, true);    // An Orm_Id has the bits of a u64.
    return a, b, c;
} @UseResult

// Writes every non-key column of a row, found by key. @db_default columns belong to the database, so they aren't
// written. No such row is not an error: `changes(db)` is 0.
//
// A model's `@vector` members are written too, in the same transaction.
update :: (db: $D, value: $T) -> Sqlite_Error
#modify {
    ok, message := orm_keyed_modify(T, D);
    if !ok return false, message;
    if !has_updatable_column(T) && !has_vectors(T) return false, tprint("update: % has only key columns, so there is nothing to write", T);
    return true, "";
} {
    conn := orm_conn(db);
    #if #run has_vectors(T) {
        err := begin_vectors(conn);
        if err.kind return err;
        err = update_row(conn, *value);
        if !err.kind && changes(conn.db) > 0 {
            #insert #run rowid_code(T, "value");
            err = write_vectors(conn, *value, rowid, .REPLACE);
        }
        return end_vectors(conn, err);
    } else {
        return update_row(conn, *value);
    }
}

#scope_module

update_row :: (conn: Orm_Conn, value: *$T) -> Sqlite_Error {
    SQL :: #run update_sql(T);
    s, err := orm_prepare(conn, SQL);
    if err.kind return err;
    defer orm_release(*s);
    err = bind_update(s, value);
    if err.kind return err;
    return orm_run(*s);
}

#scope_export

// Deletes a row, found by key. No such row is not an error: `changes(db)` is 0.
delete :: (db: $D, value: $T) -> Sqlite_Error
#modify { ok, message := orm_keyed_modify(T, D); return ok, message; } {
    SQL :: #run delete_sql(T);
    s, err := orm_prepare(orm_conn(db), SQL);
    if err.kind return err;
    defer orm_release(*s);
    err = bind_key(s, *value, 1);
    if err.kind return err;
    return orm_run(*s);
}

// Deletes the row with this key. A key that matches nothing is not an error.
delete_by_id :: (db: $D, $T: Type, key: $K, $call := #caller_code) -> Sqlite_Error
#modify {
    ok, message := orm_model_modify(T, D);
    if !ok return false, message;
    ok, message = key_type_check(T, K);
    return ok, message;
}
#expand {
    #insert #run key_constant_check(T, K, call, "delete_by_id");
    return delete_row(orm_conn(db), T, key, KEY_HAS_ITS_BITS);
}

#scope_module

delete_row :: (conn: Orm_Conn, $T: Type, key: $K, $has_its_bits: bool) -> Sqlite_Error {
    SQL :: #run delete_sql(T);
    s, err := orm_prepare(conn, SQL);
    if err.kind return err;
    defer orm_release(*s);
    err = bind_lookup_key(s, key, #run key_use(T), has_its_bits);
    if err.kind return err;
    return orm_run(*s);
}

#scope_export

// Inserts a row, or on a conflict in the named columns updates the row that is there, and returns it as stored. By
// default every other column takes the new value; `set` says otherwise, and may use excluded(it.x) for the new one.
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
//     stored, err := upsert(db, User.{email = "a@x", age = 1}, #code it.email);
//     free_row(*stored);
//     stored, err = upsert(db, User.{email = "a@x", age = 2}, #code it.email);
//     defer free_row(*stored);
//     assert(err.kind == .NONE && stored.age == 2);
//
//     stored2, err2 := upsert(db, User.{email = "a@x", age = 40}, #code it.email, set = #code it.age += 1);
//     defer free_row(*stored2);
//     assert(err2.kind == .NONE && stored2.age == 3);
// }
// ```
//
// A model's `@vector` members are written in the same transaction: replaced by default, and with your own `set`, kept
// as they were on a row that was already there.
upsert :: (db: $D, value: $T, $conflict: Code, $set: Code = NO_CODE, $call := #caller_code) -> T, Sqlite_Error
#modify { ok, message := orm_model_modify(T, D); return ok, message; }
#expand {
    conn := orm_conn(db);
    #if #run has_vectors(T) {
        vector_err := begin_vectors(conn);
        if vector_err.kind return no_row(T), vector_err;
    }
    VECTOR_WRITE :: #run vector_write_of(set);
    #insert #run upsert_code(T, conflict, set, call);
    result, last := finish_upsert(*s, *value, err);
    #if #run has_vectors(T) {
        if !last.kind {
            #insert #run rowid_code(T, "result");
            last = write_vectors(conn, *value, rowid, VECTOR_WRITE);
            if !last.kind last = read_vectors_back(conn, *result, rowid);
        }
        last = end_vectors(conn, last);
        if last.kind {
            free_row(*result);
            return no_row(T), last;
        }
    }
    return result, last;
}

// ---- Many rows ----------------------------------------------------------------------------------------------------

// The rows matching a filter, in `context.allocator`: free them with `free_rows`, or pass `,, temp` or a pool.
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
//     insert_id(db, User.{email = "b@y", age = 50});
//     min := 30;
//     pattern := "%@x";
//     rows, err := select(db, User, #code it.age > min && like(it.email, pattern), order_by = #code it.age, limit = 10);
//     defer free_rows(rows);
//     assert(err.kind == .NONE && rows.count == 1 && rows[0].email == "a@x");
//
//     for select(db, User, order_by = (#code it.age),, temp) assert(it.age >= 40);
// }
// ```
select :: (db: $D, $T: Type, $where: Code = ALL_ROWS, $order_by: Code = NO_ORDER, $descending := false, limit := -1, offset := 0, $call := #caller_code) -> [] T, Sqlite_Error
#modify { ok, message := orm_model_modify(T, D); return ok, message; }
#expand {
    conn := orm_conn(db);
    #insert #run select_code(T, where, order_by, descending, call, 6);
    rows, last := collect_rows(*s, T, err);
    return rows, last;
} @UseResult

// The first row matching a filter. Not found is not an error, as with [find].
find_where :: (db: $D, $T: Type, $where: Code, $order_by: Code = NO_ORDER, $descending := false, offset := 0, $call := #caller_code) -> T, found: bool, Sqlite_Error
#modify { ok, message := orm_model_modify(T, D); return ok, message; }
#expand {
    conn := orm_conn(db);
    limit := 1;
    #insert #run select_code(T, where, order_by, descending, call, 5);
    row, found, last := first_row(*s, T, err);
    return row, found, last;
} @UseResult

// The rows matching a filter, one at a time, allocating nothing. `it`'s strings and blobs borrow from SQLite until the
// next iteration: use `copy_row` on what you keep. `error` is required, since a loop can't return one, and is OK or the
// failure after the loop. `break` and `return` are fine.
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
//     err: Sqlite_Error;
//     for u: each(db, User, #code it.age > min, error = *err) assert(u.email == "a@x");
//     assert(err.kind == .NONE);
// }
// ```
each :: (db: $D, $T: Type, $where: Code = ALL_ROWS, error: *Sqlite_Error, $order_by: Code = NO_ORDER, $descending := false, limit := -1, offset := 0, $call := #caller_code) -> Each_Row(T, where, order_by, descending, call)
#modify { ok, message := orm_model_modify(T, D); return ok, message; } {
    out: Each_Row(T, where, order_by, descending, call);
    out.conn = orm_conn(db);
    out.error = error;
    out.limit = limit;
    out.offset = offset;
    return out;
}

// What [each] returns, for `for` to go over.
Each_Row :: struct(T: Type, where: Code, order_by: Code, descending: bool, call: Code) {
    conn: Orm_Conn;
    error: *Sqlite_Error;
    limit: int;
    offset: int;
}

// See [each].
for_expansion :: (e: *$E/Each_Row, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    // Under the names that the inserted code uses.
    T          :: E.T;
    where      :: E.where;
    order_by   :: E.order_by;
    descending :: E.descending;
    call       :: E.call;
    #assert flags == 0 "sqlite/orm: each() goes forward, by value";
    conn := e.conn;
    limit := e.limit;
    offset := e.offset;
    #insert #run select_code(T, where, order_by, descending, call, 7);
    defer orm_release(*s);
    it_index := -1;
    it: T;
    e.error.* = .{};
    while !err.kind {
        has_row, step_err := step(s.stmt);
        if step_err.kind { err = with_sql(step_err, SQL); break; }
        if !has_row break;
        it_index += 1;
        err = read_model(s.stmt, *it);
        if err.kind break;
        #scope_bind(iterators)(it_index, it);
        #insert,scope(body_scope) body;
    }
    e.error.* = err;
}

// How many rows match.
count :: (db: $D, $T: Type, $where: Code = ALL_ROWS, $call := #caller_code) -> int, Sqlite_Error
#modify { ok, message := orm_model_modify(T, D); return ok, message; }
#expand {
    conn := orm_conn(db);
    #insert #run aggregate_code(T, "count(*)", where, call);
    n, last := first_value(*s, int, err);
    return n, last;
} @UseResult

// Whether any row matches. It stops at the first.
exists :: (db: $D, $T: Type, $where: Code = ALL_ROWS, $call := #caller_code) -> bool, Sqlite_Error
#modify { ok, message := orm_model_modify(T, D); return ok, message; }
#expand {
    conn := orm_conn(db);
    #insert #run exists_code(T, where, call);
    n, last := first_value(*s, bool, err);
    return n, last;
} @UseResult

// One computed value over the rows: `total, err := select_value(db, Orm_Nullable(int), Order, #code sum(it.cents), #code it.paid);`
// An aggregate over no rows is NULL, so ask for an Orm_Nullable unless it's count.
select_value :: (db: $D, $V: Type, $T: Type, $expression: Code, $where: Code = ALL_ROWS, $call := #caller_code) -> V, Sqlite_Error
#modify { ok, message := orm_model_modify(T, D); return ok, message; }
#expand {
    conn := orm_conn(db);
    #insert #run select_value_code(T, expression, where, call);
    n, last := first_value(*s, V, err);
    return n, last;
} @UseResult

// One computed value per row, as an array in `context.allocator`, ready for `in(it.x, list)`. Free it with [free_values].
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
// main :: () {
//     db := open_database(":memory:");
//     defer close(*db);
//     create_table(db, User);
//     insert_id(db, User.{email = "a@x", age = 40});
//     insert_id(db, User.{email = "b@x", age = 20});
//     emails, err := select_values(db, string, User, #code it.email, #code it.age > 30);
//     defer free_values(emails);
//     assert(err.kind == .NONE && emails.count == 1 && emails[0] == "a@x");
// }
// ```
select_values :: (db: $D, $V: Type, $T: Type, $expression: Code, $where: Code = ALL_ROWS, $order_by: Code = NO_ORDER, $descending := false, limit := -1, offset := 0, $call := #caller_code) -> [] V, Sqlite_Error
#modify { ok, message := orm_model_modify(T, D); return ok, message; }
#expand {
    conn := orm_conn(db);
    #insert #run select_values_code(T, expression, where, order_by, descending, call);
    values, last := collect_values(*s, V, err);
    return values, last;
} @UseResult

// Frees what [select_values] or [fetch_values] returned, under the allocator it was made with: each string or blob, and
// the array.
free_values :: (values: [] $V) {
    for values free_view(it);
    array_free(values);
}

// Changes the rows matching a filter and returns how many. The filter is required: [update_all] says you mean every row.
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
//     id := insert_id(db, User.{email = "a@x", age = 40});
//     bump := 2;
//     n, err := update_where(db, User, #code it.age += bump, #code it.id == id);
//     assert(err.kind == .NONE && n == 1);
//     n, err = update_where(db, User, #code { it.age = 1; it.email = "b@x"; }, #code it.age > 40);
//     assert(err.kind == .NONE && n == 1);
// }
// ```
//
// A `@vector` member can be set too, to a `[N] float32` (or a slice of N) from your code: `#code it.embedding = v`. Each
// matching row gets that vector, in the same transaction as the other columns.
update_where :: (db: $D, $T: Type, $set: Code, $where: Code, $call := #caller_code) -> int, Sqlite_Error
#modify { ok, message := orm_model_modify(T, D); return ok, message; }
#expand {
    conn := orm_conn(db);
    #insert #run update_where_code(T, set, where, call, "update_where");
    return n, last;
}

// Changes every row and returns how many. See [update_where] for some of them.
update_all :: (db: $D, $T: Type, $set: Code, $call := #caller_code) -> int, Sqlite_Error
#modify { ok, message := orm_model_modify(T, D); return ok, message; }
#expand {
    conn := orm_conn(db);
    #insert #run update_where_code(T, set, ALL_ROWS, call, "");
    return n, last;
}

// Deletes the rows matching a filter and returns how many. The filter is required: [delete_all] says you mean every row.
delete_where :: (db: $D, $T: Type, $where: Code, $call := #caller_code) -> int, Sqlite_Error
#modify { ok, message := orm_model_modify(T, D); return ok, message; }
#expand {
    conn := orm_conn(db);
    #insert #run delete_where_code(T, where, call, "delete_where");
    n, last := finish_write(*s, conn, err);
    return n, last;
}

// Deletes every row and returns how many. See [delete_where] for some of them.
delete_all :: (db: $D, $T: Type, $call := #caller_code) -> int, Sqlite_Error
#modify { ok, message := orm_model_modify(T, D); return ok, message; }
#expand {
    conn := orm_conn(db);
    #insert #run delete_where_code(T, ALL_ROWS, call, "");
    n, last := finish_write(*s, conn, err);
    return n, last;
}

// The SQL a filter becomes, as a constant. Parameters show as `?`, and nothing is evaluated.
filter_sql :: ($T: Type, $where: Code) -> string #expand {
    TEXT :: #run filter_sql_text(T, where);
    return TEXT;
} @UseResult

// The SELECT a [select] with these arguments would run, as a constant.
to_sql :: ($T: Type, $where: Code = ALL_ROWS, $order_by: Code = NO_ORDER, $descending := false) -> string #expand {
    TEXT :: #run select_sql_text(T, where, order_by, descending);
    return TEXT;
} @UseResult

// ---- Reading and binding a whole model: the escape hatch --------------------------------------------------------

// Reads the current row into `out` by position, in the model's column order, then its `@vector` members, as
// [column_list] gives them. Strings and blobs borrow from SQLite.
read_model :: (s: Sqlite_Stmt, out: *$T) -> Sqlite_Error {
    err: Sqlite_Error;
    #insert #run read_model_code(T);
    return .{};
}

// The text pieces, for your own SQL: `SELECT % FROM users`.
column_list :: ($T: Type) -> string #expand {
    TEXT :: #run column_list_sql(T);
    return TEXT;
} @UseResult

#scope_module

ALL_ROWS :: #code true;
NO_ORDER :: #code null;
NO_CODE :: #code null;

orm_whole_model_modify :: (T: Type, D: Type) -> bool, string {
    ok, message := orm_model_modify(T, D);
    if !ok return false, message;
    if is_partial(T) return false, tprint("A Orm_Partial is for reading and updating. Insert the whole model");
    return true, "";
}

orm_keyed_modify :: (T: Type, D: Type) -> bool, string {
    ok, message := orm_model_modify(T, D);
    if !ok return false, message;
    if !key_columns(cast(*Type_Info_Struct) T).count return false, tprint("% has no key member, so a row can't be found", T);
    return true, "";
}

has_updatable_column :: (T: Type) -> bool {
    info := cast(*Type_Info_Struct) T;
    keys := key_columns(info);
    for columns_for_checks(info) if is_written(it) && !is_key_column(keys, it) return true;
    return false;
}

key_use :: (T: Type) -> Integer_Use {
    return ifx is_u64(key_columns(cast(*Type_Info_Struct) T)[0].value_type) then Integer_Use.BITS else .COMPARED;
}

key_type_check :: (T: Type, K: Type) -> bool, string {
    info := cast(*Type_Info_Struct) T;
    keys := key_columns(info);
    if keys.count != 1 return false, tprint("% has a composite key. Use find_where(db, %, #code it.a == x && it.b == y)", T, T);
    key := keys[0];
    a := cast(*Type_Info) K;
    if a == key.value_type return true, "";
    if is_poly(a, type_info(Orm_Id(Orm_Nullable(int)))) {
        target := id_target(a);
        id_is_text := id_key_type(a).type == .STRING;
        if key.class == .INT && !id_is_text && target == info return true, "";
        if key.class == .TEXT && id_is_text && target == info return true, "";
        if key.class == .ID && a == key.value_type return true, "";
        return false, tprint("This key is an Orm_Id(%), and % is what was asked for", target.name, T);
    }
    if key.class == .INT || (key.class == .ID && key.sql_type != "TEXT") {
        if a.type == .INTEGER return true, "";
    }
    if (key.class == .TEXT || (key.class == .ID && key.sql_type == "TEXT")) && a.type == .STRING return true, "";
    if key.class == .BLOB && a.type == .ARRAY return true, "";
    return false, tprint("%.% is %, and this key is a %", T, key.member, type_text(key.value_type), type_text(a));
}

// ---- SQL ----------------------------------------------------------------------------------------------------------

// The model's columns, then each `@vector` member read from its vec1 table, which needs FROM to name the model's table.
column_list_sql :: (T: Type) -> string {
    return tprint("%1%2", base_column_list_sql(T), vector_columns_sql(T));
}

// Only the model's own columns, as RETURNING needs: the vectors are written after it.
base_column_list_sql :: (T: Type) -> string {
    b: String_Builder;
    for columns_for_checks(cast(*Type_Info_Struct) T) {
        if it_index append(*b, ", ");
        append(*b, sql_name(it.name));
    }
    return builder_to_string(*b);
}

is_written :: (c: Model_Column) -> bool { return !c.db_default; }

insert_sql :: (T: Type, returning: bool) -> string {
    b: String_Builder;
    columns := columns_for_checks(cast(*Type_Info_Struct) T);
    print_to_builder(*b, "INSERT INTO % (", sql_name(orm_table_name(T)));
    written := 0;
    for columns {
        if !is_written(it) continue;
        if written append(*b, ", ");
        append(*b, sql_name(it.name));
        written += 1;
    }
    append(*b, ") VALUES (");
    for 0..written - 1 {
        if it append(*b, ", ");
        append(*b, "?");
    }
    append(*b, ")");
    if returning print_to_builder(*b, " RETURNING %", base_column_list_sql(T));
    return builder_to_string(*b);
}

find_sql :: (T: Type) -> string {
    return tprint("SELECT % FROM % WHERE % LIMIT 1", column_list_sql(T), sql_name(orm_table_name(T)), key_condition(T));
}

key_condition :: (T: Type) -> string {
    b: String_Builder;
    for key_columns(cast(*Type_Info_Struct) T) {
        if it_index append(*b, " AND ");
        print_to_builder(*b, "% = ?", sql_name(it.name));
    }
    return builder_to_string(*b);
}

update_sql :: (T: Type) -> string {
    info := cast(*Type_Info_Struct) T;
    keys := key_columns(info);
    b: String_Builder;
    print_to_builder(*b, "UPDATE % SET ", sql_name(orm_table_name(T)));
    written := 0;
    for columns_for_checks(info) {
        if !is_written(it) || is_key_column(keys, it) continue;
        if written append(*b, ", ");
        print_to_builder(*b, "% = ?", sql_name(it.name));
        written += 1;
    }
    // A model with nothing but its key and vectors: this finds the row, so that changes() says whether it's there.
    if !written for keys print_to_builder(*b, "%1% = %2", ifx it_index then ", " else "", sql_name(it.name));
    print_to_builder(*b, " WHERE %", key_condition(T));
    return builder_to_string(*b);
}

delete_sql :: (T: Type) -> string {
    return tprint("DELETE FROM % WHERE %", sql_name(orm_table_name(T)), key_condition(T));
}

is_key_column :: (keys: [] Model_Column, c: Model_Column) -> bool {
    for keys if it.name == c.name return true;
    return false;
}

// ---- Generated per model ------------------------------------------------------------------------------------------

label_of :: (T: Type, c: Model_Column) -> string {
    return tprint("%.%", orm_table_name(T), c.name);
}

read_model_code :: (T: Type) -> string {
    b: String_Builder;
    columns := columns_for_checks(cast(*Type_Info_Struct) T);
    for columns {
        reader := "read_value";
        if it.as_text reader = "read_enum_text";
        if it.as_json reader = "read_json";
        print_to_builder(*b, "err = %(s, %, *out.%, %); if err.kind return err;\n", reader, it_index, it.member, quoted(label_of(T, it)));
    }
    append(*b, read_vectors_code(T, columns.count));
    return builder_to_string(*b);
}

has_auto_key :: (T: Type) -> bool {
    return single_key(cast(*Type_Info_Struct) T).auto_key;
}

// What an upsert does with the row's vectors: without a `set`, they're replaced too.
vector_write_of :: (set: Code) -> Vector_Write {
    if is_no_order(code_root(set)) return .REPLACE;
    return .KEEP;
}

// The bind for one column, in the insert and update statements.
append_column_bind :: (b: *String_Builder, T: Type, c: Model_Column, position: int, auto_key: bool) {
    binder := "bind_value";
    if c.as_text binder = "bind_enum_text";
    if c.as_json {
        print_to_builder(b, "err = bind_json(s, %, value.%, %); if err.kind return err;\n", position, c.member, quoted(label_of(T, c)));
    } else if auto_key {
        print_to_builder(b, "if value.% == 0 err = bind(s, %, SQL_NULL); else err = bind_value(s, %, value.%);\nif err.kind return err;\n", c.member, position, position, c.member);
    } else if c.class == .ENUM && !c.as_text {
        print_to_builder(b, "err = bind_enum_number(s, %, value.%, %); if err.kind return err;\n", position, c.member, quoted(label_of(T, c)));
    } else {
        print_to_builder(b, "err = %(s, %, value.%); if err.kind return err;\n", binder, position, c.member);
    }
}

bind_insert :: (s: Sqlite_Stmt, value: *$T) -> Sqlite_Error {
    err: Sqlite_Error;
    #insert #run -> string {
        b: String_Builder;
        position := 1;
        for columns_for_checks(cast(*Type_Info_Struct) T) {
            if !is_written(it) continue;
            append_column_bind(*b, T, it, position, it.auto_key);
            position += 1;
        }
        return builder_to_string(*b);
    };
    return .{};
}

bind_update :: (s: Sqlite_Stmt, value: *$T) -> Sqlite_Error {
    err: Sqlite_Error;
    #insert #run -> string {
        info := cast(*Type_Info_Struct) T;
        keys := key_columns(info);
        b: String_Builder;
        position := 1;
        for columns_for_checks(info) {
            if !is_written(it) || is_key_column(keys, it) continue;
            append_column_bind(*b, T, it, position, false);
            position += 1;
        }
        print_to_builder(*b, "return bind_key(s, value, %);\n", position);
        return builder_to_string(*b);
    };
}

bind_key :: (s: Sqlite_Stmt, value: *$T, first: int) -> Sqlite_Error {
    err: Sqlite_Error;
    #insert #run -> string {
        b: String_Builder;
        for key_columns(cast(*Type_Info_Struct) T) {
            print_to_builder(*b, "err = bind_value(s, first + %, value.%); if err.kind return err;\n", it_index, it.member);
        }
        return builder_to_string(*b);
    };
    return .{};
}

// The members that hold memory: their paths, with `.value` for an Orm_Nullable.
owned_paths :: (T: Type) -> [] string {
    out: [..] string;
    for columns_for_checks(cast(*Type_Info_Struct) T) {
        if it.as_json continue;
        path := it.member;
        if it.nullable path = tprint("%.value", path);
        t := it.value_type;
        while t.type == .VARIANT t = (cast(*Type_Info_Variant) t).variant_of;
        if t.type == .STRING || t == type_info([] u8) array_add(*out, path);
        else if it.class == .ID && it.sql_type == "TEXT" array_add(*out, tprint("%.value", path));
    }
    return out;
}

// Can this type have a string or an array in it, at any depth?
holds_views :: (type: *Type_Info) -> bool {
    if type.type == {
        case .STRING;  return true;
        case .VARIANT; return holds_views((cast(*Type_Info_Variant) type).variant_of);
        case .ARRAY;
            array := cast(*Type_Info_Array) type;
            return array.array_type != .FIXED || holds_views(array.element_type);
        case .STRUCT;
            info := cast(*Type_Info_Struct) type;
            if info.textual_flags & .UNION return false;
            for info.members if !(it.flags & .CONSTANT) && holds_views(it.type) return true;
    }
    return false;
}

// What a codec's `sql_decode` took from the text or blob it was given is SQLite's, and gone with the next row. So every string and
// array that points into one of this row's gets memory of its own. What the codec allocated itself stays as it is.
copy_borrowed :: (s: Sqlite_Stmt, type: *Type_Info, value: *void) {
    count := column_count(s);
    values := NewArray(count, string,, temp);
    for i: 0..count - 1 {
        stored := column_type(s, i);
        if stored == .TEXT || stored == .BLOB values[i] = cast(string) column(s, i, [] u8);
    }
    copy_borrowed(values, type, value);
}

copy_borrowed :: (values: [] string, type: *Type_Info, p: *void) {
    if type.type == {
        case .VARIANT; copy_borrowed(values, (cast(*Type_Info_Variant) type).variant_of, p);
        case .STRING;  copy_borrowed_view(values, cast(*string) p, 1);
        case .ARRAY;
            info := cast(*Type_Info_Array) type;
            size := info.element_type.runtime_size;
            items := cast(*u8) p;
            number := info.array_count;
            if info.array_type != .FIXED {
                view := cast(*string) p;    // A view and a resizable array start with the same two fields.
                copy_borrowed_view(values, view, size);
                items = view.data;
                number = view.count;
            }
            if holds_views(info.element_type) for 0..number - 1 copy_borrowed(values, info.element_type, items + it * size);
        case .STRUCT;
            info := cast(*Type_Info_Struct) type;
            if info.textual_flags & .UNION return;
            for info.members if !(it.flags & .CONSTANT) copy_borrowed(values, it.type, (cast(*u8) p) + it.offset_in_bytes);
    }
}

copy_borrowed_view :: (values: [] string, view: *string, item_size: int) {
    if !view.data return;
    for values {
        if !it.data || view.data < it.data || view.data > it.data + it.count continue;
        if !view.count {
            view.data = null;
            return;
        }
        bytes: string;
        bytes.count = view.count * item_size;
        bytes.data = alloc(bytes.count);
        memcpy(bytes.data, view.data, bytes.count);
        view.data = bytes.data;
        return;
    }
}

copy_members :: (s: Sqlite_Stmt, out: *$T) {
    #insert #run -> string {
        b: String_Builder;
        for owned_paths(T) print_to_builder(*b, "copy_view(*out.%);\n", it);
        for columns_for_checks(cast(*Type_Info_Struct) T) if it.as_json print_to_builder(*b, "copy_json_member(*out.%);\n", it.member);
        for columns_for_checks(cast(*Type_Info_Struct) T) {
            if it.as_json || it.class != .SPECIAL || !holds_views(it.value_type) continue;
            print_to_builder(*b, "copy_borrowed(s, type_info(type_of(out.%1)), *out.%1);\n", ifx it.nullable then tprint("%.value", it.member) else it.member);
        }
        return builder_to_string(*b);
    };
}

collect_rows :: (s: *Orm_Stmt, $T: Type, first_error: Sqlite_Error) -> [] T, Sqlite_Error {
    defer orm_release(s);
    out: [..] T;
    if first_error.kind return out, first_error;
    while true {
        has_row, err := step(s.stmt);
        if err.kind {
            free_rows(cast([] T) out);
            empty: [] T;
            return empty, with_sql(err, sql_text(s.stmt));
        }
        if !has_row break;
        item: T;
        err = read_model(s.stmt, *item);
        if !err.kind {
            copy_members(s.stmt, *item);
            array_add(*out, item);
            continue;
        }
        free_rows(cast([] T) out);
        empty: [] T;
        return empty, err;
    }
    return out, .{};
}

first_row :: (s: *Orm_Stmt, $T: Type, first_error: Sqlite_Error) -> T, found: bool, Sqlite_Error {
    defer orm_release(s);
    if first_error.kind return no_row(T), false, first_error;
    has_row, err := step(s.stmt);
    if err.kind return no_row(T), false, with_sql(err, sql_text(s.stmt));
    if !has_row return no_row(T), false, .{};
    out: T;
    err = read_model(s.stmt, *out);
    if err.kind return no_row(T), false, err;
    copy_members(s.stmt, *out);
    return out, true, .{};
}

// What a value holds that was read in place, and so needs freeing or copying. The rest hold nothing.
free_view :: (value: $V) {
    SHAPE :: #run shape_of(type_info(V));
    #if SHAPE == .STRING || SHAPE == .BYTES {
        if value.count free(value.data);
    } else #if SHAPE == .ID || SHAPE == .NULLABLE {
        free_view(value.value);
    } else #if SHAPE == .VARIANT {
        Base :: #run base_type(type_info(V));
        free_view(cast(Base) value);
    }
}

// Copies a value read in place, so that it outlives the statement.
own_value :: (s: Sqlite_Stmt, out: *$V) {
    SHAPE :: #run shape_of(type_info(V));
    #if SHAPE == .STRING || SHAPE == .BYTES {
        copy_view(out);
    } else #if SHAPE == .ID || SHAPE == .NULLABLE {
        own_value(s, *out.value);
    } else #if SHAPE == .VARIANT {
        Base :: #run base_type(type_info(V));
        own_value(s, cast(*Base) out);
    } else #if SHAPE == .CODEC {
        #if #run holds_views(type_info(V)) copy_borrowed(s, type_info(V), out);
    }
}

collect_values :: (s: *Orm_Stmt, $V: Type, first_error: Sqlite_Error) -> [] V, Sqlite_Error {
    defer orm_release(s);
    out: [..] V;
    if first_error.kind return out, first_error;
    while true {
        has_row, err := step(s.stmt);
        if !err.kind && !has_row break;
        item: V;
        if !err.kind err = read_value(s.stmt, 0, *item, "the result");
        if err.kind {
            free_values(cast([] V) out);
            empty: [] V;
            return empty, with_sql(err, sql_text(s.stmt));
        }
        own_value(s.stmt, *item);
        array_add(*out, item);
    }
    return out, .{};
}

first_value :: (s: *Orm_Stmt, $V: Type, first_error: Sqlite_Error) -> V, Sqlite_Error {
    defer orm_release(s);
    out: V;
    if first_error.kind return out, first_error;
    has_row, err := step(s.stmt);
    if err.kind return out, with_sql(err, sql_text(s.stmt));
    if !has_row return out, .{};
    err = read_value(s.stmt, 0, *out, "the result");
    if err.kind return out, err;
    // A string read in place wouldn't outlive the statement's release, below.
    own_value(s.stmt, *out);
    return out, .{};
}

finish_write :: (s: *Orm_Stmt, conn: Orm_Conn, first_error: Sqlite_Error) -> int, Sqlite_Error {
    defer orm_release(s);
    if first_error.kind return 0, first_error;
    err := orm_run(s);
    if err.kind return 0, err;
    return changes(conn.db), .{};
}

finish_upsert :: (s: *Orm_Stmt, value: *$T, first_error: Sqlite_Error) -> T, Sqlite_Error {
    defer orm_release(s);
    if first_error.kind return no_row(T), first_error;
    err := bind_insert(s.stmt, value);
    if err.kind return no_row(T), err;
    has_row:, err = step(s.stmt);
    if err.kind return no_row(T), with_sql(err, sql_text(s.stmt));
    out: T;
    err = read_model(s.stmt, *out);
    if err.kind return no_row(T), err;
    copy_members(s.stmt, *out);
    return out, .{};
}

// ---- What the macros insert ----------------------------------------------------------------------------------------

new_walk :: (T: Type) -> Filter_Walk {
    w: Filter_Walk;
    w.info = cast(*Type_Info_Struct) T;
    w.columns = columns_for_checks(w.info);
    return w;
}

// A walk for filters and orders, which may use any column of the table. An Orm_Partial says what to read or write, not
// what to look at.
new_table_walk :: (T: Type) -> Filter_Walk {
    w := new_walk(T);
    use_whole_table(*w, T);
    return w;
}

use_whole_table :: (w: *Filter_Walk, T: Type) {
    if !is_partial(T) return;
    parent := partial_parent(T);
    w.info = cast(*Type_Info_Struct) parent;
    w.columns = columns_for_checks(w.info);
}

select_sql_parts :: (w: *Filter_Walk, T: Type, where: Code, order_by: Code, descending: bool, paged: bool) -> string {
    condition := walk_filter(w, where, "", "");
    order := walk_order(w, order_by, descending);
    b: String_Builder;
    print_to_builder(*b, "SELECT % FROM %", column_list_sql(T), sql_name(orm_table_name(T)));
    if condition print_to_builder(*b, " WHERE %", condition);
    if order print_to_builder(*b, " ORDER BY %", order);
    if paged append(*b, " LIMIT ? OFFSET ?");
    return builder_to_string(*b);
}

page_check_code :: (call: Code, offset_at: int) -> string {
    return join(Json.constant_check_code(type_info(s64), call, "offset", "offset", offset_at),
                Json.constant_check_code(type_info(s64), call, "limit", "limit", offset_at - 1));
}

// `offset_at` is where the call has its offset, with the limit before it, for what is given without a name.
select_code :: (T: Type, where: Code, order_by: Code, descending: bool, call: Code, offset_at: int) -> string {
    paged := offset_at > 0;
    w := new_table_walk(T);
    sql := select_sql_parts(*w, T, where, order_by, descending, paged);
    if w.problem {
        report_walk(*w, call);
        return "";
    }
    b: String_Builder;
    append(*b, statement_code(*w, sql));
    if paged append(*b, page_check_code(call, offset_at));
    if paged print_to_builder(*b, "if !err.kind err = bind(s, %, limit);\nif !err.kind err = bind(s, %, offset);\n", w.parameters.count + 1, w.parameters.count + 2);
    return builder_to_string(*b);
}

filter_sql_text :: (T: Type, where: Code) -> string {
    w := new_table_walk(T);
    text := walk_filter(*w, where, "", "");
    if w.problem report_walk(*w, where);
    return text;
}

select_sql_text :: (T: Type, where: Code, order_by: Code, descending: bool) -> string {
    w := new_table_walk(T);
    text := select_sql_parts(*w, T, where, order_by, descending, false);
    if w.problem report_walk(*w, where);
    return text;
}

aggregate_code :: (T: Type, what: string, where: Code, call: Code) -> string {
    w := new_table_walk(T);
    condition := walk_filter(*w, where, "", "");
    if w.problem {
        report_walk(*w, call);
        return "";
    }
    sql := tprint("SELECT % FROM %", what, sql_name(orm_table_name(T)));
    if condition sql = tprint("% WHERE %", sql, condition);
    return statement_code(*w, sql);
}

select_value_code :: (T: Type, expression: Code, where: Code, call: Code) -> string {
    w := new_table_walk(T);
    what := walk(*w, code_root(expression));
    read_operand(*w, *what);
    condition := walk_filter(*w, where, "", "");
    if w.problem {
        report_walk(*w, call);
        return "";
    }
    sql := tprint("SELECT % FROM %", what.text, sql_name(orm_table_name(T)));
    if condition sql = tprint("% WHERE %", sql, condition);
    return statement_code(*w, sql);
}

select_values_code :: (T: Type, expression: Code, where: Code, order_by: Code, descending: bool, call: Code) -> string {
    w := new_table_walk(T);
    what := walk(*w, code_root(expression));
    read_operand(*w, *what);
    condition := walk_filter(*w, where, "", "");
    order := walk_order(*w, order_by, descending);
    if w.problem {
        report_walk(*w, call);
        return "";
    }
    sql := tprint("SELECT % FROM %", what.text, sql_name(orm_table_name(T)));
    if condition sql = tprint("% WHERE %", sql, condition);
    if order sql = tprint("% ORDER BY %", sql, order);
    sql = tprint("% LIMIT ? OFFSET ?", sql);
    b: String_Builder;
    append(*b, statement_code(*w, sql));
    append(*b, page_check_code(call, 8));
    print_to_builder(*b, "if !err.kind err = bind(s, %, limit);\nif !err.kind err = bind(s, %, offset);\n", w.parameters.count + 1, w.parameters.count + 2);
    return builder_to_string(*b);
}

exists_code :: (T: Type, where: Code, call: Code) -> string {
    w := new_table_walk(T);
    condition := walk_filter(*w, where, "", "");
    if w.problem {
        report_walk(*w, call);
        return "";
    }
    inner := tprint("SELECT 1 FROM %", sql_name(orm_table_name(T)));
    if condition inner = tprint("% WHERE %", inner, condition);
    return statement_code(*w, tprint("SELECT EXISTS (%)", inner));
}

// Inserts code leaving the count in `n` and the error in `last`.
update_where_code :: (T: Type, set: Code, where: Code, call: Code, required: string) -> string {
    w := new_walk(T);
    w.allow_vector_sets = true;
    assignments := walk_assignments(*w, set);
    first_condition := w.parameters.count;
    use_whole_table(*w, T);
    condition := walk_filter(*w, where, required, tprint("update_all(db, %, ...)", T));
    if w.problem {
        report_walk(*w, call);
        return "";
    }
    table := sql_name(orm_table_name(T));
    sql := tprint("UPDATE % SET %", table, assignments);
    if condition sql = tprint("% WHERE %", sql, condition);
    if !w.vector_sets.count return tprint("%n, last := finish_write(*s, conn, err);\n", statement_code(*w, sql));

    // Vectors live in tables of their own. The matching rows' keys are read first, before anything changes, and each
    // gets the vector; then the model's own columns are updated, if any are set. All of it in one savepoint.
    b: String_Builder;
    keys_sql := tprint("SELECT %.% FROM %", table, sql_name(vector_key(w.info).name), table);
    if condition keys_sql = tprint("% WHERE %", keys_sql, condition);
    print_to_builder(*b, "KEYS_SQL :: %;\n", quoted(keys_sql));
    for w.parameters append_parameter(*b, it, it_index, *w);
    append(*b, "n: int;\nlast: Sqlite_Error;\n");
    for w.vector_sets {
        p := w.parameters[it];
        print_to_builder(*b, "if !last.kind last = vector_length_error(P%1.count, %2, %3);\n", it, p.vector.dimensions, quoted(tprint("%.%", w.info.name, p.vector.member)));
    }
    append(*b, "if !last.kind last = begin_vectors(conn);\nif !last.kind {\n");
    append(*b, "    keys: [..] s64;\n    keys.allocator = temp;\n    {\n        s, err := orm_prepare(conn, KEYS_SQL);\n");
    append_binds(*b, *w, first_condition, w.parameters.count, 1);
    append(*b, "        last = collect_keys(*s, err, *keys);\n    }\n");
    append(*b, "    for rowid: keys {\n");
    for w.vector_sets {
        p := w.parameters[it];
        print_to_builder(*b, "        if !last.kind last = %;\n", write_vector_call(T, p.vector, "rowid", tprint("P%", it), ".REPLACE"));
    }
    append(*b, "        if last.kind break;\n    }\n");
    if assignments {
        print_to_builder(*b, "    if !last.kind {\n        SQL :: %;\n        s, err := orm_prepare(conn, SQL);\n", quoted(sql));
        append_binds(*b, *w, 0, w.parameters.count, 1);
        append(*b, "        n, last = finish_write(*s, conn, err);\n    }\n");
    } else {
        append(*b, "    n = keys.count;\n");
    }
    append(*b, "    last = end_vectors(conn, last);\n    if last.kind n = 0;\n}\n");
    return builder_to_string(*b);
}

delete_where_code :: (T: Type, where: Code, call: Code, required: string) -> string {
    w := new_table_walk(T);
    condition := walk_filter(*w, where, required, tprint("delete_all(db, %)", T));
    if w.problem {
        report_walk(*w, call);
        return "";
    }
    sql := tprint("DELETE FROM %", sql_name(orm_table_name(T)));
    if condition sql = tprint("% WHERE %", sql, condition);
    return statement_code(*w, sql);
}

upsert_code :: (T: Type, conflict: Code, set: Code, call: Code) -> string {
    w := new_walk(T);
    w.allow_excluded = true;
    info := w.info;

    target: String_Builder;
    targets: [..] string;
    root := code_root(conflict);
    terms: [..] *Code_Node;
    if root.kind == .LITERAL && (cast(*Code_Literal) root).value_type == .ARRAY {
        for (cast(*Code_Literal) root).array_literal_info.array_members array_add(*terms, it);
    } else {
        array_add(*terms, root);
    }
    for terms {
        operand := walk_column(*w, it);
        if w.problem break;
        if !operand.column || operand.json {
            fail(*w, it, "upsert: the conflict target must be columns");
            break;
        }
        array_add(*targets, operand.column.name);
    }
    for targets {
        if it_index append(*target, ", ");
        append(*target, sql_name(it));
    }

    assignments: string;
    if is_no_order(code_root(set)) {
        b: String_Builder;
        written := 0;
        keys := key_columns(info);
        for w.columns {
            if !is_written(it) || is_key_column(keys, it) || array_find(targets, it.name) continue;
            if written append(*b, ", ");
            print_to_builder(*b, "% = excluded.%", sql_name(it.name), sql_name(it.name));
            written += 1;
        }
        assignments = builder_to_string(*b);
    } else {
        assignments = walk_assignments(*w, set);
    }
    if w.problem {
        report_walk(*w, call);
        return "";
    }

    written := 0;
    for w.columns if is_written(it) written += 1;
    // With nothing else to change, a no-op update still makes RETURNING give the row that's there: a get-or-create.
    if !assignments assignments = tprint("% = excluded.%", sql_name(targets[0]), sql_name(targets[0]));
    action := tprint("DO UPDATE SET %", assignments);
    sql := tprint("% ON CONFLICT(%) % RETURNING %", insert_sql(T, returning = false), builder_to_string(*target), action, base_column_list_sql(T));
    return statement_code(*w, sql, first_parameter = written + 1);
}
