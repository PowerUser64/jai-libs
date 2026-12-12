// Stage 0 and 1: notes become columns, and models become exactly this DDL.

Small :: struct { id: s64; @primary_key name: string; }

Named :: struct @table(accounts) {
    id: s64; @primary_key
    label: string; @column(display_name)
    skip: int; @ignore
}

Stamps :: struct { created: s64; @db_default(unixepoch()) changed: s64; }

Stamped :: struct {
    using stamps: Stamps;
    id: s64; @primary_key
}

Address :: struct { city: string; zip: Orm_Nullable(string); }

Home :: struct {
    id: s64; @primary_key
    where_: Address; @flatten
}

Tree :: struct {
    id: s64; @primary_key
    parent: Orm_Nullable(Orm_Id(Tree)); @on_delete(set_null)
}

Husband :: struct { id: s64; @primary_key wife: Orm_Nullable(Orm_Id(Wife)); }
Wife :: struct { id: s64; @primary_key husband: Orm_Nullable(Orm_Id(Husband)); }

Reserved :: struct @table(order) {
    id: s64; @primary_key
    group_: int; @column(group)
    select_: string; @column(select)
}

Composite :: struct @primary_key(a,b) @unique(b,c) @index(c,d) {
    a: s64;
    b: s64;
    c: string;
    d: string;
}

Indexed :: struct {
    id: s64; @primary_key
    a: int; @index(a_b)
    b: int; @index(a_b)
    c: int; @unique(c_d)
    d: int; @unique(c_d)
}

Rowless :: struct @without_rowid @not_strict { code: string; @primary_key value: int; }

Text_Key :: struct { code: string; @primary_key }

columns_read_from_notes :: (t: *Test) {
    columns := model_columns(Person,, temp);
    names: [..] string; names.allocator = temp;
    for columns array_add(*names, it.name);
    expect_equal(join(..names, ",",, temp), "id,email_address,age,nick,state,perm,org,score");

    expect_equal(columns[1].member, "email");
    expect(columns[1].unique);
    expect(!columns[1].nullable);
    expect(columns[3].nullable);
    expect_equal(columns[3].sql_type, "TEXT");
    expect_equal(columns[4].class, Value_Class.ENUM);
    expect_equal(columns[5].class, Value_Class.FLAGS);
    expect(columns[0].primary_key && columns[0].auto_key);
    expect_equal(columns[6].reference_table, "orgs");
    expect_equal(columns[6].reference_column, "id");
    expect_equal(columns[6].on_delete, "CASCADE");
    expect_equal(columns[7].sql_type, "REAL");
} @test

using_members_flatten :: (t: *Test) {
    columns := model_columns(Stamped,, temp);
    expect_equal(columns.count, 3);
    expect_equal(columns[0].name, "created");
    expect_equal(columns[0].member, "stamps.created");
    expect_equal(columns[0].short, "created");
    expect_equal(columns[0].db_default, "unixepoch()");
} @test

flatten_prefixes_columns :: (t: *Test) {
    columns := model_columns(Home,, temp);
    expect_equal(columns[1].name, "where__city");
    expect_equal(columns[1].member, "where_.city");
    expect_equal(columns[2].name, "where__zip");
    expect(columns[2].nullable);
} @test

exact_ddl :: (t: *Test) {
    expect_equal(create_table_sql(Small,, temp), "CREATE TABLE IF NOT EXISTS \"Small\" (\"id\" INTEGER PRIMARY KEY, \"name\" TEXT NOT NULL) STRICT");
    expect_equal(create_table_sql(Named,, temp), "CREATE TABLE IF NOT EXISTS \"accounts\" (\"id\" INTEGER PRIMARY KEY, \"display_name\" TEXT NOT NULL) STRICT");
    expect_equal(create_table_sql(Tree,, temp), "CREATE TABLE IF NOT EXISTS \"Tree\" (\"id\" INTEGER PRIMARY KEY, \"parent\" INTEGER REFERENCES \"Tree\"(\"id\") ON DELETE SET NULL) STRICT");
    expect_equal(create_table_sql(Composite,, temp), "CREATE TABLE IF NOT EXISTS \"Composite\" (\"a\" INTEGER NOT NULL, \"b\" INTEGER NOT NULL, \"c\" TEXT NOT NULL, \"d\" TEXT NOT NULL, PRIMARY KEY (\"a\", \"b\"), UNIQUE (\"b\", \"c\")) STRICT");
    expect_equal(create_table_sql(Rowless,, temp), "CREATE TABLE IF NOT EXISTS \"Rowless\" (\"code\" TEXT PRIMARY KEY NOT NULL, \"value\" INTEGER NOT NULL) WITHOUT ROWID");
    expect_equal(create_table_sql(Text_Key,, temp), "CREATE TABLE IF NOT EXISTS \"Text_Key\" (\"code\" TEXT PRIMARY KEY NOT NULL) STRICT");
    expect_equal(create_indexes_sql(Indexed,, temp), "CREATE INDEX IF NOT EXISTS \"a_b\" ON \"Indexed\" (\"a\", \"b\");\n");
    expect_equal(create_indexes_sql(Composite,, temp), "CREATE INDEX IF NOT EXISTS \"Composite_c_d_idx\" ON \"Composite\" (\"c\", \"d\");\n");
} @test

ddl_is_a_compile_time_constant :: (t: *Test) {
    SQL :: #run create_table_sql(Small);
    expect_equal(SQL, create_table_sql(Small,, temp));
} @test

pragma_table_info_agrees :: (t: *Test) {
    db := memory_db(); defer close(*db);
    expect_equal(create_table(db, Person).kind, Sqlite_Error_Kind.NONE);
    Info :: struct { name: string; type: string; notnull: int; dflt_value: Sqlite_Value; pk: int; }
    rows := query_all(db, Info, "select name, type, \"notnull\", dflt_value, pk from pragma_table_info('people')",, temp);
    expect_equal(rows.count, 8);
    expect_equal(rows[0].name, "id");
    expect_equal(rows[0].pk, 1);
    expect_equal(rows[1].name, "email_address");
    expect_equal(rows[1].type, "TEXT");
    expect_equal(rows[1].notnull, 1);
    expect_equal(rows[2].dflt_value.text, "18");
    expect_equal(rows[3].notnull, 0);
    expect_equal(raw_int(db, "select strict from pragma_table_list('people')"), 1);
    expect_equal(raw_text(db, "select name from pragma_index_list('people') where origin = 'c'"), "people_age_idx");
} @test

create_table_twice_is_fine :: (t: *Test) {
    db := memory_db(); defer close(*db);
    expect_equal(create_table(db, Small).kind, Sqlite_Error_Kind.NONE);
    exec(db, "insert into Small(name) values ('kept')");
    expect_equal(create_table(db, Small).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_text(db, "select name from Small"), "kept");
} @test

reserved_words_and_quotes_in_names :: (t: *Test) {
    db := memory_db(); defer close(*db);
    expect_equal(create_table(db, Reserved).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from pragma_table_info('order') where name = 'group' or name = 'select'"), 2);
    stored, err := insert(db, Reserved.{group_ = 7, select_ = "x"});
    defer free_row(*stored);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(stored.group_, 7);
    expect_equal(raw_int(db, "select \"group\" from \"order\""), 7);
    expect_equal(raw_text(db, "select \"select\" from \"order\""), "x");

    // A note can't hold a `"`, but a table name given in code can, and it must stay one identifier.
    sql := create_table_sql(Small, name = "we\"ird; drop table orgs; --",, temp);
    expect_equal(exec(db, sql).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_int(db, "select count(*) from sqlite_schema where name = 'we\"ird; drop table orgs; --'"), 1);
} @test

strict_catches_wrong_types_and_can_be_turned_off :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Small);
    err := exec(db, "insert into Small(name) values (x'00')");
    expect_equal(err.kind, Sqlite_Error_Kind.CONSTRAINT);
    expect_equal(err.code, cast(s32) C.CONSTRAINT_DATATYPE);
    expect_equal(err.message, "cannot store BLOB value in TEXT column Small.name");

    create_table(db, Rowless);
    expect_equal(exec(db, "insert into Rowless(code, value) values ('a', 'not a number')").kind, Sqlite_Error_Kind.NONE);
} @test

composite_and_named_constraints_hold :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Composite);
    expect_equal(exec(db, "insert into Composite values (1, 1, 'c', 'd')").kind, Sqlite_Error_Kind.NONE);
    err := exec(db, "insert into Composite values (1, 1, 'x', 'y')");
    expect_equal(err.code, cast(s32) C.CONSTRAINT_PRIMARYKEY);
    err = exec(db, "insert into Composite values (2, 1, 'c', 'y')");
    expect_equal(err.code, cast(s32) C.CONSTRAINT_UNIQUE);

    create_table(db, Indexed);
    expect_equal(exec(db, "insert into Indexed(a, b, c, d) values (1, 2, 3, 4)").kind, Sqlite_Error_Kind.NONE);
    err = exec(db, "insert into Indexed(a, b, c, d) values (1, 2, 3, 4)");
    expect_equal(err.code, cast(s32) C.CONSTRAINT_UNIQUE);
    expect_equal(raw_text(db, "select group_concat(name) from pragma_index_info('a_b')"), "a,b");
} @test

create_tables_orders_parents_first_in_one_transaction :: (t: *Test) {
    db := memory_db(); defer close(*db);
    // Person is listed first, and references Org.
    err := create_tables(db, Type.[Person, Org]);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_text(db, "select group_concat(name) from (select name from sqlite_schema where type = 'table' order by rowid)"), "orgs,people");
    expect(!in_transaction(db));
    // Self and mutual references: SQLite resolves them when used.
    expect_equal(create_tables(db, Type.[Tree, Husband, Wife]).kind, Sqlite_Error_Kind.NONE);
    expect_equal(exec(db, "insert into Husband values (1, null); insert into Wife values (1, 1); update Husband set wife = 1").kind, Sqlite_Error_Kind.NONE);
} @test

create_tables_rolls_back_as_a_whole :: (t: *Test) {
    db := memory_db(); defer close(*db);
    // An index named like the existing table makes the script fail after its first table.
    exec(db, "create table Husband_blocker(x); create view Wife as select 1");
    err := create_tables(db, Type.[Small, Wife]);
    // `Wife` the view makes IF NOT EXISTS a no-op, so force a real failure through a clashing name.
    if err.kind == .NONE {
        exec(db, "drop view Wife");
        exec(db, "drop table Small");
        exec(db, "create table people_age_idx(x)");
        err = create_tables(db, Type.[Small, Org, Person]);
        expect_equal(err.kind, Sqlite_Error_Kind.ERROR);
        expect_equal(raw_int(db, "select count(*) from sqlite_schema where name in ('Small', 'orgs', 'people')"), 0);
    }
    expect(!in_transaction(db));
} @test

cascades_run_when_foreign_keys_are_on :: (t: *Test) {
    db := people_db(); defer close(*db);
    expect_equal(raw_int(db, "select count(*) from people where org = 1"), 2);
    exec(db, "delete from orgs where id = 1");
    expect_equal(raw_int(db, "select count(*) from people"), 2);
    err := exec(db, "insert into people(email_address, age, state, perm, score, org) values ('z', 1, 0, 0, 0, 99)");
    expect_equal(err.code, cast(s32) C.CONSTRAINT_FOREIGNKEY);
} @test

open_database_enables_foreign_keys :: (t: *Test) {
    d := open_database(":memory:"); defer close(*d);
    expect_equal(query_value(d, int, "pragma foreign_keys"), 1);
    plain := open_sqlite(":memory:"); defer close(*plain);
    expect_equal(query_value(plain, int, "pragma foreign_keys"), 0);
    expect_equal(configure(plain).kind, Sqlite_Error_Kind.NONE);
    expect_equal(query_value(plain, int, "pragma foreign_keys"), 1);
    close(*d);
    close(*d);    // Safe twice.
} @test

Referencing :: struct {
    id: s64; @primary_key
    org: s64; @references(orgs.id) @on_delete(restrict) @on_update(cascade)
    label: string = "x"; @default('x')
    flag: bool = true; @default(1)
    ratio: float64 = 1.5; @default(1.5)
    seen: Orm_Nullable(int); @default(7)
}

references_and_defaults_of_each_kind :: (t: *Test) {
    db := memory_db(); defer close(*db);
    expect_equal(create_table_sql(Referencing,, temp), "CREATE TABLE IF NOT EXISTS \"Referencing\" (\"id\" INTEGER PRIMARY KEY, \"org\" INTEGER NOT NULL REFERENCES \"orgs\"(\"id\") ON DELETE RESTRICT ON UPDATE CASCADE, \"label\" TEXT NOT NULL DEFAULT 'x', \"flag\" INTEGER NOT NULL DEFAULT 1, \"ratio\" REAL NOT NULL DEFAULT 1.5, \"seen\" INTEGER DEFAULT 7) STRICT");
    create_tables(db, Type.[Org, Referencing]);
    exec(db, "insert into orgs(id, name) values (1, 'x')");
    exec(db, "insert into Referencing(org) values (1)");
    expect_equal(raw_text(db, "select label from Referencing"), "x");
    expect_equal(raw_int(db, "select flag from Referencing"), 1);
    expect_equal(raw_int(db, "select seen from Referencing"), 7);
    expect_equal(exec(db, "delete from orgs").kind, Sqlite_Error_Kind.CONSTRAINT);    // RESTRICT.
    exec(db, "update orgs set id = 5");
    expect_equal(raw_int(db, "select org from Referencing"), 5);
} @test

ids_of_a_table_keep_type_safety_and_key_columns_follow_notes :: (t: *Test) {
    Renamed_Key :: struct @table(rk) { key: s64; @primary_key @column(the_key) }
    Pointing :: struct @table(pt) { id: s64; @primary_key r: Orm_Id(Renamed_Key); }
    expect_equal(create_table_sql(Pointing,, temp), "CREATE TABLE IF NOT EXISTS \"pt\" (\"id\" INTEGER PRIMARY KEY, \"r\" INTEGER NOT NULL REFERENCES \"rk\"(\"the_key\")) STRICT");
} @test

Timed :: struct @table(timed) {
    id: s64; @primary_key
    since: Apollo_Time = APOLLO_TIME_FOR_JAN_1_1970; @default(0)
    landing: Apollo_Time;                            @default(-14182941000)
    side: Timed_Side = .RIGHT;                       @default(1)
    named: Timed_Side = .RIGHT;                      @as_text @default('RIGHT')
}
Timed_Side :: enum u8 { LEFT; RIGHT; }

// A row made in SQL and one made by `insert` have the same defaults.
defaults_of_times_and_enums_agree_with_the_initializer :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Timed);
    insert_id(db, Timed.{});
    exec(db, "insert into timed(id) values (2)");
    expect_equal(raw_int(db, "select count(*) from (select distinct since, landing, side, named from timed)"), 1);
    expect_equal(raw_int(db, "select since from timed where id = 1"), 0);
} @test

Initial :: struct @table(initial) {
    id:     s64;                      @primary_key
    text:   string = "it's; a \"default\",\n(with) -- much in it"; @default
    empty:  string;                   @default
    n:      int = -5;                 @default
    small:  u8 = 200;                 @default
    flag:   bool = true;              @default
    half:   float64 = 1.5;            @default
    tenth:  float64 = 0.1;            @default
    single: float32 = 0.1;            @default
    tiny:   float64 = 1.0e-300;       @default
    side:   Timed_Side = .RIGHT;      @default
    named:  Timed_Side = .RIGHT;      @as_text @default
    flags:  Perm = Perm.READ | .ADMIN; @default
    since:  Apollo_Time = APOLLO_TIME_FOR_JAN_1_1970; @default
    maybe:  Orm_Nullable(string) = .{"a b", true}; @default
    bytes:  [3] u8 = .[0, 10, 255];   @default
    view:   [] u8;                    @default
    org:    Orm_Id(Org, s64) = .{7};  @references(orgs.id) @default
    bits:   u64 = 0xffff_ffff_ffff_fffe; @u64_bits @default
    top:    Initial_Top = .TOP;       @default
    top2:   Initial_Top = .TOP;       @default(-9223372036854775808)
    bits2:  u64 = 0xffff_ffff_ffff_fffe; @u64_bits @default(-2)
}
Initial_Top :: enum u64 { ONE; TOP :: 0x8000_0000_0000_0000; }

// The official compiler takes no text as the initializer of a distinct string (official compiler trial report, round 13, 2026-12-12, linux-x64).
#if #exists(BUILD_OS) {
    Initial_Mail :: struct @table(initial_mail) { id: s64; @primary_key mail: Email = "a b"; @default }

    a_default_of_a_distinct_string_is_its_initializer :: (t: *Test) {
        db := memory_db(); defer close(*db);
        create_table(db, Initial_Mail);
        { _, e := insert_id(db, Initial_Mail.{}); expect_equal(e.kind, Sqlite_Error_Kind.NONE, e.message); }
        exec(db, "insert into initial_mail(id) values (2)");
        expect_equal(raw_int(db, "select count(*) from initial_mail where mail = 'a b'"), 2);
        expect_equal(check_schema(db, Type.[Initial_Mail]).kind, Sqlite_Error_Kind.NONE);
    } @test
}

// What the ORM keeps of a model for the whole compile mustn't be in temporary storage, which anything that runs in between may release and use again.
Kept :: struct @table(kept) {
    id:    s64;                        @primary_key
    text:  string = "it's a default";  @default
    n:     int = -5;                   @default
    half:  float64 = 1.5;              @default
    bytes: [3] u8 = .[1, 2, 255];      @default
    maybe: Orm_Nullable(string) = .{"maybe so", true}; @default
}
KEPT_SQL :: #run -> string {
    mark := get_temporary_storage_mark();
    check_model(Kept);
    set_temporary_storage_mark(mark);
    for 1..500 tprint("%", "################################################################");
    return copy_string(create_table_sql(Kept));
};

// Nor in the allocator of whoever asked first, which is `temp` here. For JSON: kept/json_kept_in_temp.jai.
Kept_Group :: struct { first: int; second: string; }
Kept_Once  :: struct @table(kept_once)  { id: s64; @primary_key g: Kept_Group; @flatten }
Kept_Twice :: struct @table(kept_twice) { id: s64; @primary_key h: Kept_Group; @flatten k: Kept_Group; @flatten }
KEPT_ONCE_SQL :: #run -> string {
    mark := get_temporary_storage_mark();
    schema_sql(Type.[Kept_Once],, temp);
    set_temporary_storage_mark(mark);
    schema_sql(Type.[Kept_Twice],, temp);
    return copy_string(create_table_sql(Kept_Once));
};

what_is_kept_outlives_the_callers_allocator :: (t: *Test) {
    expect_equal(KEPT_ONCE_SQL, "CREATE TABLE IF NOT EXISTS \"kept_once\" (\"id\" INTEGER PRIMARY KEY, \"g_first\" INTEGER NOT NULL, \"g_second\" TEXT NOT NULL) STRICT");
    columns := model_columns(Kept,, temp);
    expect_equal(columns[1].default_sql, "'it''s a default'");
    expect_equal(columns[2].default_sql, "-5");
} @test

defaults_outlive_temporary_storage :: (t: *Test) {
    expect_equal(KEPT_SQL, create_table_sql(Kept,, temp));
    for string.["'it''s a default'", "DEFAULT -5", "DEFAULT 1.5", "x'0102FF'", "'maybe so'"] expect(contains(to_upper_copy(KEPT_SQL,, temp), to_upper_copy(it,, temp)), it);
    db := memory_db(); defer close(*db);
    expect_equal(exec(db, KEPT_SQL).kind, Sqlite_Error_Kind.NONE);
} @test

// Through the ORM, which puts the SQL after some messages.
a_restricted_delete_is_a_foreign_key :: (t: *Test) {
    Shelf :: struct @table(shelves) { id: s64; @primary_key }
    Book  :: struct @table(books)   { id: s64; @primary_key shelf: Orm_Id(Shelf); @on_delete(restrict) }
    db := open_database(":memory:"); defer close(*db);
    create_tables(db, Type.[Shelf, Book]);
    shelf := insert_id(db, Shelf.{});
    insert_id(db, Book.{shelf = shelf});
    expect_equal(failed_constraint(delete_by_id(db, Shelf, shelf.value)), Sqlite_Constraint.FOREIGN_KEY);
    { _, e := delete_where(db, Shelf, #code it.id == 1); expect_equal(failed_constraint(e), Sqlite_Constraint.FOREIGN_KEY); }
    { _, e := delete_all(db, Shelf);                     expect_equal(failed_constraint(e), Sqlite_Constraint.FOREIGN_KEY); }
    expect_equal(raw_int(db, "select count(*) from shelves"), 1);
} @test

// A text becomes JSON only with its quotes.
a_string_becomes_json_as_the_page_says :: (t: *Test) {
    Plain :: struct @table(notes) { id: s64; @primary_key c: string; }
    Json_ :: struct @table(notes) { id: s64; @primary_key c: string; @json }
    db := memory_db(); defer close(*db);
    create_table(db, Plain);
    insert_id(db, Plain.{c = "it's \"so\""});
    expect_equal(check_schema(db, Type.[Json_]).kind, Sqlite_Error_Kind.NONE);
    { row, found, e := find(db, Json_, 1); defer free_row(*row); expect(e.kind != .NONE); }
    exec(db, "UPDATE notes SET c = json_quote(c)");
    row, found, e := find(db, Json_, 1); defer free_row(*row);
    expect_equal(row.c, "it's \"so\"", e.message);
} @test

// `@default` alone is the initializer, as `insert` stores it, spaces and all.
a_default_without_a_value_is_the_initializer :: (t: *Test) {
    db := memory_db(); defer close(*db);
    exec(db, "pragma foreign_keys = off");
    create_table(db, Initial);
    { _, e := insert_id(db, Initial.{}); expect_equal(e.kind, Sqlite_Error_Kind.NONE, e.message); }
    exec(db, "insert into initial(id) values (2)");
    both := select(db, Initial, order_by = #code it.id); defer free_rows(both);
    expect_equal(both.count, 2);
    wanted: Initial;
    expect_equal(both[1].text, wanted.text);
    expect_equal(both[1].maybe.value, "a b");
    expect_equal(both[1].bits, wanted.bits);
    expect_equal(both[1].single, wanted.single);
    // To the last bit, and of the same kind in SQLite.
    columns := query_value(db, string, "select group_concat('quote(\"' || name || '\") || typeof(\"' || name || '\")', ' || ') from pragma_table_info('initial') where name <> 'id'",, temp);
    expect_equal(raw_int(db, tprint("select count(distinct %) from initial", columns)), 1);
    expect_equal(raw_text(db, "select group_concat(name || '=' || dflt_value) from pragma_table_info('initial') where name in ('half', 'tenth', 'side', 'named', 'flag', 'bits')"), "flag=1,half=1.5,tenth=0.1,side=1,named='RIGHT',bits=-2");
    // Reading the schema back, nothing is to be done.
    expect_equal(check_schema(db, Type.[Org, Initial]).kind != .NONE, true);    // Org has no table here.
    create_table(db, Org);
    err := check_schema(db, Type.[Org, Initial]);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE, err.message);
} @test

// Both forms give the same table, and a column can be added with one.
a_default_may_change_its_form :: (t: *Test) {
    Before :: struct @table(forms) { id: s64; @primary_key n: int = 5; @default(5) ratio: float64 = 2; @default(2) name: string = "x"; @default('x') }
    After  :: struct @table(forms) { id: s64; @primary_key n: int = 5; @default    ratio: float64 = 2; @default    name: string = "x"; @default      more: string = "a b"; @default }
    db := memory_db(); defer close(*db);
    create_table(db, Before);
    insert_id(db, Before.{});
    plan, err := plan_schema(db, Type.[After]); defer free_plan(*plan);
    expect_equal(plan.steps.count, 1, err.message);
    expect_equal(apply_plan(db, plan).kind, Sqlite_Error_Kind.NONE);
    expect_equal(raw_text(db, "select more from forms"), "a b");
    expect_equal(check_schema(db, Type.[After]).kind, Sqlite_Error_Kind.NONE);
    // Another number is still another default.
    Other :: struct @table(forms) { id: s64; @primary_key n: int = 5; @default ratio: float64 = 2.5; @default name: string = "x"; @default more: string = "a b"; @default }
    plan2, _ := plan_schema(db, Type.[Other]); defer free_plan(*plan2);
    expect_equal(plan2.steps.count, 1);
    expect(contains(plan2.steps[0].note, "ratio changes default"), plan2.steps[0].note);
} @test
