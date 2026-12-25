# Migrations

Changing the tables of a database that's in use, with the ORM. For the rest of it, see [ORM.md](ORM.md).

## Migration files and plans

**Files you can read are the recommended path.** Numbered files are embedded at compile time, so nothing is needed on disk when the program runs:

```jai,ignore
MIGRATIONS :: #run load_migrations("db/migrations");      // Relative to this file. 0001_create_users.sql, and so on.

applied, err := migrate(db, MIGRATIONS);                  // Runs what's new, in order.
states, err2 := migration_status(db, MIGRATIONS);         // PENDING, APPLIED, MODIFIED, MISSING, OUT_OF_ORDER.
```

**A migration can delete rows of other tables.** `migrate` refuses to drop a table that rows of another one refer to, unless the file has `-- orm: foreign-keys-off` at its top. That's the only guard. `INSERT OR REPLACE`, `REPLACE INTO` and `UPDATE OR REPLACE` delete the row that they replace. With `on_delete(cascade)`, the rows that refer to it go too, and with `set_null`, their references are emptied. A `DELETE` does the same, and what a migration's own code does isn't looked at.

Each file runs in one `BEGIN IMMEDIATE`, and rolls back whole on failure, along with any code given for it (below). They're forward-only, with no down files. A ledger table, `orm_migrations`, records a digest of each, and `migrate` refuses to start if a file changed after it ran (`migration 0002_age.sql was edited after it ran`), if one this program doesn't have has run, or if a new one sorts before one that has. Racing connections each take the lock and look again, so a migration runs once. The others wait for their busy timeout, 5 seconds unless you gave `open_database` another, and then fail with `.BUSY`, having changed nothing. A migration of many rows, or a busy disk, can take longer: give `busy_milliseconds = 60000` where that may be. A bad file name or repeated number is a compile error.

`-- orm: foreign-keys-off` among the comments at the top of a file turns foreign keys off around its transaction, which is what it takes to [make a table again](#making-a-table-again), and checks them before committing. Without it, dropping a table that rows of another one refer to is an error, and nothing is changed: SQLite would delete those rows, or empty their references. A line of this kind that isn't read, for where it is or how it's written, is an error too. `-- orm: no-transaction` runs it outside a transaction, where a failure may leave it half done.

Some changes need your program, such as filling a new column by a rule that isn't SQL. Give the code to `migrate`, and it runs in that migration's transaction, after its SQL:

```jai,ignore
fill_sort_keys :: (db: Sqlite_Db) -> Sqlite_Error { ... }    // Runs SQL through db. Return an error to undo the migration.

applied, err := migrate(db, MIGRATIONS, code = Orm_Migration_Code.[.{3, fill_sort_keys}]);
```

Migration 3 still needs its numbered file, which marks its place in the order and may be only a comment. The digest covers the file, so changing the procedure later isn't noticed. Keep such a procedure working against the schema as of its migration: it shouldn't use the models, which describe the latest one. `check_migrations` replays the SQL alone, and so does `fetch_checked(migrations = ...)`, which [checks SQL against the migrations' tables](ORM.md#tables-without-a-model-and-functions-of-your-own): what only the code makes isn't there for it.

**Back up the database before you change the schema of one with data you need.** `backup(source, destination)` copies it while it's in use. **No database outside this project has been through this yet.**

**A plan says what the database lacks.** It compares the models with a live database, and changes nothing:

```jai,ignore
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

It compares what SQLite stores, not what your program means by it. A `u8` that was an `s64`, seconds that become milliseconds, or an enum whose numbers are given out anew are no change to it. Nor is an integer that becomes a `bool`: 5 reads as true then, and `it.on == true` doesn't find it. Nor is a `string` that becomes a `@json` string: `check_schema` passes, and the old rows can't be read, as their text has no quotes. `UPDATE t SET c = json_quote(c)` in a migration puts them there. It doesn't change or drop a table removed from your models, leaves alone indexes it doesn't know, and doesn't compare `CHECK` constraints, but for one that [it made itself by mistake](CHANGELOG.md#the-orm).

## Making a table again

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
