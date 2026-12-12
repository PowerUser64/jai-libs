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
    expect_equal(apply_plan(db, plan, allow = .ADDITIVE).kind, Sqlite_Error_Kind.NONE);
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
    expect_equal(apply_plan(db, plan, allow = .ADDITIVE).kind, Sqlite_Error_Kind.NONE);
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
    err = apply_plan(db, plan, allow = .ADDITIVE | .RENAME | .DROP_COLUMN | .REBUILD);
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
    refused := apply_plan(db, plan, allow = .ADDITIVE);
    expect_equal(refused.kind, Sqlite_Error_Kind.CONSTRAINT);
    expect_equal(raw_int(db, "select count(*) from pragma_table_info('accounts') where name = 'email'"), 1);
    expect_equal(apply_plan(db, plan, allow = .RENAME).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_text(db, "select mail from accounts"), "kept");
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
    expect_equal(apply_plan(db, plan, allow = .ADDITIVE).kind, Sqlite_Error_Kind.CONSTRAINT);
    expect_equal(raw_text(db, "select email from accounts"), "gone");
    expect_equal(apply_plan(db, plan, allow = .DROP_COLUMN).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from pragma_table_info('accounts') where name = 'email'"), 0);
    expect_equal(raw_int(db, "select count(*) from accounts"), 1);
} @test

a_rebuild_with_a_lost_column_needs_both_permissions :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Acct2);    // age is indexed, so DROP COLUMN can't do it.
    exec(db, "insert into accounts(email) values ('a')");
    plan, _ := plan_schema(db, Type.[Acct1]); defer free_plan(*plan);
    expect_equal(plan.steps[0].kind, Plan_Step_Kind.REBUILD);
    expect(plan.steps[0].loses_data);
    expect_equal(apply_plan(db, plan, allow = .REBUILD).kind, Sqlite_Error_Kind.CONSTRAINT);
    expect_equal(raw_int(db, "select count(*) from pragma_table_info('accounts')"), 4);
    expect_equal(apply_plan(db, plan, allow = .REBUILD | .DROP_COLUMN).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from pragma_table_info('accounts')"), 2);
    expect_equal(raw_text(db, "select email from accounts"), "a");
    // The index on the lost column went with it.
    expect_equal(raw_int(db, "select count(*) from sqlite_schema where name = 'accounts_age_idx'"), 0);
} @test

a_rebuild_that_renames_keeps_hand_made_indexes :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Acct1);
    exec(db, "insert into accounts(email) values ('a'); create index by_email on accounts(email);");
    // Becoming not-strict takes a rebuild, and the rename comes along with it.
    Acct_Loose :: struct @table(accounts) @not_strict { id: s64; @primary_key mail: string; @renamed_from(email) }
    plan, _ := plan_schema(db, Type.[Acct_Loose]); defer free_plan(*plan);
    expect_equal(kinds_of(plan), "REBUILD");
    err := apply_plan(db, plan, allow = .REBUILD);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(raw_text(db, "select mail from accounts"), "a");
    expect_equal(raw_text(db, "select group_concat(name) from pragma_index_info('by_email')"), "mail");
} @test

unique_and_expression_defaults_need_a_rebuild :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Acct1);
    exec(db, "insert into accounts(email) values ('a'), ('b')");

    plan, _ := plan_schema(db, Type.[Acct_Unique]); defer free_plan(*plan);
    expect_equal(kinds_of(plan), "REBUILD");
    expect(!plan.steps[0].loses_data);
    expect_equal(apply_plan(db, plan, allow = .ADDITIVE).kind, Sqlite_Error_Kind.CONSTRAINT);
    expect_equal(apply_plan(db, plan, allow = .REBUILD).kind, Sqlite_Error_Kind.NONE);
    expect_equal(exec(db, "insert into accounts(email) values ('a')").code, cast(s32) C.CONSTRAINT_UNIQUE);
    again, _ := plan_schema(db, Type.[Acct_Unique]); defer free_plan(*again);
    expect_equal(again.steps.count, 0);

    expression, _ := plan_schema(db, Type.[Acct_Expression]); defer free_plan(*expression);
    expect_equal(expression.steps[0].kind, Plan_Step_Kind.REBUILD);
    expect_equal(apply_plan(db, expression, allow = .REBUILD).kind, Sqlite_Error_Kind.NONE);
    expect(raw_int(db, "select min(created) from accounts") > 1000000000);
    expect_equal(raw_int(db, "select count(*) from accounts"), 2);
} @test

a_column_that_changes_its_type_is_refused :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Acct1);
    exec(db, "insert into accounts(email) values ('text, not a blob')");
    plan, _ := plan_schema(db, Type.[Acct_Type_Changed]); defer free_plan(*plan);
    expect_equal(kinds_of(plan), "BLOCKED");
    expect(contains(plan.steps[0].note, "email changes type from TEXT to BLOB"), plan.steps[0].note);
    err := apply_plan(db, plan, allow = .REBUILD);
    expect_equal(err.kind, Sqlite_Error_Kind.CONSTRAINT);
    expect(contains(err.message, "Nothing was changed"), err.message);
    expect(!in_transaction(db));
    expect_equal(raw_text(db, "select email from accounts"), "text, not a blob");
    expect_equal(raw_text(db, "select type from pragma_table_info('accounts') where name = 'email'"), "TEXT");
} @test

// What the copy holds is compared with what it's of, before that goes.
numbers_stay_equal_or_the_rebuild_stops :: (t: *Test) {
    Whole :: struct @table(numbers) { id: s64; @primary_key n: s64; }
    Real  :: struct @table(numbers) { id: s64; @primary_key n: float64; }
    db := memory_db(); defer close(*db);
    create_table(db, Whole);
    exec(db, "insert into numbers(n) values (5), (-7), (5)");
    plan, _ := plan_schema(db, Type.[Real]); defer free_plan(*plan);
    expect_equal(kinds_of(plan), "REBUILD");
    expect_equal(apply_plan(db, plan, allow = .REBUILD).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_text(db, "select group_concat(n || typeof(n)) from numbers"), "5.0real,-7.0real,5.0real");

    exec(db, "drop table numbers");
    create_table(db, Whole);
    exec(db, "insert into numbers(n) values (9007199254740993)");    // No float64 is this.
    plan2, _ := plan_schema(db, Type.[Real]); defer free_plan(*plan2);
    err := apply_plan(db, plan2, allow = .REBUILD);
    expect(contains(err.message, "the copy of numbers has other values. Nothing was changed"), err.message);
    expect_equal(raw_text(db, "select n || typeof(n) from numbers"), "9007199254740993integer");
    expect_equal(raw_int(db, "select count(*) from sqlite_schema where name like 'orm_new%'"), 0);
    expect_equal(raw_int(db, "PRAGMA legacy_alter_table"), 0);
    expect(!in_transaction(db));
} @test

// An enum by its number became one by its name, and no select could read the table.
an_enum_that_changes_its_form_is_refused :: (t: *Test) {
    Level :: enum u8 { LOW; HIGH; }
    By_Number :: struct @table(customers) { id: s64; @primary_key level: Level; }
    By_Name   :: struct @table(customers) { id: s64; @primary_key level: Level; @as_text }
    db := memory_db(); defer close(*db);
    create_table(db, By_Number);
    insert_many(db, By_Number.[.{level = .HIGH}, .{level = .LOW}]);
    plan, _ := plan_schema(db, Type.[By_Name]); defer free_plan(*plan);
    expect_equal(kinds_of(plan), "BLOCKED");
    // As the README says.
    err := exec(db, #string SQL
ALTER TABLE customers ADD COLUMN level_name TEXT NOT NULL DEFAULT '';
UPDATE customers SET level_name = CASE level WHEN 0 THEN 'LOW' WHEN 1 THEN 'HIGH' END;
ALTER TABLE customers DROP COLUMN level;
ALTER TABLE customers RENAME COLUMN level_name TO level;
SQL);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    rows, e := select(db, By_Name, order_by = #code it.id); defer free_rows(rows);
    expect(rows.count == 2 && rows[0].level == .HIGH && rows[1].level == .LOW, e.message);
    back, _ := plan_schema(db, Type.[By_Number]); defer free_plan(*back);
    expect(contains(kinds_of(back), "BLOCKED"), kinds_of(back));
} @test

Team_By_Code :: struct @table(teams)   { code: string; @primary_key name: string; }
Play_By_Code :: struct @table(players) { id: s64; @primary_key name: string; team: Orm_Id(Team_By_Code, string); @on_delete(cascade) }
Team_By_Id   :: struct @table(teams)   { id: s64; @primary_key code: string; @unique name: string; }
Play_By_Id   :: struct @table(players) { id: s64; @primary_key name: string; team: Orm_Id(Team_By_Id); @on_delete(cascade) }

// The codes are numbers too, so that the players would be in other teams, and every foreign key would hold.
a_reference_to_another_key_is_refused :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_tables(db, Type.[Team_By_Code, Play_By_Code]);
    insert_many(db, Team_By_Code.[.{"2", "Reds"}, .{"1", "Blues"}]);
    insert_many(db, Play_By_Code.[.{name = "Ann", team = .{"2"}}, .{name = "Bob", team = .{"1"}}]);
    plan, _ := plan_schema(db, Type.[Team_By_Id, Play_By_Id]); defer free_plan(*plan);
    noted := false;
    for plan.steps if contains(it.note, "team refers to teams.id now, and its values are from teams.code") noted = true;
    expect(noted, plan_as_sql(plan));
    expect_equal(apply_plan(db, plan, allow = .ADDITIVE | .REBUILD | .DROP_COLUMN).kind, Sqlite_Error_Kind.CONSTRAINT);
    expect_equal(raw_text(db, "select group_concat(team) from (select team from players order by name)"), "2,1");

    // As the README says, as a migration.
    applied, err := migrate(db, Orm_Migration.[.{1, "0001_team_ids.sql", #string SQL
-- orm: foreign-keys-off
CREATE TABLE new_teams (id INTEGER PRIMARY KEY, code TEXT NOT NULL UNIQUE, name TEXT NOT NULL) STRICT;
INSERT INTO new_teams (code, name) SELECT code, name FROM teams;
CREATE TABLE new_players (id INTEGER PRIMARY KEY, name TEXT NOT NULL, team INTEGER NOT NULL REFERENCES new_teams(id) ON DELETE CASCADE) STRICT;
INSERT INTO new_players (id, name, team) SELECT p.id, p.name, t.id FROM players AS p LEFT JOIN new_teams AS t ON t.code = p.team;
DROP TABLE players;
DROP TABLE teams;
ALTER TABLE new_teams RENAME TO teams;
ALTER TABLE new_players RENAME TO players;
SQL}]);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(raw_text(db, "select group_concat(p.name || t.name) from (select * from players order by name) as p join teams as t on t.id = p.team"), "AnnReds,BobBlues");
    after, _ := plan_schema(db, Type.[Team_By_Id, Play_By_Id]); defer free_plan(*after);
    expect_equal(kinds_of(after), "");
} @test

// The same column type, and the keys of another table.
a_reference_to_another_table_is_refused :: (t: *Test) {
    Cat  :: struct @table(cats) { id: s64; @primary_key }
    Dog  :: struct @table(dogs) { id: s64; @primary_key }
    Toy  :: struct @table(toys) { id: s64; @primary_key owner: Orm_Id(Cat); }
    Toy2 :: struct @table(toys) { id: s64; @primary_key owner: Orm_Id(Dog); }
    db := memory_db(); defer close(*db);
    create_tables(db, Type.[Cat, Dog, Toy]);
    exec(db, "insert into cats values (1); insert into dogs values (1); insert into toys values (1, 1)");
    plan, _ := plan_schema(db, Type.[Cat, Dog, Toy2]); defer free_plan(*plan);
    expect_equal(kinds_of(plan), "BLOCKED");
    expect(contains(plan.steps[0].note, "owner refers to dogs.id now, and its values are from cats.id"), plan.steps[0].note);
} @test

// A table that the models don't know may refer to the primary key, whichever that is.
a_key_that_another_table_means_without_naming_it :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Team_By_Code);
    exec(db, "insert into teams values ('2', 'Reds'), ('1', 'Blues'); create table fans(name text, team text references teams); insert into fans values ('Zoe', '2')");
    plan, _ := plan_schema(db, Type.[Team_By_Id]); defer free_plan(*plan);
    expect(contains(plan_as_sql(plan), "fans refers to the primary key without naming it"), plan_as_sql(plan));
    expect(contains(kinds_of(plan), "BLOCKED"));
    exec(db, "drop table fans");
    alone, _ := plan_schema(db, Type.[Team_By_Id]); defer free_plan(*alone);
    expect_equal(kinds_of(alone), "REBUILD");
    expect_equal(apply_plan(db, alone, allow = .REBUILD).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_text(db, "select group_concat(code || name) from (select * from teams order by code)"), "1Blues,2Reds");
} @test

// The key keeps its values under another name.
a_renamed_key_keeps_its_references :: (t: *Test) {
    Slug :: struct @table(teams)   { slug: string; @primary_key @renamed_from(code)
                                     name: string; }
    Play :: struct @table(players) { id: s64; @primary_key name: string; team: Orm_Id(Slug, string); @on_delete(cascade) }
    db := memory_db(); defer close(*db);
    create_tables(db, Type.[Team_By_Code, Play_By_Code]);
    insert_many(db, Team_By_Code.[.{"2", "Reds"}, .{"1", "Blues"}]);
    insert_many(db, Play_By_Code.[.{name = "Ann", team = .{"2"}}, .{name = "Bob", team = .{"1"}}]);
    plan, _ := plan_schema(db, Type.[Slug, Play]); defer free_plan(*plan);
    expect(!contains(kinds_of(plan), "BLOCKED"), plan_as_sql(plan));
    err := apply_plan(db, plan, allow = .RENAME | .REBUILD);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(raw_text(db, "select group_concat(p.name || t.name) from (select * from players order by name) as p join teams as t on t.slug = p.team"), "AnnReds,BobBlues");
    expect_equal(check_schema(db, Type.[Slug, Play]).kind, Sqlite_Error_Kind.NONE);
} @test

// A column that came after the plan went with the old table, without .DROP_COLUMN.
a_plan_that_is_out_of_date_changes_nothing :: (t: *Test) {
    Once :: struct @table(things) { id: s64; @primary_key name: string; }
    Then :: struct @table(things) { id: s64; @primary_key name: Orm_Nullable(string); }
    db := memory_db(); defer close(*db);
    create_table(db, Once);
    insert_id(db, Once.{name = "x"});
    plan, _ := plan_schema(db, Type.[Then]); defer free_plan(*plan);
    file := copy_string(plan_as_sql(plan),, temp);
    exec(db, "alter table things add column precious text; update things set precious = 'gold'");
    err := apply_plan(db, plan, allow = .REBUILD);
    expect_equal(err.kind, Sqlite_Error_Kind.SCHEMA);
    expect(contains(err.message, "the schema has changed since this plan was made"), err.message);
    expect_equal(raw_text(db, "select precious from things"), "gold");
    expect(!in_transaction(db));
    // Nor does the plan as a migration.
    _, e := migrate(db, Orm_Migration.[.{1, "0001_things.sql", file}]);
    expect(contains(e.message, "migration 0001_things.sql: things has other columns than when this was written, id, name"), e.message);
    expect_equal(raw_text(db, "select precious from things"), "gold");
    // A new plan says what it would drop.
    again, _ := plan_schema(db, Type.[Then]); defer free_plan(*again);
    expect(again.steps[0].loses_data);
    expect_equal(apply_plan(db, again, allow = .REBUILD).kind, Sqlite_Error_Kind.CONSTRAINT);
} @test

// Other names of the same types, as other programs write them.
types_under_other_names_are_copied :: (t: *Test) {
    Old :: struct @table(adopted) { id: s64; @primary_key name: string; on: bool; n: s64; }
    db := memory_db(); defer close(*db);
    exec(db, "create table adopted(id integer primary key, name varchar(20) not null, 'on' boolean not null, n bigint not null); insert into adopted values (1, '007', 1, 5)");
    plan, _ := plan_schema(db, Type.[Old]); defer free_plan(*plan);
    expect_equal(kinds_of(plan), "REBUILD");
    err := apply_plan(db, plan, allow = .REBUILD);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    row := find(db, Old, 1); defer free_row(*row);
    expect(row.name == "007" && row.on && row.n == 5);
} @test

tightening_to_not_null_with_nulls_in_place_fails_safely :: (t: *Test) {
    db := memory_db(); defer close(*db);
    exec(db, "create table accounts(id integer primary key, email text not null, nick text) strict");
    exec(db, "insert into accounts(email, nick) values ('a', null)");
    plan, _ := plan_schema(db, Type.[Acct_Not_Null]); defer free_plan(*plan);
    expect_equal(plan.steps[0].kind, Plan_Step_Kind.REBUILD);
    err := apply_plan(db, plan, allow = .REBUILD);
    expect_equal(err.kind, Sqlite_Error_Kind.CONSTRAINT);
    expect_equal(err.code, cast(s32) C.CONSTRAINT_NOTNULL);
    expect_equal(raw_int(db, "select count(*) from accounts where nick is null"), 1);
} @test

family_db :: () -> Sqlite_Db {
    db := memory_db();
    create_tables(db, Type.[Parent1, Child]);
    exec(db, "insert into parent values (1, 'p'); insert into child values (1, 1), (2, 1);");
    return db;
}

a_rebuild_keeps_children_and_restores_foreign_keys :: (t: *Test) {
    db := family_db(); defer close(*db);
    plan, err := plan_schema(db, Type.[Parent2]); defer free_plan(*plan);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(kinds_of(plan), "REBUILD");
    expect_equal(apply_plan(db, plan, allow = .REBUILD).kind, Sqlite_Error_Kind.NONE);

    expect_equal(raw_int(db, "select count(*) from child"), 2);    // 2 of 2.
    expect_equal(raw_int(db, "select extra from parent"), 2);
    expect_equal(raw_int(db, "PRAGMA foreign_keys"), 1);
    expect_equal(raw_int(db, "select count(*) from pragma_foreign_key_check"), 0);
    expect_equal(raw_int(db, "PRAGMA legacy_alter_table"), 0);
    // The child's foreign key still works, in both directions.
    expect_equal(exec(db, "insert into child values (3, 99)").code, cast(s32) C.CONSTRAINT_FOREIGNKEY);
    exec(db, "delete from parent where id = 1");
    expect_equal(raw_int(db, "select count(*) from child"), 0);
} @test

a_rebuild_written_as_a_migration_file_keeps_children_too :: (t: *Test) {
    db := family_db(); defer close(*db);
    plan, _ := plan_schema(db, Type.[Parent2]); defer free_plan(*plan);
    text := plan_as_sql(plan);
    expect(begins_with(text, "-- orm: foreign-keys-off\n"), text);
    list := Orm_Migration.[.{1, "0001.sql", text}];
    applied, err := migrate(db, list);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(applied, 1);
    expect_equal(raw_int(db, "select count(*) from child"), 2);
    expect_equal(raw_int(db, "PRAGMA foreign_keys"), 1);
    expect_equal(check_schema(db, Type.[Parent2]).kind, Sqlite_Error_Kind.NONE);
} @test

indexes_triggers_and_views_survive_a_rebuild :: (t: *Test) {
    db := family_db(); defer close(*db);
    exec(db, #string SQL
        create table log(what text);
        create index parent_hand_made on parent(name);
        create trigger parent_logged after insert on parent begin insert into log values (new.name); end;
        create view parent_names as select name from parent;
SQL);
    plan, _ := plan_schema(db, Type.[Parent2]); defer free_plan(*plan);
    err := apply_plan(db, plan, allow = .REBUILD);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(raw_int(db, "select count(*) from sqlite_schema where name = 'parent_hand_made'"), 1);
    expect_equal(raw_int(db, "select count(*) from sqlite_schema where name = 'parent_logged'"), 1);
    expect_equal(raw_text(db, "select name from parent_names"), "p");
    exec(db, "insert into parent(id, name) values (2, 'q')");
    expect_equal(raw_text(db, "select what from log"), "q");
} @test

an_expression_index_does_not_stop_a_plan :: (t: *Test) {
    db := family_db(); defer close(*db);
    exec(db, "create index parent_lower on parent(lower(name))");
    plan, err := plan_schema(db, Type.[Parent2]); defer free_plan(*plan);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    err = apply_plan(db, plan, allow = .REBUILD);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
    expect_equal(raw_int(db, "select count(*) from sqlite_schema where name = 'parent_lower'"), 1);
} @test

a_rebuild_that_breaks_a_key_rolls_back :: (t: *Test) {
    db := family_db(); defer close(*db);
    // A child pointing nowhere, slipped in with enforcement off.
    exec(db, "PRAGMA foreign_keys = OFF; insert into child values (9, 99); PRAGMA foreign_keys = ON;");
    plan, _ := plan_schema(db, Type.[Parent2]); defer free_plan(*plan);
    err := apply_plan(db, plan, allow = .REBUILD);
    expect_equal(err.kind, Sqlite_Error_Kind.CONSTRAINT);
    expect(contains(err.message, "break a foreign key"), err.message);
    expect_equal(raw_int(db, "select count(*) from pragma_table_info('parent') where name = 'extra'"), 0);
    expect_equal(raw_int(db, "select count(*) from child"), 3);
    expect_equal(raw_int(db, "PRAGMA foreign_keys"), 1);
} @test

a_rebuild_inside_a_transaction_is_refused :: (t: *Test) {
    db := family_db(); defer close(*db);
    plan, _ := plan_schema(db, Type.[Parent2]); defer free_plan(*plan);
    exec(db, "BEGIN");
    err := apply_plan(db, plan, allow = .REBUILD);
    expect_equal(err.kind, Sqlite_Error_Kind.MISUSE);
    expect(in_transaction(db));
    exec(db, "ROLLBACK");
    expect_equal(raw_int(db, "select count(*) from pragma_table_info('parent') where name = 'extra'"), 0);
} @test

an_empty_plan_applies_as_a_no_op :: (t: *Test) {
    db := memory_db(); defer close(*db);
    empty: Schema_Plan;
    expect_equal(apply_plan(db, empty, allow = .ADDITIVE).kind, Sqlite_Error_Kind.NONE);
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

// ---- AUTOINCREMENT ----

Numbered1 :: struct @table(numbered) @not_strict { id: s64; @primary_key body: string; }
Numbered2 :: struct @table(numbered) { key: s64; @primary_key @renamed_from(id) body: string; @unique }
Numbered_By_Text :: struct @table(numbered) { id: string; @primary_key body: string; }
Numbered_Rowless :: struct @table(numbered) @without_rowid { id: s64; @primary_key body: string; }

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

// Without it, the id of a deleted row is given to the next one, and whatever still has the old id means the new row.
a_rebuild_keeps_autoincrement_and_its_counter :: (t: *Test) {
    for rows: 0..2 {
        db := memory_db(); defer close(*db);
        exec(db, "create table numbered(\"id\" integer /* autoincrement? */ primary key AutoIncrement not null, body text not null)");
        exec(db, "insert into numbered(body) values ('a'), ('b'), ('c'), ('d')");
        exec(db, "delete from numbered where id > ?", rows);
        plan, err := plan_schema(db, Type.[Numbered2]); defer free_plan(*plan);
        expect_equal(kinds_of(plan), "REBUILD", err.message);
        expect(!contains(plan.steps[0].note, "loses"), plan.steps[0].note);
        err = apply_plan(db, plan, allow = .REBUILD);
        expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
        expect_equal(raw_int(db, "select count(*) from numbered"), rows);
        id, err2 := insert_id(db, Numbered2.{body = "new"});
        expect_equal(id.value, 5, err2.message);
        expect_equal(raw_text(db, "select group_concat(name || seq) from sqlite_sequence"), "numbered5");
        again, _ := plan_schema(db, Type.[Numbered2]); defer free_plan(*again);
        expect_equal(kinds_of(again), "");
    }
    // A table that never had a row has no counter yet.
    db := memory_db(); defer close(*db);
    exec(db, "create table numbered(id integer primary key autoincrement, body text not null)");
    plan, _ := plan_schema(db, Type.[Numbered2]); defer free_plan(*plan);
    expect_equal(apply_plan(db, plan, allow = .REBUILD).kind, Sqlite_Error_Kind.NONE);
    expect(contains(raw_text(db, "select sql from sqlite_schema where name = 'numbered'"), "PRIMARY KEY AUTOINCREMENT"));
} @test

// A rule that a model can't say is gone after a rebuild, so the plan says so.
a_rebuild_says_what_it_loses :: (t: *Test) {
    Rule_And_Note :: struct { table: string; part: string; }
    for Rule_And_Note.[
        .{"create table numbered(id integer primary key, body text not null check (body <> 'check'))",                           "; it loses a CHECK that the model doesn't have"},
        .{"create table numbered(id integer primary key, body text collate nocase not null)",                                    "; it loses a COLLATE"},
        .{"create table numbered(id integer primary key, body text not null, n int as (length(body)), m int as (id + 1) stored)", "; it loses the generated columns n, m"},
        .{"create table numbered(id integer primary key, body text not null default 'check collate' /* check */)",               ""},
    ] {
        db := memory_db(); defer close(*db);
        expect_equal(exec(db, it.table).kind, Sqlite_Error_Kind.NONE);
        plan, err := plan_schema(db, Type.[Numbered2]); defer free_plan(*plan);
        expect_equal(kinds_of(plan), "REBUILD", err.message);
        note := plan.steps[0].note;
        if it.part expect(ends_with(note, it.part), note);
        else       expect(!contains(note, "it loses"), note);
        expect_equal(apply_plan(db, plan, allow = .REBUILD).kind, Sqlite_Error_Kind.NONE);
    }
    // The checks that the model has itself aren't lost.
    Checked :: struct @table(checked) { id: s64; @primary_key data: Orm_Json; @json hash: [4] u8; }
    db := memory_db(); defer close(*db);
    create_table(db, Checked);
    made := raw_text(db, "select sql from sqlite_schema where name = 'checked'");
    expect(contains(made, "CHECK"), made);
    exec(db, "drop table checked");
    exec(db, replace(made, "STRICT", "",, temp));
    plan, _ := plan_schema(db, Type.[Checked]); defer free_plan(*plan);
    expect_equal(kinds_of(plan), "REBUILD");
    expect(!contains(plan.steps[0].note, "it loses"), plan.steps[0].note);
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
    apply_plan(db, plan, allow = .ADDITIVE);
    expect_equal(check_schema(db, Type.[Tagged]).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from sqlite_schema where type = 'index' and sql like '%where%'"), 1);
} @test

a_rebuild_adds_no_autoincrement :: (t: *Test) {
    db := memory_db(); defer close(*db);
    exec(db, "create table numbered(id integer primary key, body text not null default 'autoincrement' -- autoincrement\n)");
    plan, _ := plan_schema(db, Type.[Numbered2]); defer free_plan(*plan);
    expect(!contains(plan.steps[0].sql, "AUTOINCREMENT"), plan.steps[0].sql);
    // A key of another kind can't have it, and the plan says so.
    other := memory_db(); defer close(*other);
    exec(other, "create table numbered(id integer primary key autoincrement, body text not null)");
    plan2, _ := plan_schema(other, Type.[Numbered_Rowless]); defer free_plan(*plan2);
    expect(contains(plan2.steps[0].note, "it loses AUTOINCREMENT"), plan2.steps[0].note);
    expect(!contains(plan2.steps[0].sql, "AUTOINCREMENT"), plan2.steps[0].sql);
} @test

// ---- The README's way to make an old table again ----

#import "File";

// The first ```jai block after some text of the README, or "" where there's no README.
readme_code :: (after: string) -> string {
    text, ok := read_entire_file(tprint("%../../README.md", #filepath), log_errors = false);
    if !ok return "";
    start := find_index_from_left(text, after);
    assert(start >= 0, "the README has no `%`", after);
    start = find_index_from_left(text, "```jai", start);
    start = find_index_from_left(text, "\n", start);
    end := find_index_from_left(text, "```", start);
    return slice(text, start, end - start);
}

Stock :: struct @table(stock) { id: s64; @primary_key amounts: [3] int; @json name: string; @index(stock_by_name) }
Move  :: struct @table(moves) { id: s64; @primary_key stock: Orm_Id(Stock); @on_delete(cascade) }

an_old_json_array_is_made_again_as_the_readme_says :: (t: *Test) {
    CODE :: #run readme_code("**A `[N] T` column with `@json` had a check for the size of a blob,**");
    #if !CODE {
        skip(t, "no README here");
    } else {
        db := memory_db(); defer close(*db);
        e := exec(db, #string SQL
            create table "stock" ("id" INTEGER PRIMARY KEY, "amounts" TEXT NOT NULL CHECK (json_valid("amounts")) CHECK (length("amounts") = 24), "name" TEXT NOT NULL) STRICT;
            create index stock_by_name on stock(name);
            create index my_own on stock(name, id) where id > 0;
            insert into stock values (1, '[11111111,22222222,3333]', 'a');
            create table log(what text) strict;
            create trigger noted after update on stock begin insert into log values (new.name); end;
            create view names as select name from stock;
SQL);
        expect_equal(e.kind, Sqlite_Error_Kind.NONE, e.message);
        create_table(db, Move);
        insert_id(db, Move.{stock = .{1}});
        _, e2 := insert_id(db, Stock.{name = "b"});
        expect_equal(e2.kind, Sqlite_Error_Kind.CONSTRAINT);
        SCHEMA :: Type.[Stock, Move];
        expect(contains(check_schema(db, SCHEMA).message, "amounts has a check for the size of a blob, and it's JSON"));
        {
            #insert CODE;
            expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
            expect_equal(kinds_of(plan), "REBUILD");
        }
        expect_equal(raw_int(db, "select count(*) from moves where stock = 1"), 1);
        expect_equal(raw_text(db, "select amounts || name from stock"), "[11111111,22222222,3333]a");
        expect_equal(raw_text(db, "select group_concat(name) from (select name from sqlite_schema where type <> 'table' order by name)"), "my_own,names,noted,stock_by_name");
        expect_equal(raw_int(db, "pragma foreign_keys"), 1);
        _, e2 = insert_id(db, Stock.{name = "b"});
        expect_equal(e2.kind, Sqlite_Error_Kind.NONE, e2.message);
        expect_equal(raw_text(db, "select group_concat(name) from names"), "a,b");
        exec(db, "update stock set name = 'c' where id = 1");
        expect_equal(raw_text(db, "select what from log"), "c");
        expect_equal(check_schema(db, SCHEMA).kind, Sqlite_Error_Kind.NONE);
    }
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
        for plan.steps expect(!contains(it.note, "loses a CHECK"), it.note);    // It's the ORM's own, by mistake.
        err = apply_plan(db, plan, allow = .REBUILD | .RENAME);
        expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
        _, e := insert_id(db, Crate.{});
        expect_equal(e.kind, Sqlite_Error_Kind.NONE);
        n, e2 := update_all(db, Crate, #code it.amounts = int.[1, 2, 3]);
        expect_equal(n, 2, e2.message);
        expect_equal(raw_text(db, "select amounts from crates where id = 1"), "[1,2,3]");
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
