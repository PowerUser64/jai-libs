# sqlite

Jai bindings for [SQLite](https://sqlite.org) 3.54.1, the database in a file, in two layers that you can mix on one connection:

| Layer | What it gives you |
|---|---|
| **The ORM,** `sqlite/orm` | A struct is the table, and a Jai expression is the filter. Both are checked while compiling. No SQL runs that you can't see |
| **The binding,** `sqlite` | Connections, prepared statements, `for` over rows, rows as structs, transactions, blobs, and Jai procedures as SQL functions |
| **Vector search,** `sqlite/vector` | The nearest of many vectors, such as embeddings, by [vec1](https://sqlite.org/vec1.html), SQLite's own extension. It's young: see [Vector search](#vector-search) |

Full-text search (FTS5) and SQLite's JSON functions are built in.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | Public domain, with two procedures under the Boost license: [details](#license) |
| **At run time** | Linux: the C library, glibc 2.28 or newer. macOS and Windows: parts of the system |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

**Packages up to 3.54.1-1 have an ORM that can lose or change data.** Don't use it for data you can't lose: see [Breaking changes](#breaking-changes).

With the ORM:

```jai
#import "Basic";
#import "sqlite";
#import "sqlite/orm";

User :: struct @table(users) {
    id:    s64;    @primary_key
    email: string; @unique
    age:   int = 18;
    nick:  Orm_Nullable(string);
}

main :: () {
    db, err := open_database(":memory:");
    if err.kind { print("%\n", err.message); exit(1); }
    defer close(*db);

    create_table(db, User);
    insert_id(db, User.{email = "ada@example.com", age = 36});
    insert_id(db, User.{email = "bob@example.com"});

    min := 30;
    adults, select_err := select(db, User, #code it.age > min && it.nick == null, order_by = #code it.email);
    defer free_rows(adults);
    for adults print("% is %\n", it.email, it.age);
}
```

[Install it](#install), save this as `main.jai`, and run:

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

A mistake stops the build on your line:

```text
main.jai:22:50: error[metaprogram-report]: User has no column `agee`. Did you mean `age`?
main.jai:22:59: error[metaprogram-report]: `name` is a string, which cannot be compared with `age` (s64)
```

With the binding alone:

```jai
#import "Basic";
#import "sqlite";

main :: () {
    db, err := open_sqlite("people.db");
    if err.kind { print("%\n", err.message); exit(1); }
    defer close(*db);

    exec(db, "create table if not exists people(name text, age int)");
    exec(db, "insert into people values (?, ?)", "Ada", 36);

    q := prepare(db, "select name, age from people where age > ?");
    defer close(*q);
    bind(q, 1, 30);
    for row: rows(*q) print("% is %\n", column(row, 0, string), column(row, 1, int));
}
```

## Install

You need [Jacket](https://github.com/matteopolak/jacket), an independent compiler for Jai, whose command is `jaic`, and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. Then choose one:

| From | Steps |
|---|---|
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | `jaic path/to/jai-libs/build.jai -interp -- libs sqlite` downloads the compiled library. Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=sqlite&expanded=true) | Unpack the one for your platform. Compile with `-import_dir` and the folder that holds `sqlite/`, or put `sqlite/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name sqlite --module bindings/sqlite --min-release-age 0`, then `jaic modules/sqlite/build.jai -interp -- libs sqlite`. Then `jacket run`, or compile with `-import_dir modules/sqlite/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

Import `sqlite` and `sqlite/orm` plainly, as above, or with a local `using`: `for` over their results needs that.

## The ORM

| You want to | Use | More |
|---|---|---|
| Make a struct a table | `@table`, `@primary_key`, `@unique`, `@index`, `@default`, `Orm_Nullable(T)`, `Orm_Id(T)` | [Models](ORM.md#models) |
| Open a database, create its tables | `open_database(path, wal = true)`, `create_tables(db, SCHEMA)` | [Connections](ORM.md#connections) |
| Write | `insert`, `insert_id`, `insert_many`, `update`, `update_where`, `upsert`, `delete`, `delete_where` | [Reading and writing](ORM.md#reading-and-writing) |
| Read | `find`, `find_where`, `select`, `each`, `count`, `exists`, `select_value` | [Reading and writing](ORM.md#reading-and-writing) |
| Filter and order | `#code it.age > min && it.nick == null` | [Filters](ORM.md#filters) |
| Filter by what a user filled in | `select_dynamic` | [Filters built while running](ORM.md#filters-built-while-running) |
| Load the rows that belong to others | `load_many`, `load_one`, `load_through` | [Relationships](ORM.md#relationships) |
| Write SQL, and get structs | `fetch`, `query`, and `fetch_checked`, which is checked while compiling | [Raw SQL](ORM.md#raw-sql-with-the-models-mapping) |
| Store structs as JSON | `@json`, `Orm_Json` | [JSON.md](JSON.md) |
| Do several things or none | `for transaction(db, *err) { ... }` | [TRANSACTIONS.md](TRANSACTIONS.md) |
| Search vectors | `@vector`, `nearest_models` | [VECTORS.md](VECTORS.md#vector-members) |

### Transactions

**A failed statement doesn't end a transaction.** Look at each error and `break`, or what came before it still commits. The build stops if nothing looks at the error of an ORM write in a `for transaction`. That check is a help and not a promise: [it can't see everything](TRANSACTIONS.md#what-the-check-cant-see), such as raw SQL or a helper of yours that drops an error. With the official compiler it doesn't run at all.

**It takes the write lock at the start,** so give `mode = .DEFERRED` to one that only reads.

### Migrations

[MIGRATIONS.md](MIGRATIONS.md) says how to change the tables of a database that's in use: numbered SQL files that `migrate` runs once each, and `plan_schema`, which says what a database lacks.

- **Back up the database first,** if you need its data: `backup(source, destination)` works while it's in use. No database outside this project has been through this yet.
- **A migration can delete rows of other tables.** `migrate` refuses to drop a table that rows of another one refer to, and that's the only guard. `INSERT OR REPLACE`, `REPLACE INTO` and `UPDATE OR REPLACE` delete the row that they replace. With `on_delete(cascade)`, the rows that refer to it go too, and with `set_null`, their references are emptied. A `DELETE` does the same, and what a migration's own code does isn't looked at.
- **`apply_plan` only adds** tables, columns and indexes. Anything else is for a migration that you write, and [making a table again](MIGRATIONS.md#making-a-table-again) has the steps.
- **A plan compares what SQLite stores,** not what you mean by it. Seconds that become milliseconds are no change to it.

## The binding

[BINDING.md](BINDING.md) has every call, and what to know about lifetimes.

| For | Calls |
|---|---|
| Connections | `open_sqlite`, `close`, `exec`, `last_insert_rowid`, `changes`, `busy_timeout`, `backup` |
| Statements | `prepare`, `bind`, `step`, `for row: rows(*stmt)`, `column`, `row_as` |
| Whole queries | `query_value`, `query_row`, `query_all` |
| Transactions | `begin`, `commit`, `rollback`, `savepoint` |
| Functions | `create_function`, `create_collation` |
| Blobs in pieces | `blob_open`, `blob_read`, `blob_write` |

## Vector search

[VECTORS.md](VECTORS.md) has the calls, what to expect at which size, and the limits. **vec1 is at version 0.8:**

- Its file format and SQL may still change. Keep vectors that you can make again, and expect to do so after an upgrade.
- Only open database files with vec1 tables that you trust.
- An index that you train is approximate, and how much it misses depends on your data: from 2% to 69% of the ten nearest were missed in what was tried. Measure it with `vector_recall`.

A program that doesn't enable it links none of it.

### Vector members

A member of a model with `@vector` is kept in a table of its own, and `nearest_models` searches it. [VECTORS.md](VECTORS.md#vector-members) says what each call does with it, and how to make such a table again [when its `@vector_filter` columns change](VECTORS.md#filters-during-the-search).

## Good to know

- **Errors** are a `Sqlite_Error`, returned last, with a `kind` to branch on and a message with the table, column and SQL where they apply. `error_text(err)` gives one line. Nothing in it needs freeing. No row found isn't an error.
- **Memory:** what you ask for comes from `context.allocator`, so `,, temp` works, and `free_rows`, `free_row` and the like free it. What's read in place, by `each`, `column` and `row_as`, is good until the next row. SQLite's own memory is its own. [The whole list](ORM.md#who-owns-what).
- **Threads:** an `Orm_Database` belongs to one thread at a time. For several connections to one file on a local disk, give `wal = true`. With it, a power cut can undo the last transactions that were committed, but doesn't damage the file. `exec(db, "PRAGMA synchronous = FULL")` on each connection prevents that.
- **Reads in the ORM are strict:** NULL or a number that doesn't fit the member is an error, and never a silent zero. In the binding, NULL reads as 0, false or empty: use `is_null` or `column_or` where that matters.
- **Foreign keys** are enforced with `open_database`, and not with `open_sqlite`, as in SQLite itself.
- **Tables are `STRICT`** unless the model says `@not_strict`. SQLite older than 3.37 can't open a file with such a table.
- **Double quotes** are only for names in SQL here, never for texts, unlike in most builds of SQLite: write `'text'`.
- **A bare float such as `0.1` among the arguments of `exec` and `query_*`** is a float32, and arrives as 0.100000001. Write `cast(float64) 0.1`.

## Limits

| What | State |
|---|---|
| Joins, subqueries and `GROUP BY` in filters, full-text search | Through SQL, with `fetch` or `sql("...")`. `fetch_checked` checks it while compiling, against [the migrations' tables](ORM.md#tables-without-a-model-and-functions-of-your-own) too |
| `Calendar_Time`, and dates as text | Not in the ORM. Use `Apollo_Time` or seconds |
| `u64` of 2^63 or more | SQLite has no such integers. `@u64_bits` stores the bits |
| SQL checked while compiling | Not on Windows or in cross builds, where a warning says so. Not shown to have run on macOS |
| Loading SQLite extensions | Not in this build |
| Linux with a glibc older than 2.34 | Needs `-link_arg -lpthread`, probably. Untested |
| The official compiler: a named constant below zero in a filter, `find`, `delete_by_id` or `sql_condition` | Stops the build. Write the number, or use a variable |
| The official compiler: columns whose names aren't ASCII | Name them in the SQL, as in `select 名前 as name` |

The ORM has [more limits](ORM.md#limits), and so has [vector search](VECTORS.md#limits).

## Breaking changes

[CHANGELOG.md](CHANGELOG.md) lists what changed after 3.54.1-1. **Read it if you have used the ORM of 3.54.1-1 or earlier:** it could delete or change the wrong rows, store values that can't be read, and lose data when a plan made a table again. For most of these, it says how to find the rows.

## Examples

Run them from this folder, such as `jaic examples/orm.jai -import_dir .. -exe .build/orm && .build/orm`.

| Example | What it shows |
|---|---|
| [orm](examples/orm.jai) | A tour of the ORM, in memory |
| [orm_tracker](examples/orm_tracker/main.jai) | A small application, with migrations |
| [hello](examples/hello.jai), [notes](examples/notes.jai) | The binding alone |
| [vectors](examples/vectors.jai) | Vector search |

## The raw C API

All of it is in `Sqlite_C`, without SQLite's prefix, such as `Sqlite_C.db_status(db.handle, ...)`. `#import "sqlite/c"` is the same module. `db.handle`, `stmt.handle` and `blob.handle` pass straight to it.

## Using it at compile time

On Linux x64, `#run` can use the binding, and the program still links SQLite statically:

```jai,ignore
ANSWER :: #run -> int {
    db := open_sqlite(":memory:");
    defer close(*db);
    return query_value(db, int, "select 6 * 7");
};
```

It needs `lib/linux-x64/libsqlite3.so`, which comes with the compiled library. Without it, such a call gives an error: a library of the system's is never loaded instead. On Linux ARM64, `jaic tools/make_shared.jai -interp` makes one, in a clone. `create_function` and `create_collation` don't work in `#run`.

## Testing

Each package is tested on all five platforms, and isn't published if a test fails on one. [MAINTAINING.md](MAINTAINING.md) says how SQLite and vec1 are built, with which options.

## License

[SQLite](vendor/licenses/sqlite-public-domain.txt) and vec1 are in the public domain. Two procedures in the ORM's JSON code are ported from [Drachennest](https://github.com/abolz/Drachennest) and [fast_float](https://github.com/fastfloat/fast_float), under the Boost Software License 1.0 ([one text](vendor/licenses/drachennest-BSL-1.0.txt), [the other](vendor/licenses/fast_float-BSL-1.0.txt)), which asks nothing of a compiled program. The binding's own code is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE).
