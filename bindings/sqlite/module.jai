// SQLite, statically linked, with a Jai-flavoured API.
//
// ```jai
// db, err := open_sqlite(":memory:");
// defer close(*db);
// assert(err.kind == .NONE, "%", error_text(err));
//
// exec(db, "create table people(name text, age int)");
// exec(db, "insert into people values (?, ?)", "Ada", 36);
//
// q := prepare(db, "select name, age from people where age > ?");
// defer close(*q);
// bind(q, 1, 30);
// for row: rows(*q) assert(column(row, 0, string) == "Ada" && column(row, 1, int) == 36);
//
// name := query_value(db, string, "select name from people",, temp);
// assert(name == "Ada");
// ```
//
// Procedures that can fail return a [Sqlite_Error] last; its `kind` is `.NONE` (zero) on success, and [error_text] gives
// it as one line.
//
// Memory: SQLite allocates its own connections, statements and caches with `malloc`, not `context.allocator`. Anything
// this module hands you follows one rule:
//   - Data you asked for ([query_value], [query_row], [query_all], [copy_row]) comes from `context.allocator`. Free it
//     with `free`, `array_free`, [free_row] or [free_rows] under the same allocator, or write `,, temp` at the call.
//   - Data read in place ([column], [row_as], arguments to a function) is borrowed from SQLite. Each says for how long.
//   - Text for display ([error_text], `error.message`, [expanded_sql]) is in temporary storage.
//   - Names that never change ([sqlite_version]) are static.
//
// The raw C API is in [Sqlite_C], without SQLite's prefix: `Sqlite_C.libversion()`, `Sqlite_C.db_status(db.handle, ...)`.

#load "raw.jai";

// The raw C API. The handles of this module pass straight to it.
// The same module as `#import "sqlite/c"`, where that can be found: see raw.jai.
Sqlite_C :: C;

// ---- Errors -------------------------------------------------------------------------------------------------------

// What kind of failure: SQLite's primary result codes, with `.NONE` for success.
Sqlite_Error_Kind :: enum s32 {
    NONE       :: 0;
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

// What went wrong. `kind == .NONE` means nothing did. Nothing in it needs freeing.
Sqlite_Error :: struct {
    kind: Sqlite_Error_Kind;
    code: s32;          // SQLite's precise number. For a broken constraint, [failed_constraint] names it.
    message: string;    // In temporary storage, or static.
    offset: s32 = -1;   // For a syntax error, the byte offset in the SQL where it was found; otherwise -1.
}

// The error as one line, in temporary storage: "no error", or "CONSTRAINT: UNIQUE constraint failed: t.a".
//
// ```jai
// assert(error_text(Sqlite_Error.{}) == "no error");
// db := open_sqlite(":memory:");
// defer close(*db);
// assert(error_text(exec(db, "nonsense")) == "ERROR: near \"nonsense\": syntax error");
// ```
error_text :: (error: Sqlite_Error) -> string {
    if error.kind == .NONE return "no error";
    return tprint("%: %", error.kind, error.message);
} @UseResult

// Which constraint a `.CONSTRAINT` error broke.
Sqlite_Constraint :: enum s32 {
    NONE        :: 0;    // Not a constraint failure.
    CHECK       :: 1;
    COMMIT_HOOK :: 2;
    FOREIGN_KEY :: 3;
    FUNCTION    :: 4;
    NOT_NULL    :: 5;
    PRIMARY_KEY :: 6;
    TRIGGER     :: 7;
    UNIQUE      :: 8;
    VTAB        :: 9;
    ROWID       :: 10;
    PINNED      :: 11;
    DATATYPE    :: 12;
}

// Which constraint this error broke, or `.NONE` if it's some other error.
//
// ```jai
// db := open_sqlite(":memory:");
// defer close(*db);
// exec(db, "create table t(a unique)");
// exec(db, "insert into t values (1)");
// assert(failed_constraint(exec(db, "insert into t values (1)")) == .UNIQUE);
// assert(failed_constraint(exec(db, "nonsense")) == .NONE);
// ```
failed_constraint :: (error: Sqlite_Error) -> Sqlite_Constraint {
    if error.kind != .CONSTRAINT return .NONE;
    // SQLite's extended constraint codes are CONSTRAINT | (n << 8), and the enum holds n.
    n := error.code >> 8;
    if n < 1 || n > xx Sqlite_Constraint.DATATYPE return .NONE;
    // SQLite does ON DELETE RESTRICT and ON UPDATE RESTRICT by a trigger of its own, so its number says TRIGGER, and only the text which. After it the ORM
    // may have put the SQL.
    if n == xx Sqlite_Constraint.TRIGGER {
        if error.message == "FOREIGN KEY constraint failed" return .FOREIGN_KEY;
        if begins_with(error.message, "FOREIGN KEY constraint failed (in: ") return .FOREIGN_KEY;
    }
    return cast(Sqlite_Constraint) n;
} @UseResult

// ---- Connections --------------------------------------------------------------------------------------------------

// A connection. Get one from [open_sqlite] and release it with [close]. A zero or closed value isn't open: calls that can
// fail report `.MISUSE`, and the rest read as empty, with 0, false or "".
//
// With SQLite's default serialized mode, one connection may be used from several threads.
Sqlite_Db :: struct {
    handle: *C.sqlite3;    // Passes straight to the raw API, [Sqlite_C].
}

// How [open_sqlite] opens a file.
Sqlite_Open_Flags :: enum_flags u32 {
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
// for a private temporary one on disk. Pair it with [close], which is safe even when this fails.
open_sqlite :: (path: string, flags: Sqlite_Open_Flags = Sqlite_Open_Flags.READWRITE | .CREATE) -> Sqlite_Db, Sqlite_Error {
    db: Sqlite_Db;
    handle: *C.sqlite3;
    rc := C.open_v2(temp_c_string(path), *handle, cast(s32) flags, null);
    if rc != C.OK {
        err := make_error(handle, rc);
        C.close_v2(handle);    // SQLite returns a handle even on failure, unless it is out of memory.
        return db, err;
    }
    db.handle = handle;
    return db, .{};
} @Opens

// Closes the connection and zeroes it. Safe twice, and on a zero or failed value. A statement you haven't closed keeps
// the connection's memory alive until you do, so nothing dangles.
close :: (db: *Sqlite_Db) {
    if db.handle C.close_v2(db.handle);
    db.* = .{};
}

// Runs SQL. With no arguments, `sql` may hold many statements separated by semicolons. With arguments, it must be one
// statement, or you get an error; they are bound to its parameters in order, as in [bind_all].
//
// ```jai
// db := open_sqlite(":memory:");
// defer close(*db);
// assert(exec(db, "create table t(a); create index t_a on t(a);").kind == .NONE);
// assert(exec(db, "insert into t values (?)", 42).kind == .NONE);
// assert(query_value(db, int, "select a from t") == 42);
// ```
exec :: (db: Sqlite_Db, sql: string, args: ..Any) -> Sqlite_Error {
    if !db.handle return closed_error();
    if args.count == 0 {
        text := temp_c_string(sql);
        rc: s32;
        in_caller_context(db.handle, #code { rc = C.exec(db.handle, text, null, null, null); });
        return ifx rc == C.OK then Sqlite_Error.{} else make_error(db.handle, rc);
    }
    s, err := prepare_one(db, sql);
    if err.kind return err;
    defer close(*s);
    return exec(s, ..args);
}

// The rowid of the most recent successful INSERT.
last_insert_rowid :: (db: Sqlite_Db) -> s64 {
    if !db.handle return 0;
    return C.last_insert_rowid(db.handle);
} @UseResult

// Rows changed by the most recent INSERT, UPDATE or DELETE.
changes :: (db: Sqlite_Db) -> s64 {
    if !db.handle return 0;
    return C.changes64(db.handle);
} @UseResult

// Rows changed since the connection opened.
total_changes :: (db: Sqlite_Db) -> s64 {
    if !db.handle return 0;
    return C.total_changes64(db.handle);
} @UseResult

// How long to wait on a locked database before failing with `.BUSY`. By default, SQLite does not wait.
busy_timeout :: (db: Sqlite_Db, milliseconds: int) -> Sqlite_Error {
    if !db.handle return closed_error();
    rc := C.busy_timeout(db.handle, cast(s32) milliseconds);
    return ifx rc == C.OK then Sqlite_Error.{} else make_error(db.handle, rc);
}

// Stops running queries on this connection, from any thread. They fail with `.INTERRUPT`.
interrupt :: (db: Sqlite_Db) {
    if db.handle C.interrupt(db.handle);
}

// True when a transaction is open.
in_transaction :: (db: Sqlite_Db) -> bool {
    if !db.handle return false;
    return C.get_autocommit(db.handle) == 0;
} @UseResult

// SQLite's version, such as "3.54.1". Static.
sqlite_version :: () -> string { return to_string(C.libversion()); } @UseResult

// SQLite's version as a number, such as 3054001.
sqlite_version_number :: () -> int { return C.libversion_number(); } @UseResult

// Sends SQLite's own log (syntax errors, recoveries, misuse) to the current `context.logger`, from now on. This is
// opt-in because it applies to the whole process. SQLite doesn't guard this setting against threads, so call it while
// no other thread is using SQLite. The logger may then be called from any thread that uses SQLite, in a fresh context.
// Notices arrive as `.VERBOSE_ONLY`, warnings as `.WARNING` and the rest as `.ERROR`.
//
// ```jai
// count: int;
// counter :: (message: string, data: *void, info: Log_Info) { (cast(*int) data).* += 1; }
// context.logger = counter;
// context.logger_data = *count;
// assert(use_sqlite_context_logger().kind == .NONE);
// db := open_sqlite(":memory:");
// defer close(*db);
// exec(db, "nonsense");
// assert(count == 1);
// ```
use_sqlite_context_logger :: () -> Sqlite_Error {
    log_target = context.logger;
    log_target_data = context.logger_data;
    rc := C.config(C.CONFIG_LOG, log_trampoline, cast(*void) null);
    return ifx rc == C.OK then Sqlite_Error.{} else make_error(null, rc);
}

// ---- Prepared statements ------------------------------------------------------------------------------------------

// A compiled statement. Get one from [prepare] and release it with [close]. A zero or closed value isn't open: calls that
// can fail report `.MISUSE`, and the rest read as empty, with 0, false, NULL or "".
Sqlite_Stmt :: struct {
    handle: *C.stmt;        // Passes straight to the raw API, [Sqlite_C].
    error: Sqlite_Error;    // Set when a `for row: rows(*stmt)` loop ends because of a failure. Check it after the loop.
}

// Compiles the first statement in `sql`, ignoring any others; see [prepare_next] to walk them. SQL with no statement in
// it, such as a comment, gives an error. Pair it with [close], which is safe even when this fails.
prepare :: (db: Sqlite_Db, sql: string, persistent := false) -> Sqlite_Stmt, Sqlite_Error {
    s, _, err := prepare_next(db, sql, persistent);
    return s, err;
} @Opens

// Compiles the first statement in `sql`, and gives the SQL after it, borrowed from `sql`, for walking a script. An
// exhausted script gives `.MISUSE`, as there is no statement left.
//
// ```jai
// db := open_sqlite(":memory:");
// defer close(*db);
// a, rest, err := prepare_next(db, "select 1; select 2");
// defer close(*a);
// assert(err.kind == .NONE && rest == " select 2");
// b, end, err2 := prepare_next(db, rest);
// defer close(*b);
// assert(err2.kind == .NONE && end == "");
// ```
prepare_next :: (db: Sqlite_Db, sql: string, persistent := false) -> Sqlite_Stmt, tail: string, Sqlite_Error {
    s: Sqlite_Stmt;
    if !db.handle return s, "", closed_error();
    end: *u8;
    flags: u32 = xx ifx persistent then C.PREPARE_PERSISTENT else 0;
    rc: s32;
    in_caller_context(db.handle, #code { rc = C.prepare_v3(db.handle, sql.data, cast(s32) sql.count, flags, *s.handle, *end); });
    if rc != C.OK return s, "", make_error(db.handle, rc);
    tail := to_string(end, sql.count - (end - sql.data));
    if !s.handle return s, tail, simple_error(.MISUSE, "prepare: the SQL holds no statement");
    return s, tail, .{};
} @Opens

// Frees the statement and zeroes it. Safe twice, and on a zero or failed value.
close :: (s: *Sqlite_Stmt) {
    if s.handle C.finalize(s.handle);
    s.* = .{};
}

// Rewinds, ready to run again. Bindings stay; see [clear_bindings].
reset :: (s: Sqlite_Stmt) {
    if !s.handle return;
    C.reset(s.handle);    // Its code only repeats a failure of the last step, which that step already reported.
}

// Sets every parameter to NULL.
clear_bindings :: (s: Sqlite_Stmt) {
    if !s.handle return;
    C.clear_bindings(s.handle);
}

// Advances one row. Returns true when a row is ready to read, and false when the statement has finished.
step :: (s: Sqlite_Stmt) -> has_row: bool, Sqlite_Error {
    if !s.handle return false, closed_error();
    rc := step_in_context(s.handle);
    if rc == C.ROW  return true, .{};
    if rc == C.DONE return false, .{};
    return false, make_error(C.db_handle(s.handle), rc);
}

// Binds `args` if there are any, runs the statement to completion, and rewinds it, so it can go round again.
//
// ```jai
// db := open_sqlite(":memory:");
// defer close(*db);
// exec(db, "create table t(name, position)");
// insert := prepare(db, "insert into t values (?, ?)");
// defer close(*insert);
// for string.["a", "b"] assert(exec(insert, it, it_index).kind == .NONE);
// assert(query_value(db, int, "select count(*) from t") == 2);
// ```
exec :: (s: Sqlite_Stmt, args: ..Any) -> Sqlite_Error {
    if !s.handle return closed_error();
    C.reset(s.handle);
    if args.count {
        err := bind_all(s, ..args);
        if err.kind return err;
    }
    defer C.reset(s.handle);
    while true {
        rc := step_in_context(s.handle);
        if rc == C.DONE return .{};
        if rc != C.ROW  return make_error(C.db_handle(s.handle), rc);
    }
    return .{};
}

// The SQL it was prepared from, borrowed until the statement is closed.
sql_text :: (s: Sqlite_Stmt) -> string {
    if !s.handle return "";
    return to_string(C.sql(s.handle));
} @UseResult

// The SQL with parameters filled in, in temporary storage.
expanded_sql :: (s: Sqlite_Stmt) -> string {
    if !s.handle return "";
    p := C.expanded_sql(s.handle);
    if !p return "";
    defer C.free(p);
    return copy_string(to_string(p),, temp);
} @UseResult

// True when running it cannot change the database.
is_readonly :: (s: Sqlite_Stmt) -> bool {
    if !s.handle return false;
    return C.stmt_readonly(s.handle) != 0;
} @UseResult

// How many parameters it takes.
parameter_count :: (s: Sqlite_Stmt) -> int {
    if !s.handle return 0;
    return C.bind_parameter_count(s.handle);
} @UseResult

// The 1-based index of ":name", "@name" or "$name", including the prefix. 0 when there is none.
parameter_index :: (s: Sqlite_Stmt, name: string) -> int {
    if !s.handle return 0;
    return C.bind_parameter_index(s.handle, temp_c_string(name));
} @UseResult

// ---- Binding parameters -------------------------------------------------------------------------------------------

// Binds NULL: `bind(stmt, 1, SQL_NULL)`, `exec(db, "insert into t values (?)", SQL_NULL)`.
Sql_Null :: struct {}
// The value of [Sql_Null].
SQL_NULL :: Sql_Null.{};

// Binds an integer to a parameter. `index` counts from 1. Every `bind` takes the same index, or a parameter's name, and
// reports a bad one. The types are integers, enums, bool (as 0 or 1), float32, float64, string (as TEXT), [] u8 (as
// BLOB), arrays of float32 (as a vector: a BLOB of the floats), [Sql_Null] and [Sqlite_Value]; any other is a compile
// error. Strings, blobs and vectors are copied. See [bind_static] to avoid that.
bind :: (s: Sqlite_Stmt, index: int, value: int) -> Sqlite_Error {
    return checked(s, C.bind_int64(s.handle, cast(s32) index, value));
}

// Binds a float, as for the integer form.
bind :: (s: Sqlite_Stmt, index: int, value: float64) -> Sqlite_Error {
    return checked(s, C.bind_double(s.handle, cast(s32) index, value));
}

// Binds a copy of a string, as TEXT.
bind :: (s: Sqlite_Stmt, index: int, value: string) -> Sqlite_Error {
    return bind_text(s, index, value, C.TRANSIENT());
}

// Binds a copy of some bytes, as a BLOB.
bind :: (s: Sqlite_Stmt, index: int, value: [] u8) -> Sqlite_Error {
    return bind_blob(s, index, value, C.TRANSIENT());
}

// Binds true as 1 and false as 0.
bind :: (s: Sqlite_Stmt, index: int, value: bool) -> Sqlite_Error {
    return bind(s, index, cast(int) ifx value then 1 else 0);
}

// Binds NULL.
bind :: (s: Sqlite_Stmt, index: int, value: Sql_Null) -> Sqlite_Error {
    return checked(s, C.bind_null(s.handle, cast(s32) index));
}

// Binds whatever a [Sqlite_Value] holds.
bind :: (s: Sqlite_Stmt, index: int, value: Sqlite_Value) -> Sqlite_Error {
    if value.type == {
        case .INTEGER; return bind(s, index, value.integer);
        case .FLOAT;   return bind(s, index, value.real);
        case .TEXT;    return bind(s, index, value.text);
        case .BLOB;    return bind(s, index, value.blob);
    }
    return bind(s, index, SQL_NULL);
}

// Binds the other widths of number, enums, distinct types of what `bind` takes, and arrays of float32.
//
// An array of float32 (`[] float32`, `[N] float32` or `[..] float32`) binds as a vector: a BLOB of `4 * count` bytes,
// the floats in this machine's byte order, as the `sqlite/vector` module and SQLite's vec1 extension store them. It is
// copied. Read one back with [column_vector].
//
// ```jai
// db := open_sqlite(":memory:");
// defer close(*db);
// q := prepare(db, "select length(?)");
// defer close(*q);
// v := float32.[1, 2.5, -3];
// assert(bind(q, 1, v).kind == .NONE);
// for row: rows(*q) assert(column(row, 0, int) == 12);
// assert(query_value(db, int, "select length(?)", v) == 12);
// ```
bind :: (s: Sqlite_Stmt, index: int, value: $T) -> Sqlite_Error
#modify { ok, message := bind_modify(T); return ok, message; } {
    v := value;
    return bind_any(s, index, v);
}

// Binds to a named parameter, spelled as in the SQL: `bind(stmt, ":name", "Ada")`.
bind :: (s: Sqlite_Stmt, name: string, value: $T) -> Sqlite_Error
#modify { ok, message := bind_modify(T); return ok, message; } {
    if !s.handle return closed_error();
    index := parameter_index(s, name);
    if index == 0 return simple_error(.RANGE, tprint("no parameter named %", name));
    return bind(s, index, value);
}

// Binds an integer to a named parameter: the literal 1 must bind as an integer.
bind :: (s: Sqlite_Stmt, name: string, value: int) -> Sqlite_Error {
    if !s.handle return closed_error();
    index := parameter_index(s, name);
    if index == 0 return simple_error(.RANGE, tprint("no parameter named %", name));
    return bind(s, index, value);
}

// Binds a float to a named parameter: the literal 0.1 must bind as a float64, without passing through float32.
bind :: (s: Sqlite_Stmt, name: string, value: float64) -> Sqlite_Error {
    if !s.handle return closed_error();
    index := parameter_index(s, name);
    if index == 0 return simple_error(.RANGE, tprint("no parameter named %", name));
    return bind(s, index, value);
}

// Binds text without copying. `value` must stay valid until that parameter is rebound or the statement is closed.
bind_static :: (s: Sqlite_Stmt, index: int, value: string) -> Sqlite_Error {
    return bind_text(s, index, value, C.STATIC());
}

// Binds a blob without copying. `value` must stay valid until that parameter is rebound or the statement is closed.
bind_static :: (s: Sqlite_Stmt, index: int, value: [] u8) -> Sqlite_Error {
    return bind_blob(s, index, value, C.STATIC());
}

// Binds a vector without copying, for bulk inserts. `value` must stay valid until that parameter is rebound or the
// statement is closed.
bind_static :: (s: Sqlite_Stmt, index: int, value: [] float32) -> Sqlite_Error {
    return bind_blob(s, index, vector_bytes(value), C.STATIC());
}

// Binds a blob of `count` zero bytes, to be filled in later with [blob_open].
bind_zeroblob :: (s: Sqlite_Stmt, index: int, count: int) -> Sqlite_Error {
    return checked(s, C.bind_zeroblob64(s.handle, cast(s32) index, cast(u64) count));
}

// Binds every value in order, from parameter 1. Types as for [bind]. A null pointer binds NULL. As these arrive as `Any`,
// a value of another type is an error when it runs, not when it compiles.
//
// A bare float literal in `..Any` is a float32, so 0.1 arrives as 0.100000001. Use a float64 variable or
// `cast(float64) 0.1`. This applies to the arguments of `exec` and the query_* procedures too, though not to [bind].
bind_all :: (s: Sqlite_Stmt, args: ..Any) -> Sqlite_Error {
    // Parameters left out would silently read as NULL.
    expected := cast(int) C.bind_parameter_count(s.handle);
    if s.handle && args.count != expected
        return simple_error(.RANGE, tprint("this statement has % parameters, but got % values", expected, args.count));
    for args {
        err := bind_any(s, it_index + 1, it);
        if err.kind return err;
    }
    return .{};
}

// Binds the members of a struct to the parameters named after them. Every parameter needs a member; other members are
// ignored. Member types as for [bind].
//
// ```jai
// Person :: struct { name: string; age: int; }
// db := open_sqlite(":memory:");
// defer close(*db);
// exec(db, "create table people(name, age)");
// insert := prepare(db, "insert into people(name, age) values (:name, :age)");
// defer close(*insert);
// assert(bind_struct(insert, Person.{"Ada", 36}).kind == .NONE);
// assert(exec(insert).kind == .NONE);
// assert(query_value(db, int, "select age from people where name = 'Ada'") == 36);
// ```
bind_struct :: (s: Sqlite_Stmt, value: $T) -> Sqlite_Error
#modify { ok, message := struct_modify(T, "bind_struct"); return ok, message; } {
    if !s.handle return closed_error();
    v := value;
    info := type_info(T);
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
        if err.kind return err;
    }
    return .{};
}

// ---- Reading rows -------------------------------------------------------------------------------------------------

// Steps through a statement's rows. It rewinds before and after, so `break` is fine and it can run again. `it` is the
// statement itself, for [column] and [row_as]; what they read lasts until the next row. A failure ends the loop and is
// left in `stmt.error`, which starts each loop clear.
//
// `for` needs a plain `#import "sqlite";` or a local `using`, as a named import doesn't reach this iterator.
//
// ```jai
// db := open_sqlite(":memory:");
// defer close(*db);
// q := prepare(db, "select 'a' union all select 'b' order by 1");
// defer close(*q);
// for row: rows(*q) assert(column(row, 0, string) == (ifx it_index == 0 then "a" else "b"));
// assert(q.error.kind == .NONE);
// ```
rows :: (s: *Sqlite_Stmt) -> Sqlite_Rows {
    return .{s};
} @UseResult

// What [rows] returns, for `for` to go over.
Sqlite_Rows :: struct {
    stmt: *Sqlite_Stmt;
}

// See [rows].
for_expansion :: (r: Sqlite_Rows, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "sqlite.rows: this goes forward, by value";
    s := r.stmt;
    s.error = .{};
    it_index := -1;
    if !s.handle {
        s.error = closed_error();
    } else {
        C.reset(s.handle);
        defer C.reset(s.handle);
        while true {
            rc := step_in_context(s.handle);
            if rc != C.ROW {
                if rc != C.DONE s.error = make_error(C.db_handle(s.handle), rc);
                break;
            }
            it_index += 1;
            it := s.*;
            #scope_bind(iterators)(it_index, it);
            #insert,scope(body_scope) body;
        }
    }
}

// The types SQLite stores.
Sqlite_Column_Type :: enum s32 {
    INTEGER :: 1;
    FLOAT   :: 2;
    TEXT    :: 3;
    BLOB    :: 4;
    NULL    :: 5;
}

// Any value, for when the type is only known when running. Text and blobs are borrowed, like those from [column], except
// from a query_* procedure, which makes it own them: release one with [free_row].
Sqlite_Value :: struct {
    type: Sqlite_Column_Type = .NULL;
    integer: s64;
    real: float64;
    text: string;
    blob: [] u8;
}

// How many columns each row has.
column_count :: (s: Sqlite_Stmt) -> int {
    if !s.handle return 0;
    return C.column_count(s.handle);
} @UseResult

// A result column's name, borrowed until the statement is closed.
column_name :: (s: Sqlite_Stmt, index: int) -> string {
    if !s.handle return "";
    return to_string(C.column_name(s.handle, cast(s32) index));
} @UseResult

// The index of the result column called `name`, ignoring case; -1 when there is none.
column_index :: (s: Sqlite_Stmt, name: string) -> int {
    for i: 0..column_count(s) - 1 if equal_nocase(column_name(s, i), name) return i;
    return -1;
} @UseResult

// The type of this value in the current row. Each row can differ.
column_type :: (s: Sqlite_Stmt, index: int) -> Sqlite_Column_Type {
    if !s.handle return .NULL;
    return cast(Sqlite_Column_Type) C.column_type(s.handle, cast(s32) index);
} @UseResult

// True when this value in the current row is NULL.
is_null :: (s: Sqlite_Stmt, index: int) -> bool {
    if !s.handle return true;
    return C.column_type(s.handle, cast(s32) index) == C.NULL;
} @UseResult

// Reads a column of the current row, as `T`. `index` counts from 0. `T` may be an integer, an enum, bool, float32,
// float64, string, [] u8 or [Sqlite_Value]; any other is a compile error.
//
// SQLite converts if it must, so asking for an int from TEXT '12' gives 12. NULL reads as 0, false or empty: use
// [is_null] or [column_or] when that matters. Integers too big for `T` are truncated.
//
// A string or [] u8 is borrowed from SQLite, valid until the next step, reset or close. `copy_string` to keep it.
column :: (s: Sqlite_Stmt, index: int, $T: Type) -> T
#modify { ok, message := column_modify(T, "column"); return ok, message; } {
    KIND :: #run type_info(T).type;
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
        out.type = cast(Sqlite_Column_Type) C.column_type(s.handle, i);
        if out.type == {
            case .INTEGER; out.integer = C.column_int64(s.handle, i);
            case .FLOAT;   out.real = C.column_double(s.handle, i);
            case .TEXT;    out.text = column(s, index, string);
            case .BLOB;    out.blob = column(s, index, [] u8);
        }
        return out;
    } else #if T == bool {
        return C.column_int64(s.handle, i) != 0;
    } else #if KIND == .FLOAT {
        return cast(T) C.column_double(s.handle, i);
    } else {
        return cast,no_check(T) C.column_int64(s.handle, i);
    }
} @UseResult

// Reads a column by name. A column that is not there reads as 0, false or empty. Strings and blobs are borrowed likewise.
column :: (s: Sqlite_Stmt, name: string, $T: Type) -> T
#modify { ok, message := column_modify(T, "column"); return ok, message; } {
    index := column_index(s, name);
    if index < 0 { none: T; return none; }
    return column(s, index, T);
} @UseResult

// Reads a column, giving `fallback` if it is NULL: `column_or(row, 1, -1)`. Strings and blobs are borrowed likewise.
column_or :: (s: Sqlite_Stmt, index: int, fallback: $T) -> T
#modify { ok, message := column_modify(T, "column_or"); return ok, message; } {
    if is_null(s, index) return fallback;
    return column(s, index, T);
} @UseResult

// Copies a vector, a BLOB of float32s as [bind] writes them, from a column of the current row into `out`, which must
// have room for exactly as many as it holds. A blob of another length, NULL, or any other type is a `.MISMATCH` error,
// and leaves `out` alone. It copies rather than lending a view, since SQLite doesn't promise to align a blob for floats.
//
// ```jai
// db := open_sqlite(":memory:");
// defer close(*db);
// q := prepare(db, "select ?");
// defer close(*q);
// bind(q, 1, float32.[1, 2, 3]);
// for row: rows(*q) {
//     v: [3] float32;
//     assert(column_vector(row, 0, v).kind == .NONE && v[2] == 3);
//     short: [2] float32;
//     assert(column_vector(row, 0, short).kind == .MISMATCH);
// }
// ```
column_vector :: (s: Sqlite_Stmt, index: int, out: [] float32) -> Sqlite_Error {
    if !s.handle return closed_error();
    return read_vector(s, index, out.data, out.count, tprint("column %", index));
}

// Reads the current row into a struct: each column fills the member of that name, ignoring case. Other columns and
// members are left alone, so members keep their defaults, and a member marked `@ignore` is never filled. Member types as
// for [column], and strings and blobs are borrowed likewise. [copy_row] keeps one past the next step.
//
// A `[N] float32` member reads a vector as [column_vector] does, and NULL leaves it zero. A column that isn't a vector of
// N floats is an error, and the struct comes back with the rest of the row read.
//
// ```jai
// Person :: struct { name: string; age: int; }
// db := open_sqlite(":memory:");
// defer close(*db);
// q := prepare(db, "select 'Ada' as name, 36 as age");
// defer close(*q);
// for row: rows(*q) {
//     p := row_as(row, Person);
//     assert(p.name == "Ada" && p.age == 36);
// }
// ```
row_as :: (s: Sqlite_Stmt, $T: Type) -> T, Sqlite_Error
#modify { ok, message := struct_modify(T, "row_as"); return ok, message; } {
    out: T;
    err := read_row(s, type_info(T), *out);
    return out, err;
} @UseResult

// ---- One-call queries ---------------------------------------------------------------------------------------------

// Runs a query for its first row's first column, as `T`, as for [column]. A query with no rows gives `.DONE`.
//
// A string, blob or text in a [Sqlite_Value] comes from `context.allocator`: release it with `free`, `array_free` or
// [free_row], or write `,, temp` at the call. Numbers allocate nothing.
//
// ```jai
// db := open_sqlite(":memory:");
// defer close(*db);
// n, err := query_value(db, int, "select 6 * ?", 7);
// assert(err.kind == .NONE && n == 42);
//
// text := query_value(db, string, "select 'hi'");
// defer free(text);
// assert(text == "hi");
//
// assert(query_value(db, string, "select 'for now'",, temp) == "for now");
// ```
query_value :: (db: Sqlite_Db, $T: Type, sql: string, args: ..Any) -> T, Sqlite_Error
#modify { ok, message := column_modify(T, "query_value"); return ok, message; } {
    none: T;
    s, err := prepare_one(db, sql);
    if err.kind return none, err;
    defer close(*s);
    err = bind_all(s, ..args);
    if err.kind return none, err;
    has_row:, err = step(s);
    if err.kind return none, err;
    if !has_row return none, no_rows_error();
    out := column(s, 0, T);
    own(type_info(T), *out);
    return out, .{};
} @UseResult

// Runs a query for its first row, as a struct with [row_as]. A query with no rows gives `.DONE`, with every member zero.
//
// Its strings and blobs come from `context.allocator`, including any default a member kept: release them with [free_row],
// which is safe on a failed result, or write `,, temp` at the call.
//
// ```jai
// Person :: struct { name: string; age: int; }
// db := open_sqlite(":memory:");
// defer close(*db);
// p, err := query_row(db, Person, "select 'Ada' as name, 36 as age");
// defer free_row(*p);
// assert(err.kind == .NONE && p.name == "Ada" && p.age == 36);
// ```
query_row :: (db: Sqlite_Db, $T: Type, sql: string, args: ..Any) -> T, Sqlite_Error
#modify { ok, message := struct_modify(T, "query_row"); return ok, message; } {
    s, err := prepare_one(db, sql);
    if err.kind return zeroed(T), err;
    defer close(*s);
    err = bind_all(s, ..args);
    if err.kind return zeroed(T), err;
    has_row:, err = step(s);
    if err.kind return zeroed(T), err;
    if !has_row return zeroed(T), no_rows_error();
    out, read_err := row_as(s, T);
    if read_err.kind return zeroed(T), read_err;
    own(type_info(T), *out);
    return out, .{};
} @UseResult

// Runs a query for every row, each a struct as from [row_as]. A failure gives no rows.
//
// The array and its strings and blobs come from `context.allocator`: release them with [free_rows], or write `,, temp`
// at the call.
//
// ```jai
// Person :: struct { name: string; age: int; }
// db := open_sqlite(":memory:");
// defer close(*db);
// exec(db, "create table people(name, age); insert into people values ('Ada', 36), ('Alan', 41)");
//
// people, err := query_all(db, Person, "select name, age from people where age > ? order by age", 30);
// defer free_rows(people);
// assert(err.kind == .NONE && people.count == 2 && people[1].name == "Alan");
//
// for query_all(db, Person, "select name, age from people",, temp) assert(it.age > 30);
// ```
query_all :: (db: Sqlite_Db, $T: Type, sql: string, args: ..Any) -> [] T, Sqlite_Error
#modify { ok, message := struct_modify(T, "query_all"); return ok, message; } {
    out: [..] T;
    s, err := prepare_one(db, sql);
    if err.kind return out, err;
    defer close(*s);
    err = bind_all(s, ..args);
    if err.kind return out, err;
    for row: rows(*s) {
        item, read_err := row_as(row, T);
        if read_err.kind {
            s.error = read_err;
            break;
        }
        own(type_info(T), *item);
        array_add(*out, item);
    }
    if s.error.kind {
        free_rows(cast([] T) out);
        none: [] T;
        return none, s.error;
    }
    return out, .{};
} @UseResult

// A deep copy of a struct in `context.allocator`, for keeping a row past the next step. Its strings, arrays and nested
// structs are copied, apart from members marked `@ignore` and what is in a union. Release it with [free_row].
//
// ```jai
// Person :: struct { name: string; age: int; }
// db := open_sqlite(":memory:");
// defer close(*db);
// q := prepare(db, "select 'Ada' as name, 36 as age");
// defer close(*q);
// kept: Person;
// for row: rows(*q) kept = copy_row(row_as(row, Person));
// defer free_row(*kept);
// assert(kept.name == "Ada");
// ```
copy_row :: (row: $T) -> T
#modify { ok, message := struct_modify(T, "copy_row"); return ok, message; } {
    out := row;
    own_any(*out);
    return out;
} @UseResult

// Frees what a struct from [query_row], [copy_row] or a `sqlite/orm` call owns, and empties those members, so a second
// call does nothing. It frees every string and array below it, apart from members marked `@ignore`, so it isn't for a
// struct holding anything else. Call it under the allocator the row was made with.
free_row :: (row: *$T)
#modify { ok, message := struct_modify(T, "free_row"); return ok, message; } {
    free_any(row);
}

// Frees rows from [query_all] or a `sqlite/orm` call, and the array. Call it under the allocator they were made with.
free_rows :: (rows: [] $T)
#modify { ok, message := struct_modify(T, "free_rows"); return ok, message; } {
    for * rows free_row(it);
    array_free(rows);
}

// ---- Transactions -------------------------------------------------------------------------------------------------

// How [begin] takes locks.
Sqlite_Transaction_Mode :: enum {
    DEFERRED;      // Takes locks when first needed.
    IMMEDIATE;     // Takes the write lock now, so later statements cannot fail with `.BUSY`.
    EXCLUSIVE;     // Also keeps readers out, outside WAL mode.
}

// A transaction from [begin]. A zero value isn't open.
Sqlite_Transaction :: struct {
    db: Sqlite_Db;
    open: bool;
}

// Starts a transaction. `defer rollback(*tx);` then undoes it on every path that doesn't reach `commit(*tx)`.
//
// ```jai
// db := open_sqlite(":memory:");
// defer close(*db);
// exec(db, "create table t(a)");
// {
//     tx, err := begin(db);
//     defer rollback(*tx);
//     assert(err.kind == .NONE);
//     exec(db, "insert into t values (1)");
//     assert(commit(*tx).kind == .NONE);
// }
// {
//     tx := begin(db);
//     defer rollback(*tx);
//     exec(db, "insert into t values (2)");
// }
// assert(query_value(db, int, "select count(*) from t") == 1);
// ```
begin :: (db: Sqlite_Db, mode := Sqlite_Transaction_Mode.DEFERRED) -> Sqlite_Transaction, Sqlite_Error {
    tx: Sqlite_Transaction;
    tx.db = db;
    sql := ifx mode == .IMMEDIATE then "BEGIN IMMEDIATE" else ifx mode == .EXCLUSIVE then "BEGIN EXCLUSIVE" else "BEGIN";
    err := exec(db, sql);
    tx.open = err.kind == .NONE;
    return tx, err;
}

// Makes the changes permanent. If this fails with `.BUSY`, the transaction stays open, and you can try again.
commit :: (tx: *Sqlite_Transaction) -> Sqlite_Error {
    if !tx.open return simple_error(.MISUSE, "commit: the transaction is not open");
    err := exec(tx.db, "COMMIT");
    if err.kind == .NONE tx.open = false;
    return err;
}

// Undoes the changes. Does nothing when the transaction has already ended, so it is safe to defer.
rollback :: (tx: *Sqlite_Transaction) -> Sqlite_Error {
    if !tx.open return .{};
    tx.open = false;
    if !tx.db.handle return closed_error();
    // SQLite itself rolls back after some failures, such as a full disk.
    if !in_transaction(tx.db) return .{};
    return exec(tx.db, "ROLLBACK");
}

// Starts a savepoint. Savepoints nest, and work inside or outside a transaction.
savepoint :: (db: Sqlite_Db, name: string) -> Sqlite_Error {
    return exec(db, tprint("SAVEPOINT %", quote_identifier(name)));
}

// Keeps the changes since the savepoint, and forgets it.
release_savepoint :: (db: Sqlite_Db, name: string) -> Sqlite_Error {
    return exec(db, tprint("RELEASE %", quote_identifier(name)));
}

// Undoes the changes since the savepoint, and keeps it.
rollback_to_savepoint :: (db: Sqlite_Db, name: string) -> Sqlite_Error {
    return exec(db, tprint("ROLLBACK TO %", quote_identifier(name)));
}

// ---- Scalar functions ---------------------------------------------------------------------------------------------

// Details of the current call, for a function that asks for them with a first parameter of `*Sqlite_Function_Call`.
Sqlite_Function_Call :: struct {
    ctx: *C._context;    // For the raw API's `result_*` calls, in [Sqlite_C].
    user_data: *void;    // As given to [create_function].
    failed: bool;
}

// Makes the query fail with this message. What the function then returns is ignored.
set_error :: (call: *Sqlite_Function_Call, message: string) {
    call.failed = true;
    C.result_error(call.ctx, message.data, cast(s32) message.count);
}

// Adds a function to SQL, using any Jai procedure. Its parameters say how many arguments it takes and how they are
// converted; SQLite rejects calls with the wrong number. A type SQL can't pass is a compile error.
//
// Parameters are as for [column], with the same NULL behavior; ask for a [Sqlite_Value] to see NULL. Results are as for
// [bind], and string and blob results are copied, so temporary ones are fine. No result gives NULL. Strings and blobs
// you are passed are valid during the call.
//
// A first parameter of `call: *Sqlite_Function_Call` gets `call.user_data`, and can fail with [set_error].
//
// Set `deterministic` when the result depends only on the arguments, which lets SQLite optimize and use it in indexes.
// The function stays registered until the connection closes.
//
// The procedure runs in the context of whoever is running the query, with its allocator, logger and `#add_context`
// fields, and what it puts in temporary storage is released when it returns. This holds for every call in this module.
// If you step a statement through the raw API, it runs in a fresh context instead, with the default allocator and logger
// and temporary storage of its own. `create_function` can't be used in `#run`, as C can't yet call back into
// compile-time code.
//
// ```jai
// db := open_sqlite(":memory:");
// defer close(*db);
// create_function(db, "add_up", (a: int, b: int) -> int { return a + b; });
// assert(query_value(db, int, "select add_up(2, 3)") == 5);
//
// create_function(db, "shout", (s: string) -> string { return tprint("%!", s); });
// assert(query_value(db, string, "select shout('hi')",, temp) == "hi!");
// ```
create_function :: (db: Sqlite_Db, name: string, f: $F, deterministic := false, user_data: *void = null) -> Sqlite_Error
#modify { ok, message := function_modify(F); return ok, message; } {
    Bound :: struct {
        f: F;
        user_data: *void;
        state: *Callback_State;
    }
    trampoline :: (ctx: *C._context, argc: s32, argv: **C.value) #c_call {
        bound := cast(*Bound) C.user_data(ctx);
        with_callback_context(bound.state.caller, #code {
            call: Sqlite_Function_Call;
            call.ctx = ctx;
            call.user_data = bound.user_data;
            #insert #run function_call_code(type_info(F));
        });
    }
    if !db.handle return closed_error();
    state, err := callback_state_for(db.handle);
    if err.kind return err;
    bound := cast(*Bound) C.malloc(size_of(Bound));
    if !bound return simple_error(.NOMEM, "out of memory");
    bound.f = f;
    bound.user_data = user_data;
    bound.state = state;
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
//
// ```jai
// db := open_sqlite(":memory:");
// defer close(*db);
// create_collation(db, "by_length", (a: string, b: string) -> int { return a.count - b.count; });
// assert(query_value(db, string, "select s from (select 'aa' as s union all select 'b') order by s collate by_length",, temp) == "b");
// ```
create_collation :: (db: Sqlite_Db, name: string, compare: Sqlite_Collation_Compare) -> Sqlite_Error {
    if !db.handle return closed_error();
    state, err := callback_state_for(db.handle);
    if err.kind return err;
    bound := cast(*Bound_Collation) C.malloc(size_of(Bound_Collation));
    if !bound return simple_error(.NOMEM, "out of memory");
    bound.compare = compare;
    bound.state = state;
    // SQLite frees `bound` with C.free when the collation is replaced or the connection closes, or if this fails.
    rc := C.create_collation_v2(db.handle, temp_c_string(name), C.UTF8, bound, collation_trampoline, C.free);
    return ifx rc == C.OK then Sqlite_Error.{} else make_error(db.handle, rc);
}

// What [create_collation] takes.
Sqlite_Collation_Compare :: #type (a: string, b: string) -> int;

// ---- Blobs a piece at a time --------------------------------------------------------------------------------------

// A handle for reading and writing part of an existing blob, without holding it all in memory. Get one from [blob_open]
// and release it with [close]. Writing cannot change its size: make the space first with [bind_zeroblob] or `zeroblob(n)`
// in SQL.
Sqlite_Blob :: struct {
    handle: *C.blob;    // Passes straight to the raw API, [Sqlite_C].
    db: Sqlite_Db;
}

// Opens a blob by its table, column and rowid. Pair it with [close], which is safe even when this fails.
//
// ```jai
// db := open_sqlite(":memory:");
// defer close(*db);
// exec(db, "create table t(data); insert into t values (x'0102')");
// b, err := blob_open(db, "t", "data", 1);
// defer close(*b);
// assert(err.kind == .NONE && blob_size(b) == 2);
// first: [1] u8;
// assert(blob_read(b, first).kind == .NONE && first[0] == 1);
// ```
blob_open :: (db: Sqlite_Db, table: string, column: string, rowid: s64, writable := false, schema := "main") -> Sqlite_Blob, Sqlite_Error {
    b: Sqlite_Blob;
    if !db.handle return b, closed_error();
    rc := C.blob_open(db.handle, temp_c_string(schema), temp_c_string(table), temp_c_string(column), rowid,
                      cast(s32) ifx writable then 1 else 0, *b.handle);
    if rc != C.OK {
        err := make_error(db.handle, rc);
        C.blob_close(b.handle);
        b.handle = null;
        return b, err;
    }
    b.db = db;
    return b, .{};
} @Opens

// Closes the blob and zeroes it. Safe twice, and on a zero or failed value.
close :: (b: *Sqlite_Blob) {
    if b.handle C.blob_close(b.handle);
    b.* = .{};
}

// How many bytes the blob holds.
blob_size :: (b: Sqlite_Blob) -> int {
    if !b.handle return 0;
    return C.blob_bytes(b.handle);
} @UseResult

// Fills `out` from `offset` bytes into the blob. Reading past the end is an error.
blob_read :: (b: Sqlite_Blob, out: [] u8, offset := 0) -> Sqlite_Error {
    if !b.handle return closed_error();
    rc := C.blob_read(b.handle, out.data, cast(s32) out.count, cast(s32) offset);
    return ifx rc == C.OK then Sqlite_Error.{} else make_error(b.db.handle, rc);
}

// Writes `data` at `offset` bytes into the blob. Writing past the end is an error.
blob_write :: (b: Sqlite_Blob, data: [] u8, offset := 0) -> Sqlite_Error {
    if !b.handle return closed_error();
    rc := C.blob_write(b.handle, data.data, cast(s32) data.count, cast(s32) offset);
    return ifx rc == C.OK then Sqlite_Error.{} else make_error(b.db.handle, rc);
}

// ---- Backup -------------------------------------------------------------------------------------------------------

// Copies a whole database, while it may be in use, over `destination`'s contents: an online backup, or a way to save
// a ":memory:" database to a file.
backup :: (source: Sqlite_Db, destination: Sqlite_Db) -> Sqlite_Error {
    if !source.handle || !destination.handle return closed_error();
    b := C.backup_init(destination.handle, "main", source.handle, "main");
    if !b return make_error(destination.handle, C.errcode(destination.handle));
    C.backup_step(b, -1);
    rc := C.backup_finish(b);
    return ifx rc == C.OK then Sqlite_Error.{} else make_error(destination.handle, rc);
}

#scope_module

#import "Basic";
#import "String";
#import "Hash_Table";

make_error :: (handle: *C.sqlite3, rc: s32) -> Sqlite_Error {
    e: Sqlite_Error;
    e.kind = cast(Sqlite_Error_Kind) (rc & 0xff);
    e.code = rc;
    // errmsg only describes rc when the connection recorded it: a misused statement, say, reports without recording.
    if handle && (C.errcode(handle) & 0xff) == (rc & 0xff) {
        e.code = C.extended_errcode(handle);
        e.message = copy_string(to_string(C.errmsg(handle)),, temp);
        e.offset = C.error_offset(handle);
    } else {
        e.message = to_string(C.errstr(rc));   // A static string, for SQLite's lifetime.
    }
    return e;
}

simple_error :: (kind: Sqlite_Error_Kind, message: string) -> Sqlite_Error {
    e: Sqlite_Error;
    e.kind = kind;
    e.code = cast(s32) kind;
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

checked :: (s: Sqlite_Stmt, rc: s32) -> Sqlite_Error {
    if rc == C.OK return .{};
    if !s.handle return closed_error();
    return make_error(C.db_handle(s.handle), rc);
}

// ---- What the compile-time checks accept ---------------------------------------------------------------------------

bind_modify :: (T: Type) -> bool, string {
    if can_bind(cast(*Type_Info) T) return true, "";
    return false, tprint("sqlite.bind: cannot bind a %; use an integer, enum, bool, float, string, [] u8, an array of float32, Sql_Null or Sqlite_Value", T);
}

can_bind :: (t: *Type_Info) -> bool {
    if t.type == {
        case .INTEGER; #through;
        case .FLOAT;   #through;
        case .ENUM;    #through;
        case .BOOL;    #through;
        case .STRING;
            return true;
        case .VARIANT;
            return can_bind((cast(*Type_Info_Variant) t).variant_of);
        case .ARRAY;
            element := (cast(*Type_Info_Array) t).element_type;
            return element == type_info(u8) || element == type_info(float32);
        case .POINTER;
            return (cast(*Type_Info_Pointer) t).pointer_to == type_info(void);    // For `null`, which binds NULL.
        case .STRUCT;
            return t == type_info(Sql_Null) || t == type_info(Sqlite_Value);
    }
    return false;
}

column_modify :: (T: Type, procedure: string) -> bool, string {
    if can_read(cast(*Type_Info) T) return true, "";
    return false, tprint("sqlite.%: cannot read a %; use an integer, enum, bool, float, string, [] u8 or Sqlite_Value", procedure, T);
}

can_read :: (t: *Type_Info) -> bool {
    if t.type == {
        case .INTEGER; #through;
        case .FLOAT;   #through;
        case .ENUM;    #through;
        case .BOOL;    #through;
        case .STRING;
            return true;
    }
    return t == type_info([] u8) || t == type_info(Sqlite_Value);
}

struct_modify :: (T: Type, procedure: string) -> bool, string {
    if (cast(*Type_Info) T).type == .STRUCT return true, "";
    return false, tprint("sqlite.%: this works on a struct, and % isn't one", procedure, T);
}

function_modify :: (F: Type) -> bool, string {
    info := cast(*Type_Info) F;
    if info.type != .PROCEDURE return false, tprint("sqlite.create_function: this takes a procedure, and % isn't one", F);
    procedure := cast(*Type_Info_Procedure) info;
    if procedure.return_types.count > 1 return false, "sqlite.create_function: a function returns one value at most";
    if procedure.return_types.count == 1 {
        result := procedure.return_types[0];
        if !can_read(result) && result != type_info(Sql_Null) {
            return false, tprint("sqlite.create_function: cannot return a %; use an integer, bool, float, string, [] u8, Sql_Null or Sqlite_Value", (cast(*Type) *result).*);
        }
    }
    for procedure.argument_types {
        if it_index == 0 && it == type_info(*Sqlite_Function_Call) continue;
        if function_type_name(it) continue;
        return false, tprint("sqlite.create_function: SQL cannot pass a %; use an integer, bool, float, string, [] u8 or Sqlite_Value", (cast(*Type) *it).*);
    }
    return true, "";
}

// ---- Who owns what --------------------------------------------------------------------------------------------------

// A zero T, not even with its defaults, so that a failed result has nothing a free could trip on.
zeroed :: ($T: Type) -> T {
    out: T = ---;
    memset(*out, 0, size_of(T));
    return out;
}

// A member this module leaves alone: not read, not copied, not freed.
is_ignored :: (member: *Type_Info_Struct_Member) -> bool {
    if member.flags & .CONSTANT return true;
    for member.notes if it == "ignore" return true;
    return false;
}

// A type whose values `sqlite/orm` turns to and from SQL by its own procedures. What it holds is its own business.
has_own_codec :: (info: *Type_Info_Struct) -> bool {
    for info.members if it.flags & .CONSTANT && it.name == "sql_encode" return true;
    return false;
}

// Nothing says which member of a union is live, so what's in one is neither copied nor freed.
is_union :: (info: *Type_Info_Struct) -> bool {
    return (info.textual_flags & .UNION) != 0;
}

holds_memory :: (type: *Type_Info) -> bool {
    return type.type == .STRING || type.type == .ARRAY || type.type == .STRUCT || type.type == .VARIANT;
}

// Replaces what's borrowed in a value with copies from `context.allocator`, however deep.
own :: (type: *Type_Info, p: *void) {
    if type.type == {
        case .STRING;
            view := cast(*string) p;
            if view.count view.* = copy_string(view.*);
            else          view.* = "";
        case .VARIANT;
            own((cast(*Type_Info_Variant) type).variant_of, p);
        case .STRUCT;
            info := cast(*Type_Info_Struct) type;
            if has_own_codec(info) || is_union(info) return;
            for * info.members {
                if !is_ignored(it) own(it.type, (cast(*u8) p) + it.offset_in_bytes);
            }
        case .ARRAY;
            info := cast(*Type_Info_Array) type;
            element := info.element_type;
            size := element.runtime_size;
            if info.array_type == .FIXED {
                if holds_memory(element) for i: 0..info.array_count - 1 own(element, (cast(*u8) p) + i * size);
                return;
            }
            view := cast(*[] u8) p;    // Every array that isn't fixed starts with these two fields.
            if !view.count {
                view.data = null;
            } else {
                from := view.data;
                view.data = alloc(view.count * size);
                memcpy(view.data, from, view.count * size);
                if holds_memory(element) for i: 0..view.count - 1 own(element, view.data + i * size);
            }
            if info.array_type == .RESIZABLE {
                resizable := cast(*Resizable_Array) p;
                resizable.allocated = resizable.count;
                resizable.allocator = context.allocator;
            }
    }
}

// Frees what [own] made, or anything else shaped like it, and empties it.
free_owned :: (type: *Type_Info, p: *void) {
    if type.type == {
        case .STRING;
            view := cast(*string) p;
            if view.count free(view.data);
            view.* = "";
        case .VARIANT;
            free_owned((cast(*Type_Info_Variant) type).variant_of, p);
        case .STRUCT;
            info := cast(*Type_Info_Struct) type;
            if has_own_codec(info) || is_union(info) return;
            for * info.members {
                if !is_ignored(it) free_owned(it.type, (cast(*u8) p) + it.offset_in_bytes);
            }
        case .ARRAY;
            info := cast(*Type_Info_Array) type;
            element := info.element_type;
            size := element.runtime_size;
            if info.array_type == .FIXED {
                if holds_memory(element) for i: 0..info.array_count - 1 free_owned(element, (cast(*u8) p) + i * size);
                return;
            }
            view := cast(*[] u8) p;
            if holds_memory(element) for i: 0..view.count - 1 free_owned(element, view.data + i * size);
            if info.array_type == .RESIZABLE {
                resizable := cast(*Resizable_Array) p;
                if resizable.data {
                    if resizable.allocator.proc push_allocator(resizable.allocator);
                    free(resizable.data);
                }
                resizable.* = .{};
                return;
            }
            if view.data free(view.data);
            view.count = 0;
            view.data = null;
    }
}

// [own] and [free_owned] for types with a `Table` with text for keys somewhere in them, as `@json` members in `sqlite/orm` can have. How
// a table is laid out is the Hash_Table module's business, so these go through its procedures, which takes the type while
// compiling. Anything without a table goes to the two above.
own_any :: (p: *$T) {
    HAS_TABLE :: #run has_table(type_info(T));
    #if !HAS_TABLE {
        own(type_info(T), p);
    } else #if #run is_string_table(type_info(T)) {
        owned: T;
        for * value, key: p {
            copy := value.*;
            own_any(*copy);
            table_add(*owned, ifx key then copy_string(key) else "", copy);    // A key that is in there twice stays so, and both are freed.
        }
        p.* = owned;
    } else {
        INFO :: #run type_info(T).type;
        #if INFO == .STRUCT {
            #insert #run each_member_code(type_info(T), "own_any");
        } else #if INFO == .VARIANT {
            Base :: #run type_inside(type_info(T));
            own_any(cast(*Base) p);
        } else {
            Item :: #run type_inside(type_info(T));
            #if #run is_fixed_array(type_info(T)) {
                items := cast(*Item) p;
                for 0..p.count - 1 own_any(items + it);
            } else {
                from := p.data;
                p.data = null;
                if p.count {
                    p.data = cast(*Item) alloc(p.count * size_of(Item));
                    memcpy(p.data, from, p.count * size_of(Item));
                    for 0..p.count - 1 own_any(p.data + it);
                }
                #if #run is_resizable_array(type_info(T)) {
                    p.allocated = p.count;
                    p.allocator = context.allocator;
                }
            }
        }
    }
}

free_any :: (p: *$T) {
    HAS_TABLE :: #run has_table(type_info(T));
    #if !HAS_TABLE {
        free_owned(type_info(T), p);
    } else #if #run is_string_table(type_info(T)) {
        for * value, key: p {
            free_any(value);
            if key free(key.data);
        }
        deinit(p);
        p.* = .{};
    } else {
        INFO :: #run type_info(T).type;
        #if INFO == .STRUCT {
            #insert #run each_member_code(type_info(T), "free_any");
        } else #if INFO == .VARIANT {
            Base :: #run type_inside(type_info(T));
            free_any(cast(*Base) p);
        } else {
            Item :: #run type_inside(type_info(T));
            #if #run is_fixed_array(type_info(T)) {
                items := cast(*Item) p;
                for 0..p.count - 1 free_any(items + it);
            } else {
                for 0..p.count - 1 free_any(p.data + it);
                #if #run is_resizable_array(type_info(T)) {
                    if p.data {
                        if p.allocator.proc push_allocator(p.allocator);
                        free(p.data);
                    }
                    empty: T;
                    p.* = empty;
                } else {
                    if p.data free(p.data);
                    p.count = 0;
                    p.data = null;
                }
            }
        }
    }
}

each_member_code :: (info: *Type_Info_Struct, procedure: string) -> string {
    if has_own_codec(info) return "";
    b: String_Builder;
    for * info.members {
        if is_ignored(it) continue;
        if it.name print_to_builder(*b, "%(*p.%);\n", procedure, it.name);
        else       print_to_builder(*b, "{ Anonymous :: #run member_type(type_info(T), %); %(cast(*Anonymous) (cast(*u8) p + %)); }\n", it_index, procedure, it.offset_in_bytes);
    }
    return builder_to_string(*b);
}

is_string_table :: (type: *Type_Info) -> bool {
    if type.type != .STRUCT return false;
    info := cast(*Type_Info_Struct) type;
    source := type_info(Table(string, int)).polymorph_source_struct;
    if !source || info.polymorph_source_struct != source return false;
    key := (cast(**Type_Info) *info.constant_storage[info.specified_parameters[0].offset_into_constant_storage]).*;
    return key == type_info(string);
}

has_table :: (type: *Type_Info) -> bool {
    seen: [..] *Type_Info;
    defer array_free(seen);
    return has_table_inside(type, *seen);
}

has_table_inside :: (type: *Type_Info, seen: *[..] *Type_Info) -> bool {
    if type.type == {
        case .VARIANT; return has_table_inside((cast(*Type_Info_Variant) type).variant_of, seen);
        case .ARRAY;   return has_table_inside((cast(*Type_Info_Array) type).element_type, seen);
        case .STRUCT;
            if is_string_table(type) return true;
            if array_find(seen.*, type) return false;
            array_add(seen, type);
            info := cast(*Type_Info_Struct) type;
            if has_own_codec(info) || is_union(info) return false;
            for * info.members if !is_ignored(it) && has_table_inside(it.type, seen) return true;
    }
    return false;
}

is_fixed_array :: (type: *Type_Info) -> bool {
    return type.type == .ARRAY && (cast(*Type_Info_Array) type).array_type == .FIXED;
}

is_resizable_array :: (type: *Type_Info) -> bool {
    return type.type == .ARRAY && (cast(*Type_Info_Array) type).array_type == .RESIZABLE;
}

member_type :: (info: *Type_Info_Struct, index: int) -> Type {
    inside := info.members[index].type;
    return (cast(*Type) *inside).*;
}

// What a distinct type is of, or an array's items are.
type_inside :: (type: *Type_Info) -> Type {
    inside: *Type_Info;
    if type.type == .VARIANT inside = (cast(*Type_Info_Variant) type).variant_of;
    else                     inside = (cast(*Type_Info_Array) type).element_type;
    return (cast(*Type) *inside).*;
}

// A byte for empty values to point at, because a null pointer would bind NULL instead.
EMPTY_BYTE: u8;

bind_text :: (s: Sqlite_Stmt, index: int, value: string, destructor: C.destructor_type) -> Sqlite_Error {
    data := ifx value.count then value.data else *EMPTY_BYTE;
    return checked(s, C.bind_text64(s.handle, cast(s32) index, data, cast(u64) value.count, destructor, C.UTF8));
}

bind_blob :: (s: Sqlite_Stmt, index: int, value: [] u8, destructor: C.destructor_type) -> Sqlite_Error {
    data := ifx value.count then value.data else *EMPTY_BYTE;
    return checked(s, C.bind_blob64(s.handle, cast(s32) index, data, cast(u64) value.count, destructor));
}

// The bytes of some float32s, in place.
vector_bytes :: (value: [] float32) -> [] u8 {
    bytes: [] u8;
    bytes.data = cast(*u8) value.data;
    bytes.count = value.count * size_of(float32);
    return bytes;
}

// Copies a vector of exactly `count` floats from a column into `out`, or says why it can't. `label` names the column.
read_vector :: (s: Sqlite_Stmt, index: int, out: *float32, count: int, label: string) -> Sqlite_Error {
    i := cast(s32) index;
    type := cast(Sqlite_Column_Type) C.column_type(s.handle, i);
    if type != .BLOB {
        what := ifx type == .NULL then "NULL" else tprint("%", type);
        return simple_error(.MISMATCH, tprint("% is %, not a vector of % float32", label, what, count));
    }
    data := C.column_blob(s.handle, i);
    bytes := C.column_bytes(s.handle, i);
    if bytes != count * size_of(float32) {
        return simple_error(.MISMATCH, tprint("% holds % bytes, and a vector of % float32 needs %", label, bytes, count, count * size_of(float32)));
    }
    if bytes memcpy(out, data, bytes);
    return .{};
}

bind_any :: (s: Sqlite_Stmt, index: int, a: Any) -> Sqlite_Error {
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
        case .VARIANT;
            inner: Any;
            inner.type = (cast(*Type_Info_Variant) a.type).variant_of;
            inner.value_pointer = p;
            return bind_any(s, index, inner);
        case .ARRAY;
            info := cast(*Type_Info_Array) a.type;
            if info.element_type == type_info(u8) || info.element_type == type_info(float32) {
                view: [] u8;
                if info.array_type == .FIXED {
                    view.data = p;
                    view.count = info.array_count;
                } else {
                    view = (cast(*[] u8) p).*;    // A dynamic array starts with the same two fields as a view.
                }
                if info.element_type == type_info(u8) return bind(s, index, view);
                view.count *= size_of(float32);    // Each float is four bytes of the blob.
                return bind_blob(s, index, view, C.TRANSIENT());
            }
        case .POINTER;
            if !(cast(**void) p).* return bind(s, index, SQL_NULL);
        case .STRUCT;
            if a.type == type_info(Sql_Null) return bind(s, index, SQL_NULL);
            if a.type == type_info(Sqlite_Value) return bind(s, index, (cast(*Sqlite_Value) p).*);
    }
    return simple_error(.MISMATCH, tprint("sqlite.bind: cannot bind parameter % of type %", index, (cast(*Type) *a.type).*));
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
        if is_ignored(it) continue;
        if equal_nocase(it.name, name) return it;
    }
    return null;
}

equal_nocase :: (a: string, b: string) -> bool {
    if a.count != b.count return false;
    for i: 0..a.count - 1 if to_lower(a[i]) != to_lower(b[i]) return false;
    return true;
}

// Reads every column it has a member for. The first failure is returned, and the rest of the row is still read.
read_row :: (s: Sqlite_Stmt, info: *Type_Info, out: *void) -> Sqlite_Error {
    first: Sqlite_Error;
    for i: 0..column_count(s) - 1 {
        member := find_member(cast(*Type_Info_Struct) info, column_name(s, i));
        if !member continue;
        err := read_column(s, i, member.type, (cast(*u8) out) + member.offset_in_bytes);
        if err.kind && !first.kind {
            first = err;
            first.message = tprint("%.%: %", (cast(*Type_Info_Struct) info).name, member.name, err.message);
        }
    }
    return first;
}

// [column], for a type only known at run time. A member of a type it cannot read is left alone. Only a fixed array of
// float32, a vector, can fail.
read_column :: (s: Sqlite_Stmt, index: int, type: *Type_Info, p: *void) -> Sqlite_Error {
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
            } else if info.element_type == type_info(float32) && info.array_type == .FIXED {
                if is_null(s, index) {
                    memset(p, 0, info.array_count * size_of(float32));
                    return .{};
                }
                return read_vector(s, index, cast(*float32) p, info.array_count, tprint("column %", column_name(s, index)));
            }
        case .STRUCT;
            if type == type_info(Sqlite_Value) { (cast(*Sqlite_Value) p).* = column(s, index, Sqlite_Value); }
    }
    return .{};
}

write_integer :: (p: *void, size: int, value: s64) {
    if size == {
        case 1; (cast(*s8) p).* = cast,no_check(s8) value;
        case 2; (cast(*s16) p).* = cast,no_check(s16) value;
        case 4; (cast(*s32) p).* = cast,no_check(s32) value;
        case;   (cast(*s64) p).* = value;
    }
}

// Prepares one statement, for calls whose arguments only make sense for one, so more is an error rather than ignored.
prepare_one :: (db: Sqlite_Db, sql: string) -> Sqlite_Stmt, Sqlite_Error {
    s, tail, err := prepare_next(db, sql);
    if err.kind return s, err;
    next, _, next_err := prepare_next(db, tail);
    close(*next);
    // An error here just means no statement, as with trailing comments, unless the rest is bad SQL.
    if next_err.kind != .MISUSE {
        close(*s);
        if next_err.kind return s, next_err;
        return s, simple_error(.MISUSE, "this call takes one SQL statement; prepare the others separately");
    }
    return s, .{};
}

// How many arguments SQL calls a function with: its parameters, without a leading *Sqlite_Function_Call.
function_arity :: (info: *Type_Info) -> s32 {
    procedure := cast(*Type_Info_Procedure) info;
    count := procedure.argument_types.count;
    if count && procedure.argument_types[0] == type_info(*Sqlite_Function_Call) count -= 1;
    return cast(s32) count;
}

// Writes the middle of a function's trampoline: read each argument, make the call, hand back the result.
function_call_code :: (info: *Type_Info) -> string {
    procedure := cast(*Type_Info_Procedure) info;
    b: String_Builder;
    returns := procedure.return_types.count == 1;
    if returns print_to_builder(*b, "result := ");
    print_to_builder(*b, "bound.f(");
    first := 0;
    if procedure.argument_types.count && procedure.argument_types[0] == type_info(*Sqlite_Function_Call) {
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
    return "";
}

argument :: (v: *C.value, $T: Type) -> T {
    KIND :: #run type_info(T).type;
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
        out.type = cast(Sqlite_Column_Type) C.value_type(v);
        if out.type == {
            case .INTEGER; out.integer = C.value_int64(v);
            case .FLOAT;   out.real = C.value_double(v);
            case .TEXT;    out.text = argument(v, string);
            case .BLOB;    out.blob = argument(v, [] u8);
        }
        return out;
    } else #if T == bool {
        return C.value_int64(v) != 0;
    } else #if KIND == .FLOAT {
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
    C.result_text64(ctx, data, cast(u64) value.count, C.TRANSIENT(), C.UTF8);
}
set_result :: (ctx: *C._context, value: [] u8) {
    data := ifx value.count then value.data else *EMPTY_BYTE;
    C.result_blob64(ctx, data, cast(u64) value.count, C.TRANSIENT());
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

// How a callback finds the caller's context. One per connection that has callbacks, owned by the connection through
// SQLite's client data. `caller` is set only while this module holds the connection's mutex and is inside SQLite, so two
// threads sharing a connection can't see each other's context, and a function that runs a query of its own on the same
// connection gets its caller back when that query ends.
Callback_State :: struct {
    caller: *#Context;
}

CALLBACK_STATE_KEY :: "jai.sqlite.callback_state";    // String literals end in a zero byte, as SQLite needs.

// Set for good once any connection has a callback, so that a program with none pays nothing per step. Reading it without
// a lock is fine: a query can't call a function that wasn't registered before the query started.
callbacks_in_use: bool;

// The connection's state, made if it has none.
callback_state_for :: (handle: *C.sqlite3) -> *Callback_State, Sqlite_Error {
    callbacks_in_use = true;
    state := cast(*Callback_State) C.get_clientdata(handle, CALLBACK_STATE_KEY.data);
    if state return state, .{};
    state = cast(*Callback_State) C.malloc(size_of(Callback_State));
    if !state return null, simple_error(.NOMEM, "out of memory");
    state.caller = null;
    rc := C.set_clientdata(handle, CALLBACK_STATE_KEY.data, state, C.free);
    if rc != C.OK {
        C.free(state);
        return null, make_error(handle, rc);
    }
    return state, .{};
}

// Runs `body`, which calls SQLite on this connection, with callbacks able to find this context.
in_caller_context :: (handle: *C.sqlite3, body: Code) #expand {
    state: *Callback_State;
    if callbacks_in_use state = cast(*Callback_State) C.get_clientdata(handle, CALLBACK_STATE_KEY.data);
    if state {
        mutex := C.db_mutex(handle);    // Recursive, and null on a NOMUTEX connection, where entering does nothing.
        C.mutex_enter(mutex);
        saved := state.caller;
        state.caller = *context;
        #insert body;
        state.caller = saved;
        C.mutex_leave(mutex);
    } else {
        #insert body;
    }
}

step_in_context :: (stmt: *C.stmt) -> s32 {
    rc: s32;
    in_caller_context(C.db_handle(stmt), #code { rc = C.step(stmt); });
    return rc;
}

Bound_Collation :: struct {
    compare: Sqlite_Collation_Compare;
    state: *Callback_State;
}

collation_trampoline :: (user: *void, a_count: s32, a: *void, b_count: s32, b: *void) -> s32 #c_call {
    bound := cast(*Bound_Collation) user;
    result: s32;
    with_callback_context(bound.state.caller, #code {
        n := bound.compare(to_string(cast(*u8) a, a_count), to_string(cast(*u8) b, b_count));
        result = cast(s32) (ifx n < 0 then -1 else ifx n > 0 then 1 else 0);
    });
    return result;
}

// Runs `body` as Jai code from inside a #c_call, in the caller's context when there is one. What it puts in temporary
// storage ends with the call: SQLite has copied the result by then, and a query can call a function a million times.
//
// With no caller, as under the raw API, it gets a fresh context. A bare #Context has no temporary storage, and tprint
// would then allocate for good, so it gets its own.
with_callback_context :: (caller: *#Context, body: Code) #expand {
    if caller {
        push_context caller.* {
            mark := get_temporary_storage_mark();
            defer set_temporary_storage_mark(mark);
            #insert body;
        }
    } else {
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
}

// ---- SQLite's log ---------------------------------------------------------------------------------------------------

log_target: Logger;
log_target_data: *void;

log_trampoline :: (user: *void, code: s32, message: *u8) #c_call {
    with_callback_context(null, #code {
        context.logger = log_target;
        context.logger_data = log_target_data;
        info: Log_Info;
        kind := code & 0xff;
        info.common_flags = ifx kind == C.NOTICE then Log_Flags.VERBOSE_ONLY else ifx kind == C.WARNING then Log_Flags.WARNING else Log_Flags.ERROR;
        log_target(to_string(message), log_target_data, info);
    });
}
