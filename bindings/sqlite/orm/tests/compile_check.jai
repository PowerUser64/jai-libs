// Stage 5: raw SQL checked while compiling. Failing cases are in compile_fail/; these prove the good path, and that
// checked calls behave the same as unchecked ones.

#import "sqlite";
#import "sqlite/orm";

Check_Org :: struct @table(c_orgs) { id: s64; @primary_key name: string; }
Check_User :: struct @table(c_users) {
    id: s64; @primary_key
    email: string; @column(email_address)
    age: int;
    org: Orm_Id(Check_Org);
}
CHECK_SCHEMA :: Type.[Check_Org, Check_User];
checked :: #bake_arguments fetch_checked(schema = CHECK_SCHEMA);

Row_Email_N :: struct { email_address: string; n: int; }
Org_Count :: struct { name: string; users: int; }

checked_queries_run_like_fetch :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_tables(db, CHECK_SCHEMA);
    exec(db, "insert into c_orgs values (1, 'x'); insert into c_users values (1, 'a@x', 30, 1), (2, 'b@x', 40, 1);");

    rows, err := checked(db, Row_Email_N, "select email_address, age as n from c_users where age > ? order by age", 35);
    defer free_rows(rows);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(rows.count, 1);
    expect_equal(rows[0].email_address, "b@x");
    expect_equal(rows[0].n, 40);

    grouped, err2 := checked(db, Org_Count, "select o.name, count(*) as users from c_users u join c_orgs o on o.id = u.org group by o.id");
    defer free_rows(grouped);
    expect_equal(err2.kind, Sqlite_Error_Kind.NONE);
    expect_equal(grouped[0].users, 2);

    // Without a bake, the same thing.
    direct, err3 := fetch_checked(db, CHECK_SCHEMA, Check_User, "select * from c_users order by id");
    defer free_rows(direct);
    expect_equal(err3.kind, Sqlite_Error_Kind.NONE);
    expect_equal(direct[1].email, "b@x");

    // Extra columns, if you say so.
    extra, err4 := checked(db, Org_Count, "select name, 1 as users, 2 as other from c_orgs", allow_extra = true);
    defer free_rows(extra);
    expect_equal(err4.kind, Sqlite_Error_Kind.NONE);

    // A check is for what a statement means, and a run can still fail for other reasons.
    close(*db);
    _, err5 := checked(db, Org_Count, "select name, 1 as users from c_orgs");
    expect_equal(err5.kind, Sqlite_Error_Kind.MISUSE);
} @test

CHECK_MIGRATIONS :: Orm_Migration.[
    .{1, "0001.sql", "CREATE TABLE c_orgs (id INTEGER PRIMARY KEY, name TEXT NOT NULL) STRICT;"},
    .{2, "0002.sql", "CREATE TABLE c_users (id INTEGER PRIMARY KEY, email_address TEXT NOT NULL, age INTEGER NOT NULL, org INTEGER NOT NULL REFERENCES c_orgs(id)) STRICT;"},
];

the_migrations_that_passed_the_check_give_the_model :: (t: *Test) {
    #run check_sql(CHECK_SCHEMA, "update c_users set age = age + 1 where id = ?");
    #run check_migrations(CHECK_SCHEMA, CHECK_MIGRATIONS);
    db := memory_db(); defer close(*db);
    applied, err := migrate(db, CHECK_MIGRATIONS);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(applied, 2);
    expect_equal(check_schema(db, CHECK_SCHEMA).kind, Sqlite_Error_Kind.NONE);
} @test

interpolated_sql_can_be_checked_too :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_tables(db, CHECK_SCHEMA);
    exec(db, "insert into c_orgs values (1, 'x'); insert into c_users values (1, 'a@x', 30, 1);");
    least := 10;
    rows, err := query(db, Row_Email_N, "select email_address, age as n from c_users where age > %least", schema = CHECK_SCHEMA);
    defer free_rows(rows);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(rows[0].n, 30);
} @test

BY_NAME :: "select name, 1 as users from c_orgs where name = ?";
Holder_Of_Sql :: struct { SQL :: BY_NAME; }

// With the SQL in a constant, its first text argument was taken for the SQL, and a right call didn't compile.
sql_in_a_constant_is_counted :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_tables(db, CHECK_SCHEMA);
    exec(db, "insert into c_orgs values (1, 'x')");
    one :: (t: *Test, rows: [] Org_Count, err: Sqlite_Error, loc := #caller_location) {
        expect_equal(rows.count, 1, err.message, loc = loc);
        free_rows(rows);
    }
    { r, e := checked(db, Org_Count, BY_NAME, "x");                                     one(t, r, e); }
    { r, e := checked(db, Org_Count, sql = BY_NAME, "x");                               one(t, r, e); }
    { r, e := checked(db, Org_Count, Holder_Of_Sql.SQL, "x", allow_extra = true);       one(t, r, e); }
    { r, e := checked(db, Org_Count, BY_NAME, ..Any.["x"]);                             one(t, r, e); }
    { r, e := fetch_checked(db, CHECK_SCHEMA, Org_Count, BY_NAME, "x");                 one(t, r, e); }
    { r, e := fetch_checked(db, schema = CHECK_SCHEMA, Org_Count, BY_NAME, "x");        one(t, r, e); }
    Another_Name :: Org_Count;
    { r, e := checked(db, Another_Name, BY_NAME, "x");                                  one(t, r, e); }
} @test

// ---- What check_migrations lets pass ----

Migrated :: struct @table(indexed) @unique(guid,feed) @index(feed,title) @not_strict {
    id: s64; @primary_key
    guid: string;
    feed: s64;
    title: string; @index(by_title)
    short: string; @unique
}
#run check_migrations(Type.[Migrated], Orm_Migration.[.{1, "0001.sql", #string SQL
    create table indexed(id integer primary key, guid text not null, feed integer not null, title text not null, short text not null unique, unique (guid, feed));
    create index by_title on indexed(title);
    create index indexed_feed_title_idx on indexed(feed, title);
    -- Neither can be said in a model.
    create index some on indexed(title) where feed = 1;
    create index by_lower on indexed(lower(title), feed);
SQL}]);
