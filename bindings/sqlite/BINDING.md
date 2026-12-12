# The binding

Connections, statements, transactions, functions and blobs: `#import "sqlite"`, without the ORM. [module.jai](module.jai) documents each procedure. For an overview, see [README.md](README.md).

## API

Procedures that can fail return a `Sqlite_Error` last, with `kind` (`.NONE` is zero, so `if err.kind` works), `code` (SQLite's precise number), `message` and `offset`. `error_text(err)` gives it as one line, and `failed_constraint(err)` says which constraint broke: `.UNIQUE`, `.FOREIGN_KEY` and so on. Nothing in an error needs freeing.

| Connection | |
|---|---|
| `open_sqlite(path, flags = .READWRITE \| .CREATE) -> Sqlite_Db, err` | `":memory:"` works. `close(*db)` |
| `exec(db, sql) -> err` | Runs any number of statements |
| `exec(db, sql, args..) -> err` | Runs one statement with bound arguments; refuses more than one |
| `last_insert_rowid`, `changes`, `total_changes`, `busy_timeout`, `interrupt`, `in_transaction` | |
| `backup(source, destination) -> err` | Online copy; saves `:memory:` to a file |
| `sqlite_version()`, `sqlite_version_number()` | |
| `use_sqlite_context_logger() -> err` | Sends SQLite's own log to the current `context.logger`. Opt-in, as it applies to the whole process |

| Statements | |
|---|---|
| `prepare(db, sql, persistent = false) -> Sqlite_Stmt, err` | `close(*stmt)`, safe twice |
| `prepare_next(db, sql, persistent = false) -> Sqlite_Stmt, tail, err` | For walking a script: `tail` is the SQL after the first statement |
| `bind(stmt, index_or_":name", value) -> err` | Integers of any width, enums, bool, float32/64, string, `[] u8`, `SQL_NULL`, `Sqlite_Value`, and distinct types of those. Any other type is a compile error |
| `bind_all(stmt, args..)`, `bind_struct(stmt, value)` | In order, or by parameter name |
| `bind_static`, `bind_zeroblob`, `clear_bindings`, `parameter_count`, `parameter_index` | |
| `step(stmt) -> has_row, err`, `reset(stmt)` | |
| `exec(stmt, args..) -> err` | Bind, run to the end, rewind |
| `for row: rows(*stmt)` | Rewinds before and after. A failure stops the loop and is left in `stmt.error` |
| `column(row, index_or_name, T)` | Integers, enums, bool, floats, string, `[] u8`, `Sqlite_Value` |
| `is_null(row, i)`, `column_or(row, i, fallback)`, `column_type`, `column_count`, `column_name`, `column_index` | |
| `row_as(row, T)` | The row as a struct, matching column names to member names |
| `sql_text`, `expanded_sql`, `is_readonly` | |

| Whole queries | Strings, blobs and arrays come from `context.allocator`, so free them or write `,, temp` at the call |
|---|---|
| `query_value(db, T, sql, args..) -> T, err` | First column of the first row. No rows gives `.DONE`. `free` a string, `array_free` a blob |
| `query_row(db, T, sql, args..) -> T, err` | First row as a struct. `free_row(*row)`, which is safe when it failed |
| `query_all(db, T, sql, args..) -> [] T, err` | Every row as structs. `free_rows(rows)`. A failure gives no rows |
| `copy_row(row) -> T` | A deep copy of a struct, to keep a row past the next `step` |

```jai,ignore
name := query_value(db, string, "select name from people limit 1",, temp);    // Gone at the next temporary storage reset.

people, err := query_all(db, Person, "select name, age from people");         // Yours.
defer free_rows(people);
```

| Transactions | |
|---|---|
| `begin(db, mode = .DEFERRED) -> Sqlite_Transaction, err` | Or `.IMMEDIATE`, `.EXCLUSIVE` |
| `commit(*tx) -> err` | |
| `rollback(*tx) -> err` | Does nothing if already ended, so `defer rollback(*tx);` straight after `begin` |
| `savepoint`, `release_savepoint`, `rollback_to_savepoint` | |

| Functions | |
|---|---|
| `create_function(db, name, proc, deterministic = false, user_data = null) -> err` | Any Jai procedure. Its signature sets the SQL arity and conversions |
| `set_error(call, message)` | For a procedure whose first parameter is `call: *Sqlite_Function_Call`, which also has `call.user_data` |
| `create_collation(db, name, compare) -> err` | `(a: string, b: string) -> int` |

```jai,ignore
create_function(db, "add_up", (a: int, b: int) -> int { return a + b; }, deterministic = true);
sum := query_value(db, int, "select add_up(2, 3)");
```

| Blobs in pieces | |
|---|---|
| `blob_open(db, table, column, rowid, writable = false) -> Sqlite_Blob, err` | `close(*stream)`, safe twice |
| `blob_size`, `blob_read(stream, out, offset)`, `blob_write(stream, data, offset)` | Size is fixed; make room with `bind_zeroblob` |

The raw C API is in `Sqlite_C`, without SQLite's prefix: `Sqlite_C.db_status(db.handle, ...)`, `Sqlite_C.CONSTRAINT_UNIQUE`. `db.handle`, `stmt.handle` and `blob.handle` pass straight to it. `SQLITE_STATIC` and `SQLITE_TRANSIENT` are procedures there, `Sqlite_C.TRANSIENT()`.

`#import "sqlite/c"` is the same module, if the import path has this binding. If you import the binding by its folder, use `Sqlite_C`, or `#import,dir "<folder>/c"`.

`for` over `rows` (and the ORM's `each` and `transaction`) needs a plain `#import`, or a local `using`, as a named import doesn't reach the iterator.

## Callbacks and context

A procedure given to `create_function` or `create_collation` runs in the context of whoever is running the query: its allocator, its logger and its `#add_context` fields, as if the query had called it directly. What it puts in temporary storage is released when it returns, so a function called a million times by one query doesn't pile up.

This works through `sqlite3_set_clientdata`: the binding keeps the caller's context on the connection while it's inside SQLite, holding the connection's mutex so that threads sharing a connection each see their own. A function can run queries on its own connection, and its caller's context comes back afterwards. If you step a statement through the raw API (`C.step`), the callback has no caller to find, and gets a fresh context with the default allocator and logger and temporary storage of its own.

## Lifetimes and traps

- A `string` or `[] u8` from `column` borrows from SQLite until the next `step`, `reset` or `close`. `copy_string` it to keep it. `row_as` borrows in the same way, and `copy_row` keeps a whole row. The `query_*` procedures copy to `context.allocator`.
- Strings and blobs you `bind` are copied; `bind_static` skips that.
- NULL reads as `0`, `false` or empty. Use `is_null`, `column_or`, or `Sqlite_Value` when that matters. Bind it with `SQL_NULL` or a null pointer.
- Empty strings and blobs bind as empty, not NULL.
- `bind(q, 1, 0.1)` is exact. A bare float literal through `..Any` (the arguments of `exec` and `query_*`) is a float32 and arrives as 0.100000001, so write `cast(float64) 0.1` or pass a `float64` variable.
- A zero or closed `Sqlite_Db`, `Sqlite_Stmt` or `Sqlite_Blob` gives `.MISUSE` from anything that can fail, and everything else reads as empty: 0, false, NULL or `""`. `close` is safe on one.
