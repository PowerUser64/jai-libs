# sqlite for Jai

Bindings for [SQLite](https://sqlite.org) 3.54.1, in two layers. The **ORM** makes a struct the schema and a Jai expression the filter, checks both while compiling, and never runs SQL you can't see. The **binding** underneath has connections, prepared statements with typed bind and column, `for row: rows(*stmt)`, transactions, errors as values, blobs, Jai procedures as SQL functions and rows as structs. FTS5 and the JSON functions are built in. Use either, or both at once on one connection: raw SQL is always there.

**Vector search** comes from [vec1](https://sqlite.org/vec1.html), the SQLite project's own extension, through `sqlite/vector`: nearest neighbours over float32 embeddings, exact or approximate, with filters, and as a `@vector` member of an ORM model. vec1 is pre-1.0; see [Vector search](#vector-search) before relying on it.

## Quick start

The archive isn't in git. From the root of this repository, `jaic build.jai -interp -- libs sqlite` downloads and checks it, into `lib/`. A [package](../../README.md#packages) already has it.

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
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

`-import_dir` names the folder that contains the `sqlite/` module: `bindings/` in a clone of this repo. You can instead copy this folder, `bindings/sqlite/`, to `modules/` beside your program. Import both plainly, as above: `for` over results needs that. If you mistype something, the build stops on your line:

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
jaic examples/orm.jai -import_dir .. -exe examples/orm.bin && ./examples/orm.bin                    # a tour, in memory
jaic examples/orm_tracker/main.jai -import_dir .. -exe examples/orm_tracker/tracker.bin && ./examples/orm_tracker/tracker.bin   # a small application
jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin
jaic examples/notes.jai -import_dir .. -exe examples/notes.bin && ./examples/notes.bin
jaic examples/vectors.jai -import_dir .. -exe examples/vectors.bin && ./examples/vectors.bin              # vector search
jacket test
```

## Getting it into a project

1. Copy this folder, `bindings/sqlite/`, into `modules/` beside your program. It needs nothing else.
2. Or point at it: `jaic main.jai -import_dir path/to/jai-libs/bindings`.
3. Or with Jacket: `jacket dep add <this repository> --name sqlite --module bindings/sqlite`, then `jacket run`.

## The ORM

`#import "sqlite/orm"` is a separate module, so a program that imports only `sqlite` compiles and links exactly as if it didn't exist.

Three promises hold everywhere:

- **No hidden queries.** Every statement comes from a call you can see. Reading a member never runs SQL, and an `Orm_Id(T)` holds a number. `count_statements(db, #code {...})` proves it in a test.
- **Raw SQL is always available.** `Orm_Database` is a `Sqlite_Db`, so `exec`, `prepare` and `query_all` work on it, and every SQL string the ORM runs can be seen with `to_sql`, `filter_sql` and `create_table_sql`.
- **Errors are values.** Everything that can fail returns a `Sqlite_Error` last, with a message naming the table, column and SQL where they apply, as in `users.nick: the value is NULL, but the member is not Orm_Nullable`. No row found is not an error: `find` returns `found`.

### Connections

| | |
|---|---|
| `open_database(path, cache_capacity = 128, foreign_keys = true, wal = false, busy_milliseconds = 5000) -> Orm_Database, err` | A `Sqlite_Db` plus a statement cache, with foreign keys on. `close(*db)`, safe twice. **Give `wal = true` when several connections or programs share a file** on a local disk: readers and a writer don't wait for each other then |
| `configure(db, foreign_keys = true, wal = false, busy_milliseconds = 5000)` | The same settings for a plain `Sqlite_Db`. `open_sqlite` leaves SQLite's defaults, where foreign keys aren't enforced |
| `clear_statement_cache(db)` | `db.cache.prepares` and `db.cache.hits` show what it's doing |

Every ORM call takes a `Sqlite_Db` or a `Orm_Database`. The cache keeps statements per connection by SQL text, evicts the least recently used, and gives a nested loop on the same SQL its own statement. SQLite recompiles a cached statement when the schema changes. A `Orm_Database` belongs to one thread at a time.

### Models

Any struct can be a model. A member is `NOT NULL` unless it is a `Orm_Nullable(T)`, and tables are `STRICT` unless you say otherwise, so `cannot store BLOB value in TEXT column` catches real bugs. SQLite older than 3.37 (2021) can't open a database file holding a `STRICT` table, so use `@not_strict` on a model whose file other, older tools must read.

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
| `@json` | member | JSON text with a `json_valid` check. Filters can reach inside it. See [JSON columns](#json-columns) |
| `@u64_bits` | `u64` member | **Use an `s64` unless you need all 64 bits,** as for a hash or a set of flags: SQLite has no integers of 2^63 or more. With the note the bits are stored, and 2^64-1 is -1 in SQLite. A filter can compare such a column with `==`, `!=` and `in`, also under a mask, as in `(it.flags & 4) != 0`, and an update can set it. Anything else stops the build: count in your code, or write `sql("...")`. Without the note, a `u64` is a compile error |
| `@renamed_from(old)` | member | Tells the planner this is a rename. Renames are never guessed |
| `@vector(N,cos)`, `@vector(N,l2)` | `[N] float32` member | Stored in a vec1 table of its own and searchable with `nearest_models`: see [Vector members](#vector-members). Add `,none` for an index of `none`. Works inside `using` and `@flatten` structs |
| `@vector_filter` | member of a model with `@vector` | A copy of the column in each vector table, so that `nearest_models` filters on it during the search: see [Filters during the search](#filters-during-the-search) |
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
| `[N] float32` with `@vector` | A vec1 table, `<table>_<member>` (`<table>_<member>_<field>` through `@flatten`) | See [Vector members](#vector-members) |
| A struct with `SQL_TYPE`, `sql_encode` and `sql_decode` | as it says | Your own codec. See [below](#codecs) |

Anything else, such as pointers, `Any` or `[..] T`, is a compile error naming the member, unless it has `@json` or `@ignore`.

### Codecs

A struct chooses how it's stored with `SQL_TYPE` and two procedures:

```jai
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

### JSON columns

A `@json` member is stored as JSON text in one column, with an `@json(...)` note of its own on any member inside it:

```jai
Mode  :: enum u8 { LIGHT; DARK; }
Prefs :: struct @json(rename_all=camelCase) {
    font_size: int = 12;                // "fontSize"
    mode: Mode;                         // "DARK"
    theme: string = "plain"; @json(default,alias=skin)
    tags: [] string;         @json(skip_serializing_if=empty)
    cache: string;           @json(skip)
}

Profile :: struct @table(profiles) {
    id:     s64;                 @primary_key
    prefs:  Prefs;               @json
    backup: Orm_Nullable(Prefs); @json
    sizes:  [] int;              @json
}
```

It stores structs, with everything in them, fixed arrays, `[] T`, `[..] T`, strings, integers, `float32`, `float64`, `bool`, enums by name, `enum_flags` by number, and a `#type,distinct` as its base. A `using` member is an object under its own name, and an `Orm_Nullable` inside the JSON is an object with `value` and `has_value`. A [`Table(string, T)`](#tables-in-json) is an object, and an [`Orm_Json`](#json-of-any-shape) is any JSON. Pointers, procedures, `Any`, `Type`, unions, tables with other keys, 128-bit integers and `Apollo_Time` stop the build, with the member's name.

| Note | On | Meaning |
|---|---|---|
| `@json(rename=x)` | member | Its key. Quote a name with a comma or a space, as a JSON string: `rename="a, b"`. For the official compiler, write each space as `\u0020`: a note ends at a space there |
| `@json(alias=x)` | member | One more key to read it from. Repeatable |
| `@json(default)` | member, struct | May be missing, and then keeps its initializer. Without it, a missing key is an error, so give it to a member you add to a struct that's already stored |
| `@json(skip)`, `skip_serializing`, `skip_deserializing` | member | Left out both ways, when writing, or when reading |
| `@json(skip_serializing_if=empty)`, `=zero`, `=null` | member | Left out when it's an empty string, array or table, a zero, or an `Orm_Json` that is null, and reads back as that. A filter sees NULL |
| `@json(as_number)` | enum member, or array or table of them | Stored as the number |
| `@json(rename_all=rule)` | enum member, or array or table of them | The case of the enum's names: `DARK_MODE` as `dark-mode` with `kebab-case`. If two get the same name, the build stops. The rules are those below |
| `@json(flatten)` | struct member | Its members go into the object around it |
| `@json(rename_all=rule)` | struct | `camelCase`, `snake_case`, `kebab-case`, `PascalCase`, `SCREAMING_SNAKE_CASE`, `SCREAMING-KEBAB-CASE`, `lowercase` or `UPPERCASE` |
| `@json(deny_unknown_fields)` | struct | An unknown key is an error. Otherwise it's passed over |
| `@json(transparent)` | struct with one member | Stored as that member, without an object. So it has no other option, and its member none about a key |

Options combine with commas. An option that isn't in the table, or that is for another kind of member, stops the build. `@json` on the column itself takes none.

- **What can't be read is an error** that names the place: `profiles.prefs: the JSON could not be read as a Prefs: prefs.fontSize: expected an integer, not a string (at byte 12)`. Reading is strict: no comments, trailing commas or bad UTF-8, no key of the struct twice, and at most 256 levels. Keys the struct doesn't have are passed over, repeated or not, unless it's `deny_unknown_fields`.
- **Every finite float comes back to the bit,** except that `skip_serializing_if=zero` leaves out -0 too, which reads back as 0. NaN is stored as `null`, and `null` reads as NaN where a float belongs. JSON has no infinity, so storing one is an error.
- **In a filter, a value inside the JSON is compared as it's stored there:** an enum by the name its note gives it, and an `Orm_Id` by its key. A column that is one number, text, bool or enum, such as `count: u8; @json`, is that value wherever it stands in a filter, an order or a `select_value`. A larger one can't be compared or ordered whole, and `select_value(db, string, T, #code it.prefs)` gives its JSON text. In `sql("...")`, `%(it.count)` is the column, so its JSON text.
- **A `float32` inside JSON is stored as its shortest decimal, such as 0.1,** where a `float32` column has 0.10000000149011612. So a filter compares it with a `float32`, whole numbers of at most 16 bits, and literals that are one, and with nothing else: not with a `float64`, nor with a column that isn't a `float32` inside JSON too. `it.prefs.scale * 2` and sums count with the decimals.
- **A `u64` inside JSON keeps all its values, but SQLite has no integers of 2^63 or more,** so a filter that could find the wrong rows doesn't compile: a `u64` parameter or list, a literal or a constant of 2^63 or more, two `u64` with each other, counting with one, as in `it.prefs.size + 1` or `it.prefs.size & 2`, ordering by one, `min` and `max`, and `enum_flags`, or an enum with `as_number`, with a value of 2^63 or more. Compare with an `s64`, as in `it.prefs.size > cast(s64) size`, which is right whatever is stored.
- **`update_where` and the `set` of an `upsert` store a whole `@json` column as JSON,** from a value in your code or another `@json` column of the same type. To change a part of it in place, use `sql("json_set(...)")`.
- **What's in a union,** which only a `skip` member can be, is neither copied with the row nor freed.
- **Bytes in a string that aren't UTF-8** are stored as U+FFFD, since JSON can't hold them. Use a `[] u8` column for those.

### JSON of any shape

An `Orm_Json` holds whatever JSON is there, as a `@json` column or anywhere inside one. Its zero value is `null`. In an update, what it holds can be given to a column, as in `it.small = it.data.n`: a value that the member can't hold is an error, and for a blob or a codec the build stops. `it.data = it.data.part` stores that part. **A filter or an update can't count with it:** `it.data.n + 1`, `abs`, `sum` and the like stop the build, as it may hold a text, and SQLite counts with one as 0. Read the rows and count in your code, or keep the number in a `@json` struct or a column of its own.

```jai
Event :: struct @table(events) {
    id:   s64;      @primary_key
    data: Orm_Json; @json
}

event := find(db, Event, 1);
defer free_row(*event);                             // Frees everything in it.
name := json_find(*event.data, "user.name");        // Null if it isn't there.
if name print("%\n", name.text);
json_put(*event.data, "user.city", "London");
update(db, event);

rows := select(db, Event, #code it.data.user.city == "London" && it.data.tags[0] != null);
```

It's a struct to look at and change: `kind` (`.NULL`, `.BOOL`, `.NUMBER`, `.STRING`, `.ARRAY` or `.OBJECT`), `boolean`, `text` (a string, or a number's digits), and `items`, an array's items or an object's members, each with its `key`. So `for event.data.items print("% ", it.key);` lists the keys. These do the rest:

| Example | What it does |
|---|---|
| `data, problem := parse_json("{\"tries\": 2}");` | JSON text as a value. `problem` is "", or says what's wrong and where |
| `data := make_json(prefs);` | Anything a `@json` member can be as a value: a string, a number, a struct. A constant of 2^63 or more needs its type: `make_json(cast(u64) TOP)` |
| `text := json_to_string(data);` | Its JSON text, in temporary storage |
| `item := json_find(*data, "windows[2].title");` | A pointer to what's there, to read or change, or null. Quote a key with anything but letters, digits and underscores, as JSON does: `"\"my key\".size"` |
| `tries, problem := json_as(item.*, int);` | A value as a type of your own, by the rules and notes above |
| `problem := json_put(*data, "user.city", "London");` | Puts anything `make_json` takes, or an `Orm_Json`, there, and frees what was. Makes the objects on the way. An index one past the end adds to an array |
| `was_there := json_drop(*data, "user.city");` | Takes a member or an item out, and frees it |

- **It's owned like the rest of a row.** `free_row(*event)` frees what's in it, and in an `each` it's borrowed. What `parse_json`, `make_json` and `json_as` return is yours: `free_row(*data)` frees that too, or write `parse_json(text,, temp)`. `json_put` copies what it's given, and allocates where the value is. If you change the members yourself, what you put there has to come from the same allocator as the rest.
- **What was stored stays as it was:** the order of the keys, the same key twice, and the digits of every number, so `1.50` stays `1.50` and an integer of any length is kept. `json_find` and filters take the first of two members with the same key. Only spaces and the way a string is escaped can change.
- **In a filter, write the path as if it were a struct,** with brackets for an item or a key that isn't a name: `it.data.tags[0]`, `it.data["my key"]`. The key or index has to be written there. What's found has no type, so it's compared as it's stored, and 5 isn't equal to `"5"`. It compares with numbers, text and bools, as SQLite has them: `true` is 1 and `false` is 0, so `it.data.on == true` also finds the number 1. An array or an object is its text, so `[1,2]` is equal to the string `"[1,2]"`. Any text is greater than any number, so `it.data.size > 5` finds every string there too: add `it.data.size < ""` to leave them out. `== null` is for a JSON null and for nothing there at all. A `u64` can't be compared, as above, and an integer of 2^63 or more that is stored there counts as the nearest float, so don't use `&` or `%` where there may be one.

### Tables in JSON

A `Table(string, T)` from the `Hash_Table` module is an object with its keys, for any `T` that could be a `@json` member, another table too:

```jai
#import "Hash_Table";

Service :: struct @table(services) {
    id:     s64;                @primary_key
    limits: Table(string, int); @json
}

service := find(db, Service, 1);
defer free_row(*service);                                // Frees the table, its keys and its values.
table_set(*service.limits, copy_string("memory"), 512);  // `free_row` will free the key, so it needs one of its own.
update(db, service);

rows := select(db, Service, #code it.limits["cpu"] > 3);
```

- **The keys are stored in the order of their bytes,** so the same content is always the same text. Jacket's own JSON module writes them in the order they happen to have in memory, which depends on the table's size and what went in first. A row that it wrote reads the same, but its text may change the next time it's stored. Reading and filters don't depend on the order.
- **A key has to be UTF-8,** or the row isn't stored: JSON has no form for other bytes, and two such keys would become one.
- **Of two members with the same key, the last one counts** when a row is read. A filter finds the first. A table is stored with each key once, so only JSON from elsewhere can have two.
- **`table_remove` doesn't free the key or the value it takes out,** and `table_set` on a key that's there doesn't free the old value, or the key you gave it. That's how the module works, so free those yourself where they're strings or hold any.
- **A table made by hand** is freed with the module's `deinit`, or with `free_row` if its keys and values are all allocated.

### Reading and writing

```jai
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

### Who owns what

| API | Rows | Strings, blobs | Lifetime |
|---|---|---|---|
| `select`, `find`, `find_where`, `insert`, `upsert`, `select_value`, `select_values`, `fetch`, `fetch_one`, `fetch_value`, `fetch_values`, `query`, `select_dynamic`, `load_many`, `load_one`, `load_through`, `migration_status`, `plan_schema`, and the binding's `query_all`, `query_row`, `query_value`, `copy_row` | `context.allocator` | `context.allocator` | Until you free them |
| `each` | One, on the stack | **Borrowed** from SQLite | Until the next iteration |
| `read_model`, and the binding's `column`, `row_as` | Yours | **Borrowed** from SQLite | Until the next `step` |
| `Sqlite_Error.message`, `error_text`, `expanded_sql`, `to_sql`, `filter_sql`, `plan_as_sql` | | Temporary | Until temporary storage resets |

That's one rule across both layers: data you asked for comes from `context.allocator`, text for display is temporary, and what's read in place is borrowed.

Free with `free_rows(rows)` or `free_row(*row)`, which belong to the binding and work on rows from either layer, under the allocator the rows were made with. A string or blob from `query_value`, `select_value` or `fetch_value` is `free` or `array_free`, and so is the text of an `Orm_Id(T, string)` from those, `free(id.value.data)`. A list from `select_values` or `fetch_values` is `free_values`. `free_row` is safe twice, and on a row that wasn't found. `free_loaded(*loaded)` and `free_plan(*plan)` remember their allocator. Members marked `@ignore` are neither copied nor freed. Or don't free at all:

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
ids, err5 := fetch_values(db, s64, "select id from users where age > ?", min);    // One column, every row. free_values(ids).
```

Orm_Columns map by name, once per statement, in any order, following `@column`. A result column with no member, or a member with no result column, is an error, and `allow_extra = true` ignores extra columns. So is the wrong number of arguments, which SQLite would otherwise read as NULL. Arguments can be `Orm_Nullable`, `Orm_Id`, and distinct types.

With holes, where each value is written in the SQL and still bound:

```jai
rows, err := query(db, User, "select * from users where age > %min and name like %who");
rows, err = query(db, User, "select * from users where age > %(min + 1) and age %% 2 = 0");
```

`%%` is a percent sign, so SQL's modulo is `%%` here, and inside `'...'` a `%` is just text. Holes and arguments after the SQL don't mix. Jacket expands the holes itself (`@Interpolates`), and only in SQL written in the call to `query`, not in a constant or through `#bake_arguments`. Without Jacket, code in this module expands them instead; it's tested on Jacket, and hasn't been run with another compiler.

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
    _, e2 := insert_id(db, Line.{order = id_of(order)});
    if e2.kind { err = e2; break; }
    if nothing_to_do return;            // `return` rolls back too.
}                                       // The end commits. `continue` ends the body, so it commits too.
if err.kind print("not saved: %\n", err.message);
```

To leave it from a loop inside, give it a name: `for tx: transaction(db, *err)`, and `break tx;`.

A statement's failure doesn't end a transaction by itself: check each one and `break`, as above, or what came before it still commits.

So a body that drops the error of an ORM write doesn't compile:

```
main.jai:12:9: error[metaprogram-report]: `insert_id` in a `for transaction` body: nothing looks at its error. If it fails,
the rest still commits. Check it: `value, e := insert_id(...); if e.kind { err = e; break; }`. If a failure here really
doesn't matter, say so: `unchecked_write(insert_id(...))`.
```

**The check is a help, not a promise.** It follows names through the text of the body, so it can miss a write: [what it can't see](#what-the-check-cant-see) lists what's known. With the official compiler it doesn't run at all.

The writes are `insert`, `insert_id`, `upsert`, `insert_many`, `insert_or_ignore`, `update`, `update_where`, `update_all`, `delete`, `delete_by_id`, `delete_where`, `delete_all`, `create_table`, `create_tables`, `migrate` and `apply_plan`, anywhere in the body, including nested blocks, loops and `defer`.

| In a body | |
|---|---|
| `insert_id(db, x);` | Refused |
| `id := insert_id(db, x);`, `insert_id(db, x).value` | Refused: the value is taken and the error dropped |
| `ifx c then update(db, x) else update(db, y);`, `_ = update(db, x).kind;`, `_ = (ifx c then update(db, x) else update(db, y)).kind;` | Refused |
| `id, _ := insert_id(db, x);`, `_ = update(db, x);` | Refused |
| `_, e := insert_id(db, x);` and `e` never mentioned again, or only as `_ = e;`, `_ := e;` or `_ = e.kind;` | Refused |
| `_, e = insert_id(db, x); _, e = insert_id(db, y);` with no look between | Refused |
| `for rows { _, e = insert_id(db, it); }` with `e` declared outside and no look inside the loop | Refused |
| `_, e := insert_id(db, x); if e.kind { err = e; break; }`, at any depth | Fine |
| `e := update(db, x);` and any later mention of `e`, `if update(db, x).kind break;`, `report(update(db, x));`, `return update(db, x);` | Fine |
| `_, err = insert_id(db, x);`, or into a member or an element | Fine: passed on |
| Reads: `select`, `find`, `count` and the rest | Fine: a failed read writes nothing |
| `unchecked_write(insert_id(db, x));` | Fine: you said so |

`unchecked_write` is the one way to say a failure really doesn't matter, and it's easy to search for. It hands back the call's first result, which stays yours: a row from `insert` or `upsert` has to be kept and freed, `kept := unchecked_write(insert(db, x)); defer free_row(*kept);`, so that call alone doesn't compile, and nor does `_ = unchecked_write(insert(db, x));` or an `ifx` that drops one. It takes a call with a result, as every ORM write has, and doesn't compile on a procedure returning nothing. `, _` isn't a way to say it, as it's what people type to quiet a compiler. Without `unchecked_write`, the only way to mean it would be an empty `if e.kind {}`, which says it less clearly.

Your own procedures are left alone, even with the same names: `update(*state, dt)` is fine, since the check also looks for a database as the first argument. A procedure of yours named like an ORM write and taking a `Sqlite_Db` first is treated as one. A test fails if a public procedure taking a database is in neither the list of writes nor the list of those that don't write, so a new one can't be forgotten.

#### What the check can't see

**With the official compiler, nothing is checked:** its syntax tree doesn't say what a name in the body was declared as. A warning says so when you build. Look at the error of every write yourself.

It reads the body as written. It's a check for a common mistake, and doesn't prove a transaction is right.

- **A procedure called from the body can still hide a failure.** If `add_tag(db, x)` calls `insert_id` and ignores the error, the body compiles, and the rest commits. The same goes for code from `#insert` or a macro, a procedure pointer, and a `#bake_arguments` that fixes the database. If a helper can fail, have it return the error, and check that.
- **A database whose type can't be worked out isn't recognised, so a write on it isn't refused.** The check prefers that to refusing code that has nothing to do with it. It can tell the block's own iterator; a variable declared in the body with a type or from a plain value, as in `local := db`, `p := *db;` then `p.*`, or `ifx c then a else b`; an item of an array in a loop, and its `it_index`; a local procedure's parameter; and a name a `using` brings in from a variable holding a struct, or a pointer to one. It can't tell a member or element of one, as in `holder.db` with `holder` declared in the body, or the first name of `local, e := open_database(...)`.
- **A `using` whose names it can't list makes them all unknown.** That's a `using` with `only`, `except` or `map`, a `using` of a type, as in `using Kind;` for an enum's values, or of something whose type it can't work out, such as the item of a loop over something other than an array. In its scope, any name it could bring in is taken for unknown, even the block's own `it`: `using thing; insert_id(it, x);` compiles. A `using` it can list, such as `using holder;` with `holder: Holder` holding `db: Sqlite_Db`, is followed, so `insert_id(db, x);` after it is refused.
- **Raw SQL isn't covered, including the ORM's own.** `exec` and `query_*` belong to `sqlite`, and the ORM's `fetch`, `fetch_value` and `query` take SQL that can write just as well, as in `insert ... returning id`. None of them is taken for a write, so an unchecked `exec(db, "insert ...")` or `fetch_value(db, int, "insert ... returning id")` in a body compiles, and if it fails, the rest still commits.
- **Any mention of the variable counts as looking.** `if e.kind {}` passes, and so does a look in only one arm of an `if`. It doesn't follow every path. So do `e.kind = .NONE;`, which wipes the error, `_ = e.kind == .NONE;`, and copying it, `e2 := e;`, with the copy never looked at. Taking its address, `p := *e;`, counts as passing it on.
- **An error stored outside the body counts as passed on,** in a variable declared outside the block, a member or an element, as what happens after the block can't be seen. Only `break` and `return` stop the commit, so setting `err` without a `break` still commits what the body did.
- A write followed at once by `break` is refused like any other, although the rollback makes the failure harmless. Check it anyway, or use `unchecked_write`.

`transaction` takes the write lock at the start, waiting up to the busy timeout. Inside another transaction it becomes a savepoint, so an inner `break` undoes only the inner body. A failed commit lands in `err`, and is rolled back.

That's why it isn't SQLite's default. A deferred transaction that reads and then writes can't wait for the lock it needs: SQLite fails it at once with `.BUSY`, whatever the timeout, as its snapshot may be stale. With four threads doing that on one WAL file and a 5-second timeout, about 250 to 350 of 400 transactions failed from one run to the next, and none with the lock taken first. So for a transaction that only reads, and shouldn't hold up writers, say `mode = .DEFERRED`. On a connection under `PRAGMA query_only`, you must: the default gives `.READONLY`, as taking the write lock is what that pragma refuses.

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

`groups` lines up with the parents, and a parent with no children has an empty slice. `load_many` also takes `where` and `order_by`, which apply within each parent.

A many-to-many is an ordinary join model, and `load_through` reads across it:

```jai
Book_Tag :: struct @table(book_tags) @primary_key(book,tag) { book: Orm_Id(Book); tag: Orm_Id(Tag); }

tags, err := load_through(db, books, Book_Tag, Tag);    // Two statements, however many rows.
defer free_loaded(*tags);
for b, i: books  for tags.groups[i]  print("% is %\n", b.title, it.name);   // groups[i] holds pointers into tags.rows.
```

A tag on many books is one row. `order_by` orders the join model, and so each group: a playlist's position, say. If both foreign keys point at one model, name them: `parent_key = #code it.from_song, child_key = #code it.to_song`.

A loop that calls `find` per row is plain to see, and allowed. On SQLite it costs about 3x rather than orders of magnitude, since a query is a function call and not a round trip. `count_statements` shows the difference.

### Filters built while running

For search forms, where which conditions apply isn't known until then. Everything else should use `#code`, which checks more and costs nothing when running.

```jai
Users: Orm_Columns(User);
q := Users.age > min;
if name q = q & (Users.name == name);                    // Parentheses: `&` binds tighter than `==`.
rows, err := select_dynamic(db, User, sorted(q, Users.age, .DESC));
// also: any_of(a, b), all_of(a, b), not_of(q), is_null(Users.nick), matches(Users.name, "a%"), contains_text(Users.name, typed), is_in(Users.age, ages), limited(q, 10, offset = 20)
total, err2 := count_dynamic(db, User, q);               // How many in all, ignoring limited, for a page's total.
```

`Users.age > "x"` and a condition on the wrong table don't compile. No condition is `.MISUSE` rather than every row: `every_row(User)` says you mean that. A form usually starts there and adds what was filled in:

```jai
q := every_row(Doc);
if title   q = q & contains_text(Docs.title, title);
if tag     q = q & sql_condition(Doc, "id IN (SELECT doc FROM doc_tags WHERE tag = ?)", tag);
```

`sql_condition` is raw SQL for what columns can't say, such as a condition on another table. Write plain `?`, one for each argument: the wrong number is `.RANGE`, and `?1` or `:name` is `.MISUSE`, as they can't survive being joined to other conditions. Arguments can be numbers, text, blobs, bools, `Orm_Id`, `Orm_Nullable`, `Apollo_Time` and distinct types of those; anything else is `.MISUSE` when the query runs. Its text is yours, so don't build it from what the user typed; their values go in as arguments.

### Partial rows

```jai
Contact :: Orm_Partial(User, "id, email");
rows, err := select(db, Contact, #code it.age > 3);      // Reads only those columns, and can filter on any.
err = update(db, Contact.{id = 1, email = "new"});       // Writes only those columns.
```

An `Orm_Partial` needs the key to `update`, and can't `insert`. A typo in the field list is reported where it's first used. Its members say what's read and written, not what can be looked at: a filter or order can use any column of the table, checked as usual, as in `select(db, Contact, #code it.age > 3)` above, and `Orm_Columns(Contact)` has every column of the table too. `load_many`'s `where` and `order_by` are the exception, and see only the child's members.

### Migrations

**Files you can read are the recommended path.** Numbered files are embedded at compile time, so nothing is needed on disk when the program runs:

```jai
MIGRATIONS :: #run load_migrations("db/migrations");      // Relative to this file. 0001_create_users.sql, and so on.

applied, err := migrate(db, MIGRATIONS);                  // Runs what's new, in order.
states, err2 := migration_status(db, MIGRATIONS);         // PENDING, APPLIED, MODIFIED, MISSING, OUT_OF_ORDER.
```

Each file runs in one `BEGIN IMMEDIATE`, and rolls back whole on failure, along with any code given for it (below). They're forward-only, with no down files. A ledger table, `orm_migrations`, records a digest of each, and `migrate` refuses to start if a file changed after it ran (`migration 0002_age.sql was edited after it ran`), if one this program doesn't have has run, or if a new one sorts before one that has. Racing connections each take the lock and look again, so a migration runs once. The others wait for their busy timeout, 5 seconds unless you gave `open_database` another, and then fail with `.BUSY`, having changed nothing. A migration of many rows, or a busy disk, can take longer: give `busy_milliseconds = 60000` where that may be. A bad file name or repeated number is a compile error.

`-- orm: foreign-keys-off` among the comments at the top of a file turns foreign keys off around its transaction, which is what it takes to [make a table again](#making-a-table-again), and checks them before committing. Without it, dropping a table that rows of another one refer to is an error, and nothing is changed: SQLite would delete those rows, or empty their references. **That's the only guard.** `INSERT OR REPLACE` and `REPLACE INTO` replace a row by deleting it, and with it the rows that refer to it, `UPDATE OR REPLACE` likewise. A `DELETE` does as it says, and what the code of a migration does isn't looked at. A line of this kind that isn't read, for where it is or how it's written, is an error too. `-- orm: no-transaction` runs it outside a transaction, where a failure may leave it half done.

Some changes need your program, such as filling a new column by a rule that isn't SQL. Give the code to `migrate`, and it runs in that migration's transaction, after its SQL:

```jai
fill_sort_keys :: (db: Sqlite_Db) -> Sqlite_Error { ... }    // Runs SQL through db. Return an error to undo the migration.

applied, err := migrate(db, MIGRATIONS, code = Orm_Migration_Code.[.{3, fill_sort_keys}]);
```

Migration 3 still needs its numbered file, which marks its place in the order and may be only a comment. The digest covers the file, so changing the procedure later isn't noticed. Keep such a procedure working against the schema as of its migration: it shouldn't use the models, which describe the latest one. `check_migrations` replays the SQL alone.

**Back up the database before you change the schema of one with data you need.** `backup(source, destination)` copies it while it's in use. No database of anybody else has been through this yet.

**A plan says what the database lacks.** It compares the models with a live database, and changes nothing:

```jai
plan, err := plan_schema(db, SCHEMA);
defer free_plan(*plan);
for plan.steps print("% %\n  %\n", it.kind, it.note, it.sql);
//   ADD_COLUMN    ALTER TABLE "accounts" ADD COLUMN "age" INTEGER NOT NULL DEFAULT 18
//   CREATE_INDEX  CREATE INDEX IF NOT EXISTS "accounts_age_idx" ON "accounts"("age")
//   RENAME_COLUMN from mail. ALTER TABLE "accounts" RENAME COLUMN "mail" TO "email"
//   DROP_COLUMN   column bio would be dropped, losing its data
//   REBUILD       accounts: nick becomes nullable. It has index accounts_by_nick
//   BLOCKED       nick is NOT NULL with no @default, so existing rows would have no value

err = apply_plan(db, plan);                               // Adds tables, columns and indexes.
text := plan_as_sql(plan);                                // Or a migration file. Review it, and commit it.
err = check_schema(db, SCHEMA);                           // An error unless they match. Cheap enough for startup.
```

**`apply_plan` only adds:** tables, columns and indexes, in one transaction. A plan with anything else in it changes nothing. It's never run for you: there's no automatic sync at startup. A column isn't added where a view or a trigger might notice it, such as one with `select *`. It goes by the words of those that name the table, so it may stop for a harmless one: write the `ALTER TABLE` from the plan's note in a migration then. What fails, such as an index whose name another table has, adds nothing. It can't look at the SQL in your programs: in `owner IN (SELECT owner FROM u)`, the inner `owner` is the outer table's until `u` gets a column of that name. Write `u.owner`.

A plan is for the schema it was made from. If that has changed since, `apply_plan` changes nothing. Make a new plan.

Everything else goes into a migration that you've read. `plan_as_sql` has the statements for a renamed or dropped column and a changed index. SQLite itself changes the indexes, triggers and views that name a renamed column, and refuses to drop one that they use.

It compares what SQLite stores, not what your program means by it. A `u8` that was an `s64`, seconds that become milliseconds, or an enum whose numbers are given out anew are no change to it. Nor is an integer that becomes a `bool`: 5 reads as true then, and `it.on == true` doesn't find it. It doesn't change or drop a table removed from your models, leaves alone indexes it doesn't know, and doesn't compare `CHECK` constraints, but for one that [it made itself by mistake](#breaking-changes).

#### Making a table again

SQLite can't change a column's type, `NOT NULL` or default in place, nor a key or a unique constraint. The table has to be made again, and its rows copied. A plan says `REBUILD` then, with the reasons, the model's table, and the indexes and triggers that go with the old one. The rest is yours to write. The file that `plan_as_sql` makes fails until you've written it.

Here `nick` becomes nullable, in a table with an index, a trigger, a view, a full-text index (FTS5) and other tables that refer to it:

```sql
-- orm: foreign-keys-off
PRAGMA legacy_alter_table = ON;
CREATE TABLE accounts_new (id INTEGER PRIMARY KEY, email TEXT NOT NULL, nick TEXT) STRICT;
INSERT INTO accounts_new (rowid, email, nick) SELECT rowid, email, nick FROM accounts;
DROP TABLE accounts;
ALTER TABLE accounts_new RENAME TO accounts;
CREATE INDEX accounts_nicked ON accounts(email COLLATE NOCASE DESC) WHERE nick <> '';
CREATE TRIGGER accounts_logged AFTER INSERT ON accounts BEGIN INSERT INTO log (what) VALUES (new.email); END;
PRAGMA legacy_alter_table = OFF;
```

- **The line at the top** keeps the rows of other tables: with foreign keys on, dropping the old table would delete those with `on_delete(cascade)`. They're checked before the commit. Several tables can be made again in one file. This guard is `migrate`'s: if you run the SQL yourself, with `exec` or the `sqlite3` program, nothing checks that line.
- **`legacy_alter_table`** keeps views and references as they are, while the table has another name.
- **The new table** is the one in the plan, under another name, with what the model can't say: your own `CHECK` and `COLLATE`, generated columns, a foreign key of several columns, `DEFERRABLE` and `ON CONFLICT`. `SELECT sql FROM sqlite_schema WHERE name = 'accounts'` shows the old one, so go through it word by word. Leave generated columns out of the `INSERT`.
- **`rowid` is copied by name,** as a full-text index and anything else that holds rowids would point at other rows otherwise. An integer key is the rowid, so leave it out beside it. A table `WITHOUT ROWID` has none.
- **Indexes and triggers go with the old table.** `SELECT sql FROM sqlite_schema WHERE tbl_name = 'accounts' AND type IN ('index', 'trigger')` shows them all, with their `WHERE`, `COLLATE` and `DESC`. Those of a `@vector` member are among them. A `TEMP` trigger belongs to one connection and isn't: make it again where you made it.
- **The statistics of `ANALYZE`** for the table go too. Run it again if you use it.
- **If it has `AUTOINCREMENT`**, keep the word, and carry the last id over before the `DROP TABLE`:

  ```sql
  DELETE FROM sqlite_sequence WHERE name = 'accounts_new';
  INSERT INTO sqlite_sequence (name, seq) SELECT 'accounts_new', seq FROM sqlite_sequence WHERE name = 'accounts';
  ```

Try it on a copy of the database first, and compare the rows. A migration that fails changes nothing.

**A column that changes its type.** A copy would keep the old values under the new type. So add a column, fill it, and give it the old one's name. Here an enum gets `@as_text`:

```sql
ALTER TABLE customers ADD COLUMN level_name TEXT NOT NULL DEFAULT '';
UPDATE customers SET level_name = CASE level WHEN 0 THEN 'LOW' WHEN 1 THEN 'HIGH' END;
ALTER TABLE customers DROP COLUMN level;
ALTER TABLE customers RENAME COLUMN level_name TO level;
```

A number without a name becomes NULL there, and the migration fails. If the old column has an index, the `DROP COLUMN` fails: `DROP INDEX` before it, and make the index again at the end. `check_schema` still finds the `DEFAULT ''`. If you need it to pass, make the table again as above, and convert in its `SELECT`.

**A reference to another key,** as when `teams` gets an `id` and `players.team` was its code. Make both tables again, and join them by the old key. Copied as they are, the old keys can be taken for other rows' new ones:

```sql
-- orm: foreign-keys-off
CREATE TABLE new_teams (id INTEGER PRIMARY KEY, code TEXT NOT NULL UNIQUE, name TEXT NOT NULL) STRICT;
INSERT INTO new_teams (code, name) SELECT code, name FROM teams;
CREATE TABLE new_players (id INTEGER PRIMARY KEY, name TEXT NOT NULL, team INTEGER NOT NULL REFERENCES new_teams(id) ON DELETE CASCADE) STRICT;
INSERT INTO new_players (id, name, team) SELECT p.id, p.name, t.id FROM players AS p LEFT JOIN new_teams AS t ON t.code = p.team;
DROP TABLE players;
DROP TABLE teams;
ALTER TABLE new_teams RENAME TO teams;
ALTER TABLE new_players RENAME TO players;
```

This one has no views, indexes or triggers to keep. With some, drop them first and make them again at the end.

**A table that gets another name.** A struct with another `@table` is a new table to a plan, without rows, and the old one stays as it is. The plan's note lists the tables without a model. `check_schema` fails before the new table is made, and not after. So rename it in a migration before any plan makes the new one. References to it follow:

```sql
ALTER TABLE "clients" RENAME TO "customers";
```

### Limits

- `Calendar_Time`, and storing dates as text, aren't supported. Use `Apollo_Time`, or a distinct `s64` of unix seconds.
- A foreign key from an `Orm_Id(T)` needs `T` to have a one-column integer or text key. Composite foreign keys are raw SQL.
- `@vector` models need an integer key.
- `@as_text` enums can't be used with `in`.
- `coalesce(it.owner, id)` with an `Orm_Id` of your own stops the build. Write `it.owner == id || it.owner == null`, or `sql("...")`.
- A filter that needs a subquery or a join is raw SQL, through `fetch` or `sql("...")`, or `sql_condition` when building one at run time. So is a `GROUP BY`: `fetch` into a struct with a member per result column, and `fetch_checked` checks that while compiling.
- Full-text search is SQL too: create the FTS5 table and its triggers in a migration, and read through `fetch`, or `sql("%(it.id) in (select rowid from notes_fts where body match %q)")`. Quote a user's words as FTS5 strings, or a word like `AND` is an operator.
- The `for` iterators `each` and `transaction` need a plain import, or a local `using`. Every other name stays out of your way: types carry the `Orm_` prefix, so a program can declare its own `Id`, `Nullable`, `Database` or `Migration`.
- With the official compiler, write a `sql_condition` with variables of your own on a line before the call that takes it, `q := sql_condition(T, "n = ?", n);`. Written into the call, the build can stop with "Undeclared identifier".
- **With the official compiler, a named constant below zero stops the build** in a filter, `find`, `delete_by_id` or `sql_condition`, as `LAST :: -1` can't be told from a constant of 2^63 or more there. Write the number itself, or use a variable. In a dynamic filter, use a variable.

Compile errors land on your line, except one kind: a mistake **inside** a parameter expression that isn't an unknown name, such as `it.id > foo("x")` where `foo` takes an int. That one is reported in `<#insert at .../crud.jai>`, with your expression quoted and `foo`'s declaration as a note.

### Breaking changes

**Changed after 3.54.1-1:** everything below. Some of it makes a build stop, some changes what a program finds or stores, and some says how to find rows that were stored or deleted wrongly. [Some names of the binding](#the-bindings-api) have changed too.

- **Two models could be mixed up while compiling,** if a program asked for SQL in `#run` with `,, temp`, as in `schema_sql(SCHEMA,, temp)`. A table could then get another's columns. `check_schema(db, SCHEMA)` says whether one did.
- **A `for transaction` body with an unchecked ORM write no longer compiles.** See [Transactions](#transactions). That includes `x := insert_id(...)` and `x, _ := insert_id(...)`. Check the error, or wrap the call in `unchecked_write` if a failure really doesn't matter. In this repository it took 15 changed writes in tests and 8 in examples and doc examples, and none of those needed its logic changed.
- **`transaction(db, *err)` now takes the write lock at the start.** It was `.DEFERRED`. A read-only transaction should say `mode = .DEFERRED`, or it holds up writers, and under `PRAGMA query_only` it fails with `.READONLY`.
- **`Orm_Id` has a second parameter, `Key`, defaulting to `s64`.** `Orm_Id(T)` means what it did. A procedure of yours taking `Orm_Id($T)` won't match `Orm_Id(T, string)`: write `Orm_Id($T, $K)`.
- **`id_of` and `insert_id` return `Orm_Id(T, key type)`**, which is the same type as before for an integer key.
- **`select_dynamic` refuses the wrong number of parameters,** with `.RANGE`. It's reachable only through `sql_condition` or an `Orm_Expr` built by hand.
- **`every_row(T) | x` is every row, and `every_row(T) & x` is `x`.** Both used to fail as SQL.
- **An `Orm_Partial` can filter on columns it doesn't hold.** That used to stop the build. A column the table doesn't have still does.
- **`insert_id` won't compile for a key the database makes** with `@db_default`, unless it's a rowid. It used to return an empty key.
- **`@json` uses the ORM's own JSON code,** not Jacket's `Extensions/Json`. For the types and options above, what that stored still reads, and new text is the same. These no longer compile inside a `@json` member, and unless it says otherwise, rows that hold them have to be rewritten by a program that still can read them:
  - `Json_Value`. Use an [`Orm_Json`](#json-of-any-shape), which reads what was stored and writes the same text. So only the program has to change, not the rows.
  - A `Table` with keys that aren't strings. `Table(string, T)` works as before, but with its [keys in order](#tables-in-json).
  - `@json(with=...)`, which is how `Time` and `Uuid` values went in as text. Store a `string`, or the struct itself.
  - Pointers, `Variant`, `Json_Maybe`, and `tag`, `content`, `untagged` and `tags`. `skip_serializing_if=null` is only for an `Orm_Json`.
  - Options that did nothing: any on the column itself, `as_number` and `rename_all` on a member that isn't an enum, `default=5`, any other option beside `transparent` or about the key of its member, and `@ignore`, which didn't keep a member out of the JSON. Write `@json(skip)`.
  - `skip_serializing_if` on a member whose initializer isn't empty or zero.
- **`update_where` and the `set` of an `upsert` used to store the plain value in a `@json` column.** A text such as `5`, `true` or `null` went in without its quotes, a `bool` as 0 or 1, and an enum as its number. Other text failed the column's check. A row like that can't be read, but for the enum's. To put them right, with the column's name for `c`:
  - text: `update t set c = json_quote(c) where json_type(c) <> 'text'`. Only a text that was itself a JSON string, quotes and all, can't be told from a good one.
  - bool: `update t set c = iif(c ->> '$', 'true', 'false') where json_type(c) = 'integer'`.
  - enum: the number reads, but filters look for the name. Read those rows and `update` them.
- **Filters on values inside JSON that could find the wrong rows no longer compile,** such as one with a `u64` parameter. A `delete_where` like that may have deleted too much: a `u64` of 2^63 or more was bound as a negative number. What was deleted can't be told from what is left.
- **A comparison of a whole `@json` column used to compare its text,** so `==` with a text or an enum never matched, and `!=` always did, in a `delete_where` too. It compares the value now, and one with a struct or an array doesn't compile. In a dynamic filter it's an error, for which there is `sql_condition`.
- **`rename_all` that gives two values of an enum one name stops the build,** as `lowercase` does with `Dark` and `DARK`. It stored that name for both, and read the first for either. Rows that had the second can't be told from the others. To go on, use another rule or `as_number`, after changing what is stored: `update t set c = json_set(c, '$.mode', 'DARK') where id in (...)`.
- **`coalesce`, `min` and `max` of an enum stored by its name** compare with the name. They compared with the number, so `coalesce(it.mode, a) == b` never matched, and an `update_where` that set such a column to one stored a number as text, which can't be read.
- **A `[N] T` column with `@json` had a check for the size of a blob,** so that inserts failed unless the text happened to be as long. A table made then still has it. Nothing changes it by itself, but `plan_schema` and `check_schema` see it now. [Make the table again](#making-a-table-again): the plan has it without that check.
- **Storing infinity through `@json` is an error.** It used to store `null`, and then the row couldn't be read.
- **A rebuild used to drop `AUTOINCREMENT`,** and `plan_schema` asked for one whenever an integer key was also `NOT NULL`, which Room writes. A table that lost it gives the ids of deleted rows to new ones. `select name, sql from sqlite_schema where type = 'table'` shows which have it. To give it back, create the table again with it in a migration, copy the rows, and put the highest id ever used into `sqlite_sequence`. If nothing recorded that id, use one safely above it.
- **A `u64` of 2^63 or more used to be compared and written as the negative number with its bits,** so `delete_by_id(db, T, big)` could delete the row with the id -1, and a list of them never matched a `@u64_bits` column. Now:
  - In a comparison it's the number it is: no integer equals it, and all are less. In a sum, or on a `@vector_filter` column, it's an error.
  - Written to an `s64` column with `update_where`, or the `set` of an `upsert`, it's an error that names the column. So is any number that doesn't fit the member, such as 300 in a `u8`, which used to be stored and left a row that couldn't be read.
  - A literal or a constant that doesn't fit stops the build.
  - Its bits are still used with a `@u64_bits` column, with `&` and `|`, and in raw SQL, as in `sql("%(it.n) = %big")` and `fetch`.
  - To find what was written wrongly, look for negative numbers where there should be none. `select id, n from t where n < 0` has them all, but only you can tell them from others.
- **A [codec](#codecs) that kept the string its `sql_decode` was given** had it point into freed memory as soon as the row was read, and an `update` of that row stored the garbage. It's copied now, and yours to free. A codec that made its own copy works as before. Rows that were damaged stay so: look for values your `sql_decode` wouldn't accept.
- **A `@default` on an `Apollo_Time` or an enum has to agree with its initializer** too, or the build stops. It wasn't checked, so `last_sync: Apollo_Time; @default(0)` stored 1969-07-20 through `insert`, which is what an `Apollo_Time` of 0 is, and 1970 through SQL. The table is right either way. `select count(*) from t where c = -14182941000` counts the rows that `insert` gave no time. If they should have the default, `update t set c = 0 where c = -14182941000`.
- **`any_of()` of no conditions matches no row,** as its comment always said. Alone it was `.MISUSE`, and joined to another condition, as in `q & any_of(..tags)` with no tags, a syntax error in the SQL. Where no tags should mean any tag, write `if tags.count q = q & any_of(..tags);`.
- **`check_migrations` compares unique constraints,** and what an index is on, where it only looked at the names of indexes. A model and migrations that passed may not now, and then the database is as the migrations made it: without the constraint, `insert_or_ignore` has stored duplicates, and an `upsert` on it fails. Look for them with `select a, b, count(*) from t group by a, b having count(*) > 1`, and add a migration that removes them and then rebuilds the table, which `plan_as_sql` writes. An index with a `WHERE`, or on an expression, may now be in the migrations alone.
- **A whole `@json` column used to be its JSON text in an order, `length`, `abs`, `sum`, `avg`, `min`, `max` and `select_value`.** So 10 came before 9, a text was two characters longer for its quotes, and `delete_where(db, T, #code length(it.name) > 4)` deleted "abc" too. It's the value now, or the build stops. `select_values(db, string, T, #code it.name)` gives a text without its quotes: take the `parse_json` out, if you had one. A dynamic filter `sorted` by one is an error.
- **`length` of a number, an enum or an array of numbers,** `sum`, `avg` and `abs` of text or of an enum that is stored by its name, and [orders that aren't the values' own](#filters) stop the build. They gave the number of digits or bytes, 0, and the alphabet's order. In a dynamic filter, `<` and `sorted` on such an enum are errors.
- **A `float32` column could get a number that no float32 is,** from `it.ratio = 0.1`, `it.ratio = it.ratio / 3` and the like in `update_where` and `upsert`, so `it.ratio == x` didn't find the row, not even with the `x` that was read from it. What is stored is rounded now. To put older rows right: `update t set ratio = ratio * 536870913.0 - (ratio * 536870913.0 - ratio)`, which leaves a float32 as it is. And `it.ratio == 0.1` never found one.
- **A `#type,distinct` of `u64` needs `@u64_bits`,** as a `u64` does, or the build stops. It was stored as its bits without a word. The note changes nothing in the table.
- **Two [codecs](#codecs) of different types can't be compared,** nor one after `coalesce` with a value of another type. No rows matched, or with `!=`, all.
- **`find` by key, `delete_by_id`, `limited` and `some` are macros,** to see a constant of 2^63 or more before it turns into a negative number. `delete_by_id(db, T, 0xffff_ffff_ffff_ffff)` deleted the row with the id -1. They can't be passed as procedures.
- **A `@u64_bits` column can't be ordered or counted with any more:** `<`, `between`, `min`, `max`, `order_by`, `sum`, `avg`, `abs`, `+`, `-`, `*`, `/`, `%` and `>>` stop the build, and in a dynamic filter `<` and `sorted` are errors. They took a number of 2^63 or more for a negative one, in a `delete_where` too. For a number that never gets there, use an `s64`: what is stored is the same, so only the member's type changes. `it.n += 1`, `|`, `~`, `<<` and an order under a mask, `(it.n & 7) > 1`, stop the build too. `(it.n & 4) != 0` works. The same goes for an `Orm_Id` of a row whose key is a `u64`, which has the key's bits: `delete_where(db, T, #code it.key < 5)` deleted the row with 2^64-1.
- **An update that gives a number the member can't hold is an error.** `it.small += 10` stored 260 in a `u8`, and then every `select` with that row failed. To find such rows: `select id from t where small not between 0 and 255`.
- **An enum value without a name isn't stored in a column of numbers.** `insert_id` and `update_where` took it, and then the row couldn't be read. An enum whose values start at 1 needs one before the row is inserted.
- **`apply_plan` only adds tables, columns and indexes,** and has no `allow` any more: write `apply_plan(db, plan)`. It also renamed and dropped columns and made tables again, and that could lose or change data without a word. Rows could belong to other parents after a key changed, an enum that got `@as_text` couldn't be read, hand-made indexes lost their `WHERE`, rowids changed under a full-text index, and a plan that was out of date dropped a column that had come since. Such steps are for a [migration](#making-a-table-again) now. If you used `.REBUILD` with 3.54.1-1, compare what it made with a backup.
- **A migration file that `plan_as_sql` wrote for a `REBUILD` with 3.54.1-1** has the same faults. One that has run stays as it is, or `migrate` refuses to start. If it hasn't run on a database with data you need, make sure of that first.
- **`migrate` refuses to drop a table that rows of another one refer to,** unless the file has `-- orm: foreign-keys-off` at its top. It deleted those rows. A line that begins with `-- orm:` and isn't read is an error now, for a file that hasn't run yet. It was passed over.
- **`@renamed_from` is refused where it can't be told what was renamed:** when the table or the model has both columns, as in a swap. Take the note out once the rename is done.
- **A NaN given to a filter is an error.** It's NULL to SQLite, so `it.d != x` and `!(it.d < x)` found no rows with one, where Jai has them true for each.
- **`length` of a text with a zero byte is an error.** It was the length up to there.
- **A `@u64_bits` column can't be compared with a signed or a float column,** or set from one: 2^64-1 was equal to -1. With another `u64`, a smaller unsigned member or the `Orm_Id` of a `u64` key it works.
- **A negative number is no `u64`.** With a `u64` key or a `@u64_bits` column, `find(db, T, n)`, `delete_by_id(db, T, n)` and `it.n == n` with an `n` of -1 found, or deleted, the row with 2^64-1, which has the same bits. A variable below zero finds none now, writing one is an error, and a constant stops the build. Where you keep such a key in an `s64` for its bits, give `cast,no_check(u64) n`. An `Orm_Id` has the bits of its row's key, and works as before.
- **A `@default` without a value used to do nothing.** It's the initializer now, so a table made before has no default there. `plan_schema` makes it again.
- **An index with a `WHERE` isn't the model's,** even with its name and columns, so `check_schema` fails for it and `plan_schema` has a `CHANGE_INDEX` that makes it one of all rows. Give your own another name to keep it.
- **`Orm_Col` has new members, `as_text` and `as_json`,** and `Orm_Expr` a new one, `problem`. Code writing them as positional struct literals needs updating.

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

The JSON code is part of the ORM, and only compiles for the types a model marks `@json`. With 50 such models, a debug build takes 0.3 s and the program is 5.4 MB. Running, with 500,000 rows of 8 columns and an optimized build (`-o`): `each` takes 143 ms against `row_as` at 158 ms, with its checks. In an unoptimized build it's 340 ms against 649 ms. `insert_many` was within 2% of hand-written binds when optimized, and 31% slower unoptimized. 200,000 lookups took 43 ms through the cache and 330 ms without.

### Vector members

A `[N] float32` with `@vector(N,cos)` or `@vector(N,l2)` isn't a column of the model's table. It lives in a vec1 table of its own, `<table>_<member>`, keyed by the row's integer key, and the ORM keeps the two in step:

```jai
#import "Basic";
#import "sqlite";
#import "sqlite/orm";
#import "sqlite/vector";

Doc :: struct @table(docs) {
    id:        s64;           @primary_key
    title:     string;
    year:      int;
    embedding: [384] float32; @vector(384,cos)
}

main :: () {
    enable_sqlite_vectors();                  // Before opening: vec1 must be on the connection.
    db := open_database("docs.db");
    defer close(*db);
    create_table(db, Doc);                    // docs, docs_embedding, and two triggers.

    doc: Doc;
    doc.title = "cats";
    doc.year = 2024;
    for * doc.embedding it.* = 0.01;          // Your model's output, in practice.
    insert_id(db, doc);

    query: [384] float32;
    for * query it.* = 0.02;
    since := 2020;
    hits, err := nearest_models(db, Doc, .embedding, query, k = 5, where = (#code it.year >= since));
    defer free_rows(hits);
    for hits print("% %\n", it.row.title, it.distance);
}
```

| Operation | What happens to the vector |
|---|---|
| `create_table`, `create_tables` | Creates `<table>_<member>` with the note's metric and a flat index (or `none`), only if it isn't there, so a trained index is never replaced. Adds a trigger deleting the vector with its row, and one moving it when the key changes |
| `insert`, `insert_id`, `insert_many` | Writes it in the same transaction as the row, under the row's key. A vector vec1 refuses, such as one holding NaN, undoes the row too, with a message naming the member |
| `update` | Replaces it. Through an `Orm_Partial` that holds the vector, too |
| `update_where`, `update_all` | `#code it.embedding = v` gives every matching row the vector `v`, a `[N] float32` or a slice of N, alongside any columns set in the same `#code`. Which rows match is decided before anything changes. The count is of matching rows. A wrong length or a NaN changes nothing. A filter can't compare a vector, and `upsert`'s `set` can't assign one |
| `upsert` | Replaces it by default. With your own `set`, a row that was already there keeps its vector, and a new row gets the one given |
| `delete`, `delete_by_id`, `delete_where`, `delete_all`, a cascade | The trigger deletes it. Rollback restores both |
| `find`, `select`, `find_where`, `each`, `load_many`, `load_one`, `select_dynamic` | Read it back, exactly. A row written without the ORM has no vector, and reading it is an error saying so |
| `fetch` | Needs a result column named as its column would be (`embedding`, or `meta_embedding` through `@flatten`), as for any other: `select d.*, v.vector as embedding from docs d join docs_embedding v on v.rowid = d.id`. `select * from docs` is an error, never a zero vector |
| `nearest_models(db, T, .member, query, k = 10, where = ALL_ROWS, candidates = 0, nprobe = 0)` | The k nearest rows that match `where`, as `[] Orm_Neighbor(T)` with `.row` and `.distance`. Distances are always recomputed from the stored vectors. `.member` may also be written `#code it.member`; a member inside a `@flatten` struct is named by its path, `#code it.meta.embedding`. `T` may be an `Orm_Partial` that holds the vector, with or without the key |
| `nearest_models_sql(T, .member, where)` | The SQL `nearest_models` runs, as a constant, to read or to `EXPLAIN QUERY PLAN` |
| `vector_table_name(T, .member)` | `"docs_embedding"`, for `train_vector_index`, `vector_recall` and your own SQL |
| `plan_schema`, `check_schema` | Plan a missing vector table as a `CREATE_TABLE` step. vec1's own tables are left alone: the planner compares only the model's table and the vector table's columns, and never rebuilds a virtual table, so a vector table whose `@vector_filter` columns differ is a `BLOCKED` step (see below). A rebuild of the model's table keeps the vectors and recreates the triggers |
| `check_model`, any ORM call | Reject a length that disagrees with the array, an element that isn't float32, a model without a one-column integer `@primary_key`, an unknown metric, `@vector` together with another storage note, two vector members that would share a table, and a misused `@vector_filter` |

The compile-time SQL checks (`fetch_checked`, `check_sql`, `check_migrations`) know vec1, so SQL using `docs_embedding` is checked like any other, and `check_migrations` reports a vector table the migrations never create, one whose columns differ from the model's `@vector_filter` columns, and, for a model with them, a missing `<table>_<member>_key` trigger. If the compile-time SQLite has no vec1, such as one built before it was added, SQL for models with `@vector` members is skipped with a warning on your line instead of failing; rebuild it with `tools/make_shared.jai`, or delete `.build`.

To make search approximate, train the vector table like any other: `train_vector_index(db, vector_table_name(Doc, .embedding))`. `nearest_models` then asks the index for `candidates` rows (10 * k by default) and keeps the k nearest by true distance. Measure what that costs with `vector_recall`, as below.

#### Filters during the search

By default `where` is applied after vec1 proposes a row: `nearest_models` joins each proposal to the model's table, checks `where`, and has vec1 keep proposing until k rows pass. That's exact on a flat index, but a filter that few rows pass makes vec1 propose, and the ORM join, many rows that are thrown away.

`@vector_filter` on a column puts a copy of it in each of the model's vector tables, as a vec1 metadata column, and `nearest_models` reads that copy in `where`, so vec1 compares it while it searches and only counts rows that pass:

```jai
Item :: struct @table(items) {
    id:        s64;           @primary_key
    category:  int;           @vector_filter
    lang:      string;        @vector_filter
    name:      string;
    embedding: [384] float32; @vector(384,cos)
}

hits := nearest_models(db, Item, .embedding, query, k = 10, where = (#code it.category == c && it.lang == "en" && it.name != skip));
```

What vec1 can do itself, and so what the ORM can hand it, is a comparison of one `@vector_filter` column with a value: `==`, `<`, `<=`, `>`, `>=`, `== null`, `!= null`, `is_same`, and `in(it.x, list)`, joined with `&&`. Here vec1 checks `category` and `lang`. Everything else is still applied afterwards, exactly as without the note: `!=` (vec1 has no not-equal), `||` between different columns, arithmetic such as `it.price + 1 > 2`, `like`, and any column without the note, such as `name` above. The answer is the same either way; only the work differs. To see which parts vec1 takes, run `EXPLAIN QUERY PLAN` on `nearest_models_sql(Item, .embedding, where)`: the vector table's line ends in `INDEX 5:P` followed by a letter per comparison vec1 makes (A is `=`, B `<`, C `>`, D `<=`, E `>=`, F `IS`, G `IS NULL`, H `IS NOT NULL`, I `IN`) and the metadata column's number in hex.

Measured on one AMD Ryzen AI MAX+ 395 core with AVX2, an optimized build (`-o`) and an in-memory database, averaging 20 queries for k = 10, one run each, so read them as a rough guide:

| Vectors | Rows passing the filter | `where` afterwards | With `@vector_filter` |
|---|---|---|---|
| 50,000 × 384, flat | 1% | 27 ms a query | 12 ms |
| 50,000 × 384, flat | 10% | 14 ms | 12 ms |
| 20,000 × 384, trained (PQ, 48 bytes), clustered synthetic data | 1% | 7.0 ms, recall@10 1.0 | 1.1 ms, recall@10 1.0 |
| 20,000 × 384, trained, the same | 10% | 1.5 ms | 0.9 ms |

The copies are kept in step by the database itself: inserts copy them from the row just written (defaults included), and a trigger, `<table>_<member>_key`, copies them whenever the row's key or one of them changes, whoever runs the UPDATE, so raw SQL, `update_where`, `upsert`, cascades and rollbacks all keep them right. vec1 compares the copies with SQLite's rules, without the column's type affinity, so a value compares as it is stored; the ORM's type checks already keep text from being compared with a number.

The note takes an integer, float, bool, string, enum (`@as_text` too), `Orm_Id` or `Orm_Nullable` of those; not the key, which is the vector table's rowid already; and a column whose name vec1 can use (letters, digits and `_`, and not `vector`, `distance`, `rowid`, `cmd` or `arg`: rename it with `@column`). vec1 allows 255 of them.

**Adding or removing a `@vector_filter` on a table that exists** changes the vector table's columns, and a vec1 table can't gain or lose columns. `plan_schema` and `check_schema` report it as a `BLOCKED` step rather than rebuilding the table, as with any virtual table. Remake it in a migration of your own, which keeps the vectors but not a trained index (train again afterwards), then run `create_table` or apply a plan to make the new trigger:

```sql
CREATE VIRTUAL TABLE items_embedding_new USING vec1(vector, category, lang);
INSERT INTO items_embedding_new(cmd, arg) VALUES ('rebuild', '{index:"flat", distance:"cos"}');
INSERT INTO items_embedding_new(rowid, vector, category, lang)
    SELECT v.rowid, v.vector, i.category, i.lang FROM items_embedding v JOIN items i ON i.id = v.rowid;
DROP TRIGGER items_embedding_delete;
DROP TRIGGER items_embedding_key;
DROP TABLE items_embedding;
ALTER TABLE items_embedding_new RENAME TO items_embedding;
```

The triggers go first because SQLite refuses to rename a table while a trigger names one that's missing. A test runs this recipe.

#### Vectors in nested structs and partial rows

A `@vector` member can sit inside a struct the model holds through `using` or `@flatten`, named as a column would be: `using stamp: Stamp` holding `shade` gives `docs_shade`, found with `.shade` or `#code it.stamp.shade`; `meta: Meta; @flatten` holding `embedding` gives `docs_meta_embedding`, found with `#code it.meta.embedding`. Two vector members that would get the same table are a compile error.

An `Orm_Partial` that names a vector member reads it, writes it with `update` (which needs the key, as always) and `update_where`, and searches it with `nearest_models`. Without the key it still finds its vectors, by the model's key.

## Vector search

`sqlite/vector` adds [vec1](https://sqlite.org/vec1.html), the SQLite project's own vector-search extension, compiled into the same archive. A program that doesn't call `enable_sqlite_vectors` or `enable_vectors` links none of it.

**Status: vec1 is version 0.8.** Its file format and SQL may change before 1.0, and its authors list testing as work still to do; memory-safety fixes were landing in December 2026, which is why this pins a newer copy than the one tagged 3.54.1. So keep the vectors you store reproducible, expect to re-embed after an upgrade, and treat a database file holding vec1 tables as trusted input.

```jai
#import "Basic";
#import "sqlite";
#import "sqlite/vector";

main :: () {
    enable_sqlite_vectors();                 // Once, before opening connections.
    db := open_sqlite(":memory:");
    defer close(*db);

    create_vector_table(db, "docs_vec", .COSINE, .FLAT, "year");    // A vector column, and a metadata column.
    insert_vector(db, "docs_vec", 1, float32.[0.9, 0.1, 0], 2021);
    insert_vector(db, "docs_vec", 2, float32.[0.1, 0.9, 0], 2024);
    insert_vector(db, "docs_vec", 3, float32.[0.8, 0.3, 0.1], 2024);

    hits, err := nearest(db, "docs_vec", float32.[1, 0, 0], .{k = 2, filter = "year >= ?"}, 2022);
    defer array_free(hits);
    if err.kind { print("%\n", error_text(err)); exit(1); }
    for hits print("row % at distance %\n", it.rowid, it.distance);    // row 3, then row 2
}
```

A vector is an array of float32, stored as a BLOB of its bytes in this machine's byte order. `sqlite` binds `[] float32`, `[N] float32` and `[..] float32` that way everywhere (`bind`, `exec`, the `query_*` procedures, `bind_struct`), `column_vector(row, i, out)` copies one back, and `row_as` fills a `[N] float32` member, failing on a blob of the wrong length rather than leaving zeros.

| `sqlite/vector` | |
|---|---|
| `enable_sqlite_vectors() -> err` | vec1 on every connection opened afterwards, process-wide. Safe twice |
| `enable_vectors(db) -> err` | vec1 on one connection that's already open |
| `vector_info(db) -> string, err` | `"version 0.8 (AVX2, multi-threaded)"`: the code vec1 chose for this processor |
| `create_vector_table(db, name, metric = .COSINE, index = .FLAT, metadata..) -> err` | `.L2` or `.COSINE`; `.FLAT` or `.NONE` |
| `insert_vector(db, table, rowid, vector, metadata..) -> err` | For many rows, prepare the INSERT yourself and `bind` each vector, or `bind_static` |
| `nearest(db, table, query, options, filter_arguments..) -> [] Sqlite_Neighbor, err` | `.rowid` and `.distance`, nearest first, in `context.allocator`. Options: `k`, `filter`, `rerank`, `candidates`, `nprobe` |
| `vector_table_info(db, table) -> Sqlite_Vector_Table, err` | Metric, index, whether it's approximate, dimensions |
| `train_vector_index(db, table, options) -> err` | An approximate index: `buckets`, `quantizer` (`.OPQ`, `.PQ`, `.BQ`, `.NONE`), `code_size`, `sample`, `threads` |
| `vector_recall(db, table, queries, options, filter_arguments..) -> float64, err` | How much of the true k nearest `nearest` finds with those options |

In SQL, the same table answers `SELECT rowid, distance FROM docs_vec(:query, 10)`, and `vec1_l2_distance(a, b)`, `vec1_cos_distance(a, b)`, `vec1_info()`, `vec1_train` and `vec1_config` are there; see vec1's [reference](https://sqlite.org/vec1ref.html). L2 distances are squared. Cosine distance is 1 minus the cosine similarity, from 0 to 2.

### How big, and which index

Measured with 384 dimensions on one AMD Ryzen AI MAX+ 395 core, with AVX2 ([research notes](../../docs/research/sqlite-vector.md)):

| Vectors | Use | Expect |
|---|---|---|
| Under about 5,000 | `.FLAT` or `.NONE` | Effectively instant |
| Up to about 100,000 | `.FLAT`, the default | Under about 30 ms a query exactly, about 50 ms without AVX2. **Most uses stop here** |
| 100,000 to about 2 million | `train_vector_index` with OPQ, `code_size` 64, and reranking (the default); measure recall against the exact answer | 1–7 ms a query on the data tried. Nobody has published vec1 numbers beyond 1.3 million |
| Beyond that | Untested here; consider a dedicated vector store | |

Time grows with dimensions times rows, so divide the row counts by 4 for 1,536 dimensions.

**Approximate search needs measured recall.** A trained index finds candidates from compressed codes, and how many true neighbours it misses depends heavily on the data: recall@10 measured from **0.31 to 0.98** across real embeddings and synthetic data, with reranking, at the settings tried. `nearest` reranks by default: on a trained table with compressed codes it asks the index for `candidates` rows (10 * k by default) and keeps the k nearest by true distance, so the distances it returns are exact even when the set isn't. Run `vector_recall` on queries like your real ones, not rows of the table itself, and raise `nprobe`, `candidates` or `code_size` until it's enough. vec1 needs at least 128 training vectors a bucket.

**Filters.** `filter` is SQL on the table's metadata columns. vec1 applies a comparison on a metadata column (`=`, `<`, `IS NULL` and so on) inside the search. Anything else, even a bare `in_stock`, is applied afterwards; `nearest` then has vec1 keep proposing rows until k pass, so the count stays right. vec1 can't do that on an index of `.NONE`, so there a filtered `nearest` compares every row directly, which is what that index does anyway. `nearest_models` does the same with `where` on the model's columns, and hands vec1 the comparisons on columns noted `@vector_filter`, which are its metadata columns: see [Filters during the search](#filters-during-the-search).

### Limits

- **float32 only**: no int8, float16 or bit vectors.
- **L2 and cosine only**: no dot product. For normalized vectors, cosine gives the same order.
- **No partition keys.** Metadata columns, up to 255, are the way to filter inside the search.
- 2 to 4,096 dimensions, and every vector in a table has the length of the first.
- Vectors are stored in machine byte order. All five targets here are little-endian.
- `vec1_train` with several threads uses native threads. Its `progress` callback hasn't been tried with a Jai procedure.

### Platforms for vectors

| Platform | Status |
|---|---|
| `linux-x64` | Tests pass. vec1 picks AVX2 code at run time on a CPU that has it, and scalar code otherwise; a test fails if it picks scalar on an AVX2 CPU |
| `linux-arm64` | Tests pass on CI's arm64 runners and under qemu, with NEON |
| `macos-arm64`, `macos-x64`, `windows-x64` | Tests pass in CI. The archives, built by the `publish-prebuilts` workflow, contain vec1 |

vec1's x64 code is built twice, once with AVX2 and FMA, and the entry point checks the CPU itself (`cpuid`, and that the OS saves the AVX registers), so it needs nothing from the compiler's runtime. With MSVC, vec1's own check uses the `__cpuid` intrinsics.

## What you need

Jacket and a platform linker, the same things a Jai hello world needs: `cc` on Linux, Xcode Command Line Tools on macOS, Visual Studio build tools on Windows. You don't need a C compiler for SQLite, CMake, or a system SQLite package. The result links SQLite statically, so `ldd` shows only libc and libm.

With the official compiler, names in code are ASCII, so a struct can't have a member for a column such as `名前`. Name the column in the SQL, `select 名前 as name`, and use that member. Data and SQL text can hold anything.

## Platforms

| Platform | Archive | Status |
|---|---|---|
| `linux-x64` | published, cross-built with `zig cc` against glibc 2.28, with vec1 | Tests pass |
| `linux-arm64` | published, cross-built with `zig cc` against glibc 2.28, with vec1 | Tests and examples pass in CI, and under qemu |
| `macos-arm64`, `macos-x64`, `windows-x64` | published, built by the `publish-prebuilts` workflow, with vec1 | Tests and examples pass in CI |

The ORM's tests run with the binding's, so they pass in CI on all five platforms too. Its compile-time SQL checks load a shared build of SQLite with `dlopen`: the published `.so` that comes with the `linux-x64` archive, or one they build from the archive with `cc` on Linux and macOS. They're skipped on Windows and in cross builds. They ran on `linux-x64`; whether they ran on CI's Mac runners isn't shown in its log.

To rebuild the Windows archive yourself, run this once from a Visual Studio developer prompt, with a Jacket release toolchain. It needs the network, `cl` and `lib`:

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

The raw C API is in `Sqlite_C`, without SQLite's prefix: `Sqlite_C.db_status(db.handle, ...)`, `Sqlite_C.CONSTRAINT_UNIQUE`. `db.handle`, `stmt.handle` and `blob.handle` pass straight to it. `SQLITE_STATIC` and `SQLITE_TRANSIENT` are procedures there, `Sqlite_C.TRANSIENT()`.

`#import "sqlite/c"` is the same module, if the import path has this binding. If you import the binding by its folder, use `Sqlite_C`, or `#import,dir "<folder>/c"`.

**Changed after 3.54.1-1:** `use_context_logger` is `use_sqlite_context_logger`. In the raw module, `STATIC` and `TRANSIENT` are procedures, so `C.TRANSIENT` is `C.TRANSIENT()`: they were constants, which the official compiler doesn't take. `C.io_methods_1` and `C.file.io_methods` are `C.io_methods`, as in C. For the ORM, see [Breaking changes](#breaking-changes).

`for` over `rows` (and the ORM's `each` and `transaction`) needs a plain `#import`, or a local `using`, as a named import doesn't reach the iterator.

### Callbacks and context

A procedure given to `create_function` or `create_collation` runs in the context of whoever is running the query: its allocator, its logger and its `#add_context` fields, as if the query had called it directly. What it puts in temporary storage is released when it returns, so a function called a million times by one query doesn't pile up.

This works through `sqlite3_set_clientdata`: the binding keeps the caller's context on the connection while it's inside SQLite, holding the connection's mutex so that threads sharing a connection each see their own. A function can run queries on its own connection, and its caller's context comes back afterwards. If you step a statement through the raw API (`C.step`), the callback has no caller to find, and gets a fresh context with the default allocator and logger and temporary storage of its own.

### Using it at compile time

With `lib/linux-x64/libsqlite3.so` beside the archive, which comes with the published archive, `#run` can use the binding, and the final program still links the archive statically:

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

vec1 0.8 comes from SQLite's trunk at commit [`2e92e83`](https://github.com/sqlite/sqlite/commit/2e92e83d024a93c4d430b7fadce45d13c2817a41), `ext/vec1/vec1.c`, checked against its SHA-256, rather than from 3.54.1, whose copy lacks memory-safety fixes. It is compiled with `-O3` (`/O2` with MSVC) and these options:

| Option | Why |
|---|---|
| `VEC1_STATIC` | Built in, not as a loadable extension, which `SQLITE_OMIT_LOAD_EXTENSION` rules out anyway |
| `sqlite3_extension_init=sqlite3_vec1_init` | Every extension's entry point has that generic name |
| `__STRICT_ANSI__` | **Needed**: otherwise its profiling timer executes `rdtscp` unconditionally with GCC and Clang on x64, and the program dies with SIGILL on a CPU without it. MSVC builds never had that code |
| `NDEBUG` | vec1's `assert`s are for its own development |
| `VEC1SIMD=SCALAR`, `VEC1SIMD=AVX2` | x64 only: two objects, `tools/vec1/vec1_scalar.c` and `vec1_avx2.c`, the second with `-mavx2 -mfma` (`/arch:AVX2`), chosen at run time |

## Maintainers

Only needed when upgrading SQLite. These scripts need the Jacket release toolchain and a C compiler, and the generator also needs `llvm-nm`.

```sh
jaic tools/build_libs.jai -interp     # fetch the pinned zip, build lib/<host>/, refresh vendor/include
jaic tools/generate.jai -interp       # regenerate c/module.jai from the header
jaic tools/make_shared.jai -interp    # rebuild the Linux shared library beside the archive, for #run
```

`build_libs` does nothing if the archive exists; add `-- force` to rebuild. No upstream build system is involved: it runs the C compiler on the amalgamation directly. On Windows, run them from a Visual Studio developer prompt.

The published Linux and macOS archives were cross-built with `zig cc`, which pins the glibc floor; CI and the plain command above don't need zig:

```sh
jaic tools/build_libs.jai -interp -- force zig=linux-x64     # or linux-arm64, macos-arm64, macos-x64
```

To upgrade, change `VERSION`, `URL`, `SHA256` and `FOLDER` in `tools/build_libs.jai`, rebuild every platform, regenerate, and update the version in the tests. Re-pin vec1 at the same time: `VEC1_COMMIT` and `VEC1_SHA256` (`sha256sum` of `ext/vec1/vec1.c` at that commit), and check that `__STRICT_ANSI__` is still the only guard around `rdtscp` in `vec1HardwareTimer`. The vec1 tests check `vec1_info()` against the version.

`tools/vec1/` holds three small wrappers that include `vec1.c`: they give the x64 objects different names, and `vec1_scalar.c` replaces vec1's use of `__builtin_cpu_supports`, which needs `__cpu_model` from libgcc or compiler-rt at link time, with a direct `cpuid` check.

SQLite itself is [in the public domain](https://sqlite.org/copyright.html), and so is vec1 (its file header says so, in SQLite's usual blessing). Two procedures that turn floats to and from text in the ORM's JSON code are ported from [Drachennest](https://github.com/abolz/Drachennest) and [fast_float](https://github.com/fastfloat/fast_float), both under the Boost Software License 1.0. `orm/json/floats.jai` says which, and the license texts are in `vendor/licenses/`. That license asks nothing of a compiled program.
