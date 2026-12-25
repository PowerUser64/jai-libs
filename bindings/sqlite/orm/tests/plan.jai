// Stage 4: planning. V1 to V3 are versions of one table, all named the same, so `@table` is what ties them together.

Acct1 :: struct @table(accounts) {
    id: s64; @primary_key
    email: string;
}

Acct2 :: struct @table(accounts) {
    id: s64; @primary_key
    email: string;
    age: int = 18; @default(18) @index
    nick: Orm_Nullable(string);
}

Acct_Renamed :: struct @table(accounts) {
    id: s64; @primary_key
    mail: string; @renamed_from(email)
}

Acct_Needs_Value :: struct @table(accounts) {
    id: s64; @primary_key
    email: string;
    required: string;
}

Acct_Unique :: struct @table(accounts) {
    id: s64; @primary_key
    email: string; @unique
}

Acct_Dropped :: struct @table(accounts) {
    id: s64; @primary_key
}

Acct_Expression :: struct @table(accounts) {
    id: s64; @primary_key
    email: string;
    created: s64; @db_default(unixepoch())
}

Acct_Type_Changed :: struct @table(accounts) {
    id: s64; @primary_key
    email: [] u8;
}

Acct_Not_Null :: struct @table(accounts) {
    id: s64; @primary_key
    email: string;
    nick: string = "none"; @default('none')
}

Parent1 :: struct @table(parent) { id: s64; @primary_key name: string; }
Parent2 :: struct @table(parent) { id: s64; @primary_key name: string; extra: s64; @db_default(1+1) }
Child :: struct @table(child) { id: s64; @primary_key parent: Orm_Id(Parent1); @on_delete(cascade) }

kinds_of :: (plan: Schema_Plan) -> string {
    names: [..] string;
    names.allocator = temp;
    for plan.steps array_add(*names, tprint("%", it.kind));
    return join(..names, " ",, temp);
}

matching_models_plan_nothing :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Acct2);
    plan, err := plan_schema(db, Type.[Acct2]); defer free_plan(*plan);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(plan.steps.count, 0);
    expect_equal(check_schema(db, Type.[Acct2]).kind, Sqlite_Error_Kind.NONE);
} @test

a_new_table_is_planned_and_applied :: (t: *Test) {
    db := memory_db(); defer close(*db);
    plan, err := plan_schema(db, Type.[Acct2]); defer free_plan(*plan);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(kinds_of(plan), "CREATE_TABLE CREATE_INDEX");
    // Nothing happened yet.
    expect_equal(raw_int(db, "select count(*) from sqlite_schema"), 0);
    expect_equal(apply_plan(db, plan).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from sqlite_schema where name in ('accounts', 'accounts_age_idx')"), 2);
    again, _ := plan_schema(db, Type.[Acct2]); defer free_plan(*again);
    expect_equal(again.steps.count, 0);
} @test

additive_columns_keep_the_data :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Acct1);
    exec(db, "insert into accounts(email) values ('a'), ('b')");

    plan, err := plan_schema(db, Type.[Acct2]); defer free_plan(*plan);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(kinds_of(plan), "ADD_COLUMN ADD_COLUMN CREATE_INDEX");
    expect_equal(plan.steps[0].sql, "ALTER TABLE \"accounts\" ADD COLUMN \"age\" INTEGER NOT NULL DEFAULT 18");
    expect_equal(plan.steps[1].sql, "ALTER TABLE \"accounts\" ADD COLUMN \"nick\" TEXT");
    expect(!plan.steps[0].loses_data);

    expect(check_schema(db, Type.[Acct2]).kind == .SCHEMA);
    expect_equal(apply_plan(db, plan).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select sum(age) from accounts"), 36);
    expect_equal(raw_int(db, "select count(*) from accounts where nick is null"), 2);
    expect_equal(check_schema(db, Type.[Acct2]).kind, Sqlite_Error_Kind.NONE);
} @test

not_null_without_a_default_is_blocked :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Acct1);
    exec(db, "insert into accounts(email) values ('a')");
    plan, err := plan_schema(db, Type.[Acct_Needs_Value]); defer free_plan(*plan);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(kinds_of(plan), "BLOCKED");
    expect(contains(plan.steps[0].note, "required is NOT NULL with no @default"), plan.steps[0].note);
    err = apply_plan(db, plan);
    expect_equal(err.kind, Sqlite_Error_Kind.CONSTRAINT);
    expect(contains(err.message, "Nothing was changed"), err.message);
    expect_equal(raw_int(db, "select count(*) from pragma_table_info('accounts')"), 2);
    // And a plan with such a step comments it out when written as a file.
    text := plan_as_sql(plan);
    expect(contains(text, "-- BLOCKED"), text);
} @test

renames_are_declared_and_keep_data :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Acct1);
    exec(db, "insert into accounts(email) values ('kept')");
    plan, err := plan_schema(db, Type.[Acct_Renamed]); defer free_plan(*plan);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(kinds_of(plan), "RENAME_COLUMN");
    refused := apply_plan(db, plan);
    expect_equal(refused.kind, Sqlite_Error_Kind.CONSTRAINT);
    expect_equal(raw_int(db, "select count(*) from pragma_table_info('accounts') where name = 'email'"), 1);
    // As a migration, and SQLite changes what refers to it.
    exec(db, "create index by_email on accounts(email desc) where email <> ''; create view mails as select email from accounts");
    again_plan, _ := plan_schema(db, Type.[Acct_Renamed]); defer free_plan(*again_plan);
    applied, migrated := migrate(db, Orm_Migration.[.{1, "0001.sql", plan_as_sql(again_plan)}]);
    expect_equal(applied, 1, migrated.message);
    expect_equal(raw_text(db, "select mail from accounts"), "kept");
    expect_equal(raw_text(db, "select * from mails"), "kept");
    expect(contains(raw_text(db, "select sql from sqlite_schema where name = 'by_email'"), "desc) where"));
    // The note can stay in the model afterwards.
    again, _ := plan_schema(db, Type.[Acct_Renamed]); defer free_plan(*again);
    expect_equal(again.steps.count, 0);
} @test

an_undeclared_rename_is_a_drop_and_an_add :: (t: *Test) {
    db := memory_db(); defer close(*db);
    exec(db, "create table accounts(id integer primary key, oldname text not null) strict");
    plan, _ := plan_schema(db, Type.[Acct1]); defer free_plan(*plan);
    expect_equal(kinds_of(plan), "BLOCKED");    // email has no default, so never guessed to be oldname.
} @test

dropping_a_column_names_the_risk :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Acct1);
    exec(db, "insert into accounts(email) values ('gone')");
    plan, _ := plan_schema(db, Type.[Acct_Dropped]); defer free_plan(*plan);
    expect_equal(kinds_of(plan), "DROP_COLUMN");
    expect(plan.steps[0].loses_data);
    expect_equal(apply_plan(db, plan).kind, Sqlite_Error_Kind.CONSTRAINT);
    expect_equal(raw_text(db, "select email from accounts"), "gone");
    _, migrated := migrate(db, Orm_Migration.[.{1, "0001.sql", plan_as_sql(plan)}]);
    expect_equal(migrated.kind, Sqlite_Error_Kind.NONE, migrated.message);
    expect_equal(raw_int(db, "select count(*) from pragma_table_info('accounts') where name = 'email'"), 0);
    expect_equal(raw_int(db, "select count(*) from accounts"), 1);
} @test

// The most usual change of all, and SQLite does it in place.
a_nullable_reference_is_added_in_place :: (t: *Test) {
    Owner :: struct @table(owners) { id: s64; @primary_key name: string; }
    Item  :: struct @table(items)  { id: s64; @primary_key name: string; first: Orm_Nullable(Orm_Id(Owner)); }
    Item2 :: struct @table(items)  { id: s64; @primary_key name: string; first: Orm_Nullable(Orm_Id(Owner));
                                     second: Orm_Nullable(Orm_Id(Owner)); @index @on_delete(set_null)
                                     up: Orm_Nullable(Orm_Id(Item2)); }
    Item3 :: struct @table(items)  { id: s64; @primary_key name: string; first: Orm_Nullable(Orm_Id(Owner)); @on_delete(cascade)
                                     second: Orm_Nullable(Orm_Id(Owner)); @index @on_delete(set_null)
                                     up: Orm_Nullable(Orm_Id(Item3));
                                     third: Orm_Nullable(Orm_Id(Owner)); }
    db := open_database(":memory:"); defer close(*db);
    create_tables(db, Type.[Owner, Item]);
    exec(db, "insert into owners values (1, 'Ann'); insert into items values (1, 'x', 1), (2, 'y', null)");
    plan, _ := plan_schema(db, Type.[Owner, Item2]); defer free_plan(*plan);
    expect_equal(kinds_of(plan), "ADD_COLUMN ADD_COLUMN CREATE_INDEX");
    err := apply_plan(db, plan);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    err = check_schema(db, Type.[Owner, Item2]);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(raw_text(db, "select group_concat(name || ifnull(first, '-') || ifnull(second, '-'), ' ') from (select * from items order by id)"), "x1- y--");
    // The keys hold, with what they do.
    exec(db, "update items set second = 1, up = 2 where id = 1");
    expect_equal(exec(db, "update items set second = 7 where id = 2").code, cast(s32) C.CONSTRAINT_FOREIGNKEY);
    exec(db, "update items set first = null; delete from owners");
    expect_equal(raw_int(db, "select count(*) from items where second is null"), 2);
    // Another key that changes still takes a rebuild.
    other, _ := plan_schema(db, Type.[Owner, Item3]); defer free_plan(*other);
    expect_equal(kinds_of(other), "REBUILD");
    expect_equal(apply_plan(db, other).kind, Sqlite_Error_Kind.CONSTRAINT);
} @test

// Another name is another table, and no plan guesses that it was this one. But it says so.
a_table_under_another_name_is_pointed_out :: (t: *Test) {
    Client   :: struct @table(clients)   { id: s64; @primary_key name: string; }
    Customer :: struct @table(customers) { id: s64; @primary_key name: string; }
    Order    :: struct @table(orders)    { id: s64; @primary_key who: Orm_Id(Client); }
    Order2   :: struct @table(orders)    { id: s64; @primary_key who: Orm_Id(Customer); }
    fresh := memory_db(); defer close(*fresh);
    first, _ := plan_schema(fresh, Type.[Customer]); defer free_plan(*first);
    expect_equal(first.steps[0].note, "");
    db := memory_db(); defer close(*db);
    create_tables(db, Type.[Client, Order]);
    exec(db, "create table orm_migrations(x int); insert into clients values (5, 'Ann'); insert into orders values (1, 5)");
    plan, _ := plan_schema(db, Type.[Customer, Order2]); defer free_plan(*plan);
    expect(contains(plan.steps[0].note, "The database has tables without a model: clients."), plan.steps[0].note);
    err := check_schema(db, Type.[Customer, Order2]);
    expect(contains(err.message, "ALTER TABLE \"clients\" RENAME TO \"customers\""), err.message);
    // As the note and the README say.
    err = exec(db, "ALTER TABLE \"clients\" RENAME TO \"customers\"");
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    err = check_schema(db, Type.[Customer, Order2]);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(raw_text(db, "select name from customers join orders on who = customers.id"), "Ann");
} @test

// What is missing, and not only where.
check_schema_shows_a_missing_index :: (t: *Test) {
    Plain :: struct @table(jobs) { id: s64; @primary_key n: int; }
    Indexed :: struct @table(jobs) { id: s64; @primary_key n: int; @index(jobs_by_n) }
    db := memory_db(); defer close(*db);
    create_table(db, Plain);
    err := check_schema(db, Type.[Indexed]);
    expect(contains(err.message, "jobs_by_n"), err.message);
} @test

family_db :: () -> Sqlite_Db {
    db := memory_db();
    create_tables(db, Type.[Parent1, Child]);
    exec(db, "insert into parent values (1, 'p'); insert into child values (1, 1), (2, 1);");
    return db;
}

an_empty_plan_applies_as_a_no_op :: (t: *Test) {
    db := memory_db(); defer close(*db);
    empty: Schema_Plan;
    expect_equal(apply_plan(db, empty).kind, Sqlite_Error_Kind.NONE);
    expect_equal(plan_as_sql(empty), "");
} @test

changing_foreign_keys_is_noticed :: (t: *Test) {
    db := memory_db(); defer close(*db);
    exec(db, "create table parent(id integer primary key, name text not null) strict");
    exec(db, "create table child(id integer primary key, parent integer not null) strict");
    plan, _ := plan_schema(db, Type.[Parent1, Child]); defer free_plan(*plan);
    expect_equal(kinds_of(plan), "REBUILD");
    expect(contains(plan.steps[0].note, "its foreign keys change"), plan.steps[0].note);
} @test

a_table_that_is_not_strict_is_noticed :: (t: *Test) {
    db := memory_db(); defer close(*db);
    exec(db, "create table parent(id integer primary key, name text not null)");
    plan, _ := plan_schema(db, Type.[Parent1]); defer free_plan(*plan);
    expect_equal(kinds_of(plan), "REBUILD");
    expect(contains(plan.steps[0].note, "it becomes STRICT"), plan.steps[0].note);
} @test

check_schema_names_the_first_difference :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Acct1);
    err := check_schema(db, Type.[Acct2]);
    expect_equal(err.kind, Sqlite_Error_Kind.SCHEMA);
    expect(contains(err.message, "the database differs from the models in 3 place(s)"), err.message);
    expect(contains(err.message, "accounts.age"), err.message);
} @test

// ---- Keys ----

Numbered1 :: struct @table(numbered) @not_strict { id: s64; @primary_key body: string; }
Numbered2 :: struct @table(numbered) { key: s64; @primary_key @renamed_from(id) body: string; @unique }
Numbered_By_Text :: struct @table(numbered) { id: string; @primary_key body: string; }

#run check_migrations(Type.[Numbered1], Orm_Migration.[.{1, "0001.sql", "create table numbered(id integer primary key autoincrement not null, body text not null)"}]);

// An integer key is never NULL, so NOT NULL on it is no difference, and no reason to rebuild.
not_null_on_a_rowid_key_is_no_change :: (t: *Test) {
    for string.["integer primary key autoincrement not null", "integer not null primary key", "integer primary key"] {
        db := memory_db(); defer close(*db);
        exec(db, tprint("create table numbered(id %, body text not null)", it));
        plan, err := plan_schema(db, Type.[Numbered1]); defer free_plan(*plan);
        expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
        expect_equal(kinds_of(plan), "", it);
    }
    // Of any other key it is one: this one can hold NULL.
    db := memory_db(); defer close(*db);
    exec(db, "create table numbered(id text primary key, body text not null)");
    plan, err := plan_schema(db, Type.[Numbered_By_Text]); defer free_plan(*plan);
    expect(contains(plan.steps[0].note, "id becomes NOT NULL"), plan.steps[0].note);
} @test

// One with a WHERE has only some rows, so a unique one lets duplicates in.
an_index_of_some_rows_is_not_the_models :: (t: *Test) {
    Tagged :: struct @table(tagged) { id: s64; @primary_key name: string; @index(tagged_by_name) }
    db := memory_db(); defer close(*db);
    create_table(db, Tagged);
    expect_equal(check_schema(db, Type.[Tagged]).kind, Sqlite_Error_Kind.NONE);
    exec(db, "drop index tagged_by_name; create index tagged_by_name on tagged(name) where id > 5; create index my_own on tagged(name) where id > 5");
    expect(check_schema(db, Type.[Tagged]).kind != .NONE);
    plan, err := plan_schema(db, Type.[Tagged]); defer free_plan(*plan);
    expect_equal(kinds_of(plan), "CHANGE_INDEX", err.message);
    expect_equal(apply_plan(db, plan).kind, Sqlite_Error_Kind.CONSTRAINT);
    _, migrated := migrate(db, Orm_Migration.[.{1, "0001.sql", plan_as_sql(plan)}]);
    expect_equal(migrated.kind, Sqlite_Error_Kind.NONE, migrated.message);
    expect_equal(check_schema(db, Type.[Tagged]).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from sqlite_schema where type = 'index' and sql like '%where%'"), 1);
} @test

// ---- What apply_plan refuses, and the way that MIGRATIONS.md has ----

#import "File";

// The first ```sql block after some text of MIGRATIONS.md, or "" where it isn't there.
readme_sql :: (after: string) -> string {
    text, ok := read_entire_file(tprint("%../../MIGRATIONS.md", #filepath), log_errors = false);
    if !ok return "";
    text = replace(text, "\r", "");
    start := find_index_from_left(text, after);
    assert(start >= 0, "MIGRATIONS.md has no `%`", after);
    start = find_index_from_left(text, "```sql", start);
    start = find_index_from_left(text, "\n", start) + 1;
    end := find_index_from_left(text, "```", start);
    lines := split(slice(text, start, end - start), "\n");
    for * lines it.* = trim(it.*);
    return join(..lines, "\n");
}

run_readme :: (t: *Test, db: Sqlite_Db, sql: string, loc := #caller_location) {
    applied, err := migrate(db, Orm_Migration.[.{1, "0001.sql", sql}]);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message, loc = loc);
    expect_equal(applied, 1, loc = loc);
}

Level :: enum u8 { LOW; HIGH; }
Level_By_Number :: struct @table(customers) { id: s64; @primary_key level: Level; }
Level_By_Name   :: struct @table(customers) { id: s64; @primary_key level: Level; @as_text }
Team_By_Code :: struct @table(teams)   { code: string; @primary_key name: string; }
Play_By_Code :: struct @table(players) { id: s64; @primary_key name: string; team: Orm_Id(Team_By_Code, string); @on_delete(cascade) }
Team_By_Id   :: struct @table(teams)   { id: s64; @primary_key code: string; @unique name: string; }
Play_By_Id   :: struct @table(players) { id: s64; @primary_key name: string; team: Orm_Id(Team_By_Id); @on_delete(cascade) }

// The table has children, an index of some rows, a trigger, a view and a full-text index on its rowids, with a hole in them.
a_table_is_made_again_as_the_readme_says :: (t: *Test) {
    RECIPE :: #run readme_sql("## Making a table again");
    #if !RECIPE { skip(t, "no MIGRATIONS.md here"); } else {
        Account  :: struct @table(accounts) { id: s64; @primary_key email: string; nick: string; }
        Account2 :: struct @table(accounts) { id: s64; @primary_key email: string; nick: Orm_Nullable(string); }
        Session  :: struct @table(sessions) { id: s64; @primary_key account: Orm_Id(Account); @on_delete(cascade) }
        db := open_database(":memory:"); defer close(*db);
        create_tables(db, Type.[Account, Session]);
        e := exec(db, #string SQL
            CREATE INDEX accounts_nicked ON accounts(email COLLATE NOCASE DESC) WHERE nick <> '';
            CREATE TABLE log (what TEXT);
            CREATE TRIGGER accounts_logged AFTER INSERT ON accounts BEGIN INSERT INTO log (what) VALUES (new.email); END;
            CREATE VIEW account_names AS SELECT id, email FROM accounts;
            CREATE VIRTUAL TABLE accounts_fts USING fts5(email, content='accounts', content_rowid='id');
            INSERT INTO accounts VALUES (3, 'ann@x', 'A'), (7, 'bob@x', ''), (9, 'gone@x', '');
            DELETE FROM accounts WHERE id = 9;
            INSERT INTO accounts_fts (accounts_fts) VALUES ('rebuild');
            INSERT INTO sessions VALUES (1, 3), (2, 7), (3, 7);
            DELETE FROM log;
SQL);
        expect_equal(e.kind, Sqlite_Error_Kind.NONE, e.message);
        before := raw_text(db, "select group_concat(type || name || sql, ';') from (select * from sqlite_schema where name like 'accounts\\_%' escape '\\' or type = 'view' order by name)");
        before = copy_string(before,, temp);
        plan, _ := plan_schema(db, Type.[Account2, Session]); defer free_plan(*plan);
        expect_equal(kinds_of(plan), "REBUILD");
        expect(contains(plan.steps[0].note, "nick becomes nullable. It has index accounts_nicked, trigger accounts_logged."), plan.steps[0].note);
        err := apply_plan(db, plan);
        expect(contains(err.message, "apply_plan only adds, and the plan has REBUILD on accounts"), err.message);
        // What the plan writes fails as it is, so it isn't taken for a migration that has run.
        _, unwritten := migrate(db, Orm_Migration.[.{1, "0001.sql", plan_as_sql(plan)}]);
        expect(contains(unwritten.message, "this_part_is_yours_to_write"), unwritten.message);
        expect_equal(raw_int(db, "select count(*) from orm_migrations"), 0);

        run_readme(t, db, RECIPE);
        expect_equal(check_schema(db, Type.[Account2, Session]).kind, Sqlite_Error_Kind.NONE);
        expect_equal(raw_text(db, "select group_concat(id || email || nick, ' ') from (select * from accounts order by id)"), "3ann@xA 7bob@x");
        expect_equal(raw_text(db, "select group_concat(type || name || sql, ';') from (select * from sqlite_schema where name like 'accounts\\_%' escape '\\' or type = 'view' order by name)"), before);
        expect_equal(raw_int(db, "select count(*) from sessions"), 3);
        expect_equal(raw_text(db, "select group_concat(email) from account_names"), "ann@x,bob@x");
        expect_equal(raw_text(db, "select group_concat(a.email) from accounts_fts as f join accounts as a on a.id = f.rowid where accounts_fts match 'bob'"), "bob@x");
        expect_equal(raw_int(db, "select count(*) from log"), 0);
        exec(db, "insert into accounts (email) values ('new@x')");
        expect_equal(raw_text(db, "select what from log"), "new@x");
        expect_equal(raw_int(db, "pragma foreign_keys"), 1);
        expect_equal(raw_int(db, "pragma legacy_alter_table"), 0);
        exec(db, "delete from accounts where id = 7");
        expect_equal(raw_int(db, "select count(*) from sessions"), 1);
    }
} @test

// The ids of deleted rows aren't given out again.
a_counter_is_kept_as_the_readme_says :: (t: *Test) {
    COUNTER :: #run readme_sql("**If it has `AUTOINCREMENT`**");
    #if !COUNTER { skip(t, "no MIGRATIONS.md here"); } else {
        for rows: 0..2 {
            db := memory_db(); defer close(*db);
            exec(db, "create table accounts(id integer primary key autoincrement, email text not null); insert into accounts(email) values ('a'), ('b'), ('c'), ('d')");
            exec(db, "delete from accounts where id > ?", rows);
            e := exec(db, "create table accounts_new(id integer primary key autoincrement, email text); insert into accounts_new (rowid, email) select rowid, email from accounts");
            expect_equal(e.kind, Sqlite_Error_Kind.NONE, e.message);
            e = exec(db, COUNTER);
            expect_equal(e.kind, Sqlite_Error_Kind.NONE, e.message);
            exec(db, "drop table accounts; alter table accounts_new rename to accounts; insert into accounts(email) values ('new')");
            expect_equal(raw_int(db, "select max(id) from accounts"), 5);
            expect_equal(raw_text(db, "select group_concat(name || seq) from sqlite_sequence"), "accounts5");
        }
    }
} @test

// An enum by its number became one by its name, and no select could read the table.
an_enum_changes_its_form_as_the_readme_says :: (t: *Test) {
    STEPS :: #run readme_sql("**A column that changes its type.**");
    #if !STEPS { skip(t, "no MIGRATIONS.md here"); } else {
        db := memory_db(); defer close(*db);
        create_table(db, Level_By_Number);
        insert_many(db, Level_By_Number.[.{level = .HIGH}, .{level = .LOW}]);
        plan, _ := plan_schema(db, Type.[Level_By_Name]); defer free_plan(*plan);
        expect_equal(kinds_of(plan), "REBUILD");
        expect(contains(plan.steps[0].note, "level changes type from INTEGER to TEXT"), plan.steps[0].note);
        expect_equal(apply_plan(db, plan).kind, Sqlite_Error_Kind.CONSTRAINT);
        run_readme(t, db, STEPS);
        rows, e := select(db, Level_By_Name, order_by = #code it.id); defer free_rows(rows);
        expect(rows.count == 2 && rows[0].level == .HIGH && rows[1].level == .LOW, e.message);
    }
} @test

// The codes are numbers too, so that the players would be in other teams, and every foreign key would hold.
a_reference_gets_another_key_as_the_readme_says :: (t: *Test) {
    STEPS :: #run readme_sql("**A reference to another key,**");
    #if !STEPS { skip(t, "no MIGRATIONS.md here"); } else {
        db := memory_db(); defer close(*db);
        create_tables(db, Type.[Team_By_Code, Play_By_Code]);
        insert_many(db, Team_By_Code.[.{"2", "Reds"}, .{"1", "Blues"}]);
        insert_many(db, Play_By_Code.[.{name = "Ann", team = .{"2"}}, .{name = "Bob", team = .{"1"}}]);
        plan, _ := plan_schema(db, Type.[Team_By_Id, Play_By_Id]); defer free_plan(*plan);
        expect(contains(plan_as_sql(plan), "team refers to teams.id now, AND ITS VALUES ARE FROM teams.code"), plan_as_sql(plan));
        expect_equal(apply_plan(db, plan).kind, Sqlite_Error_Kind.CONSTRAINT);
        expect_equal(raw_text(db, "select group_concat(team) from (select team from players order by name)"), "2,1");
        run_readme(t, db, STEPS);
        expect_equal(raw_text(db, "select group_concat(p.name || t.name) from (select * from players order by name) as p join teams as t on t.id = p.team"), "AnnReds,BobBlues");
        after, _ := plan_schema(db, Type.[Team_By_Id, Play_By_Id]); defer free_plan(*after);
        expect_equal(kinds_of(after), "");
    }
} @test

// The same column type and the keys of another table, whatever the case of its name.
a_reference_to_another_table_is_pointed_out :: (t: *Test) {
    Dog  :: struct @table(dogs) { id: s64; @primary_key }
    Toy2 :: struct @table(toys) { id: s64; @primary_key owner: Orm_Id(Dog); }
    for string.["owner", "Owner"] {
        db := memory_db(); defer close(*db);
        exec(db, tprint("create table cats(id integer primary key) strict; create table dogs(id integer primary key) strict; create table toys(id integer primary key, % integer not null references cats(id)) strict", it));
        plan, _ := plan_schema(db, Type.[Dog, Toy2]); defer free_plan(*plan);
        expect_equal(kinds_of(plan), "REBUILD");
        expect(contains(plan.steps[0].note, "owner refers to dogs.id now, AND ITS VALUES ARE FROM cats.id"), plan.steps[0].note);
    }
} @test

// Its values stay, and SQLite changes the references by itself.
a_renamed_key_keeps_its_references :: (t: *Test) {
    Slug :: struct @table(teams)   { slug: string; @primary_key @renamed_from(code)
                                     name: string; }
    Play :: struct @table(players) { id: s64; @primary_key name: string; team: Orm_Id(Slug, string); @on_delete(cascade) }
    db := memory_db(); defer close(*db);
    create_tables(db, Type.[Team_By_Code, Play_By_Code]);
    insert_many(db, Team_By_Code.[.{"2", "Reds"}, .{"1", "Blues"}]);
    insert_many(db, Play_By_Code.[.{name = "Ann", team = .{"2"}}, .{name = "Bob", team = .{"1"}}]);
    plan, _ := plan_schema(db, Type.[Slug, Play]); defer free_plan(*plan);
    expect_equal(kinds_of(plan), "RENAME_COLUMN");
    run_readme(t, db, plan_as_sql(plan));
    expect_equal(check_schema(db, Type.[Slug, Play]).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_text(db, "select group_concat(p.name || t.name) from (select * from players order by name) as p join teams as t on t.slug = p.team"), "AnnReds,BobBlues");
} @test

// Chains, swaps, and a rename whose old column is still there: copied by name, one column got another's values, or a key was taken for another.
renames_that_cannot_be_told_apart_are_blocked :: (t: *Test) {
    Swapped :: struct @table(pairs) { id: s64; @primary_key a: string; @renamed_from(b)
                                      b: string; @renamed_from(a)
    }
    Chained :: struct @table(pairs) { id: s64; @primary_key b: string; @renamed_from(a)
                                      c: string; @renamed_from(b)
    }
    Split   :: struct @table(pairs) { id: s64; @primary_key b: string; c: string; @renamed_from(a)
                                      d: string; @renamed_from(a)
    }
    Again   :: struct @table(pairs) { id: s64; @primary_key a: string = "x"; @default
                                      b: string; c: string; @renamed_from(a)
    }
    Keyed   :: struct @table(teams) { code: string; @primary_key @renamed_from(id)
                                      name: string; }
    db := memory_db(); defer close(*db);
    exec(db, "create table pairs(id integer primary key, a text not null, b text not null) strict; insert into pairs values (1, 'was a', 'was b')");
    exec(db, "create table teams(id text primary key not null, code text not null, name text not null) strict");
    blocked :: (t: *Test, db: Sqlite_Db, $schema: [] Type, why: string, loc := #caller_location) {
        plan, err := plan_schema(db, schema); defer free_plan(*plan);
        expect(plan.steps.count > 0 && plan.steps[0].kind == .BLOCKED, kinds_of(plan), loc = loc);
        expect(contains(plan_as_sql(plan), why), plan_as_sql(plan), loc = loc);
        expect_equal(apply_plan(db, plan).kind, Sqlite_Error_Kind.CONSTRAINT, loc = loc);
        expect(check_schema(db, schema).kind != .NONE, loc = loc);
    }
    blocked(t, db, Type.[Swapped], "the table has both");
    blocked(t, db, Type.[Chained], "the table has both");
    blocked(t, db, Type.[Split], "another column says the same");
    blocked(t, db, Type.[Again], "the model has both");
    blocked(t, db, Type.[Keyed], "the table has both");
    expect_equal(raw_text(db, "select a || b from pairs"), "was awas b");
} @test

// What is for a person is named, with what hangs on the table.
a_table_to_make_again_is_described :: (t: *Test) {
    Case :: struct { table: string; part: string; }
    for Case.[
        .{"create table numbered(id integer primary key, body text not null check (body <> 'check'))",                            ". It has a CHECK that the model doesn't have"},
        .{"create table numbered(id integer primary key, body text collate nocase not null)",                                     ". It has a COLLATE"},
        .{"create table numbered(id integer primary key autoincrement, body text not null)",                                      ". It has AUTOINCREMENT"},
        .{"create table numbered(id integer primary key, body text not null, n int as (length(body)), m int as (id + 1) stored)", ". It has the generated columns n, m"},
        .{"create table numbered(id integer primary key, body text not null default 'check collate' /* check */)",                ""},
    ] {
        db := memory_db(); defer close(*db);
        expect_equal(exec(db, it.table).kind, Sqlite_Error_Kind.NONE);
        plan, err := plan_schema(db, Type.[Numbered2]); defer free_plan(*plan);
        expect_equal(kinds_of(plan), "REBUILD", err.message);
        if it.part expect(contains(plan.steps[0].note, it.part), plan.steps[0].note);
        else       expect(!contains(plan.steps[0].note, "It has"), plan.steps[0].note);
        expect(contains(plan.steps[0].note, "The model's table: CREATE TABLE"), plan.steps[0].note);
        expect_equal(apply_plan(db, plan).kind, Sqlite_Error_Kind.CONSTRAINT);
    }
    // What can't be added in place.
    db := memory_db(); defer close(*db);
    create_table(db, Acct1);
    for_unique, _ := plan_schema(db, Type.[Acct_Unique]); defer free_plan(*for_unique);
    expect_equal(kinds_of(for_unique), "REBUILD");
    for_expression, _ := plan_schema(db, Type.[Acct_Expression]); defer free_plan(*for_expression);
    expect_equal(for_expression.steps[0].kind, Plan_Step_Kind.REBUILD);
    for_type, _ := plan_schema(db, Type.[Acct_Type_Changed]); defer free_plan(*for_type);
    expect(contains(for_type.steps[0].note, "email changes type from TEXT to BLOB"), for_type.steps[0].note);
    for_null, _ := plan_schema(db, Type.[Acct_Not_Null]); defer free_plan(*for_null);
    expect(for_null.steps.count > 0);
} @test

// ---- What is added ----

// A plan is for one schema, whoever changed it since, and whichever database has as many changes.
a_plan_for_another_schema_changes_nothing :: (t: *Test) {
    refused :: (t: *Test, db: Sqlite_Db, plan: Schema_Plan, loc := #caller_location) {
        err := apply_plan(db, plan);
        expect_equal(err.kind, Sqlite_Error_Kind.SCHEMA, loc = loc);
        expect(contains(err.message, "this isn't the schema that the plan was made from"), err.message, loc = loc);
        expect(!in_transaction(db), loc = loc);
        expect_equal(raw_int(db, "select count(*) from pragma_table_info('accounts') where name = 'age'"), 0, loc = loc);
    }
    db := memory_db(); defer close(*db);
    create_table(db, Acct1);
    plan, _ := plan_schema(db, Type.[Acct2]); defer free_plan(*plan);
    other := memory_db(); defer close(*other);
    exec(other, "create table accounts(id integer primary key autoincrement, email text not null) strict");
    refused(t, other, plan);
    exec(db, "create view everybody as select id from accounts");
    refused(t, db, plan);
    exec(db, "drop view everybody");
    expect_equal(apply_plan(db, plan).kind, Sqlite_Error_Kind.NONE);    // It's that schema again.
    again := apply_plan(db, plan);
    expect_equal(again.kind, Sqlite_Error_Kind.SCHEMA);
} @test

// A temporary table hides the real one, also from ALTER TABLE.
a_temporary_table_of_the_same_name_is_noticed :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Acct1);
    exec(db, "create temp table accounts(id integer primary key, email text not null) strict");
    plan, _ := plan_schema(db, Type.[Acct2]); defer free_plan(*plan);
    expect_equal(kinds_of(plan), "BLOCKED");
    exec(db, "drop table temp.accounts; create temp trigger tr after insert on main.accounts begin insert into ages select * from accounts; end");
    noticed, _ := plan_schema(db, Type.[Acct2]); defer free_plan(*noticed);
    expect(contains(kinds_of(noticed), "BLOCKED"), kinds_of(noticed));
} @test

// A name may have a newline, and what follows isn't SQL of ours.
names_stay_in_their_comments :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Acct1);
    exec(db, "create table keep(x int); alter table accounts add column \"b\ndrop table keep; --\" text");
    plan, _ := plan_schema(db, Type.[Acct_Unique]); defer free_plan(*plan);
    migrate(db, Orm_Migration.[.{1, "0001.sql", plan_as_sql(plan)}]);
    expect_equal(raw_int(db, "select count(*) from sqlite_schema where name = 'keep'"), 1);
    dropped, _ := plan_schema(db, Type.[Acct1]); defer free_plan(*dropped);
    expect_equal(kinds_of(dropped), "DROP_COLUMN");
    _, err := migrate(db, Orm_Migration.[.{1, "0001.sql", plan_as_sql(dropped)}]);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(raw_int(db, "select count(*) from sqlite_schema where name = 'keep'"), 1);
    expect_equal(check_schema(db, Type.[Acct1]).kind, Sqlite_Error_Kind.NONE);
} @test

// CREATE INDEX IF NOT EXISTS did nothing then, and the plan said ok.
an_index_whose_name_is_taken_adds_nothing :: (t: *Test) {
    Other :: struct @table(others) { id: s64; @primary_key n: int; @index(by_n) }
    db := memory_db(); defer close(*db);
    create_table(db, Acct1);
    exec(db, "create index by_n on accounts(email)");
    plan, _ := plan_schema(db, Type.[Acct1, Other]); defer free_plan(*plan);
    expect_equal(kinds_of(plan), "CREATE_TABLE CREATE_INDEX");
    err := apply_plan(db, plan);
    expect(err.kind != .NONE && contains(err.message, "by_n") && contains(err.message, "Nothing was changed"), err.message);
    expect_equal(raw_int(db, "select count(*) from sqlite_schema where name = 'others'"), 0);
} @test

// It would have got the column in place of the real one.
a_temporary_table_made_after_the_plan_is_noticed :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Acct1);
    plan, _ := plan_schema(db, Type.[Acct2]); defer free_plan(*plan);
    exec(db, "create temp table accounts(id integer primary key, email text not null) strict");
    expect_equal(apply_plan(db, plan).kind, Sqlite_Error_Kind.SCHEMA);
    exec(db, "drop table temp.accounts");
    expect_equal(apply_plan(db, plan).kind, Sqlite_Error_Kind.NONE);
    expect_equal(check_schema(db, Type.[Acct2]).kind, Sqlite_Error_Kind.NONE);
} @test

a_plan_inside_a_transaction_is_refused :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Acct1);
    plan, _ := plan_schema(db, Type.[Acct2]); defer free_plan(*plan);
    exec(db, "BEGIN");
    expect_equal(apply_plan(db, plan).kind, Sqlite_Error_Kind.MISUSE);
    expect(in_transaction(db));
    exec(db, "ROLLBACK");
} @test

// The columns before it are undone too, and the message names the index.
a_unique_index_over_duplicates_adds_nothing :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Acct1);
    exec(db, "insert into accounts(email) values ('a'), ('a')");
    plan, _ := plan_schema(db, Type.[Acct2]); defer free_plan(*plan);
    free(plan.steps[2].sql);
    plan.steps[2].sql = copy_string("CREATE UNIQUE INDEX one_of_each ON accounts(email)");
    err := apply_plan(db, plan);
    expect_equal(err.kind, Sqlite_Error_Kind.CONSTRAINT);
    expect(contains(err.message, "Nothing was changed") && contains(err.message, "one_of_each"), err.message);
    expect_equal(raw_int(db, "select count(*) from pragma_table_info('accounts')"), 2);
    expect(!in_transaction(db));
} @test

// A new column changes what `*` is, which column a name means, and how many values an insert without names needs.
a_column_that_a_view_or_trigger_would_notice_is_blocked :: (t: *Test) {
    Case :: struct { sql: string; who: string; }
    for Case.[
        .{"create view v as select * from accounts",                                                                              "view v"},
        .{"create view v as select a.* from \"accounts\" as a",                                                                   "view v"},
        .{"create view v as select email, (select age from ages) from accounts",                                                   "view v"},
        .{"create trigger tr after insert on ages begin insert into accounts values (null, 'x'); end",                             "trigger tr"},
        .{"create trigger tr after insert on accounts begin insert into ages select \"AGE\" from ages; end",                       "trigger tr"},
        .{"create view v as select email from accounts natural join ages",                                                        "view v"},
        .{"create view v as select email from main.accounts NATURAL LEFT JOIN ages",                                              "view v"},
        .{"create trigger tr after insert on ages begin delete from ages where rowid in accounts; end",                              "trigger tr"},
        .{"create trigger tr after insert on ages begin delete from ages where rowid in main.[Accounts]; end",                       "trigger tr"},
        .{"create trigger tr after insert on accounts begin insert into ages (age) values (new.id); update accounts set email = 'y' where accounts.id = new.id; delete from accounts where id = 9; end", "trigger tr"},
        .{"create trigger tr after insert on accounts begin update accounts set email = 'y' where accounts.id = new.id; delete from accounts where id = 9; end", ""},
        .{"create view v as select a.email, accounts.id from accounts, ages join (accounts as a) on a.id = accounts.id",            ""},
        .{"create view v as select count(*), email, id * 2 from accounts /* * age */ where email <> 'x'",                          ""},
        .{"create view v as select * from ages",                                                                                   ""},
        .{"create trigger tr after insert on ages begin insert into accounts (email) values ('x'); end",                           ""},
    ] {
        db := memory_db(); defer close(*db);
        create_table(db, Acct1);
        e := exec(db, "create table ages(age int)");
        e = exec(db, it.sql);
        expect_equal(e.kind, Sqlite_Error_Kind.NONE, tprint("% (%)", e.message, it.sql));
        plan, _ := plan_schema(db, Type.[Acct2]); defer free_plan(*plan);
        if it.who {
            expect(contains(kinds_of(plan), "BLOCKED"), it.sql);
            expect(contains(plan_as_sql(plan), tprint("would change what the % means", it.who)), plan_as_sql(plan));
            expect_equal(apply_plan(db, plan).kind, Sqlite_Error_Kind.CONSTRAINT);
        } else {
            expect_equal(kinds_of(plan), "ADD_COLUMN ADD_COLUMN CREATE_INDEX", it.sql);
            err := apply_plan(db, plan);
            expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
        }
    }
} @test

// A file that plans wrote up to 3.54.1-1 turns this on, and one that failed left it on.
a_migration_that_fails_leaves_the_connection_as_it_was :: (t: *Test) {
    db := memory_db(); defer close(*db);
    _, err := migrate(db, Orm_Migration.[.{1, "0001.sql", "PRAGMA Legacy_Alter_Table = ON;\nselect nothing;"}]);
    expect_equal(err.kind, Sqlite_Error_Kind.ERROR);
    expect_equal(raw_int(db, "PRAGMA legacy_alter_table"), 0);
} @test

// The old check by its other form, for a member that may be null, and under the name the column had.
an_old_json_array_is_found_in_every_form :: (t: *Test) {
    Crate :: struct @table(crates) { id: s64; @primary_key amounts: Orm_Nullable([3] int); @json @renamed_from(numbers) }
    for string.[
        "create table crates (\"id\" INTEGER PRIMARY KEY, \"amounts\" TEXT CHECK (\"amounts\" IS NULL OR json_valid(\"amounts\")) CHECK (\"amounts\" IS NULL OR length(\"amounts\") = 24)) STRICT",
        "create table crates (\"id\" INTEGER PRIMARY KEY, \"numbers\" TEXT CHECK (\"numbers\" IS NULL OR json_valid(\"numbers\")) CHECK (\"numbers\" IS NULL OR length(\"numbers\") = 24)) STRICT",
    ] {
        db := memory_db(); defer close(*db);
        expect_equal(exec(db, it).kind, Sqlite_Error_Kind.NONE);
        exec(db, "insert into crates values (1, '[11111111,22222222,3333]')");
        expect_equal(raw_int(db, "select count(*) from crates"), 1);
        plan, err := plan_schema(db, Type.[Crate]); defer free_plan(*plan);
        expect(contains(kinds_of(plan), "REBUILD"), kinds_of(plan));
        noted := false;
        for plan.steps {
            if contains(it.note, "amounts has a check for the size of a blob, and it's JSON") noted = true;
            expect(!contains(it.note, "a CHECK that the model doesn't have"), it.note);    // It's the ORM's own, by mistake.
        }
        expect(noted, plan_as_sql(plan));
    }
} @test

// A check of the user's own is none of the planner's business, nor is a blob's.
other_checks_are_left_alone :: (t: *Test) {
    db := memory_db(); defer close(*db);
    Blobs :: struct @table(blobs) { id: s64; @primary_key amounts: [3] u8; text: string; @json }
    create_table(db, Blobs);
    expect_equal(check_schema(db, Type.[Blobs]).kind, Sqlite_Error_Kind.NONE);
    exec(db, "drop table blobs; create table blobs(id integer primary key, amounts blob not null, \"text\" text not null check (length(\"text\") = 5)) strict");
    expect_equal(check_schema(db, Type.[Blobs]).kind, Sqlite_Error_Kind.NONE);
} @test
