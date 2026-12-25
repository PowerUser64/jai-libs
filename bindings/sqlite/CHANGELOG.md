# Changes to sqlite

Only what can break a program or matters for your data, newest first. Versions are those of the packages.

## Not released yet

### The ORM

- **`fetch_checked`, `check_sql` and `query` take `migrations` and `functions`,** to check SQL against the tables, views, triggers and full-text tables that the migrations make, and with SQL functions of the program's: see [ORM.md](ORM.md#tables-without-a-model-and-functions-of-your-own). `check_migrations` takes `functions`. Without them, the checks and their messages are the same as before.
- **`check_sql` and `check_migrations` have new parameters before `loc`.** A call that passes `loc` without its name has to name it now.

## 3.54.1-2

### The binding

`use_context_logger` is `use_sqlite_context_logger`. In the raw module, `STATIC` and `TRANSIENT` are procedures, so `C.TRANSIENT` is `C.TRANSIENT()`: they were constants, which the official compiler doesn't take. `C.io_methods_1` and `C.file.io_methods` are `C.io_methods`, as in C.

`failed_constraint(err)` is `.FOREIGN_KEY` where `ON DELETE RESTRICT` or `ON UPDATE RESTRICT` refuses something. It was `.TRIGGER`, as SQLite does those by a trigger of its own.

### The ORM

**Don't use the ORM of 3.54.1-1 for data you can't lose.** Some of what follows makes a build stop, some changes what a program finds or stores, and some says how to find rows that were stored or deleted wrongly.

- **Two models could be mixed up while compiling,** if a program asked for SQL in `#run` with `,, temp`, as in `schema_sql(SCHEMA,, temp)`. A table could then get another's columns. `check_schema(db, SCHEMA)` says whether one did.
- **A `for transaction` body with an unchecked ORM write no longer compiles.** See [Transactions](TRANSACTIONS.md). That includes `x := insert_id(...)` and `x, _ := insert_id(...)`. Check the error, or wrap the call in `unchecked_write` if a failure really doesn't matter.
- **`transaction(db, *err)` now takes the write lock at the start.** It was `.DEFERRED`. A read-only transaction should say `mode = .DEFERRED`, or it holds up writers, and under `PRAGMA query_only` it fails with `.READONLY`.
- **`Orm_Id` has a second parameter, `Key`, defaulting to `s64`.** `Orm_Id(T)` means what it did. A procedure of yours taking `Orm_Id($T)` won't match `Orm_Id(T, string)`: write `Orm_Id($T, $K)`.
- **`id_of` and `insert_id` return `Orm_Id(T, key type)`**, which is the same type as before for an integer key.
- **`select_dynamic` refuses the wrong number of parameters,** with `.RANGE`. It's reachable only through `sql_condition` or an `Orm_Expr` built by hand.
- **`every_row(T) | x` is every row, and `every_row(T) & x` is `x`.** Both used to fail as SQL.
- **An `Orm_Partial` can filter on columns it doesn't hold.** That used to stop the build. A column the table doesn't have still does.
- **`insert_id` won't compile for a key the database makes** with `@db_default`, unless it's a rowid. It used to return an empty key.
- **`@json` uses the ORM's own JSON code,** not Jacket's `Extensions/Json`. For the types and options in [JSON.md](JSON.md), what that stored still reads, and new text is the same. These no longer compile inside a `@json` member, and unless it says otherwise, rows that hold them have to be rewritten by a program that still can read them:
  - `Json_Value`. Use an [`Orm_Json`](JSON.md#json-of-any-shape), which reads what was stored and writes the same text. So only the program has to change, not the rows.
  - A `Table` with keys that aren't strings. `Table(string, T)` works as before, but with its [keys in order](JSON.md#tables-in-json).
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
- **A `[N] T` column with `@json` had a check for the size of a blob,** so that inserts failed unless the text happened to be as long. A table made then still has it. Nothing changes it by itself, but `plan_schema` and `check_schema` see it now. [Make the table again](MIGRATIONS.md#making-a-table-again): the plan has it without that check.
- **Storing infinity through `@json` is an error.** It used to store `null`, and then the row couldn't be read.
- **A rebuild used to drop `AUTOINCREMENT`,** and `plan_schema` asked for one whenever an integer key was also `NOT NULL`, which Room writes. A table that lost it gives the ids of deleted rows to new ones. `select name, sql from sqlite_schema where type = 'table'` shows which have it. To give it back, create the table again with it in a migration, copy the rows, and put the highest id ever used into `sqlite_sequence`. If nothing recorded that id, use one safely above it.
- **A `u64` of 2^63 or more used to be compared and written as the negative number with its bits,** so `delete_by_id(db, T, big)` could delete the row with the id -1, and a list of them never matched a `@u64_bits` column. Now:
  - In a comparison it's the number it is: no integer equals it, and all are less. In a sum, or on a `@vector_filter` column, it's an error.
  - Written to an `s64` column with `update_where`, or the `set` of an `upsert`, it's an error that names the column. So is any number that doesn't fit the member, such as 300 in a `u8`, which used to be stored and left a row that couldn't be read.
  - A literal or a constant that doesn't fit stops the build.
  - Its bits are still used with a `@u64_bits` column, with `&` and `|`, and in raw SQL, as in `sql("%(it.n) = %big")` and `fetch`.
  - To find what was written wrongly, look for negative numbers where there should be none. `select id, n from t where n < 0` has them all, but only you can tell them from others.
- **A [codec](ORM.md#codecs) that kept the string its `sql_decode` was given** had it point into freed memory as soon as the row was read, and an `update` of that row stored the garbage. It's copied now, and yours to free. A codec that made its own copy works as before. Rows that were damaged stay so: look for values your `sql_decode` wouldn't accept.
- **A `@default` on an `Apollo_Time` or an enum has to agree with its initializer** too, or the build stops. It wasn't checked, so `last_sync: Apollo_Time; @default(0)` stored 1969-07-20 through `insert`, which is what an `Apollo_Time` of 0 is, and 1970 through SQL. The table is right either way. `select count(*) from t where c = -14182941000` counts the rows that `insert` gave no time. If they should have the default, `update t set c = 0 where c = -14182941000`.
- **`any_of()` of no conditions matches no row,** as its comment always said. Alone it was `.MISUSE`, and joined to another condition, as in `q & any_of(..tags)` with no tags, a syntax error in the SQL. Where no tags should mean any tag, write `if tags.count q = q & any_of(..tags);`.
- **`check_migrations` compares unique constraints,** and what an index is on, where it only looked at the names of indexes. A model and migrations that passed may not now, and then the database is as the migrations made it: without the constraint, `insert_or_ignore` has stored duplicates, and an `upsert` on it fails. Look for them with `select a, b, count(*) from t group by a, b having count(*) > 1`, and add a migration that removes them and then rebuilds the table, which `plan_as_sql` writes. An index with a `WHERE`, or on an expression, may now be in the migrations alone.
- **A whole `@json` column used to be its JSON text in an order, `length`, `abs`, `sum`, `avg`, `min`, `max` and `select_value`.** So 10 came before 9, a text was two characters longer for its quotes, and `delete_where(db, T, #code length(it.name) > 4)` deleted "abc" too. It's the value now, or the build stops. `select_values(db, string, T, #code it.name)` gives a text without its quotes: take the `parse_json` out, if you had one. A dynamic filter `sorted` by one is an error.
- **`length` of a number, an enum or an array of numbers,** `sum`, `avg` and `abs` of text or of an enum that is stored by its name, and [orders that aren't the values' own](ORM.md#filters) stop the build. They gave the number of digits or bytes, 0, and the alphabet's order. In a dynamic filter, `<` and `sorted` on such an enum are errors.
- **A `float32` column could get a number that no float32 is,** from `it.ratio = 0.1`, `it.ratio = it.ratio / 3` and the like in `update_where` and `upsert`, so `it.ratio == x` didn't find the row, not even with the `x` that was read from it. What is stored is rounded now. To put older rows right: `update t set ratio = ratio * 536870913.0 - (ratio * 536870913.0 - ratio)`, which leaves a float32 as it is. And `it.ratio == 0.1` never found one.
- **A `#type,distinct` of `u64` needs `@u64_bits`,** as a `u64` does, or the build stops. It was stored as its bits without a word. The note changes nothing in the table.
- **Two [codecs](ORM.md#codecs) of different types can't be compared,** nor one after `coalesce` with a value of another type. No rows matched, or with `!=`, all.
- **`find` by key, `delete_by_id`, `limited` and `some` are macros,** to see a constant of 2^63 or more before it turns into a negative number. `delete_by_id(db, T, 0xffff_ffff_ffff_ffff)` deleted the row with the id -1. They can't be passed as procedures.
- **A `@u64_bits` column can't be ordered or counted with any more:** `<`, `between`, `min`, `max`, `order_by`, `sum`, `avg`, `abs`, `+`, `-`, `*`, `/`, `%` and `>>` stop the build, and in a dynamic filter `<` and `sorted` are errors. They took a number of 2^63 or more for a negative one, in a `delete_where` too. For a number that never gets there, use an `s64`: what is stored is the same, so only the member's type changes. `it.n += 1`, `|`, `~`, `<<` and an order under a mask, `(it.n & 7) > 1`, stop the build too. `(it.n & 4) != 0` works. The same goes for an `Orm_Id` of a row whose key is a `u64`, which has the key's bits: `delete_where(db, T, #code it.key < 5)` deleted the row with 2^64-1.
- **An update that gives a number the member can't hold is an error.** `it.small += 10` stored 260 in a `u8`, and then every `select` with that row failed. To find such rows: `select id from t where small not between 0 and 255`.
- **An enum value without a name isn't stored in a column of numbers.** `insert_id` and `update_where` took it, and then the row couldn't be read. An enum whose values start at 1 needs one before the row is inserted.
- **`apply_plan` only adds tables, columns and indexes,** and has no `allow` any more: write `apply_plan(db, plan)`. It also renamed and dropped columns and made tables again, and that could lose or change data without a word. Rows could belong to other parents after a key changed, an enum that got `@as_text` couldn't be read, hand-made indexes lost their `WHERE`, rowids changed under a full-text index, and a plan that was out of date dropped a column that had come since. Such steps are for a [migration](MIGRATIONS.md#making-a-table-again) now. If you used `.REBUILD` with 3.54.1-1, compare what it made with a backup.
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
