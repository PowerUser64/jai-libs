# sqlite for Jai

Bindings for [SQLite](https://sqlite.org) 3.54.1: connections, prepared statements with typed bind and column, `for row: rows(*stmt)`, transactions, errors as values, blobs, NULL, Jai procedures as SQL functions, and rows as structs. FTS5 and the JSON functions are built in.

## Quick start

No build step on Linux and macOS: the archive for your platform is in `sqlite/lib/`. On Windows, build it once first; see [Platforms](#platforms).

```jai
#import "Basic";
#import "sqlite";

main :: () {
    db, err := open("people.db");
    if err.code { print("%\n", err.message); exit(1); }
    defer close(*db);

    exec(db, "create table if not exists people(name text, age int)");
    exec(db, "insert into people values (?, ?)", "Ada", 36);

    q := prepare(db, "select name, age from people where age > ?");
    defer finalize(*q);
    bind(q, 1, 30);
    for row: rows(*q) print("% is %\n", column(row, 0, string), column(row, 1, int));
}
```

```sh
jaic main.jai -import_dir path/to/sqlite -exe main && ./main
```

`-import_dir` names the folder that contains the `sqlite/` module, so this folder when you run it from a clone of this repo. You can instead copy the inner `sqlite/` module folder to `modules/` beside your program. Import it plainly, as above: `for row: rows(...)` needs that.

Run the examples and tests from here:

```sh
jaic examples/hello.jai -import_dir . -exe examples/hello.bin && ./examples/hello.bin
jaic examples/notes.jai -import_dir . -exe examples/notes.bin && ./examples/notes.bin
jacket test
```

## What you need

Jacket and a platform linker, the same things a Jai hello world needs: `cc` on Linux, Xcode Command Line Tools on macOS, Visual Studio build tools on Windows. You don't need a C compiler for SQLite, CMake, or a system SQLite package. The result links SQLite statically, so `ldd` shows only libc and libm.

## Platforms

| Platform | Archive | Status |
|---|---|---|
| `linux-x64` | committed, compiled against glibc 2.28 | Tests pass |
| `linux-arm64` | committed, compiled against glibc 2.28 | Tests pass under qemu |
| `macos-arm64`, `macos-x64` | committed, cross-built with `zig cc`, for macOS 11 | Module compile-checked and the archive links a C program; **not yet run on a Mac** |
| `windows-x64` | **not committed yet** | Module compile-checked; **archive not built or run yet** |

To get the Windows archive until it is committed, run this once from a Visual Studio developer prompt, with a Jacket release toolchain. It needs the network, `cl` and `lib`:

```sh
jaic tools/build_libs.jai -interp
```

Any other target stops with a clear compile error.

On glibc older than 2.34, pthreads are a separate library, so linking should need `-link_arg -lpthread`. This has not been tested.

## API

Procedures that can fail return a `Sqlite_Error` last, with `code` (`.OK` is zero, so `if err.code` works), `extended` (`C.CONSTRAINT_UNIQUE` and so on), `message` and `offset`. Messages are in temporary storage.

| Connection | |
|---|---|
| `open(path, flags = .READWRITE \| .CREATE) -> Db, err` | `":memory:"` works. `close(*db)` |
| `exec(db, sql) -> err` | Runs any number of statements |
| `exec(db, sql, args..) -> err` | Runs one statement with bound arguments; refuses more than one |
| `last_insert_rowid`, `changes`, `total_changes`, `busy_timeout`, `interrupt`, `in_transaction` | |
| `backup(source, destination) -> err` | Online copy; saves `:memory:` to a file |
| `sqlite_version()`, `sqlite_version_number()` | |

| Statements | |
|---|---|
| `prepare(db, sql, persistent = false) -> Stmt, err, tail` | `finalize(*stmt)` |
| `bind(stmt, index_or_":name", value) -> err` | Integers of any width, enums, bool, float32/64, string, `[] u8`, `SQL_NULL`, `Sqlite_Value` |
| `bind_all(stmt, args..)`, `bind_struct(stmt, value)` | In order, or by parameter name |
| `bind_static`, `bind_zeroblob`, `clear_bindings`, `parameter_count`, `parameter_index` | |
| `step(stmt) -> has_row, err`, `reset(stmt)` | |
| `exec(stmt, args..) -> err` | Bind, run to the end, rewind |
| `for row: rows(*stmt)` | Rewinds before and after. A failure stops the loop and is left in `stmt.error` |
| `column(row, index_or_name, T)` | Integers, enums, bool, floats, string, `[] u8`, `Sqlite_Value` |
| `is_null(row, i)`, `column_or(row, i, fallback)`, `column_type`, `column_count`, `column_name`, `column_index` | |
| `row_as(row, T)` | The row as a struct, matching column names to member names |
| `sql_text`, `expanded_sql`, `is_readonly` | |

| Whole queries | Strings, blobs and arrays land in temporary storage |
|---|---|
| `query_value(db, T, sql, args..) -> T, err` | First column of the first row. No rows gives `.DONE` |
| `query_row(db, T, sql, args..) -> T, err` | First row as a struct |
| `query_all(db, T, sql, args..) -> [] T, err` | Every row as structs |

| Transactions | |
|---|---|
| `begin(db, mode = .DEFERRED) -> Transaction, err` | Or `.IMMEDIATE`, `.EXCLUSIVE` |
| `commit(*tx) -> err` | |
| `rollback(*tx) -> err` | Does nothing if already ended, so `defer rollback(*tx);` straight after `begin` |
| `savepoint`, `release_savepoint`, `rollback_to_savepoint` | |

| Functions | |
|---|---|
| `create_function(db, name, proc, deterministic = false, user_data = null) -> err` | Any Jai procedure. Its signature sets the SQL arity and conversions |
| `set_error(call, message)` | For a procedure whose first parameter is `call: *Function_Call`, which also has `call.user_data` |
| `create_collation(db, name, compare) -> err` | `(a: string, b: string) -> int` |

```jai
create_function(db, "add", (a: int, b: int) -> int { return a + b; }, deterministic = true);
sum := query_value(db, int, "select add(2, 3)");
```

| Blobs in pieces | |
|---|---|
| `blob_open(db, table, column, rowid, writable = false) -> Blob_Stream, err` | `blob_close(*stream)` |
| `blob_size`, `blob_read(stream, out, offset)`, `blob_write(stream, data, offset)` | Size is fixed; make room with `bind_zeroblob` |

The whole C API is available as `C`, without its prefix: `C.db_status(...)`, `C.CONSTRAINT_UNIQUE`.

### Lifetimes and traps

- A `string` or `[] u8` from `column` borrows from SQLite until the next `step`, `reset` or `finalize`. `copy_string` it to keep it. `row_as` borrows in the same way. The `query_*` procedures copy to temporary storage.
- Strings and blobs you `bind` are copied; `bind_static` skips that.
- NULL reads as `0`, `false` or empty. Use `is_null`, `column_or`, or `Sqlite_Value` when that matters. Bind it with `SQL_NULL` or a null pointer.
- Empty strings and blobs bind as empty, not NULL.
- `bind(q, 1, 0.1)` is exact. A bare float literal through `..Any` (the arguments of `exec` and `query_*`) is a float32 and arrives as 0.100000001, so write `cast(float64) 0.1` or pass a `float64` variable.
- Functions and collations run with a fresh context: the default allocator and logger, plus temporary storage that lasts for the call.

## How SQLite is built

The pinned amalgamation, with these options:

| Option | Why |
|---|---|
| `SQLITE_THREADSAFE=1` | SQLite's default. A connection may be shared between threads |
| `SQLITE_OMIT_LOAD_EXTENSION` | No `dlopen`. `C.load_extension` is not there |
| `SQLITE_ENABLE_FTS5` | Full-text search |
| `SQLITE_ENABLE_MATH_FUNCTIONS` | `sqrt`, `pow` and friends in SQL |
| `SQLITE_DQS=0` | **Differs from a stock SQLite**: `"x"` is always an identifier, never a mistyped string. SQLite's own recommendation |
| `SQLITE_DEFAULT_WAL_SYNCHRONOUS=1` | The recommended setting for WAL mode; the rollback-journal default is unchanged |
| `SQLITE_ENABLE_API_ARMOR` | Using a closed connection gives `.MISUSE` rather than a crash |
| `HAVE_USLEEP`, `HAVE_LOCALTIME_R`, `HAVE_GMTIME_R`, `HAVE_FDATASYNC` (Linux) | Unix only. Finer busy waits, thread-safe time |

JSON functions are part of SQLite itself since 3.38.

## Maintainers

Only needed when upgrading SQLite. These scripts need the Jacket release toolchain and a C compiler, and the generator also needs `llvm-nm`.

```sh
jaic tools/build_libs.jai -interp     # fetch the pinned zip, build sqlite/lib/<host>/, refresh vendor/include
jaic tools/generate.jai -interp       # regenerate sqlite/c.jai from the header
```

`build_libs` does nothing if the archive exists; add `-- force` to rebuild. No upstream build system is involved: it runs the C compiler on the amalgamation directly. On Windows, run them from a Visual Studio developer prompt.

The committed Linux and macOS archives were cross-built with `zig cc`, which pins the glibc floor; CI and the plain command above don't need zig:

```sh
jaic tools/build_libs.jai -interp -- force zig=linux-x64     # or linux-arm64, macos-arm64, macos-x64
```

To upgrade, change `VERSION`, `URL`, `SHA256` and `FOLDER` in `tools/build_libs.jai`, rebuild every platform, regenerate, and update the version in the tests.

SQLite itself is [in the public domain](https://sqlite.org/copyright.html).
