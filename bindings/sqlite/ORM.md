# The ORM

`#import "sqlite/orm"`: structs as tables, and Jai expressions as filters, checked while compiling. For an overview, see [README.md](README.md).

| More | On |
|---|---|
| [JSON.md](JSON.md) | Members stored as JSON, JSON of any shape, tables in JSON |
| [TRANSACTIONS.md](TRANSACTIONS.md) | `for transaction`, and the check for errors that nothing looks at |
| [MIGRATIONS.md](MIGRATIONS.md) | Changing the tables of a database that's in use |
| [VECTORS.md](VECTORS.md) | Vector search, with and without the ORM |
| [CHANGELOG.md](CHANGELOG.md) | What changed after 3.54.1-1, and how to find rows that its bugs damaged |

## What it promises

It's a separate module, so a program that imports only `sqlite` compiles and links exactly as if it didn't exist.

Three promises hold everywhere:

- **No hidden queries.** Every statement comes from a call you can see. Reading a member never runs SQL, and an `Orm_Id(T)` holds a number. `count_statements(db, #code {...})` proves it in a test.
- **Raw SQL is always available.** `Orm_Database` is a `Sqlite_Db`, so `exec`, `prepare` and `query_all` work on it, and every SQL string the ORM runs can be seen with `to_sql`, `filter_sql` and `create_table_sql`.
- **Errors are values.** Everything that can fail returns a `Sqlite_Error` last, with a message naming the table, column and SQL where they apply, as in `users.nick: the value is NULL, but the member is not Orm_Nullable`. No row found is not an error: `find` returns `found`.

## Connections

| | |
|---|---|
| `open_database(path, cache_capacity = 128, foreign_keys = true, wal = false, busy_milliseconds = 5000) -> Orm_Database, err` | A `Sqlite_Db` plus a statement cache, with foreign keys on. `close(*db)`, safe twice. **Give `wal = true` when several connections or programs share a file** on a local disk: readers and a writer don't wait for each other then |
| `configure(db, foreign_keys = true, wal = false, busy_milliseconds = 5000)` | The same settings for a plain `Sqlite_Db`. `open_sqlite` leaves SQLite's defaults, where foreign keys aren't enforced |
| `clear_statement_cache(db)` | `db.cache.prepares` and `db.cache.hits` show what it's doing |

Every ORM call takes a `Sqlite_Db` or a `Orm_Database`. The cache keeps statements per connection by SQL text, evicts the least recently used, and gives a nested loop on the same SQL its own statement. SQLite recompiles a cached statement when the schema changes. A `Orm_Database` belongs to one thread at a time.

## Models

Any struct can be a model. A member is `NOT NULL` unless it is a `Orm_Nullable(T)`, and tables are `STRICT` unless you say otherwise, so `cannot store BLOB value in TEXT column` catches real bugs. SQLite older than 3.37 (2021) can't open a database file holding a `STRICT` table, so use `@not_strict` on a model whose file other, older tools must read.

```jai,ignore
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
SQL :: #run create_table_sql(User);  // The table's text. schema_sql(SCHEMA) has the indexes too, for a migration file.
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
| `@default` | member | The column's default is the member's initializer, as `insert` stores it: `name: string = "no name"; @default`. Not for `@json`, codecs or an empty `Orm_Nullable`: write those out |
| `@default(sql)` | member | The same, written out, as in `@default(5)`, or `@default('{"size":3}')` for a `@json` member. Of numbers, texts, bools, enums and `Apollo_Time` it must agree with the initializer, or the build stops. With the official compiler it can't hold a space |
| `@db_default(expr)` | member | An SQL expression. The database owns this column: `insert` and `update` leave it out, and `insert` reads it back |
| `@references(table.column)` | member | A foreign key on a plain value. Prefer `Orm_Id(T)`, which is checked |
| `@on_delete(x)`, `@on_update(x)` | member | `cascade`, `restrict`, `set_null`, `set_default`, `no_action` |
| `@column(name)` | member | Column name differs from the member's |
| `@ignore` | member | Not stored |
| `@flatten` | struct member | Its members become `member_field` columns. `using` flattens without the prefix |
| `@as_text` | enum member | Store the name rather than the number. Renaming a value is then a data migration |
| `@as_blob` | `[N] int or float` member | A little-endian blob with a length check |
| `@json` | member | JSON text with a `json_valid` check. Filters can reach inside it. See [JSON columns](JSON.md#json-columns) |
| `@u64_bits` | `u64` member | **Use an `s64` unless you need all 64 bits,** as for a hash or a set of flags: SQLite has no integers of 2^63 or more. With the note the bits are stored, and 2^64-1 is -1 in SQLite. A filter can compare such a column with `==`, `!=` and `in`, also under a mask, as in `(it.flags & 4) != 0`, and an update can set it. Anything else stops the build: count in your code, or write `sql("...")`. Without the note, a `u64` is a compile error |
| `@renamed_from(old)` | member | Tells the planner this is a rename. Renames are never guessed |
| `@vector(N,cos)`, `@vector(N,l2)` | `[N] float32` member | Stored in a vec1 table of its own and searchable with `nearest_models`: see [Vector members](VECTORS.md#vector-members). Add `,none` for an index of `none`. Works inside `using` and `@flatten` structs |
| `@vector_filter` | member of a model with `@vector` | A copy of the column in each vector table, so that `nearest_models` filters on it during the search: see [Filters during the search](VECTORS.md#filters-during-the-search) |
| `@not_strict`, `@without_rowid` | struct | Table options |
| `@x_anything` | either | Yours: the ORM ignores notes starting with `x_`, and rejects other names it doesn't know, so `@primay_key` fails |

Member types:

| Jai | Stored | Notes |
|---|---|---|
| Integers, `bool` | INTEGER | A value too big for the member is an error when read |
| `float64`, `float32` | REAL | **Prefer `float64`,** which SQLite has itself. A `float32` is stored as the `float64` equal to it, so in SQL 0.1 is 0.10000000149011612, and what an update works out is rounded in SQL. NaN is NULL to SQLite, so it fails `NOT NULL`, and a filter given one is an error. Infinity works |
| `string`, `[] u8` | TEXT, BLOB | Embedded NUL round-trips. Empty isn't NULL |
| `[N] u8` | BLOB | Length checked by a `CHECK` and on read |
| `enum`, `enum_flags` | INTEGER, or TEXT with `@as_text` | A number or name that isn't in a plain enum is an error when read |
| `Orm_Nullable(T)` | as `T`, nullable | The zero value is NULL. `some(x)`, `.has_value`, `.value`, `or_else(x, fallback)` |
| `Orm_Id(T)` | INTEGER, a foreign key | `id_of(row)`, or `.{42}`. Self and mutual references are fine |
| `Orm_Id(T, string)` | TEXT, a foreign key | The same, for a `T` whose key is text, such as a UUID. You say `string` because a model may refer to itself, so the type can't be worked out from `T`. The build stops if it doesn't match the key |
| `#type,distinct` | as its base | `Unix_Seconds :: #type,distinct s64` works with SQL's date functions |
| `Apollo_Time` | INTEGER, unix milliseconds | |
| `[N] float32` with `@vector` | A vec1 table, `<table>_<member>` (`<table>_<member>_<field>` through `@flatten`) | See [Vector members](VECTORS.md#vector-members) |
| A struct with `SQL_TYPE`, `sql_encode` and `sql_decode` | as it says | Your own codec. See [below](#codecs) |

Anything else, such as pointers, `Any` or `[..] T`, is a compile error naming the member, unless it has `@json` or `@ignore`.

## Codecs

A struct chooses how it's stored with `SQL_TYPE` and two procedures:

```jai,ignore
Url :: struct {
    text: string;
    SQL_TYPE   :: "TEXT";                                       // INTEGER, REAL, TEXT or BLOB.
    sql_encode :: (url: Url) -> string { return url.text; }
    sql_decode :: (raw: string) -> Url { return .{raw}; }
}
```

- **`sql_decode` may keep what it's given, or parts of it.** In a row that's yours, from `find`, `select`, `fetch` and the rest, each string and array of its result that points into `raw` gets memory of its own. In an `each` it's borrowed until the next row, as every string is.
- **What is in a codec is yours to free,** before the row: those copies, and whatever `sql_decode` allocated. `free_row` and `copy_row` leave it alone, since only you know what it holds. So a `copy_row` in an `each` needs its codecs copied by you.
- **`sql_encode` is called for every write and comparison,** and SQLite copies what it returns. Let it allocate in `temp`.

## Reading and writing

```jai,ignore
stored, err := insert(db, User.{email = "ada@x", org = acme});   // The stored row, through RETURNING. Free it.
id, err2 := insert_id(db, Org.{name = "Acme"});                  // Just the key, allocating nothing.
err3 := insert_many(db, rows);                                   // One statement, one transaction, all or nothing.
added, err14 := insert_or_ignore(db, Tag.[.{name = "a"}]);       // Skips rows whose key or unique column is taken. How many went in.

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
ids, err15 := select_values(db, s64, User, #code it.id, #code it.age > min);       // One from each row, for in(it.x, ids). free_values(ids).

for u: each(db, User, #code it.age > min, error = *err) print("%\n", u.email); // One at a time. `error` is required.

n, err = update_where(db, User, #code it.age += bump, #code it.id == id);
n, err = update_where(db, User, #code { it.age = 1; it.nick = null; }, #code it.state == .BANNED);
n, err = delete_where(db, User, #code it.age < 18);
n, err = update_all(db, User, #code it.age = 0);                               // These say "every row".
n, err = delete_all(db, User);

stored, err = upsert(db, user, #code it.email);                                // ON CONFLICT(email) DO UPDATE, RETURNING.
stored, err = upsert(db, tally, #code it.word, set = #code it.n += 1);
```

**What an update works out has to fit the member,** as `it.small += 10` may not in a `u8`, and `it.small = it.n`. If one row's number doesn't, the call is a `.MISMATCH` error that names the column and the number, and no row is changed.

`update_where` and `delete_where` have no default filter, and refuse `#code true`, so a forgotten filter can't touch every row.

`insert_or_ignore` is `ON CONFLICT DO NOTHING`: a missing foreign key or a failed `CHECK` is still an error, and undoes the call. For a key you generate yourself, `insert_id` returns your own string, not a copy. If the database makes a text key with `@db_default`, `insert_id` has no key to return and won't compile: use `insert`.

`@db_default` columns belong to the database, so `update` never writes them: a `@db_default(unixepoch())` on an `updated_at` would keep its first value. Make it a plain member and set it, or write a trigger in a migration. Nothing here changes a column you didn't ask it to.

## Filters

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
| `it.prefs.font_size > 10`, `it.sizes[0] == 1`, `it.limits["cpu"] > 3` | `("prefs" ->> '$.font_size' > 10)`, through `@json`, by the key its notes give it. An index or a key in brackets has to be written there. An enum in there compares by name |
| `like(a, b)`, `glob(a, b)` | `LIKE`, `GLOB`. They stop at a zero byte in either |
| `contains_text(it.title, typed)` | `instr(lower(it.title), lower(?)) > 0`: that text anywhere, `%` and `_` as themselves, with upper and lower case the same for ASCII letters. For what a user typed |
| `in(it.age, ages)`, `not_in(...)` | One bound JSON array, so any length works, and an empty one is false |
| `between(x, a, b)` | `BETWEEN` |
| `lower`, `upper`, `abs`, `coalesce(a, b)` | SQL's own |
| `length(it.email)` | Of text, its characters, not its bytes. A text with a zero byte is an error, since SQLite's length ends there. Of a `[] u8`, its bytes. Of anything else, the build stops |
| `count()`, `sum`, `avg`, `min`, `max` | For `select_value`. `sum` and `avg` need something stored as a number, where a `bool` is 0 or 1 |
| `sql("%(it.age) * 2 > %min")` | An escape hatch: raw SQL, with `%(it.col)` a column, `%name` or `%(expr)` a bound value, and `%%` a percent sign |

`order_by` takes `#code it.age`, `#code desc(it.age)`, or `#code .[it.state, desc(it.id)]`.

The compiler can't see inside `#code`, so the ORM checks it, and reports on your line: unknown columns, with a suggestion; `it.age > "x"`; `.MISSING`; a call with no SQL form; a filter that never mentions `it`; a filter that isn't true or false; `it.age == null` on a member that can't be; and each parameter's type against its column, including an `Orm_Id(Post)` against an `Orm_Id(Org)`.

Things to know:

- **`it` in a filter always means the row.** Inside `for`, copy the loop's `it` to a local first, or name the loop variable.
- **A float32 parameter is a compile error, except beside a `float32` member,** since `f := 0.1` would compare as 0.100000001 and match nothing. Write `f: float64 = 0.1` or `cast(float64) f`. A literal in the filter is exact, and beside a `float32` member it's a float32, so `it.ratio == 0.1` finds 0.1.
- **What would find the wrong rows stops the build,** and the message says what to write instead. SQLite orders what is stored, so an enum that is stored by its name can't be compared with `<`, ordered by, or given to `between`, `min` and `max`: that order would be the alphabet's. Nor can an enum or `enum_flags` with a value of 2^63 or more, which is a negative number there. An order that you do want so is `sql("%(it.state)")`.
- **A constant without a type is checked too:** `it.n == TOP` with `TOP :: 0x8000_0000_0000_0000` stops the build, as it would be compared as a negative number. So do `find`, `delete_by_id`, `some`, `limit` and `offset`, and dynamic filters. In `s64.[TOP]`, `Orm_Id(User).{TOP}` and `x: s64 = TOP` Jacket makes it negative before the ORM sees it, and nothing can be said.
- **A `Orm_Nullable` parameter with `==` is a compile error,** since `= NULL` matches nothing, so an empty one would never find a row. Use `is_same`, or compare `.value`.
- **The names in the table above are SQL in a filter,** even with no column in them. To call your own `lower`, put the result in a local.
- **`,,` right after a `#code` goes inside the `#code`,** which loses the filter. Parentheses fix it: `select(db, User, (#code it.age > 3),, temp)`. The ORM stops the build with that advice if you forget.
- A combination of bare enum names has no type to go by: write `Perm.READ | .WRITE` for `(it.perm & (Perm.READ | .WRITE))`.

## Who owns what

| API | Rows | Strings, blobs | Lifetime |
|---|---|---|---|
| `select`, `find`, `find_where`, `insert`, `upsert`, `select_value`, `select_values`, `fetch`, `fetch_one`, `fetch_value`, `fetch_values`, `query`, `select_dynamic`, `load_many`, `load_one`, `load_through`, `migration_status`, `plan_schema`, and the binding's `query_all`, `query_row`, `query_value`, `copy_row` | `context.allocator` | `context.allocator` | Until you free them |
| `each` | One, on the stack | **Borrowed** from SQLite | Until the next iteration |
| `read_model`, and the binding's `column`, `row_as` | Yours | **Borrowed** from SQLite | Until the next `step` |
| `Sqlite_Error.message`, `error_text`, `expanded_sql`, `to_sql`, `filter_sql`, `plan_as_sql` | | Temporary | Until temporary storage resets |

That's one rule across both layers: data you asked for comes from `context.allocator`, text for display is temporary, and what's read in place is borrowed.

Free with `free_rows(rows)` or `free_row(*row)`, which belong to the binding and work on rows from either layer, under the allocator the rows were made with. A string or blob from `query_value`, `select_value` or `fetch_value` is `free` or `array_free`, and so is the text of an `Orm_Id(T, string)` from those, `free(id.value.data)`. A list from `select_values` or `fetch_values` is `free_values`. `free_row` is safe twice, and on a row that wasn't found. `free_loaded(*loaded)` and `free_plan(*plan)` remember their allocator. Members marked `@ignore` are neither copied nor freed. Or don't free at all:

```jai,ignore
rows, err := select(db, User, (#code it.age > 3),, temp);    // Parentheses, because of the `,,`.

pool: Flat_Pool;
defer fini(*pool);
rows, err = select(db, User, order_by = (#code it.id),, allocator = Allocator.{flat_pool_allocator_proc, *pool});

keep := copy_row(it);    // In an `each` loop: a deep copy that outlives it. Free it with free_row(*keep).
```

SQLite's own memory is not `context.allocator`, and never is.

## Reads are strict

NULL into a member that isn't `Orm_Nullable`, a value of the wrong storage class, an integer too big for its member, a fixed blob of the wrong length and an enum value that doesn't exist are each a `.MISMATCH` error naming the column. They are never a silent zero. The binding's `row_as` and `query_*` keep their more forgiving rules, for code that uses them.

## Raw SQL with the model's mapping

```jai,ignore
Row :: struct { author: string; posts: int; }
rows, err := fetch(db, Row, "select u.email as author, count(*) as posts from posts p join users u on u.id = p.author group by 1");
rows2, err2 := fetch(db, User, "select * from users where age > ?", min);
row, found, err3 := fetch_one(db, User, "select * from users where id = ?", 7);
n, err4 := fetch_value(db, int, "select count(*) from users");
ids, err5 := fetch_values(db, s64, "select id from users where age > ?", min);    // One column, every row. free_values(ids).
```

Columns map by name, once per statement, in any order, following `@column`. A result column with no member, or a member with no result column, is an error, and `allow_extra = true` ignores extra columns. So is the wrong number of arguments, which SQLite would otherwise read as NULL. Arguments can be `Orm_Nullable`, `Orm_Id`, and distinct types.

With holes, where each value is written in the SQL and still bound:

```jai,ignore
rows, err := query(db, User, "select * from users where age > %min and name like %who");
rows, err = query(db, User, "select * from users where age > %(min + 1) and age %% 2 = 0");
```

`%%` is a percent sign, so SQL's modulo is `%%` here, and inside `'...'` a `%` is just text. Holes and arguments after the SQL don't mix. Jacket expands the holes itself (`@Interpolates`), and only in SQL written in the call to `query`, not in a constant or through `#bake_arguments`. Without Jacket, code in this module expands them instead; it's tested on Jacket, and hasn't been run with another compiler.

## SQL checked while compiling

A mistake in raw SQL can stop the build, on your line, with real SQLite's own message:

```jai,ignore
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

### Tables without a model, and functions of your own

Against the models alone, SQL that reads a full-text table, a view, or a table that a trigger fills is refused, though it's right, and so is a function that your program registers. Give the check your migrations and a list of those functions:

```jai,ignore
MIGRATIONS :: #run load_migrations("db/migrations");    // 0004_search.sql: CREATE VIRTUAL TABLE search USING fts5(title, content);
FUNCTIONS  :: Orm_Function.[.{"regexp", 2}];             // Its name, and how many arguments it takes, or -1 for any number.
checked :: #bake_arguments fetch_checked(schema = SCHEMA, migrations = MIGRATIONS, functions = FUNCTIONS);

hits, err := checked(db, Hit, "select rowid as id, title from search where search match ? order by rank", words);
// `select rowid as id, body from search` stops the build: no such column: body
rows, err2 := checked(db, Row, "select id from history where command regexp ?", "^git");

#run check_sql(SCHEMA, "insert into search (rowid, title, content) values (?, ?, ?)", migrations = MIGRATIONS);
rows, err3 = query(db, Row, "select id from history where command regexp %pattern", migrations = MIGRATIONS, functions = FUNCTIONS);
#run check_migrations(SCHEMA, MIGRATIONS, functions = FUNCTIONS);    // If a migration uses one, as in an index.
```

- **With `migrations`, the SQL is checked against what they make, instead of the models' tables:** tables, views, triggers, full-text tables and the ledger `orm_migrations`, as the program meets them when it runs. They're replayed while compiling, as `migrate` runs them: each in a transaction, unless it says `-- orm: no-transaction`, and once for each list, however many calls use it. Whether the models and the migrations agree is for `check_migrations`: use both.
- **A migration that fails to replay stops the build** at the checked call, with its name and SQLite's message: `migration 0004_search.sql, replayed for this check: ...`. So does one that `migrate` would refuse.
- **Code given to `migrate` isn't run while compiling.** What only that code makes isn't there, so SQL that uses it is refused. Such SQL goes through `fetch`. When a table, column or function is missing and a migration's file holds no SQL, the message names that file, as its code may be why.
- **The list of functions is believed.** The check registers a stand-in of each name, with that number of arguments, so a call with another number is refused. It knows nothing of the types. A program that doesn't register the function with `create_function` still fails when it runs the SQL. A stand-in that a migration calls while it's replayed, in an `INSERT` or an `UPDATE`, gives NULL. It's deterministic, so an index on it replays: whether the real one may be used there is for `create_function(..., deterministic = true)` to say. Aggregates and collations of your own can't be listed.
- **Without them, nothing changes:** both are empty by default, and the same messages come from the same calls.

Replaying 200 migrations took about 0.2 s, once, and 200 checked calls against them 0.65 s in all, against 0.59 s for the same calls checked against a model (Jacket 0.47.0 built here, Linux x64, on a busy machine).

The `#run` loads a shared build of the same SQLite with `dlopen`, so your program gains no dependency: `readelf -d` on a program using it shows only libc and libm. The first checked call builds that library from the archive with `cc`, which linking needs anyway, into `sqlite/.build/`, gitignored, and that takes a moment once. If it can't be built, or on a cross build, or on Windows for now, the build carries on with a warning: `sqlite/orm: SQL is not being checked while compiling, since ...`. The normal path never needs it. `#import "sqlite/orm"(BUILD_CHECK_LIBRARY = false)` turns off the building, and `CHECK_LIBRARY = "path"` uses your own.

## Relationships

There is no `user.posts`. Relations load when you ask, each in one statement however many rows you pass, by binding the ids as one JSON array.

```jai,ignore
users, err := select(db, User, #code it.age > 30);
posts, err2 := load_many(db, users, Post);           // Finds the Orm_Id(User) member. If there are several: #code it.author
defer free_loaded(*posts);
for u, i: users  for posts.groups[i]  print("% wrote %\n", u.email, it.title);

authors, err3 := load_one(db, all_posts, User);      // of[i] is the parent of all_posts[i], or null.
defer free_loaded(*authors);
```

`groups` lines up with the parents, and a parent with no children has an empty slice. `load_many` also takes `where` and `order_by`, which apply within each parent.

A many-to-many is an ordinary join model, and `load_through` reads across it:

```jai,ignore
Book_Tag :: struct @table(book_tags) @primary_key(book,tag) { book: Orm_Id(Book); tag: Orm_Id(Tag); }

tags, err := load_through(db, books, Book_Tag, Tag);    // Two statements, however many rows.
defer free_loaded(*tags);
for b, i: books  for tags.groups[i]  print("% is %\n", b.title, it.name);   // groups[i] holds pointers into tags.rows.
```

A tag on many books is one row. `order_by` orders the join model, and so each group: a playlist's position, say. If both foreign keys point at one model, name them: `parent_key = #code it.from_song, child_key = #code it.to_song`.

A loop that calls `find` per row is plain to see, and allowed. On SQLite it costs about 3x rather than orders of magnitude, since a query is a function call and not a round trip. `count_statements` shows the difference.

## Filters built while running

For search forms, where which conditions apply isn't known until then. Everything else should use `#code`, which checks more and costs nothing when running.

```jai,ignore
Users: Orm_Columns(User);
q := Users.age > min;
if name q = q & (Users.name == name);                    // Parentheses: `&` binds tighter than `==`.
rows, err := select_dynamic(db, User, sorted(q, Users.age, .DESC));
// also: any_of(a, b), all_of(a, b), not_of(q), is_null(Users.nick), matches(Users.name, "a%"), contains_text(Users.name, typed), is_in(Users.age, ages), limited(q, 10, offset = 20)
total, err2 := count_dynamic(db, User, q);               // How many in all, ignoring limited, for a page's total.
```

`Users.age > "x"` and a condition on the wrong table don't compile. No condition is `.MISUSE` rather than every row: `every_row(User)` says you mean that. A form usually starts there and adds what was filled in:

```jai,ignore
q := every_row(Doc);
if title   q = q & contains_text(Docs.title, title);
if tag     q = q & sql_condition(Doc, "id IN (SELECT doc FROM doc_tags WHERE tag = ?)", tag);
```

`sql_condition` is raw SQL for what columns can't say, such as a condition on another table. Write plain `?`, one for each argument: the wrong number is `.RANGE`, and `?1` or `:name` is `.MISUSE`, as they can't survive being joined to other conditions. Arguments can be numbers, text, blobs, bools, `Orm_Id`, `Orm_Nullable`, `Apollo_Time` and distinct types of those; anything else is `.MISUSE` when the query runs. Its text is yours, so don't build it from what the user typed; their values go in as arguments.

## Partial rows

```jai,ignore
Contact :: Orm_Partial(User, "id, email");
rows, err := select(db, Contact, #code it.age > 3);      // Reads only those columns, and can filter on any.
err = update(db, Contact.{id = 1, email = "new"});       // Writes only those columns.
```

An `Orm_Partial` needs the key to `update`, and can't `insert`. A typo in the field list is reported where it's first used. Its members say what's read and written, not what can be looked at: a filter or order can use any column of the table, checked as usual, as in `select(db, Contact, #code it.age > 3)` above, and `Orm_Columns(Contact)` has every column of the table too. `load_many`'s `where` and `order_by` are the exception, and see only the child's members.

## Limits

- `Calendar_Time`, and storing dates as text, aren't supported. Use `Apollo_Time`, or a distinct `s64` of unix seconds.
- A foreign key from an `Orm_Id(T)` needs `T` to have a one-column integer or text key. Composite foreign keys are raw SQL.
- `@vector` models need an integer key.
- `@as_text` enums can't be used with `in`.
- `coalesce(it.owner, id)` with an `Orm_Id` of your own stops the build. Write `it.owner == id || it.owner == null`, or `sql("...")`.
- A filter that needs a subquery or a join is raw SQL, through `fetch` or `sql("...")`, or `sql_condition` when building one at run time. So is a `GROUP BY`: `fetch` into a struct with a member per result column, and `fetch_checked` checks that while compiling.
- Full-text search is SQL too: create the FTS5 table and its triggers in a migration, and read through `fetch`, or `fetch_checked` with [the migrations](#tables-without-a-model-and-functions-of-your-own) to check it while compiling, or `sql("%(it.id) in (select rowid from notes_fts where body match %q)")`. Quote a user's words as FTS5 strings, or a word like `AND` is an operator.
- The `for` iterators `each` and `transaction` need a plain import, or a local `using`. Every other name stays out of your way: types carry the `Orm_` prefix, so a program can declare its own `Id`, `Nullable`, `Database` or `Migration`.
- With the official compiler, write a `sql_condition` with variables of your own on a line before the call that takes it, `q := sql_condition(T, "n = ?", n);`. Written into the call, the build can stop with "Undeclared identifier".
- **With the official compiler, a named constant below zero stops the build** in a filter, `find`, `delete_by_id` or `sql_condition`, as `LAST :: -1` can't be told from a constant of 2^63 or more there. Write the number itself, or use a variable. In a dynamic filter, use a variable.

Compile errors land on your line, except one kind: a mistake **inside** a parameter expression that isn't an unknown name, such as `it.id > foo("x")` where `foo` takes an int. That one is reported in `<#insert at .../crud.jai>`, with your expression quoted and `foo`'s declaration as a note.

## What it costs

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

The JSON code is part of the ORM, and only compiles for the types a model marks `@json`. With 50 such models, a debug build takes 0.3 s and the program is 5.4 MB. Running, with 500,000 rows of 8 columns and an optimized build (`-o`): `each` takes 143 ms against `row_as` at 158 ms, with its checks. In an unoptimized build it's 340 ms against 649 ms. `insert_many` was within 2% of hand-written binds when optimized, and 31% slower unoptimized. 200,000 lookups took 43 ms through the cache and 330 ms without.
