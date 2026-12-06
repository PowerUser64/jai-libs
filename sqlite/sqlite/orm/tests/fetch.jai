// Stage 2: raw SQL keeps the mapping.

Author_Row :: struct { author: string; posts: int; }
Renamed :: struct { email: string; @column(email_address) age: int; }

fetch_a_join_into_a_struct_of_your_own :: (t: *Test) {
    db := people_db(); defer close(*db);
    rows, err := fetch(db, Author_Row, "select o.name as author, count(*) as posts from people p join orgs o on o.id = p.org group by o.id order by o.id");
    defer free_rows(rows);
    expect_equal(err.code, Sqlite_Code.OK);
    expect_equal(rows.count, 2);
    expect_equal(rows[0].author, "Acme");
    expect_equal(rows[0].posts, 2);
    expect_equal(rows[1].author, "Globex");
    expect_equal(rows[1].posts, 1);
} @test

fetch_maps_by_name_whatever_the_order :: (t: *Test) {
    db := people_db(); defer close(*db);
    rows, err := fetch(db, Renamed, "select age, email_address from people where id = ?", 2);
    defer free_rows(rows);
    expect_equal(err.code, Sqlite_Code.OK);
    expect_equal(rows[0].email, "bob@y");    // @column is honoured.
    expect_equal(rows[0].age, 25);
} @test

fetch_star_into_a_model_with_ignored_members :: (t: *Test) {
    db := people_db(); defer close(*db);
    rows, err := fetch(db, Person, "select * from people where age > ? order by id", 30);
    defer free_rows(rows);
    expect_equal(err.code, Sqlite_Code.OK);
    expect_ids(rows, 1, 4);
    expect_equal(rows[0].nick.value, "A");
    expect_equal(rows[1].state, Status.ACTIVE);
} @test

fetch_results_outlive_temporary_storage :: (t: *Test) {
    db := people_db(); defer close(*db);
    rows := fetch(db, Renamed, "select age, email_address from people order by id");
    defer free_rows(rows);
    reset_temporary_storage();
    for 1..64 talloc(4096);
    expect_equal(rows[3].email, "o'neil");
} @test

fetch_a_column_with_no_member_is_an_error :: (t: *Test) {
    db := people_db(); defer close(*db);
    rows, err := fetch(db, Renamed, "select age, email_address, nick from people");
    expect_equal(err.code, Sqlite_Code.MISMATCH);
    expect(contains(err.message, "the result column \"nick\" has no member in Renamed"), err.message);
    expect(contains(err.message, "select age, email_address, nick"), err.message);
    expect_equal(rows.count, 0);
    allowed, err2 := fetch(db, Renamed, "select age, email_address, nick from people", allow_extra = true);
    defer free_rows(allowed);
    expect_equal(err2.code, Sqlite_Code.OK);
    expect_equal(allowed.count, 4);
} @test

fetch_a_member_with_no_column_is_an_error :: (t: *Test) {
    db := people_db(); defer close(*db);
    rows, err := fetch(db, Renamed, "select age from people");
    expect_equal(err.code, Sqlite_Code.MISMATCH);
    expect(contains(err.message, "Renamed.email has no column in the result, which would need to be named \"email_address\""), err.message);
    expect_equal(rows.count, 0);
} @test

fetch_null_into_a_plain_member_is_an_error :: (t: *Test) {
    db := people_db(); defer close(*db);
    N :: struct { nick: string; }
    rows, err := fetch(db, N, "select nick from people order by id");
    expect_equal(err.code, Sqlite_Code.MISMATCH);
    expect_equal(err.message, "N.nick: the value is NULL, but the member is not Nullable");
    expect_equal(rows.count, 0);    // And nothing leaks.
} @test

fetch_binds_nullable_id_and_distinct_arguments :: (t: *Test) {
    db := people_db(); defer close(*db);
    org: Id(Org);
    org.value = 2;
    a, err := fetch(db, Renamed, "select age, email_address from people where org = ?", org);
    defer free_rows(a);
    expect_equal(err.code, Sqlite_Code.OK);
    expect_equal(a[0].email, "cleo@x");

    nothing: Nullable(string);
    b, err2 := fetch(db, Renamed, "select age, email_address from people where nick is ?", nothing);
    defer free_rows(b);
    expect_equal(err2.code, Sqlite_Code.OK);
    expect_equal(b.count, 2);

    c := fetch(db, Renamed, "select age, email_address from people where nick is ?", some("A"));
    defer free_rows(c);
    expect_equal(c.count, 1);

    seconds: Unix_Seconds = 36;
    d := fetch(db, Renamed, "select age, email_address from people where age = ?", seconds);
    defer free_rows(d);
    expect_equal(d.count, 1);

    state := Status.BANNED;
    e := fetch(db, Renamed, "select age, email_address from people where state = ?", state);
    defer free_rows(e);
    expect_equal(e[0].age, 25);
} @test

fetch_one_and_fetch_value :: (t: *Test) {
    db := people_db(); defer close(*db);
    row, found, err := fetch_one(db, Renamed, "select age, email_address from people where id = ?", 1);
    defer free_row(*row);
    expect(found);
    expect_equal(err.code, Sqlite_Code.OK);
    expect_equal(row.email, "ada@x");
    _, found2, err2 := fetch_one(db, Renamed, "select age, email_address from people where id = ?", 99);
    expect(!found2);
    expect_equal(err2.code, Sqlite_Code.OK);

    n, err3 := fetch_value(db, int, "select count(*) from people");
    expect_equal(err3.code, Sqlite_Code.OK);
    expect_equal(n, 4);
    name, err4 := fetch_value(db, string, "select name from orgs where id = ?", 2);
    defer free(name);
    expect_equal(err4.code, Sqlite_Code.OK);
    expect_equal(name, "Globex");
    _, err5 := fetch_value(db, int, "select 1 where 0");
    expect_equal(err5.code, Sqlite_Code.DONE);
    _, err6 := fetch_value(db, int, "select null");
    expect_equal(err6.code, Sqlite_Code.MISMATCH);
    nothing, err7 := fetch_value(db, Nullable(int), "select null");
    expect_equal(err7.code, Sqlite_Code.OK);
    expect(!nothing.has_value);
} @test

fetch_reports_bad_sql :: (t: *Test) {
    db := people_db(); defer close(*db);
    rows, err := fetch(db, Renamed, "select nope from people");
    expect_equal(err.code, Sqlite_Code.ERROR);
    expect(contains(err.message, "no such column: nope"), err.message);
    expect(contains(err.message, "select nope from people"), err.message);
    expect_equal(rows.count, 0);
} @test

the_existing_api_is_unchanged :: (t: *Test) {
    // query_* still returns zero for NULL and copies to temp, for code that relies on it.
    db := people_db(); defer close(*db);
    N :: struct { nick: string; }
    rows, err := query_all(db, N, "select nick from people order by id");
    expect_equal(err.code, Sqlite_Code.OK);
    expect_equal(rows[1].nick, "");
    full := query_row(db, Renamed, "select email_address as email, age from people where id = 2");
    expect_equal(full.email, "bob@y");
} @test

fetch_counts_its_arguments :: (t: *Test) {
    db := people_db(); defer close(*db);
    rows, err := fetch(db, Renamed, "select age, email_address from people where id = ? and age = ?", 1);
    expect_equal(err.code, Sqlite_Code.RANGE);
    expect(contains(err.message, "this SQL takes 2 parameters, and the call passes 1"), err.message);
    expect_equal(rows.count, 0);
    _, err2 := fetch(db, Renamed, "select age, email_address from people", 1);
    expect_equal(err2.code, Sqlite_Code.RANGE);
} @test
