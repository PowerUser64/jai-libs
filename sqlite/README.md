# sqlite for Jai

Bindings for [SQLite](https://sqlite.org) 3.54.1, in two layers. The **ORM** makes a struct the schema and a Jai expression the filter, checks both while compiling, and never runs SQL you can't see. The **binding** underneath has connections, prepared statements with typed bind and column, `for row: rows(*stmt)`, transactions, errors as values, blobs, Jai procedures as SQL functions and rows as structs. FTS5 and the JSON functions are built in. Use either, or both at once on one connection: raw SQL is always there.

## Quick start

No build step on Linux and macOS: the archive for your platform is in `sqlite/lib/`. On Windows, build it once first; see [Platforms](#platforms).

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

```sh
jaic main.jai -import_dir path/to/sqlite -exe main && ./main
```

`-import_dir` names the folder that contains the `sqlite/` module, so this folder when you run it from a clone of this repo. You can instead copy the inner `sqlite/` module folder to `modules/` beside your program. Import both plainly, as above: `for` over results needs that. If you mistype something, the build stops on your line:

```text
main.jai:22:50: error[metaprogram-report]: User has no column `agee`. Did you mean `age`?
main.jai:22:59: error[metaprogram-report]: `name` is a string, which cannot be compared with `age` (s64)
```

Without the ORM, the binding alone:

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

Run the examples and tests from here:

```sh
jaic examples/orm.jai -import_dir . -exe examples/orm.bin && ./examples/orm.bin                    # a tour, in memory
jaic examples/orm_tracker/main.jai -import_dir . -exe examples/orm_tracker/tracker.bin && ./examples/orm_tracker/tracker.bin   # a small application
jaic examples/hello.jai -import_dir . -exe examples/hello.bin && ./examples/hello.bin
jaic examples/notes.jai -import_dir . -exe examples/notes.bin && ./examples/notes.bin
jacket test
```

## Getting it into a project

1. Copy `sqlite/` (the inner folder, holding `module.jai`) into `modules/` beside your program. It needs nothing else.
2. Or point at it: `jaic main.jai -import_dir path/to/this/folder`.
3. Or with Jacket: `jacket dep add <this repository> --name sqlite --module sqlite/sqlite`, then `jacket run`.

## The ORM

`#import "sqlite/orm"` is a separate module, so a program that imports only `sqlite` compiles and links exactly as if it didn't exist.

Three promises hold everywhere:

- **No hidden queries.** Every statement comes from a call you can see. Reading a member never runs SQL, and an `Orm_Id(T)` holds a number. `count_statements(db, #code {...})` proves it in a test.
- **Raw SQL is always available.** `Orm_Database` is a `Sqlite_Db`, so `exec`, `prepare` and `query_all` work on it, and every SQL string the ORM runs can be seen with `to_sql`, `filter_sql` and `create_table_sql`.
- **Errors are values.** Everything that can fail returns a `Sqlite_Error` last, with a message naming the table, column and SQL where they apply, as in `users.nick: the value is NULL, but the member is not Orm_Nullable`. No row found is not an error: `find` returns `found`.

### Connections

| | |
|---|---|
| `open_database(path, cache_capacity = 128, foreign_keys = true, wal = false, busy_milliseconds = 5000) -> Orm_Database, err` | A `Sqlite_Db` plus a statement cache, with foreign keys on. `close(*db)`, safe twice |
| `configure(db, foreign_keys = true, wal = false, busy_milliseconds = 5000)` | The same settings for a plain `Sqlite_Db`. `open_sqlite` leaves SQLite's defaults, where foreign keys aren't enforced |
| `clear_statement_cache(db)` | `db.cache.prepares` and `db.cache.hits` show what it's doing |

Every ORM call takes a `Sqlite_Db` or a `Orm_Database`. The cache keeps statements per connection by SQL text, evicts the least recently used, and gives a nested loop on the same SQL its own statement. SQLite recompiles a cached statement when the schema changes. A `Orm_Database` belongs to one thread at a time.

### Models

Any struct can be a model. A member is `NOT NULL` unless it is a `Orm_Nullable(T)`, and tables are `STRICT` unless you say otherwise, so `cannot store BLOB value in TEXT column` catches real bugs.

```jai
Status :: enum u8 { ACTIVE; BANNED = 5; }
Stamps :: struct { created: s64; @db_default(unixepoch()) }
Address :: struct { city: string; zip: Orm_Nullable(string); }

Org :: struct @table(orgs) {
    id:   s64;    @primary_key
    name: string; @unique
}

User :: struct @table(users) {
    using stamps: Stamps;
    id:     s64;              @primary_key
    email:  string;           @unique @column(email_address)
    age:    int = 18;         @index @default(18)
    nick:   Orm_Nullable(string);
    state:  Status;           @as_text
    org:    Orm_Id(Org);          @on_delete(cascade)
    boss:   Orm_Nullable(Orm_Id(User));
    home:   Address;          @flatten
    avatar: [] u8;
    cache:  string;           @ignore
}

SCHEMA :: Type.[Org, User];
#run check_model(User);        // Optional: every ORM call checks anyway.
err := create_tables(db, SCHEMA);    // Parents first, in one transaction.
SQL :: #run create_table_sql(User);  // The text, for logs and migration files.
```

| Note | On | Meaning |
|---|---|---|
| `@table(name)` | struct | Table name. Default: the struct's name, as written |
| `@primary_key` | member | One-column key. An integer key is SQLite's rowid, and 0 means "assign one" |
| `@primary_key(a,b)` | struct | Composite key |
| `@unique`, `@unique(group)` | member | The same group on several members makes one composite constraint |
| `@unique(a,b)` | struct | Composite unique constraint |
| `@index`, `@index(name)` | member | The same name on several members makes one composite index |
| `@index(a,b)` | struct | Composite index |
| `@default(sql)` | member | A literal default. It must agree with the Jai initializer, or the build stops |
| `@db_default(expr)` | member | An SQL expression. The database owns this column: `insert` and `update` leave it out, and `insert` reads it back |
| `@references(table.column)` | member | A foreign key on a plain integer. Prefer `Orm_Id(T)`, which is checked |
| `@on_delete(x)`, `@on_update(x)` | member | `cascade`, `restrict`, `set_null`, `set_default`, `no_action` |
| `@column(name)` | member | Column name differs from the member's |
| `@ignore` | member | Not stored |
| `@flatten` | struct member | Its members become `member_field` columns. `using` flattens without the prefix |
| `@as_text` | enum member | Store the name rather than the number. Renaming a value is then a data migration |
| `@as_blob` | `[N] int or float` member | A little-endian blob with a length check |
| `@json` | member | JSON text with a `json_valid` check. Filters can reach inside it |
| `@u64_bits` | `u64` member | Accept storing the bit pattern. Without it, a `u64` is a compile error, since SQL would see 2^64-1 as -1 |
| `@renamed_from(old)` | member | Tells the planner this is a rename. Renames are never guessed |
| `@not_strict`, `@without_rowid` | struct | Table options |
| `@x_anything` | either | Yours: the ORM ignores notes starting with `x_`, and rejects other names it doesn't know, so `@primay_key` fails |

Member types:

| Jai | Stored | Notes |
|---|---|---|
| Integers, `bool` | INTEGER | A value too big for the member is an error when read |
| `float64`, `float32` | REAL | NaN is NULL to SQLite, so it fails `NOT NULL`. Infinity works |
| `string`, `[] u8` | TEXT, BLOB | Embedded NUL round-trips. Empty isn't NULL |
| `[N] u8` | BLOB | Length checked by a `CHECK` and on read |
| `enum`, `enum_flags` | INTEGER, or TEXT with `@as_text` | A number or name that isn't in a plain enum is an error when read |
| `Orm_Nullable(T)` | as `T`, nullable | The zero value is NULL. `some(x)`, `.has_value`, `.value`, `or_else(x, fallback)` |
| `Orm_Id(T)` | INTEGER, a foreign key | `id_of(row)`, or `.{42}`. Self and mutual references are fine |
| `#type,distinct` | as its base | `Unix_Seconds :: #type,distinct s64` works with SQL's date functions |
| `Apollo_Time` | INTEGER, unix milliseconds | |
| A struct with `SQL_TYPE`, `sql_encode` and `sql_decode` | as it says | Your own codec. Anything it allocates is yours to free |

Anything else, such as pointers, `Any` or `[..] T`, is a compile error naming the member, unless it has `@json` or `@ignore`.

### Reading and writing

```jai
stored, err := insert(db, User.{email = "ada@x", org = acme});   // The stored row, through RETURNING. Free it.
id, err2 := insert_id(db, Org.{name = "Acme"});                  // Just the key, allocating nothing.
err3 := insert_many(db, rows);                                   // One statement, one transaction, all or nothing.

user, found, err4 := find(db, User, 42);                         // By key. Not found: found = false, err OK.
org, ok, err5 := find(db, user.org);                             // An Orm_Id knows its table.
first, ok2, err6 := find_where(db, User, #code it.email == e, order_by = #code it.age);

err7 := update(db, user);                                        // Every non-key column, by key.
err8 := delete(db, user);                                        // By key.
err9 := delete_by_id(db, User, 42);

rows, err10 := select(db, User, #code it.age > min, order_by = #code it.age, limit = 10, offset = 20);
n, err11 := count(db, User, #code it.state == .ACTIVE);
any, err12 := exists(db, User, #code it.age > 100);
total, err13 := select_value(db, Orm_Nullable(int), User, #code sum(it.age));      // A sum over no rows is NULL.

for u: each(db, User, #code it.age > min, error = *err) print("%\n", u.email); // One at a time. `error` is required.

n, err = update_where(db, User, #code it.age += bump, #code it.id == id);
n, err = update_where(db, User, #code { it.age = 1; it.nick = null; }, #code it.state == .BANNED);
n, err = delete_where(db, User, #code it.age < 18);
n, err = update_all(db, User, #code it.age = 0);                               // These say "every row".
n, err = delete_all(db, User);

stored, err = upsert(db, user, #code it.email);                                // ON CONFLICT(email) DO UPDATE, RETURNING.
stored, err = upsert(db, tally, #code it.word, set = #code it.n += 1);
```

`update_where` and `delete_where` have no default filter, and refuse `#code true`, so a forgotten filter can't touch every row.

### Filters

`it` is the row. Anything else comes from your scope, is evaluated once, and is bound as a parameter: it can't change the SQL. Numbers and strings written in the filter go in as SQL text, with quotes doubled.

| You write | SQL |
|---|---|
| `it.age > 3`, `it.age > min` | `("age" > 3)`, `("age" > ?)` |
| `it.nick == null`, `it.nick != null` | `("nick" IS NULL)`, `("nick" IS NOT NULL)` |
| `is_same(it.nick, maybe_nick)` | `("nick" IS ?)`, where an empty Orm_Nullable finds the NULLs |
| `&&`, `\|\|`, `!` | `AND`, `OR`, `NOT` |
| `==`, `!=`, `<`, `<=`, `>`, `>=` | `=`, `<>`, `<`, `<=`, `>`, `>=` |
| `+`, `-`, `*`, `/`, `%`, `&`, `\|`, `<<`, `>>`, unary `-`, `~` | The same |
| `it.state == .BANNED`, `it.state == wanted` | `("state" = 5)`, or `'BANNED'` with `@as_text` |
| `(it.flags & .READ) != 0` | `(("flags" & 1) <> 0)` |
| `it.org == user.org`, `it.org == 7` | An `Orm_Id` compares with the same `Orm_Id`, or an integer |
| `it.created`, `it.stamps.created` | A member through `using` |
| `it.home.city` | `"home_city"`, through `@flatten` |
| `it.prefs.font_size > 10` | `("prefs" ->> '$.font_size' > 10)`, through `@json` |
| `like(a, b)`, `glob(a, b)` | `LIKE`, `GLOB` |
| `in(it.age, ages)`, `not_in(...)` | One bound JSON array, so any length works, and an empty one is false |
| `between(x, a, b)` | `BETWEEN` |
| `lower`, `upper`, `length`, `abs`, `coalesce(a, b)` | SQL's own |
| `count()`, `sum`, `avg`, `min`, `max` | For `select_value` |
| `sql("%(it.age) * 2 > %min")` | An escape hatch: raw SQL, with `%(it.col)` a column, `%name` or `%(expr)` a bound value, and `%%` a percent sign |

`order_by` takes `#code it.age`, `#code desc(it.age)`, or `#code .[it.state, desc(it.id)]`.

The compiler can't see inside `#code`, so the ORM checks it, and reports on your line: unknown columns, with a suggestion; `it.age > "x"`; `.MISSING`; a call with no SQL form; a filter that never mentions `it`; a filter that isn't true or false; `it.age == null` on a member that can't be; and each parameter's type against its column, including an `Orm_Id(Post)` against an `Orm_Id(Org)`.

Things to know:

- **`it` in a filter always means the row.** Inside `for`, copy the loop's `it` to a local first, or name the loop variable.
- **A float32 parameter is a compile error,** since `f := 0.1` would compare as 0.100000001 and match nothing. Write `f: float64 = 0.1` or `cast(float64) f`. A literal in the filter is exact.
- **A `Orm_Nullable` parameter with `==` is a compile error,** since `= NULL` matches nothing, so an empty one would never find a row. Use `is_same`, or compare `.value`.
- **The names in the table above are SQL in a filter,** even with no column in them. To call your own `lower`, put the result in a local.
- **`,,` right after a `#code` goes inside the `#code`,** which loses the filter. Parentheses fix it: `select(db, User, (#code it.age > 3),, temp)`. The ORM stops the build with that advice if you forget.
- A combination of bare enum names has no type to go by: write `Perm.READ | .WRITE` for `(it.perm & (Perm.READ | .WRITE))`.

### Who owns what

| API | Rows | Strings, blobs | Lifetime |
|---|---|---|---|
| `select`, `find`, `find_where`, `insert`, `upsert`, `select_value`, `fetch`, `fetch_one`, `fetch_value`, `query`, `select_dynamic`, `load_many`, `load_one`, `migration_status`, `plan_schema`, and the binding's `query_all`, `query_row`, `query_value`, `copy_row` | `context.allocator` | `context.allocator` | Until you free them |
| `each` | One, on the stack | **Borrowed** from SQLite | Until the next iteration |
| `read_model`, and the binding's `column`, `row_as` | Yours | **Borrowed** from SQLite | Until the next `step` |
| `Sqlite_Error.message`, `error_text`, `expanded_sql`, `to_sql`, `filter_sql`, `plan_as_sql` | | Temporary | Until temporary storage resets |

That's one rule across both layers: data you asked for comes from `context.allocator`, text for display is temporary, and what's read in place is borrowed.

Free with `free_rows(rows)` or `free_row(*row)`, which belong to the binding and work on rows from either layer, under the allocator the rows were made with. A string or blob from `query_value` or `select_value` is `free` or `array_free`. `free_row` is safe twice, and on a row that wasn't found. `free_loaded(*loaded)` and `free_plan(*plan)` remember their allocator. Members marked `@ignore` are neither copied nor freed. Or don't free at all:

```jai
rows, err := select(db, User, (#code it.age > 3),, temp);    // Parentheses, because of the `,,`.

pool: Flat_Pool;
defer fini(*pool);
rows, err = select(db, User, order_by = (#code it.id),, allocator = Allocator.{flat_pool_allocator_proc, *pool});

keep := copy_row(it);    // In an `each` loop: a deep copy that outlives it. Free it with free_row(*keep).
```

SQLite's own memory is not `context.allocator`, and never is.

### Reads are strict

NULL into a member that isn't `Orm_Nullable`, a value of the wrong storage class, an integer too big for its member, a fixed blob of the wrong length and an enum value that doesn't exist are each a `.MISMATCH` error naming the column. They are never a silent zero. The binding's `row_as` and `query_*` keep their more forgiving rules, for code that uses them.

### Raw SQL with the model's mapping

```jai
Row :: struct { author: string; posts: int; }
rows, err := fetch(db, Row, "select u.email as author, count(*) as posts from posts p join users u on u.id = p.author group by 1");
rows2, err2 := fetch(db, User, "select * from users where age > ?", min);
row, found, err3 := fetch_one(db, User, "select * from users where id = ?", 7);
n, err4 := fetch_value(db, int, "select count(*) from users");
```

Orm_Columns map by name, once per statement, in any order, following `@column`. A result column with no member, or a member with no result column, is an error, and `allow_extra = true` ignores extra columns. So is the wrong number of arguments, which SQLite would otherwise read as NULL. Arguments can be `Orm_Nullable`, `Orm_Id`, and distinct types.

With holes, where each value is written in the SQL and still bound:

```jai
rows, err := query(db, User, "select * from users where age > %min and name like %who");
rows, err = query(db, User, "select * from users where age > %(min + 1) and age %% 2 = 0");
```

`%%` is a percent sign, so SQL's modulo is `%%` here, and inside `'...'` a `%` is just text. This uses Jacket's `@Interpolates`, so it won't work with another Jai compiler.

### SQL checked while compiling

A mistake in raw SQL can stop the build, on your line, with real SQLite's own message:

```jai
SCHEMA :: Type.[Org, User, Post];
checked :: #bake_arguments fetch_checked(schema = SCHEMA);

rows, err := checked(db, Row, "select email, age as n from users where age > ?", 1);
// A mistake stops the build at the `checked(...)` call, with messages like these:
//   error[metaprogram-report]: no such column: emial
//   error[metaprogram-report]: near "selec": syntax error
//   error[metaprogram-report]: the result column 'n' has no member in Row
//   error[metaprogram-report]: this SQL takes 1 parameter, and the call passes 0

#run check_sql(SCHEMA, "delete from users where id = ?");
#run check_migrations(SCHEMA, MIGRATIONS);    // Replays them, and compares the result with the models.
rows, err = query(db, Row, "select email, age as n from users where age > %min", schema = SCHEMA);
```

It checks syntax, tables and columns against the DDL of your models, result columns against the struct both ways, the declared type of a column read straight from a table, and argument counts. It doesn't check expression types or whether a result can be NULL: those are caught when reading.

The `#run` loads a shared build of the same SQLite with `dlopen`, so your program gains no dependency: `readelf -d` on a program using it shows only libc and libm. The first checked call builds that library from the archive with `cc`, which linking needs anyway, into `sqlite/.build/`, gitignored, and that takes a moment once. If it can't be built, or on a cross build, or on Windows for now, the build carries on with a warning: `sqlite/orm: SQL is not being checked while compiling, since ...`. The normal path never needs it. `#import "sqlite/orm"(BUILD_CHECK_LIBRARY = false)` turns off the building, and `CHECK_LIBRARY = "path"` uses your own.

### Transactions

```jai
err: Sqlite_Error;
for transaction(db, *err) {
    order, e := insert(db, Order.{total = 5});
    if e.kind { err = e; break; }       // `break` rolls back, keeping your reason in `err`.
    defer free_row(*order);
    insert_id(db, Line.{order = id_of(order)});
    if nothing_to_do return;            // `return` rolls back too.
}                                       // The end commits. `continue` ends the body, so it commits too.
if err.kind print("not saved: %\n", err.message);
```

`transaction(db, *err, mode = .IMMEDIATE)` takes the write lock at once. Inside another transaction it becomes a savepoint, so an inner `break` undoes only the inner body. A failed commit lands in `err`, and is rolled back.

### Relationships

There is no `user.posts`. Relations load when you ask, each in one statement however many rows you pass, by binding the ids as one JSON array.

```jai
users, err := select(db, User, #code it.age > 30);
posts, err2 := load_many(db, users, Post);           // Finds the Orm_Id(User) member. If there are several: #code it.author
defer free_loaded(*posts);
for u, i: users  for posts.groups[i]  print("% wrote %\n", u.email, it.title);

authors, err3 := load_one(db, all_posts, User);      // of[i] is the parent of all_posts[i], or null.
defer free_loaded(*authors);
```

`groups` lines up with the parents, and a parent with no children has an empty slice. `load_many` also takes `where` and `order_by`, which apply within each parent. A many-to-many is an ordinary join model and two `load_many` calls.

A loop that calls `find` per row is plain to see, and allowed. On SQLite it costs about 3x rather than orders of magnitude, since a query is a function call and not a round trip. `count_statements` shows the difference.

### Filters built while running

For search forms, where which conditions apply isn't known until then. Everything else should use `#code`, which checks more and costs nothing when running.

```jai
Users: Orm_Columns(User);
q := Users.age > min;
if name q = q & (Users.name == name);                    // Parentheses: `&` binds tighter than `==`.
rows, err := select_dynamic(db, User, sorted(q, Users.age, .DESC));
// also: any_of(a, b), all_of(a, b), !q, is_null(Users.nick), matches(Users.name, "a%"), limited(q, 10, offset = 20)
```

`Users.age > "x"` and a condition on the wrong table don't compile. No condition is `.MISUSE` rather than every row: `every_row(User)` says you mean that.

### Partial rows

```jai
Contact :: Orm_Partial(User, "id, email");
rows, err := select(db, Contact, #code it.id > 3);       // Reads only those columns.
err = update(db, Contact.{id = 1, email = "new"});       // Writes only those columns.
```

An `Orm_Partial` needs the key to `update`, and can't `insert`. A typo in the field list is reported where it's first used.

### Migrations

**Files you can read are the recommended path.** Numbered files are embedded at compile time, so nothing is needed on disk when the program runs:

```jai
MIGRATIONS :: #run load_migrations("db/migrations");      // Relative to this file. 0001_create_users.sql, and so on.

applied, err := migrate(db, MIGRATIONS);                  // Runs what's new, in order.
states, err2 := migration_status(db, MIGRATIONS);         // PENDING, APPLIED, MODIFIED, MISSING, OUT_OF_ORDER.
```

Each file runs in one `BEGIN IMMEDIATE`, and rolls back whole on failure. They're forward-only, with no down files. A ledger table, `orm_migrations`, records a digest of each, and `migrate` refuses to start if a file changed after it ran (`migration 0002_age.sql was edited after it ran`), if one this program doesn't have has run, or if a new one sorts before one that has. Racing connections each take the lock and look again, so a migration runs once. A bad file name or repeated number is a compile error.

`-- orm: foreign-keys-off` as a file's first line turns foreign keys off around its transaction, which is what a table rebuild needs, and checks them before committing. `-- orm: no-transaction` runs it outside a transaction, where a failure may leave it half done.

**The planner writes those files for you.** It compares models with a live database, and changes nothing:

```jai
plan, err := plan_schema(db, SCHEMA);
defer free_plan(*plan);
for plan.steps print("% %\n  %\n", it.kind, it.note, it.sql);
//   ADD_COLUMN    ALTER TABLE "accounts" ADD COLUMN "age" INTEGER NOT NULL DEFAULT 18
//   RENAME_COLUMN from mail. ALTER TABLE "accounts" RENAME COLUMN "mail" TO "email"
//   DROP_COLUMN   column bio would be dropped, losing its data
//   REBUILD       accounts: email changes type from TEXT to BLOB
//   BLOCKED       nick is NOT NULL with no @default, so existing rows would have no value

text := plan_as_sql(plan);                                // A migration file. Review it, and commit it.
err = apply_plan(db, plan, allow = .ADDITIVE);            // Or apply it. `allow` has no default: the risk is on this line.
err = apply_plan(db, plan, allow = .ADDITIVE | .RENAME | .DROP_COLUMN | .REBUILD);
err = check_schema(db, SCHEMA);                           // An error unless they match. Cheap enough for startup.
```

`apply_plan` runs the whole plan in one transaction, or changes nothing. It's never run for you: there's no automatic sync at startup.

A rebuild follows SQLite's twelve-step procedure, and `foreign_keys = OFF` comes **before** `BEGIN`, since it does nothing inside a transaction and dropping the old table would otherwise cascade away every child row. The tests show both ways of losing them, and the way that doesn't. Indexes and triggers come back, views keep working, `foreign_key_check` runs before the commit, and foreign keys are restored even on failure. A conversion that can't succeed, like NULLs into `NOT NULL` or text into a `STRICT` blob, fails with the data as it was. It refuses to run inside an open transaction.

The planner doesn't notice a table removed from your models, leaves alone indexes it doesn't know, and doesn't compare `CHECK` constraints. A trigger that uses a dropped column makes the rebuild fail safely, and you'd rewrite it by hand.

### Limits

- `Calendar_Time`, and storing dates as text, aren't supported. Use `Apollo_Time`, or a distinct `s64` of unix seconds.
- A foreign key from an `Orm_Id(T)` needs `T` to have a one-column integer key. Composite foreign keys are raw SQL.
- `@as_text` enums can't be used with `in`.
- A filter that needs a subquery or a join is raw SQL, through `fetch` or `sql("...")`.
- The `for` iterators `each` and `transaction` need a plain import, or a local `using`. Every other name stays out of your way: types carry the `Orm_` prefix, so a program can declare its own `Id`, `Nullable`, `Database` or `Migration`.

Compile errors land on your line, except one kind: a mistake **inside** a parameter expression that isn't an unknown name, such as `it.id > foo("x")` where `foo` takes an int. That one is reported in `<#insert at .../crud.jai>`, with your expression quoted and `foo`'s declaration as a note.

### What it costs

Measured on Linux x64 with release v0.44.0, best of 3, 8 members per model and 7 calls per model, against raw SQL doing the same.

| Program | Compile | Executable |
|---|---|---|
| Imports `sqlite` only | 0.13 s | 2.11 MB |
| Imports `sqlite` and `sqlite/orm`, uses neither | 0.13 s | 2.11 MB |
| Raw SQL, 10 models | 0.14 s | 2.36 MB |
| ORM, 10 models | 0.21 s | 2.71 MB |
| Raw SQL, 50 models | 0.12 s | 3.01 MB |
| ORM, 50 models | 0.54 s | 4.19 MB |
| Raw SQL, 200 models | 0.21 s | 5.48 MB |
| ORM, 200 models | 2.78 s | 9.83 MB |

A program using `@json` also compiles `Extensions/Json`, which only happens if a model has that note. Running, with 500,000 rows of 8 columns and an optimized build (`-o`): `each` takes 143 ms against `row_as` at 158 ms, with its checks. In an unoptimized build it's 340 ms against 649 ms. `insert_many` was within 2% of hand-written binds when optimized, and 31% slower unoptimized. 200,000 lookups took 43 ms through the cache and 330 ms without.

### Vector columns

A `[N] float32` with `@as_blob` already stores as a little-endian blob of `N * 4` bytes, with a length check, and round-trips. There's no vector index or distance function yet, and `sql("...")` can reach a function you add with `create_function`.

## What you need

Jacket and a platform linker, the same things a Jai hello world needs: `cc` on Linux, Xcode Command Line Tools on macOS, Visual Studio build tools on Windows. You don't need a C compiler for SQLite, CMake, or a system SQLite package. The result links SQLite statically, so `ldd` shows only libc and libm.

## Platforms

| Platform | Archive | Status |
|---|---|---|
| `linux-x64` | committed, compiled against glibc 2.28 | Tests pass |
| `linux-arm64` | committed, compiled against glibc 2.28 | Tests pass under qemu |
| `macos-arm64`, `macos-x64` | committed, cross-built with `zig cc`, for macOS 11 | Module compile-checked and the archive links a C program; **not yet run on a Mac** |
| `windows-x64` | **not committed yet** | Module compile-checked; **archive not built or run yet** |

The ORM has the same status: its tests pass on `linux-x64` and, apart from the compile-time SQL checks, which a cross build skips, under qemu on `linux-arm64`. It compile-checks for Windows and both Macs. Its compile-time checks use `dlopen`, so they're untried on a Mac, and skipped on Windows.

To get the Windows archive until it is committed, run this once from a Visual Studio developer prompt, with a Jacket release toolchain. It needs the network, `cl` and `lib`:

```sh
jaic tools/build_libs.jai -interp
```

Any other target stops with a clear compile error.

On glibc older than 2.34, pthreads are a separate library, so linking should need `-link_arg -lpthread`. This has not been tested.

## The binding's API

Procedures that can fail return a `Sqlite_Error` last, with `kind` (`.NONE` is zero, so `if err.kind` works), `code` (SQLite's precise number), `message` and `offset`. `error_text(err)` gives it as one line, and `failed_constraint(err)` says which constraint broke: `.UNIQUE`, `.FOREIGN_KEY` and so on. Nothing in an error needs freeing.

| Connection | |
|---|---|
| `open_sqlite(path, flags = .READWRITE \| .CREATE) -> Sqlite_Db, err` | `":memory:"` works. `close(*db)` |
| `exec(db, sql) -> err` | Runs any number of statements |
| `exec(db, sql, args..) -> err` | Runs one statement with bound arguments; refuses more than one |
| `last_insert_rowid`, `changes`, `total_changes`, `busy_timeout`, `interrupt`, `in_transaction` | |
| `backup(source, destination) -> err` | Online copy; saves `:memory:` to a file |
| `sqlite_version()`, `sqlite_version_number()` | |
| `use_context_logger() -> err` | Sends SQLite's own log to the current `context.logger`. Opt-in, as it applies to the whole process |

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

```jai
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

```jai
create_function(db, "add_up", (a: int, b: int) -> int { return a + b; }, deterministic = true);
sum := query_value(db, int, "select add_up(2, 3)");
```

| Blobs in pieces | |
|---|---|
| `blob_open(db, table, column, rowid, writable = false) -> Sqlite_Blob, err` | `close(*stream)`, safe twice |
| `blob_size`, `blob_read(stream, out, offset)`, `blob_write(stream, data, offset)` | Size is fixed; make room with `bind_zeroblob` |

The raw C API stays out of plain imports. To reach it, write `C :: #import "sqlite/c";`, without SQLite's prefix: `C.db_status(db.handle, ...)`, `C.CONSTRAINT_UNIQUE`. It's the same module the binding uses, so `db.handle`, `stmt.handle` and `blob.handle` pass straight to it.

`for` over `rows` (and the ORM's `each` and `transaction`) needs a plain `#import`, or a local `using`, as a named import doesn't reach the iterator.

### Callbacks and context

A procedure given to `create_function` or `create_collation` runs in the context of whoever is running the query: its allocator, its logger and its `#add_context` fields, as if the query had called it directly. What it puts in temporary storage is released when it returns, so a function called a million times by one query doesn't pile up.

This works through `sqlite3_set_clientdata`: the binding keeps the caller's context on the connection while it's inside SQLite, holding the connection's mutex so that threads sharing a connection each see their own. A function can run queries on its own connection, and its caller's context comes back afterwards. If you step a statement through the raw API (`C.step`), the callback has no caller to find, and gets a fresh context with the default allocator and logger and temporary storage of its own.

### Using it at compile time

With `sqlite/lib/linux-x64/libsqlite3.so` beside the archive, which is committed, `#run` can use the binding, and the final program still links the archive statically:

```jai
ANSWER :: #run -> int {
    db := open_sqlite(":memory:");
    defer close(*db);
    return query_value(db, int, "select 6 * 7");
};
```

Without a shared build, as on other platforms, `#run` fails with a clear link error, and never finds a system libsqlite3 by mistake. For Linux on arm64, make one with `jaic tools/make_shared.jai -interp`. C can't yet call back into compile-time code, so `create_function` and `create_collation` don't work in `#run`. The ORM's SQL checks use the same library where it's there, and otherwise build their own.

### Lifetimes and traps

- A `string` or `[] u8` from `column` borrows from SQLite until the next `step`, `reset` or `close`. `copy_string` it to keep it. `row_as` borrows in the same way, and `copy_row` keeps a whole row. The `query_*` procedures copy to `context.allocator`.
- Strings and blobs you `bind` are copied; `bind_static` skips that.
- NULL reads as `0`, `false` or empty. Use `is_null`, `column_or`, or `Sqlite_Value` when that matters. Bind it with `SQL_NULL` or a null pointer.
- Empty strings and blobs bind as empty, not NULL.
- `bind(q, 1, 0.1)` is exact. A bare float literal through `..Any` (the arguments of `exec` and `query_*`) is a float32 and arrives as 0.100000001, so write `cast(float64) 0.1` or pass a `float64` variable.
- A zero or closed `Sqlite_Db`, `Sqlite_Stmt` or `Sqlite_Blob` gives `.MISUSE` from anything that can fail, and everything else reads as empty: 0, false, NULL or `""`. `close` is safe on one.

## How SQLite is built

The pinned amalgamation, with these options:

| Option | Why |
|---|---|
| `SQLITE_THREADSAFE=1` | SQLite's default. A connection may be shared between threads |
| `SQLITE_OMIT_LOAD_EXTENSION` | No `dlopen`. The raw module's `load_extension` is not there |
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
jaic tools/generate.jai -interp       # regenerate sqlite/c/module.jai from the header
jaic tools/make_shared.jai -interp    # rebuild the Linux shared library beside the archive, for #run
```

`build_libs` does nothing if the archive exists; add `-- force` to rebuild. No upstream build system is involved: it runs the C compiler on the amalgamation directly. On Windows, run them from a Visual Studio developer prompt.

The committed Linux and macOS archives were cross-built with `zig cc`, which pins the glibc floor; CI and the plain command above don't need zig:

```sh
jaic tools/build_libs.jai -interp -- force zig=linux-x64     # or linux-arm64, macos-arm64, macos-x64
```

To upgrade, change `VERSION`, `URL`, `SHA256` and `FOLDER` in `tools/build_libs.jai`, rebuild every platform, regenerate, and update the version in the tests.

SQLite itself is [in the public domain](https://sqlite.org/copyright.html).
