// SQLite, statically linked, with a Jai-flavoured API.
//
//     #import "sqlite";
//
//     db, err := open("app.db");
//     if err.code { log_error("%", err.message); return; }
//     defer close(*db);
//
//     exec(db, "create table if not exists people(name text, age int)");
//     exec(db, "insert into people values (?, ?)", "Ada", 36);
//
//     q := prepare(db, "select name, age from people where age > ?");
//     defer finalize(*q);
//     bind(q, 1, 30);
//     for row: rows(*q) print("% is %\n", column(row, 0, string), column(row, 1, int));
//
// Procedures that can fail return a [Sqlite_Error] last; its `code` is `.OK` (zero) on success, and you may ignore it
// when you don't care. Strings read from a row are borrowed from SQLite; see [column]. Strings in an error, and those
// returned by the query_* procedures, are in temporary storage, so `copy_string` what you want to keep.
//
// The whole C API stays available as `C`, without its prefix: `C.libversion()`, `C.db_status(...)`.

C :: #import,file "c.jai";

// ---- Errors -------------------------------------------------------------------------------------------------------

// SQLite's primary result codes.
Sqlite_Code :: enum s32 {
    OK         :: 0;
    ERROR      :: 1;
    INTERNAL   :: 2;
    PERM       :: 3;
    ABORT      :: 4;
    BUSY       :: 5;
    LOCKED     :: 6;
    NOMEM      :: 7;
    READONLY   :: 8;
    INTERRUPT  :: 9;
    IOERR      :: 10;
    CORRUPT    :: 11;
    NOTFOUND   :: 12;
    FULL       :: 13;
    CANTOPEN   :: 14;
    PROTOCOL   :: 15;
    EMPTY      :: 16;
    SCHEMA     :: 17;
    TOOBIG     :: 18;
    CONSTRAINT :: 19;
    MISMATCH   :: 20;
    MISUSE     :: 21;
    NOLFS      :: 22;
    AUTH       :: 23;
    FORMAT     :: 24;
    RANGE      :: 25;
    NOTADB     :: 26;
    NOTICE     :: 27;
    WARNING    :: 28;
    ROW        :: 100;
    DONE       :: 101;
}

// What went wrong. `code == .OK` means nothing did. `message` is in temporary storage.
Sqlite_Error :: struct {
    code: Sqlite_Code;
    extended: s32;       // The precise code; compare with the `C` constants, such as `C.CONSTRAINT_UNIQUE`.
    message: string;
    offset: s32 = -1;    // For a syntax error, the byte offset in the SQL where it was found; otherwise -1.
}

// ---- Connections --------------------------------------------------------------------------------------------------

Db :: struct {
    handle: *C.sqlite3;
}

Open_Flags :: enum_flags u32 {
    READONLY     :: 0x00000001;
    READWRITE    :: 0x00000002;
    CREATE       :: 0x00000004;
    URI          :: 0x00000040;
    MEMORY       :: 0x00000080;
    NOMUTEX      :: 0x00008000;
    FULLMUTEX    :: 0x00010000;
    NOFOLLOW     :: 0x01000000;
}

// Opens a database file, UTF-8 path, creating it by default. Use ":memory:" for a private in-memory database, and ""
// for a private temporary one on disk. Check the error, then `defer close(*db);`.
open :: (path: string, flags: Open_Flags = Open_Flags.READWRITE | .CREATE) -> Db, Sqlite_Error {
    db: Db;
    handle: *C.sqlite3;
    rc := C.open_v2(temp_c_string(path), *handle, cast(s32) flags, null);
    if rc != C.OK {
        err := make_error(handle, rc);
        C.close_v2(handle);    // SQLite returns a handle even on failure, unless it is out of memory.
        return db, err;
    }
    db.handle = handle;
    return db, .{};
}

// Closes the connection. Safe to call twice. A statement you have not finalized keeps the connection's memory alive
// until you do, so nothing dangles.
close :: (db: *Db) {
    if db.handle C.close_v2(db.handle);
    db.handle = null;
}

// Runs SQL. With no arguments, `sql` may hold many statements separated by semicolons. With arguments, it must be one
// statement, or you get an error; they are bound to its parameters in order, as in [bind_all].
//
//     exec(db, "create table t(a); create index t_a on t(a);");
//     exec(db, "insert into t values (?)", 42);
exec :: (db: Db, sql: string, args: ..Any) -> Sqlite_Error {
    if !db.handle return closed_error();
    if args.count == 0 {
        rc := C.exec(db.handle, temp_c_string(sql), null, null, null);
        return ifx rc == C.OK then Sqlite_Error.{} else make_error(db.handle, rc);
    }
    s, err := prepare_one(db, sql);
    if err.code return err;
    defer finalize(*s);
    return exec(s, ..args);
}

// The rowid of the most recent successful INSERT.
last_insert_rowid :: (db: Db) -> s64 { return C.last_insert_rowid(db.handle); }

// Rows changed by the most recent INSERT, UPDATE or DELETE.
changes :: (db: Db) -> s64 { return C.changes64(db.handle); }

// Rows changed since the connection opened.
total_changes :: (db: Db) -> s64 { return C.total_changes64(db.handle); }

// How long to wait on a locked database before failing with `.BUSY`. By default, SQLite does not wait.
busy_timeout :: (db: Db, milliseconds: int) -> Sqlite_Error {
    rc := C.busy_timeout(db.handle, cast(s32) milliseconds);
    return ifx rc == C.OK then Sqlite_Error.{} else make_error(db.handle, rc);
}

// Stops running queries on this connection, from any thread. They fail with `.INTERRUPT`.
interrupt :: (db: Db) { C.interrupt(db.handle); }

// True when a transaction is open.
in_transaction :: (db: Db) -> bool { return C.get_autocommit(db.handle) == 0; }

// SQLite's version, such as "3.54.1".
sqlite_version :: () -> string { return to_string(C.libversion()); }

// SQLite's version as a number, such as 3054001.
sqlite_version_number :: () -> int { return C.libversion_number(); }

// ---- Prepared statements ------------------------------------------------------------------------------------------

Stmt :: struct {
    handle: *C.stmt;
    error: Sqlite_Error;    // Set when a `for row: rows(*stmt)` loop ends because of a failure. Check it after the loop.
}

// Compiles one statement. `tail` is the SQL after it, for walking a script; it borrows from `sql`.
// SQL with no statement in it, such as a comment, gives an error. Check it, then `defer finalize(*stmt);`.
prepare :: (db: Db, sql: string, persistent := false) -> Stmt, Sqlite_Error, tail: string {
    s: Stmt;
    if !db.handle return s, closed_error(), "";
    end: *u8;
    flags: u32 = xx ifx persistent then C.PREPARE_PERSISTENT else 0;
    rc := C.prepare_v3(db.handle, sql.data, cast(s32) sql.count, flags, *s.handle, *end);
    if rc != C.OK return s, make_error(db.handle, rc), "";
    tail := to_string(end, sql.count - (end - sql.data));
    if !s.handle return s, simple_error(.MISUSE, "prepare: the SQL holds no statement"), tail;
    return s, .{}, tail;
}

// Frees the statement. Safe to call twice.
finalize :: (s: *Stmt) {
    C.finalize(s.handle);
    s.handle = null;
}

// Rewinds, ready to run again. Bindings stay; see [clear_bindings].
reset :: (s: Stmt) {
    C.reset(s.handle);    // Its code only repeats a failure of the last step, which that step already reported.
}

// Sets every parameter to NULL.
clear_bindings :: (s: Stmt) { C.clear_bindings(s.handle); }

// Advances one row. Returns true when a row is ready to read, and false when the statement has finished.
step :: (s: Stmt) -> has_row: bool, Sqlite_Error {
    if !s.handle return false, closed_error();
    rc := C.step(s.handle);
    if rc == C.ROW  return true, .{};
    if rc == C.DONE return false, .{};
    return false, make_error(C.db_handle(s.handle), rc);
}

// Binds `args` if there are any, runs the statement to completion, and rewinds it, so it can go round again.
//
//     insert := prepare(db, "insert into t values (?, ?)");
//     defer finalize(*insert);
//     for names exec(insert, it, it_index);
exec :: (s: Stmt, args: ..Any) -> Sqlite_Error {
    if !s.handle return closed_error();
    C.reset(s.handle);
    if args.count {
        err := bind_all(s, ..args);
        if err.code return err;
    }
    defer C.reset(s.handle);
    while true {
        rc := C.step(s.handle);
        if rc == C.DONE return .{};
        if rc != C.ROW  return make_error(C.db_handle(s.handle), rc);
    }
    return .{};
}

// The SQL it was prepared from.
sql_text :: (s: Stmt) -> string { return to_string(C.sql(s.handle)); }

// The SQL with parameters filled in, in temporary storage.
expanded_sql :: (s: Stmt) -> string {
    p := C.expanded_sql(s.handle);
    if !p return "";
    defer C.free(p);
    return copy_temporary_string(to_string(p));
}

// True when running it cannot change the database.
is_readonly :: (s: Stmt) -> bool { return C.stmt_readonly(s.handle) != 0; }

parameter_count :: (s: Stmt) -> int { return C.bind_parameter_count(s.handle); }

// The 1-based index of ":name", "@name" or "$name", including the prefix. 0 when there is none.
parameter_index :: (s: Stmt, name: string) -> int {
    return C.bind_parameter_index(s.handle, temp_c_string(name));
}

// ---- Binding parameters -------------------------------------------------------------------------------------------

// Binds NULL: `bind(stmt, 1, SQL_NULL)`, `exec(db, "insert into t values (?)", SQL_NULL)`.
Sql_Null :: struct {}
SQL_NULL :: Sql_Null.{};

// Binds a value to a parameter. `index` counts from 1. These types work:
//     integers, enums, bool (as 0 or 1), float32, float64, string (as TEXT), [] u8 (as BLOB), Sql_Null, Sqlite_Value
// Strings and blobs are copied. See [bind_static] to avoid that.
bind :: (s: Stmt, index: int, value: int) -> Sqlite_Error {
    return checked(s, C.bind_int64(s.handle, cast(s32) index, value));
}

bind :: (s: Stmt, index: int, value: float64) -> Sqlite_Error {
    return checked(s, C.bind_double(s.handle, cast(s32) index, value));
}

bind :: (s: Stmt, index: int, value: string) -> Sqlite_Error {
    return bind_text(s, index, value, C.TRANSIENT);
}

bind :: (s: Stmt, index: int, value: [] u8) -> Sqlite_Error {
    return bind_blob(s, index, value, C.TRANSIENT);
}

bind :: (s: Stmt, index: int, value: bool) -> Sqlite_Error {
    return bind(s, index, cast(int) ifx value then 1 else 0);
}

bind :: (s: Stmt, index: int, value: Sql_Null) -> Sqlite_Error {
    return checked(s, C.bind_null(s.handle, cast(s32) index));
}

bind :: (s: Stmt, index: int, value: Sqlite_Value) -> Sqlite_Error {
    if value.type == {
        case .INTEGER; return bind(s, index, value.integer);
        case .FLOAT;   return bind(s, index, value.real);
        case .TEXT;    return bind(s, index, value.text);
        case .BLOB;    return bind(s, index, value.blob);
        case;          return bind(s, index, SQL_NULL);
    }
}

// The other widths of number, and enums.
bind :: (s: Stmt, index: int, value: $T) -> Sqlite_Error {
    v := value;
    return bind_any(s, index, v);
}

// Binds to a named parameter, spelled as in the SQL: `bind(stmt, ":name", "Ada")`.
bind :: (s: Stmt, name: string, value: $T) -> Sqlite_Error {
    index := parameter_index(s, name);
    if index == 0 return simple_error(.RANGE, tprint("no parameter named %", name));
    return bind(s, index, value);
}

// The literal 1 must bind as an integer, and 0.1 as a float64 without passing through float32.
bind :: (s: Stmt, name: string, value: int) -> Sqlite_Error {
    index := parameter_index(s, name);
    if index == 0 return simple_error(.RANGE, tprint("no parameter named %", name));
    return bind(s, index, value);
}

bind :: (s: Stmt, name: string, value: float64) -> Sqlite_Error {
    index := parameter_index(s, name);
    if index == 0 return simple_error(.RANGE, tprint("no parameter named %", name));
    return bind(s, index, value);
}

// Binds without copying. `value` must stay valid until that parameter is rebound or the statement is finalized.
bind_static :: (s: Stmt, index: int, value: string) -> Sqlite_Error {
    return bind_text(s, index, value, C.STATIC);
}

bind_static :: (s: Stmt, index: int, value: [] u8) -> Sqlite_Error {
    return bind_blob(s, index, value, C.STATIC);
}

// Binds a blob of `count` zero bytes, to be filled in later with [blob_open].
bind_zeroblob :: (s: Stmt, index: int, count: int) -> Sqlite_Error {
    return checked(s, C.bind_zeroblob64(s.handle, cast(s32) index, cast(u64) count));
}

// Binds every value in order, from parameter 1. Types as for [bind]. A null pointer binds NULL.
//
// A bare float literal in `..Any` is a float32, so 0.1 arrives as 0.100000001. Use a float64 variable or
// `cast(float64) 0.1`. This applies to the arguments of `exec` and the query_* procedures too, though not to [bind].
bind_all :: (s: Stmt, args: ..Any) -> Sqlite_Error {
    for args {
        err := bind_any(s, it_index + 1, it);
        if err.code return err;
    }
    return .{};
}

// Binds the members of a struct to the parameters named after them. Every parameter needs a member; other members are
// ignored. Member types as for [bind].
//
//     Person :: struct { name: string; age: int; }
//     insert := prepare(db, "insert into people(name, age) values (:name, :age)");
//     bind_struct(insert, Person.{"Ada", 36});
//     exec(insert);
bind_struct :: (s: Stmt, value: $T) -> Sqlite_Error {
    v := value;
    info := type_info(T);
    #assert(type_info(T).type == .STRUCT, "bind_struct needs a struct");
    for i: 1..parameter_count(s) {
        full := to_string(C.bind_parameter_name(s.handle, cast(s32) i));
        if !full return simple_error(.RANGE, tprint("parameter % has no name to find a member by", i));
        name := full;
        name.data += 1;
        name.count -= 1;
        member := find_member(cast(*Type_Info_Struct) info, name);
        if !member return simple_error(.RANGE, tprint("% has no member for parameter %", T, full));
        a: Any;
        a.type = member.type;
        a.value_pointer = (cast(*u8) *v) + member.offset_in_bytes;
        err := bind_any(s, i, a);
        if err.code return err;
    }
    return .{};
}

// ---- Reading rows -------------------------------------------------------------------------------------------------

// Steps through a statement's rows. It rewinds before and after, so `break` is fine and it can run again.
// A failure ends the loop and is left in `stmt.error`.
//
//     for row: rows(*stmt) print("%: %\n", it_index, column(row, 0, string));
//     if stmt.error.code log_error("%", stmt.error.message);
rows :: (s: *Stmt) -> Stmt_Rows {
    return .{s};
}

Stmt_Rows :: struct {
    stmt: *Stmt;
}

for_expansion :: (r: Stmt_Rows, body: Code, flags: For_Flags) #expand {
    #assert(flags == 0, "rows() iterates forward, by value");
    s := r.stmt;
    s.error = .{};
    `it_index := -1;
    if !s.handle {
        s.error = closed_error();
    } else {
        C.reset(s.handle);
        defer C.reset(s.handle);
        while true {
            rc := C.step(s.handle);
            if rc != C.ROW {
                if rc != C.DONE s.error = make_error(C.db_handle(s.handle), rc);
                break;
            }
            it_index += 1;
            `it := s.*;
            #insert body;
        }
    }
}

// The types SQLite stores.
Column_Type :: enum s32 {
    INTEGER :: 1;
    FLOAT   :: 2;
    TEXT    :: 3;
    BLOB    :: 4;
    NULL    :: 5;
}

// Any value, for when the type is only known when running. Text and blobs are borrowed, like those from [column].
Sqlite_Value :: struct {
    type: Column_Type = .NULL;
    integer: s64;
    real: float64;
    text: string;
    blob: [] u8;
}

column_count :: (s: Stmt) -> int { return C.column_count(s.handle); }

// A result column's name, valid until the statement is finalized.
column_name :: (s: Stmt, index: int) -> string { return to_string(C.column_name(s.handle, cast(s32) index)); }

// The index of the result column called `name`, ignoring case; -1 when there is none.
column_index :: (s: Stmt, name: string) -> int {
    for i: 0..column_count(s) - 1 if equal_nocase(column_name(s, i), name) return i;
    return -1;
}

// The type of this value in the current row. Each row can differ.
column_type :: (s: Stmt, index: int) -> Column_Type { return cast(Column_Type) C.column_type(s.handle, cast(s32) index); }

is_null :: (s: Stmt, index: int) -> bool { return C.column_type(s.handle, cast(s32) index) == C.NULL; }

// Reads a column of the current row, as `T`. `index` counts from 0. These types work:
//     integers, enums, bool, float32, float64, string, [] u8, Sqlite_Value
// SQLite converts if it must, so asking for an int from TEXT '12' gives 12. NULL reads as 0, false or empty: use
// [is_null] or [column_or] when that matters. Integers too big for `T` are truncated.
//
// A string or [] u8 borrows from SQLite. It is valid until the next step, reset or finalize. `copy_string` to keep it.
column :: (s: Stmt, index: int, $T: Type) -> T {
    i := cast(s32) index;
    #if T == string {
        p := C.column_text(s.handle, i);
        return to_string(p, C.column_bytes(s.handle, i));
    } else #if T == [] u8 {
        out: [] u8;
        out.data = C.column_blob(s.handle, i);
        out.count = C.column_bytes(s.handle, i);
        return out;
    } else #if T == Sqlite_Value {
        out: Sqlite_Value;
        out.type = cast(Column_Type) C.column_type(s.handle, i);
        if out.type == {
            case .INTEGER; out.integer = C.column_int64(s.handle, i);
            case .FLOAT;   out.real = C.column_double(s.handle, i);
            case .TEXT;    out.text = column(s, index, string);
            case .BLOB;    out.blob = column(s, index, [] u8);
        }
        return out;
    } else #if T == bool {
        return C.column_int64(s.handle, i) != 0;
    } else #if type_info(T).type == .FLOAT {
        return cast(T) C.column_double(s.handle, i);
    } else #if type_info(T).type == .INTEGER || type_info(T).type == .ENUM {
        return cast,no_check(T) C.column_int64(s.handle, i);
    } else {
        #assert(false, "column: unsupported type");
    }
}

// Reads a column by name. A column that is not there reads as 0, false or empty.
column :: (s: Stmt, name: string, $T: Type) -> T {
    index := column_index(s, name);
    if index < 0 { none: T; return none; }
    return column(s, index, T);
}

// Reads a column, giving `fallback` if it is NULL: `column_or(row, 1, -1)`.
column_or :: (s: Stmt, index: int, fallback: $T) -> T {
    if is_null(s, index) return fallback;
    return column(s, index, T);
}

// Reads the current row into a struct: each column fills the member of that name, ignoring case. Other columns and
// members are left alone, so members keep their defaults. Member types as for [column]; strings borrow likewise.
//
//     Person :: struct { name: string; age: int; }
//     for row: rows(*q) { p := row_as(row, Person); ... }
row_as :: (s: Stmt, $T: Type) -> T {
    #assert(type_info(T).type == .STRUCT, "row_as needs a struct");
    out: T;
    read_row(s, type_info(T), *out);
    return out;
}

// ---- One-call queries ---------------------------------------------------------------------------------------------

// Runs a query for its first row's first column. A query with no rows gives `.DONE`. Strings and blobs are copied to
// temporary storage.
//
//     count, err := query_value(db, int, "select count(*) from people where age > ?", 30);
query_value :: (db: Db, $T: Type, sql: string, args: ..Any) -> T, Sqlite_Error {
    none: T;
    s, err := prepare_one(db, sql);
    if err.code return none, err;
    defer finalize(*s);
    err = bind_all(s, ..args);
    if err.code return none, err;
    has_row:, err = step(s);
    if err.code return none, err;
    if !has_row return none, no_rows_error();
    return temporary_copy(column(s, 0, T)), .{};
}

// Runs a query for its first row, as a struct with [row_as]. A query with no rows gives `.DONE`. Strings and blobs are
// copied to temporary storage.
query_row :: (db: Db, $T: Type, sql: string, args: ..Any) -> T, Sqlite_Error {
    none: T;
    s, err := prepare_one(db, sql);
    if err.code return none, err;
    defer finalize(*s);
    err = bind_all(s, ..args);
    if err.code return none, err;
    has_row:, err = step(s);
    if err.code return none, err;
    if !has_row return none, no_rows_error();
    out := row_as(s, T);
    copy_members_to_temporary(type_info(T), *out);
    return out, .{};
}

// Runs a query for every row, each a struct as from [row_as]. The array, strings and blobs are in temporary storage.
query_all :: (db: Db, $T: Type, sql: string, args: ..Any) -> [] T, Sqlite_Error {
    out: [..] T;
    out.allocator = temp;
    s, err := prepare_one(db, sql);
    if err.code return out, err;
    defer finalize(*s);
    err = bind_all(s, ..args);
    if err.code return out, err;
    for row: rows(*s) {
        item := row_as(row, T);
        copy_members_to_temporary(type_info(T), *item);
        array_add(*out, item);
    }
    return out, s.error;
}

// ---- Transactions -------------------------------------------------------------------------------------------------

Transaction_Mode :: enum {
    DEFERRED;      // Takes locks when first needed.
    IMMEDIATE;     // Takes the write lock now, so later statements cannot fail with `.BUSY`.
    EXCLUSIVE;     // Also keeps readers out, outside WAL mode.
}

Transaction :: struct {
    db: Db;
    open: bool;
}

// Starts a transaction. `defer rollback(*tx);` then undoes it on every path that doesn't reach `commit(*tx)`:
//
//     tx, err := begin(db);
//     if err.code return err;
//     defer rollback(*tx);
//     err = exec(db, "update accounts set balance = balance - 10 where id = 1");
//     if err.code return err;
//     return commit(*tx);
begin :: (db: Db, mode := Transaction_Mode.DEFERRED) -> Transaction, Sqlite_Error {
    tx: Transaction;
    tx.db = db;
    sql := ifx mode == .IMMEDIATE then "BEGIN IMMEDIATE" else ifx mode == .EXCLUSIVE then "BEGIN EXCLUSIVE" else "BEGIN";
    err := exec(db, sql);
    tx.open = err.code == .OK;
    return tx, err;
}

// Makes the changes permanent. If this fails with `.BUSY`, the transaction stays open, and you can try again.
commit :: (tx: *Transaction) -> Sqlite_Error {
    if !tx.open return simple_error(.MISUSE, "commit: the transaction is not open");
    err := exec(tx.db, "COMMIT");
    if err.code == .OK tx.open = false;
    return err;
}

// Undoes the changes. Does nothing when the transaction has already ended, so it is safe to defer.
rollback :: (tx: *Transaction) -> Sqlite_Error {
    if !tx.open return .{};
    tx.open = false;
    // SQLite itself rolls back after some failures, such as a full disk.
    if !in_transaction(tx.db) return .{};
    return exec(tx.db, "ROLLBACK");
}

// Savepoints nest, and work inside or outside a transaction.
savepoint :: (db: Db, name: string) -> Sqlite_Error {
    return exec(db, tprint("SAVEPOINT %", quote_identifier(name)));
}

// Keeps the changes since the savepoint, and forgets it.
release_savepoint :: (db: Db, name: string) -> Sqlite_Error {
    return exec(db, tprint("RELEASE %", quote_identifier(name)));
}

// Undoes the changes since the savepoint, and keeps it.
rollback_to_savepoint :: (db: Db, name: string) -> Sqlite_Error {
    return exec(db, tprint("ROLLBACK TO %", quote_identifier(name)));
}

// ---- Scalar functions ---------------------------------------------------------------------------------------------

// Details of the current call, for a function that asks for them with a first parameter of `*Function_Call`.
Function_Call :: struct {
    ctx: *C._context;
    user_data: *void;    // As given to [create_function].
    failed: bool;
}

// Makes the query fail with this message. What the function then returns is ignored.
set_error :: (call: *Function_Call, message: string) {
    call.failed = true;
    C.result_error(call.ctx, message.data, cast(s32) message.count);
}

// Adds a function to SQL, using any Jai procedure. Its parameters say how many arguments it takes and how they are
// converted; SQLite rejects calls with the wrong number.
//
//     create_function(db, "add", (a: int, b: int) -> int { return a + b; });
//     sum := query_value(db, int, "select add(2, 3)");
//
// Parameters are as for [column], with the same NULL behavior; ask for a Sqlite_Value to see NULL. Results are as for
// [bind], and string and blob results are copied, so temporary ones are fine. No result gives NULL. Strings and blobs
// you are passed are valid during the call.
//
// A first parameter of `call: *Function_Call` gets `call.user_data`, and can fail with [set_error].
//
// Set `deterministic` when the result depends only on the arguments, which lets SQLite optimize and use it in indexes.
// The procedure runs on the thread stepping the query, with a fresh context: the default allocator and logger, and
// temporary storage that lasts for the call. The function stays registered until the connection closes.
create_function :: (db: Db, name: string, f: $F, deterministic := false, user_data: *void = null) -> Sqlite_Error {
    #assert(type_info(F).type == .PROCEDURE, "create_function needs a procedure");
    Bound :: struct {
        f: F;
        user_data: *void;
    }
    trampoline :: (ctx: *C._context, argc: s32, argv: **C.value) #c_call {
        bound := cast(*Bound) C.user_data(ctx);
        with_callback_context(#code {
            call: Function_Call;
            call.ctx = ctx;
            call.user_data = bound.user_data;
            #insert #run function_call_code(type_info(F));
        });
    }
    if !db.handle return closed_error();
    bound := cast(*Bound) C.malloc(size_of(Bound));
    if !bound return simple_error(.NOMEM, "out of memory");
    bound.f = f;
    bound.user_data = user_data;
    flags: s32 = C.UTF8;
    if deterministic flags |= C.DETERMINISTIC;
    // SQLite frees `bound` with C.free when the function is replaced or the connection closes, or if this fails.
    rc := C.create_function_v2(db.handle, temp_c_string(name), #run function_arity(type_info(F)), flags, bound,
                               trampoline, null, null, C.free);
    return ifx rc == C.OK then Sqlite_Error.{} else make_error(db.handle, rc);
}

// Adds a collation to SQL, as in `order by name collate my_order`. `compare` returns a negative number, zero or a
// positive number, and must be consistent. Its strings are valid during the call. Its context is as for
// [create_function].
create_collation :: (db: Db, name: string, compare: Collation_Compare) -> Sqlite_Error {
    rc := C.create_collation_v2(db.handle, temp_c_string(name), C.UTF8, cast(*void) compare, collation_trampoline, null);
    return ifx rc == C.OK then Sqlite_Error.{} else make_error(db.handle, rc);
}

Collation_Compare :: #type (a: string, b: string) -> int;

// ---- Blobs a piece at a time --------------------------------------------------------------------------------------

// A handle for reading and writing part of an existing blob, without holding it all in memory. Writing cannot change
// its size: make the space first with [bind_zeroblob] or `zeroblob(n)` in SQL.
Blob_Stream :: struct {
    handle: *C.blob;
    db: Db;
}

blob_open :: (db: Db, table: string, column: string, rowid: s64, writable := false, schema := "main") -> Blob_Stream, Sqlite_Error {
    b: Blob_Stream;
    b.db = db;
    rc := C.blob_open(db.handle, temp_c_string(schema), temp_c_string(table), temp_c_string(column), rowid,
                      cast(s32) ifx writable then 1 else 0, *b.handle);
    if rc != C.OK {
        err := make_error(db.handle, rc);
        C.blob_close(b.handle);
        b.handle = null;
        return b, err;
    }
    return b, .{};
}

// Safe to call twice.
blob_close :: (b: *Blob_Stream) {
    C.blob_close(b.handle);
    b.handle = null;
}

blob_size :: (b: Blob_Stream) -> int { return C.blob_bytes(b.handle); }

// Fills `out` from `offset` bytes into the blob. Reading past the end is an error.
blob_read :: (b: Blob_Stream, out: [] u8, offset := 0) -> Sqlite_Error {
    rc := C.blob_read(b.handle, out.data, cast(s32) out.count, cast(s32) offset);
    return ifx rc == C.OK then Sqlite_Error.{} else make_error(b.db.handle, rc);
}

// Writes `data` at `offset` bytes into the blob. Writing past the end is an error.
blob_write :: (b: Blob_Stream, data: [] u8, offset := 0) -> Sqlite_Error {
    rc := C.blob_write(b.handle, data.data, cast(s32) data.count, cast(s32) offset);
    return ifx rc == C.OK then Sqlite_Error.{} else make_error(b.db.handle, rc);
}

// ---- Backup -------------------------------------------------------------------------------------------------------

// Copies a whole database, while it may be in use, over `destination`'s contents: an online backup, or a way to save
// a ":memory:" database to a file.
backup :: (source: Db, destination: Db) -> Sqlite_Error {
    b := C.backup_init(destination.handle, "main", source.handle, "main");
    if !b return make_error(destination.handle, C.errcode(destination.handle));
    C.backup_step(b, -1);
    rc := C.backup_finish(b);
    return ifx rc == C.OK then Sqlite_Error.{} else make_error(destination.handle, rc);
}

#scope_module

#import "Basic";
#import "String";

make_error :: (handle: *C.sqlite3, rc: s32) -> Sqlite_Error {
    e: Sqlite_Error;
    e.code = cast(Sqlite_Code) (rc & 0xff);
    e.extended = rc;
    // errmsg only describes rc when the connection recorded it: a misused statement, say, reports without recording.
    if handle && (C.errcode(handle) & 0xff) == (rc & 0xff) {
        e.extended = C.extended_errcode(handle);
        e.message = copy_temporary_string(to_string(C.errmsg(handle)));
        e.offset = C.error_offset(handle);
    } else {
        e.message = to_string(C.errstr(rc));   // A static string, for SQLite's lifetime.
    }
    return e;
}

simple_error :: (code: Sqlite_Code, message: string) -> Sqlite_Error {
    e: Sqlite_Error;
    e.code = code;
    e.extended = cast(s32) code;
    e.message = message;
    return e;
}

// "name", with any " inside doubled, in temporary storage.
quote_identifier :: (name: string) -> string {
    return tprint("\"%\"", replace(name, "\"", "\"\"",, temp));
}

closed_error :: () -> Sqlite_Error {
    return simple_error(.MISUSE, "the connection or statement is closed");
}

no_rows_error :: () -> Sqlite_Error {
    return simple_error(.DONE, "the query returned no rows");
}

checked :: (s: Stmt, rc: s32) -> Sqlite_Error {
    if rc == C.OK return .{};
    return make_error(ifx s.handle then C.db_handle(s.handle) else null, rc);
}

copy_temporary_string :: (s: string) -> string {
    if !s.count return "";
    out: string;
    out.count = s.count;
    out.data = talloc(s.count);
    memcpy(out.data, s.data, s.count);
    return out;
}

copy_temporary_bytes :: (b: [] u8) -> [] u8 {
    if !b.count { none: [] u8; return none; }
    out: [] u8;
    out.count = b.count;
    out.data = talloc(b.count);
    memcpy(out.data, b.data, b.count);
    return out;
}

temporary_copy :: (value: string) -> string { return copy_temporary_string(value); }
temporary_copy :: (value: [] u8) -> [] u8 { return copy_temporary_bytes(value); }
temporary_copy :: (value: Sqlite_Value) -> Sqlite_Value {
    out := value;
    out.text = copy_temporary_string(value.text);
    out.blob = copy_temporary_bytes(value.blob);
    return out;
}
temporary_copy :: (value: $T) -> T { return value; }

// A byte for empty values to point at, because a null pointer would bind NULL instead.
EMPTY_BYTE: u8;

bind_text :: (s: Stmt, index: int, value: string, destructor: C.destructor_type) -> Sqlite_Error {
    data := ifx value.count then value.data else *EMPTY_BYTE;
    return checked(s, C.bind_text64(s.handle, cast(s32) index, data, cast(u64) value.count, destructor, C.UTF8));
}

bind_blob :: (s: Stmt, index: int, value: [] u8, destructor: C.destructor_type) -> Sqlite_Error {
    data := ifx value.count then value.data else *EMPTY_BYTE;
    return checked(s, C.bind_blob64(s.handle, cast(s32) index, data, cast(u64) value.count, destructor));
}

bind_any :: (s: Stmt, index: int, a: Any) -> Sqlite_Error {
    p := a.value_pointer;
    if a.type.type == {
        case .INTEGER;
            return bind(s, index, integer_from(p, a.type.runtime_size, (cast(*Type_Info_Integer) a.type).signed));
        case .ENUM;
            internal := (cast(*Type_Info_Enum) a.type).internal_type;
            return bind(s, index, integer_from(p, internal.runtime_size, internal.signed));
        case .BOOL;
            return bind(s, index, (cast(*bool) p).*);
        case .FLOAT;
            if a.type.runtime_size == 4 return bind(s, index, cast(float64) (cast(*float32) p).*);
            return bind(s, index, (cast(*float64) p).*);
        case .STRING;
            return bind(s, index, (cast(*string) p).*);
        case .ARRAY;
            info := cast(*Type_Info_Array) a.type;
            if info.element_type == type_info(u8) {
                view: [] u8;
                if info.array_type == .FIXED {
                    view.data = p;
                    view.count = info.array_count;
                } else {
                    view = (cast(*[] u8) p).*;    // A dynamic array starts with the same two fields as a view.
                }
                return bind(s, index, view);
            }
        case .POINTER;
            if !(cast(**void) p).* return bind(s, index, SQL_NULL);
        case .STRUCT;
            if a.type == type_info(Sql_Null) return bind(s, index, SQL_NULL);
            if a.type == type_info(Sqlite_Value) return bind(s, index, (cast(*Sqlite_Value) p).*);
    }
    return simple_error(.MISMATCH, tprint("cannot bind parameter % of type %", index, a.type.type));
}

integer_from :: (p: *void, size: int, signed: bool) -> int {
    if signed {
        if size == {
            case 1; return (cast(*s8) p).*;
            case 2; return (cast(*s16) p).*;
            case 4; return (cast(*s32) p).*;
        }
        return (cast(*s64) p).*;
    }
    if size == {
        case 1; return (cast(*u8) p).*;
        case 2; return (cast(*u16) p).*;
        case 4; return (cast(*u32) p).*;
    }
    return cast,no_check(s64) (cast(*u64) p).*;
}

find_member :: (info: *Type_Info_Struct, name: string) -> *Type_Info_Struct_Member {
    for * info.members {
        if it.flags & .CONSTANT continue;
        if equal_nocase(it.name, name) return it;
    }
    return null;
}

equal_nocase :: (a: string, b: string) -> bool {
    if a.count != b.count return false;
    for i: 0..a.count - 1 if to_lower(a[i]) != to_lower(b[i]) return false;
    return true;
}

read_row :: (s: Stmt, info: *Type_Info, out: *void) {
    for i: 0..column_count(s) - 1 {
        member := find_member(cast(*Type_Info_Struct) info, column_name(s, i));
        if !member continue;
        read_column(s, i, member.type, (cast(*u8) out) + member.offset_in_bytes);
    }
}

// [column], for a type only known at run time. A member of a type it cannot read is left alone.
read_column :: (s: Stmt, index: int, type: *Type_Info, p: *void) {
    if type.type == {
        case .INTEGER;
            write_integer(p, type.runtime_size, column(s, index, s64));
        case .ENUM;
            write_integer(p, type.runtime_size, column(s, index, s64));
        case .BOOL;
            (cast(*bool) p).* = column(s, index, bool);
        case .FLOAT;
            if type.runtime_size == 4 { (cast(*float32) p).* = column(s, index, float32); }
            else                      { (cast(*float64) p).* = column(s, index, float64); }
        case .STRING;
            (cast(*string) p).* = column(s, index, string);
        case .ARRAY;
            info := cast(*Type_Info_Array) type;
            if info.element_type == type_info(u8) && info.array_type == .VIEW {
                (cast(*[] u8) p).* = column(s, index, [] u8);
            }
        case .STRUCT;
            if type == type_info(Sqlite_Value) { (cast(*Sqlite_Value) p).* = column(s, index, Sqlite_Value); }
    }
}

write_integer :: (p: *void, size: int, value: s64) {
    if size == {
        case 1; (cast(*s8) p).* = cast,no_check(s8) value;
        case 2; (cast(*s16) p).* = cast,no_check(s16) value;
        case 4; (cast(*s32) p).* = cast,no_check(s32) value;
        case;   (cast(*s64) p).* = value;
    }
}

copy_members_to_temporary :: (info: *Type_Info, value: *void) {
    for member: (cast(*Type_Info_Struct) info).members {
        if member.flags & .CONSTANT continue;
        p := (cast(*u8) value) + member.offset_in_bytes;
        if member.type.type == .STRING {
            (cast(*string) p).* = copy_temporary_string((cast(*string) p).*);
        } else if member.type == type_info([] u8) {
            (cast(*[] u8) p).* = copy_temporary_bytes((cast(*[] u8) p).*);
        } else if member.type == type_info(Sqlite_Value) {
            (cast(*Sqlite_Value) p).* = temporary_copy((cast(*Sqlite_Value) p).*);
        }
    }
}

// Prepares one statement, for calls whose arguments only make sense for one, so more is an error rather than ignored.
prepare_one :: (db: Db, sql: string) -> Stmt, Sqlite_Error {
    s, err, tail := prepare(db, sql);
    if err.code return s, err;
    next, next_err := prepare(db, tail);
    finalize(*next);
    // An error here just means no statement, as with trailing comments, unless the rest is bad SQL.
    if next_err.code != .MISUSE {
        finalize(*s);
        if next_err.code return s, next_err;
        return s, simple_error(.MISUSE, "this call takes one SQL statement; prepare the others separately");
    }
    return s, .{};
}

// How many arguments SQL calls a function with: its parameters, without a leading *Function_Call.
function_arity :: (info: *Type_Info) -> s32 {
    procedure := cast(*Type_Info_Procedure) info;
    count := procedure.argument_types.count;
    if count && procedure.argument_types[0] == type_info(*Function_Call) count -= 1;
    return cast(s32) count;
}

// Writes the middle of a function's trampoline: read each argument, make the call, hand back the result.
function_call_code :: (info: *Type_Info) -> string {
    procedure := cast(*Type_Info_Procedure) info;
    assert(procedure.return_types.count <= 1, "create_function: a function returns one value at most");
    b: String_Builder;
    returns := procedure.return_types.count == 1;
    if returns print_to_builder(*b, "result := ");
    print_to_builder(*b, "bound.f(");
    first := 0;
    if procedure.argument_types.count && procedure.argument_types[0] == type_info(*Function_Call) {
        print_to_builder(*b, "*call");
        first = 1;
    }
    for i: first..procedure.argument_types.count - 1 {
        if i print_to_builder(*b, ", ");
        print_to_builder(*b, "argument(argv[%], %)", i - first, function_type_name(procedure.argument_types[i]));
    }
    print_to_builder(*b, ");\n");
    if returns print_to_builder(*b, "if !call.failed set_result(ctx, result);\n");
    return builder_to_string(*b);
}

function_type_name :: (type: *Type_Info) -> string {
    if type == type_info(string)       return "string";
    if type == type_info([] u8)        return "[] u8";
    if type == type_info(bool)         return "bool";
    if type == type_info(float32)      return "float32";
    if type == type_info(float64)      return "float64";
    if type == type_info(Sqlite_Value) return "Sqlite_Value";
    if type == type_info(s8)           return "s8";
    if type == type_info(s16)          return "s16";
    if type == type_info(s32)          return "s32";
    if type == type_info(s64)          return "s64";
    if type == type_info(u8)           return "u8";
    if type == type_info(u16)          return "u16";
    if type == type_info(u32)          return "u32";
    if type == type_info(u64)          return "u64";
    assert(false, "create_function: a parameter has a type SQL cannot pass");
    return "";
}

argument :: (v: *C.value, $T: Type) -> T {
    #if T == string {
        p := C.value_text(v);
        return to_string(p, C.value_bytes(v));
    } else #if T == [] u8 {
        out: [] u8;
        out.data = C.value_blob(v);
        out.count = C.value_bytes(v);
        return out;
    } else #if T == Sqlite_Value {
        out: Sqlite_Value;
        out.type = cast(Column_Type) C.value_type(v);
        if out.type == {
            case .INTEGER; out.integer = C.value_int64(v);
            case .FLOAT;   out.real = C.value_double(v);
            case .TEXT;    out.text = argument(v, string);
            case .BLOB;    out.blob = argument(v, [] u8);
        }
        return out;
    } else #if T == bool {
        return C.value_int64(v) != 0;
    } else #if type_info(T).type == .FLOAT {
        return cast(T) C.value_double(v);
    } else {
        return cast,no_check(T) C.value_int64(v);
    }
}

set_result :: (ctx: *C._context, value: int)     { C.result_int64(ctx, value); }
set_result :: (ctx: *C._context, value: float64) { C.result_double(ctx, value); }
set_result :: (ctx: *C._context, value: bool)    { C.result_int64(ctx, ifx value then 1 else 0); }
set_result :: (ctx: *C._context, value: Sql_Null) { C.result_null(ctx); }
set_result :: (ctx: *C._context, value: string) {
    data := ifx value.count then value.data else *EMPTY_BYTE;
    C.result_text64(ctx, data, cast(u64) value.count, C.TRANSIENT, C.UTF8);
}
set_result :: (ctx: *C._context, value: [] u8) {
    data := ifx value.count then value.data else *EMPTY_BYTE;
    C.result_blob64(ctx, data, cast(u64) value.count, C.TRANSIENT);
}
set_result :: (ctx: *C._context, value: Sqlite_Value) {
    if value.type == {
        case .INTEGER; set_result(ctx, value.integer);
        case .FLOAT;   set_result(ctx, value.real);
        case .TEXT;    set_result(ctx, value.text);
        case .BLOB;    set_result(ctx, value.blob);
        case;          C.result_null(ctx);
    }
}
set_result :: (ctx: *C._context, value: float32) { C.result_double(ctx, value); }
set_result :: (ctx: *C._context, value: $T) { C.result_int64(ctx, cast,no_check(s64) value); }

collation_trampoline :: (user: *void, a_count: s32, a: *void, b_count: s32, b: *void) -> s32 #c_call {
    result: s32;
    with_callback_context(#code {
        compare := cast(Collation_Compare) user;
        n := compare(to_string(cast(*u8) a, a_count), to_string(cast(*u8) b, b_count));
        result = cast(s32) (ifx n < 0 then -1 else ifx n > 0 then 1 else 0);
    });
    return result;
}

// Runs `body` as Jai code from inside a #c_call. SQLite may be stepping on any thread, so there is no context to borrow.
// A bare #Context has no temporary storage, and tprint would then allocate for good, so each call gets its own, which
// ends with the call. SQLite has copied the result by then.
with_callback_context :: (body: Code) #expand {
    new_context: #Context;
    push_context new_context {
        page: [4096] u8 = ---;
        storage: Temporary_Storage_Paged_Alloc;
        storage.data = page.data;
        storage.size = page.count;
        storage.original_data = page.data;
        storage.original_size = page.count;
        storage.overflow_allocator = context.allocator;
        context.temporary_storage = *storage.base;
        defer reset_temporary_storage();
        #insert body;
    }
}
