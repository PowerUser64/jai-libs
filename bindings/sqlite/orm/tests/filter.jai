// Stage 3: filters become exact SQL, bind their parameters, and find exactly the rows known to match.

Flagged :: struct { id: s64; @primary_key perm: Perm; }
Stored_Name :: struct { id: s64; @primary_key state: Status; @as_text maybe: Orm_Nullable(Status); @as_text }

sql_text_is_exact :: (t: *Test) {
    min := 3;
    pattern := "x";
    expect_equal(filter_sql(Person, #code it.age > 3), "(\"age\" > 3)");
    expect_equal(filter_sql(Person, #code it.age > min), "(\"age\" > ?)");
    expect_equal(filter_sql(Person, #code it.nick == null), "(\"nick\" IS NULL)");
    expect_equal(filter_sql(Person, #code it.nick != null), "(\"nick\" IS NOT NULL)");
    expect_equal(filter_sql(Person, #code it.email == "a"), "(\"email_address\" = 'a')");    // @column is used.
    expect_equal(filter_sql(Person, #code it.state == .BANNED), "(\"state\" = 5)");
    expect_equal(filter_sql(Person, #code .BANNED == it.state), "(5 = \"state\")");
    expect_equal(filter_sql(Person, #code !(it.age < 3) || it.age >= 90), "((NOT (\"age\" < 3)) OR (\"age\" >= 90))");
    expect_equal(filter_sql(Person, #code (it.perm & .WRITE) != 0), "((\"perm\" & 2) <> 0)");
    expect_equal(filter_sql(Person, #code like(it.email, pattern)), "(\"email_address\" LIKE ?)");
    expect_equal(filter_sql(Person, #code lower(it.email) == "a"), "(lower(\"email_address\") = 'a')");
    expect_equal(filter_sql(Person, #code it.age % 2 == 0), "((\"age\" % 2) = 0)");
    expect_equal(filter_sql(Person, #code in(it.age, int.[1, 2])), "(\"age\" IN (SELECT value FROM json_each(?)))");
    expect_equal(filter_sql(Person, #code between(it.age, 1, min)), "(\"age\" BETWEEN 1 AND ?)");
    expect_equal(filter_sql(Person, #code is_same(it.nick, null)), "(\"nick\" IS NULL)");
    expect_equal(filter_sql(Person, #code sql("%(it.age) * 2 > %min")), "(\"age\" * 2 > ?)");
    expect_equal(filter_sql(Stored_Name, #code it.state == .BANNED), "(\"state\" = 'BANNED')");
    expect_equal(to_sql(Person, #code it.age > 1, #code .[it.age, desc(it.id)]),
        "SELECT \"id\", \"email_address\", \"age\", \"nick\", \"state\", \"perm\", \"org\", \"score\" FROM \"people\" WHERE (\"age\" > 1) ORDER BY \"age\", \"id\" DESC");
} @test

locals_bind_and_find_the_known_rows :: (t: *Test) {
    db := people_db(); defer close(*db);
    min := 30;
    rows, err := select(db, Person, #code it.age > min, order_by = #code it.id); defer free_rows(rows);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_ids(rows, 1, 4);
    expect_equal(rows[0].email, "ada@x");
    expect_equal(rows[0].nick.value, "A");
    expect(!rows[1].org.has_value);
    expect_equal(rows[0].org.value.value, 1);
} @test

select_with_no_filter_reads_all :: (t: *Test) {
    db := people_db(); defer close(*db);
    rows := select(db, Person, order_by = #code it.id); defer free_rows(rows);
    expect_ids(rows, 1, 2, 3, 4);
    expect_equal(rows[3].email, "o'neil");
} @test

null_means_is_null :: (t: *Test) {
    db := people_db(); defer close(*db);
    a := select(db, Person, #code it.nick == null, order_by = #code it.id); defer free_rows(a);
    expect_ids(a, 2, 3);
    b := select(db, Person, #code it.nick != null, order_by = #code it.id); defer free_rows(b);
    expect_ids(b, 1, 4);
} @test

nullable_parameters_are_compared_with_is_same :: (t: *Test) {
    db := people_db(); defer close(*db);
    none: Orm_Nullable(string);
    has := some("A");
    a := select(db, Person, #code is_same(it.nick, none), order_by = #code it.id); defer free_rows(a);
    expect_ids(a, 2, 3);
    b := select(db, Person, #code is_same(it.nick, has)); defer free_rows(b);
    expect_ids(b, 1);
    // The value inside is fine with ==.
    c := select(db, Person, #code it.nick == has.value); defer free_rows(c);
    expect_ids(c, 1);
} @test

enums_and_flags_in_filters :: (t: *Test) {
    db := people_db(); defer close(*db);
    a := select(db, Person, #code it.state == .BANNED); defer free_rows(a);
    expect_ids(a, 2);
    wanted := Status.ACTIVE;
    b := select(db, Person, #code it.state == wanted, order_by = #code it.id); defer free_rows(b);
    expect_ids(b, 1, 3, 4);
    c := select(db, Person, #code it.state == Status.BANNED); defer free_rows(c);
    expect_ids(c, 2);
    // perm: 1 has READ|WRITE, 2 has READ, 3 has none, 4 has ADMIN.
    d := select(db, Person, #code (it.perm & .READ) != 0, order_by = #code it.id); defer free_rows(d);
    expect_ids(d, 1, 2);
    mask := Perm.ADMIN;
    e := select(db, Person, #code (it.perm & mask) != 0); defer free_rows(e);
    expect_ids(e, 4);
} @test

as_text_enums_in_filters :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_table(db, Stored_Name);
    exec(db, "insert into Stored_Name values (1, 'ACTIVE', null), (2, 'BANNED', 'ACTIVE')");
    a := select(db, Stored_Name, #code it.state == .BANNED); defer free_rows(a);
    expect_equal(a.count, 1);
    expect_equal(a[0].id, 2);
    wanted := Status.ACTIVE;
    b := select(db, Stored_Name, #code it.state == wanted); defer free_rows(b);
    expect_equal(b[0].id, 1);
    expect_equal(b[0].state, Status.ACTIVE);
    expect(!b[0].maybe.has_value);
} @test

arithmetic_and_functions :: (t: *Test) {
    db := people_db(); defer close(*db);
    x := 10;
    a := select(db, Person, #code it.age - x + 1 >= 60); defer free_rows(a);
    expect_ids(a, 4);
    b := select(db, Person, #code it.age % 2 == 1); defer free_rows(b);
    expect_ids(b, 2);
    c := select(db, Person, #code length(it.email) == 5); defer free_rows(c);
    expect_ids(c, 1, 2);
    d := select(db, Person, #code upper(it.email) == "ADA@X"); defer free_rows(d);
    expect_ids(d, 1);
    e := select(db, Person, #code coalesce(it.nick, "none") == "none", order_by = #code it.id); defer free_rows(e);
    expect_ids(e, 2, 3);
    f := select(db, Person, #code glob(it.email, "*@x"), order_by = #code it.id); defer free_rows(f);
    expect_ids(f, 1, 3);
    g := select(db, Person, #code between(it.age, 10, 25), order_by = #code it.id); defer free_rows(g);
    expect_ids(g, 2, 3);
    h := select(db, Person, #code abs(it.age - 30) == 5); defer free_rows(h);
    expect_ids(h, 2);
} @test

in_lists_of_every_kind :: (t: *Test) {
    db := people_db(); defer close(*db);
    ages := int.[36, 70];
    a := select(db, Person, #code in(it.age, ages), order_by = #code it.id); defer free_rows(a);
    expect_ids(a, 1, 4);
    b := select(db, Person, #code not_in(it.age, ages), order_by = #code it.id); defer free_rows(b);
    expect_ids(b, 2, 3);
    c := select(db, Person, #code in(it.email, string.["bob@y", "o'neil", "no \"such\" one"]), order_by = #code it.id); defer free_rows(c);
    expect_ids(c, 2, 4);
    states := Status.[.BANNED];
    d := select(db, Person, #code in(it.state, states)); defer free_rows(d);
    expect_ids(d, 2);
    // Empty is false, and not an error.
    none: [] int;
    e, err := select(db, Person, #code in(it.age, none)); defer free_rows(e);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(e.count, 0);
    f := select(db, Person, #code not_in(it.age, none)); defer free_rows(f);
    expect_equal(f.count, 4);
    org_ids: [2] Orm_Id(Org);
    org_ids[0].value = 2;
    org_ids[1].value = 3;
    g := select(db, Person, #code in(it.org, org_ids)); defer free_rows(g);
    expect_ids(g, 3);
} @test

ids_compare_with_ids_and_integers :: (t: *Test) {
    db := people_db(); defer close(*db);
    org: Orm_Id(Org);
    org.value = 2;
    a := select(db, Person, #code it.org == org); defer free_rows(a);
    expect_ids(a, 3);
    n := 1;
    b := select(db, Person, #code it.org == n, order_by = #code it.id); defer free_rows(b);
    expect_ids(b, 1, 2);
    c := select(db, Person, #code it.org.value == 2); defer free_rows(c);
    expect_ids(c, 3);
} @test

a_parameter_with_a_side_effect_runs_once :: (t: *Test) {
    db := people_db(); defer close(*db);
    calls := 0;
    next :: (calls: *int) -> int { calls.* += 1; return 30; }
    rows := select(db, Person, #code it.age > next(*calls), order_by = #code it.id); defer free_rows(rows);
    expect_equal(calls, 1);
    expect_ids(rows, 1, 4);
    n := count(db, Person, #code it.age > next(*calls));
    expect_equal(n, 2);
    expect_equal(calls, 2);
} @test

string_literals_are_escaped :: (t: *Test) {
    db := people_db(); defer close(*db);
    rows, err := select(db, Person, #code it.email == "o'neil"); defer free_rows(rows);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_ids(rows, 4);
    with_nul := select(db, Person, #code it.email == "a\0b"); defer free_rows(with_nul);
    expect_equal(with_nul.count, 0);
} @test

values_cannot_inject_sql :: (t: *Test) {
    db := people_db(); defer close(*db);
    evil := "'; drop table people; --";
    a, err := select(db, Person, #code it.email == evil); defer free_rows(a);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(a.count, 0);
    b := select(db, Person, #code like(it.email, evil)); defer free_rows(b);
    expect_equal(b.count, 0);
    c := select(db, Person, #code in(it.email, string.[evil, "\" OR 1=1 --"])); defer free_rows(c);
    expect_equal(c.count, 0);
    update_where(db, Person, #code it.email = evil, #code it.id == 3);
    expect_equal(raw_text(db, "select email_address from people where id = 3"), evil);
    d := insert_id(db, Org.{name = "x'); drop table orgs; --"});
    expect_equal(raw_text(db, "select name from orgs where id = ?", d.value), "x'); drop table orgs; --");
    // Everything is still here.
    expect_equal(raw_int(db, "select count(*) from sqlite_schema where name in ('people', 'orgs')"), 2);
    expect_equal(raw_int(db, "select count(*) from people"), 4);
    expect_equal(raw_int(db, "select count(*) from orgs"), 3);
} @test

floats_compare_exactly_as_float64 :: (t: *Test) {
    db := people_db(); defer close(*db);
    wanted: float64 = 0.1;
    a := select(db, Person, #code it.score == wanted); defer free_rows(a);
    expect_ids(a, 2);
    b := select(db, Person, #code it.score == 0.1); defer free_rows(b);
    expect_ids(b, 2);
    c := select(db, Person, #code it.score == cast(float64) 1.5); defer free_rows(c);
    expect_ids(c, 1);
} @test

an_outer_loops_it_is_not_a_value_here :: (t: *Test) {
    // `it` in a filter always means the row, so an outer loop's value goes through a local first.
    db := people_db(); defer close(*db);
    total := 0;
    for age: int.[36, 70] {
        n := count(db, Person, #code it.age == age);
        total += n;
    }
    expect_equal(total, 2);
    for int.[36, 70] {
        wanted := it;
        n := count(db, Person, #code it.age == wanted);
        total += n;
    }
    expect_equal(total, 4);
} @test

order_limit_offset :: (t: *Test) {
    db := people_db(); defer close(*db);
    a := select(db, Person, order_by = #code it.age, descending = true, limit = 2); defer free_rows(a);
    expect_ids(a, 4, 1);
    b := select(db, Person, order_by = #code it.age, limit = 2, offset = 1); defer free_rows(b);
    expect_ids(b, 2, 1);
    c := select(db, Person, order_by = #code desc(it.age)); defer free_rows(c);
    expect_ids(c, 4, 1, 2, 3);
    d := select(db, Person, order_by = #code .[it.state, desc(it.id)]); defer free_rows(d);
    expect_ids(d, 4, 3, 1, 2);
    e := select(db, Person, order_by = #code lower(it.email)); defer free_rows(e);
    expect_ids(e, 1, 2, 3, 4);
    page := 1;
    f := select(db, Person, order_by = #code it.id, limit = page, offset = page * 2); defer free_rows(f);
    expect_ids(f, 3);
} @test

boundaries_empty_table_no_rows :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_tables(db, Type.[Org, Person]);
    rows, err := select(db, Person, #code it.age > 3); defer free_rows(rows);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(rows.count, 0);
    n, err2 := count(db, Person);
    expect_equal(n, 0);
    expect_equal(err2.kind, Sqlite_Error_Kind.NONE);
    has, err3 := exists(db, Person);
    expect(!has);
    expect_equal(err3.kind, Sqlite_Error_Kind.NONE);
    _, found, err4 := find_where(db, Person, #code it.age > 3);
    expect(!found);
    expect_equal(err4.kind, Sqlite_Error_Kind.NONE);
} @test

count_exists_and_values :: (t: *Test) {
    db := people_db(); defer close(*db);
    expect_equal(count(db, Person), 4);
    expect_equal(count(db, Person, #code it.age >= 25), 3);
    expect(exists(db, Person, #code it.email == "ada@x"));
    expect(!exists(db, Person, #code it.email == "nobody"));
    total, err := select_value(db, Orm_Nullable(int), Person, #code sum(it.age));
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(total.value, 36 + 25 + 10 + 70);
    oldest := select_value(db, int, Person, #code max(it.age), #code it.state == .ACTIVE);
    expect_equal(oldest, 70);
    none := select_value(db, Orm_Nullable(int), Person, #code sum(it.age), #code it.age > 1000);
    expect(!none.has_value);
    // An aggregate over nothing is NULL, so a plain member says so.
    _, err2 := select_value(db, int, Person, #code sum(it.age), #code it.age > 1000);
    expect_equal(err2.kind, Sqlite_Error_Kind.MISMATCH);
} @test

update_where_changes_only_matching_rows :: (t: *Test) {
    db := people_db(); defer close(*db);
    bump := 1;
    n, err := update_where(db, Person, #code it.age = it.age + bump, #code it.state == .ACTIVE);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(n, 3);
    expect_equal(raw_int(db, "select sum(age) from people"), 141 + 3);
    expect_equal(raw_int(db, "select age from people where id = 2"), 25);

    n, err = update_where(db, Person, #code it.age += 5, #code it.id == 2);
    expect_equal(raw_int(db, "select age from people where id = 2"), 30);

    n, err = update_where(db, Person, #code { it.age = 1; it.nick = null; it.state = .BANNED; it.email = "new"; }, #code it.id == 1);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(n, 1);
    expect_equal(raw_text(db, "select age || coalesce(nick, 'null') || state || email_address from people where id = 1"), "1null5new");

    fresh := some("X");
    update_where(db, Person, #code it.nick = fresh, #code it.id == 2);
    expect_equal(raw_text(db, "select nick from people where id = 2"), "X");

    expect_equal(update_all(db, Person, #code it.perm = .READ), 4);
    expect_equal(raw_int(db, "select count(*) from people where perm = 1"), 4);

    // A failure comes back as a value, with no rows changed.
    n, err = update_where(db, Person, #code it.email = "same", #code it.id > 0);
    expect_equal(err.kind, Sqlite_Error_Kind.CONSTRAINT);
    expect_equal(n, 0);
    expect_equal(raw_int(db, "select count(*) from people where email_address = 'same'"), 0);
} @test

delete_where_and_delete_all :: (t: *Test) {
    db := people_db(); defer close(*db);
    n, err := delete_where(db, Person, #code it.age < 20);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(n, 1);
    expect_equal(raw_int(db, "select count(*) from people where id = 3"), 0);
    expect_equal(raw_int(db, "select count(*) from people"), 3);
    expect_equal(delete_all(db, Person), 3);
    expect_equal(raw_int(db, "select count(*) from people"), 0);
} @test

cascade_through_the_orm :: (t: *Test) {
    db := people_db(); defer close(*db);
    n := delete_where(db, Org, #code it.name == "Acme");
    expect_equal(n, 1);
    expect_equal(raw_int(db, "select count(*) from people"), 2);
} @test

each_reads_one_at_a_time :: (t: *Test) {
    db := people_db(); defer close(*db);
    err: Sqlite_Error;
    seen: [..] s64;
    seen.allocator = temp;
    for u: each(db, Person, #code it.age > 20, error = *err, order_by = #code it.id) {
        array_add(*seen, u.id);
        expect_equal(it_index, seen.count - 1);
    }
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(seen.count, 3);
    expect_equal(seen[2], 4);
} @test

each_can_break_and_start_again :: (t: *Test) {
    db := people_db(); defer close(*db);
    err: Sqlite_Error;
    first: s64;
    for each(db, Person, order_by = #code it.id, error = *err) {
        first = it.id;
        break;
    }
    expect_equal(first, 1);
    for each(db, Person, order_by = #code it.id, error = *err) {
        expect_equal(it.id, 1);
        break;
    }
    // A statement left mid-step would block this.
    expect_equal(exec(db, "drop table people").kind, Sqlite_Error_Kind.NONE);
} @test

each_reports_failures_in_its_error :: (t: *Test) {
    db := memory_db();
    err: Sqlite_Error;
    ran := 0;
    close(*db);
    for each(db, Person, error = *err) ran += 1;
    expect_equal(ran, 0);
    expect_equal(err.kind, Sqlite_Error_Kind.MISUSE);

    db = memory_db(); defer close(*db);
    for each(db, Person, error = *err) ran += 1;
    expect_equal(ran, 0);
    expect_equal(err.kind, Sqlite_Error_Kind.ERROR);
    expect(contains(err.message, "no such table: people"), err.message);
    expect(contains(err.message, "SELECT"), err.message);

    // A row that can't be read stops the loop, with the reason.
    exec(db, "create table Loose3(id integer primary key, name text); insert into Loose3 values (1, 'a'), (2, null), (3, 'c')");
    Loose3 :: struct { id: s64; @primary_key name: string; }
    for each(db, Loose3, order_by = #code it.id, error = *err) ran += 1;
    expect_equal(ran, 1);
    expect_equal(err.message, "Loose3.name: the value is NULL, but the member is not Orm_Nullable");
} @test

each_returning_from_a_body_cleans_up :: (t: *Test) {
    db := people_db(); defer close(*db);
    first_email :: (db: Sqlite_Db) -> string {
        err: Sqlite_Error;
        for each(db, Person, order_by = #code it.id, error = *err) return copy_string(it.email,, temp);
        return "";
    }
    expect_equal(first_email(db), "ada@x");
    expect_equal(exec(db, "drop table people").kind, Sqlite_Error_Kind.NONE);
} @test

find_where_takes_the_first :: (t: *Test) {
    db := people_db(); defer close(*db);
    row, found, err := find_where(db, Person, #code it.age > 20, order_by = #code desc(it.age)); defer free_row(*row);
    expect(found);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(row.id, 4);
    expect_equal(row.email, "o'neil");
} @test
