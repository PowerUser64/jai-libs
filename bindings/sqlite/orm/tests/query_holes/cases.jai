// What `query`'s holes must do, however they are expanded. by_jacket.jai and by_the_orm.jai each compile these same calls
// and must print the same.
Row :: struct { a: s64; b: string; }
User :: struct @table(users) { id: s64; @primary_key age: int; }
Point :: struct { x: int; y: int; }
Color :: enum s32 { RED :: 1; BLUE :: 4; }

show :: (name: string, rows: [] Row, err: Sqlite_Error) {
    print("%:", name);
    for rows print(" % %", it.a, it.b);
    if err.kind print(" % %", err.kind, err.message);
    print("\n");
    free_rows(rows);
}

calls: int;
next :: (text: string) -> int { calls += 1; return calls * 10 + text.count; }

using_parameter :: (db: Sqlite_Db, using p: *Point) {
    rows, err := query(db, Row, "select %x * 10 + %y as a, 'x' as b"); show("using parameter", rows, err);
}
constants :: (db: Sqlite_Db, $N: int, v: $T) {
    rows, err := query(db, Row, "select %N * 10 + %v as a, 'x' as b"); show("constant parameter", rows, err);
}

main :: () {
    connection := open_sqlite(":memory:");
    defer close(*connection);
    create_table(connection, User);
    exec(connection, "insert into users values (1, 10), (2, 30)");

    n := 7;
    { r, e := query(connection, Row, "select %n as a, 'x' as b"); show("name", r, e); }
    point := Point.{3, 4};
    list := int.[10, 20, 30];
    { r, e := query(connection, Row, "select %point.y * 100 + %list[n - 6] as a, 'x' as b"); show("member and index", r, e); }

    // Names that come in through `using`.
    using_parameter(connection, *point);
    { using point; r, e := query(connection, Row, "select %y as a, 'x' as b"); show("using local", r, e); }
    { using Color; r, e := query(connection, Row, "select %(cast(int) BLUE) as a, 'x' as b"); show("using enum", r, e); }
    { using Color; r, e := query(connection, Row, "select %BLUE as a, 'x' as b"); show("using enum, bare", r, e); }
    constants(connection, 3, 4);
    for 5..6 { r, e := query(connection, Row, "select %it as a, 'x' as b"); show("it", r, e); }

    // Names that query's own body uses mean the caller's.
    {
        db, sql, args, rows, err, HOLE_0, T, SQL := 1, 2, 3, 4, 5, 6, 7, 8;
        r, e := query(connection, Row, "select %db*10000000 + %sql*1000000 + %args*100000 + %rows*10000 + %err*1000 + %HOLE_0*100 + %T*10 + %SQL as a, 'x' as b");
        show("the caller's names", r, e);
    }

    // Once each, left to right. Brackets and quotes inside an expression.
    { r, e := query(connection, Row, "select %(next(\")]\")) * 100 + %(next(\"abc\")) as a, 'x' as b"); show("evaluated once", r, e); }
    { r, e := query(connection, Row, "select %(next(\"\\\")\")) as a, 'x' as b"); show("escaped quote", r, e); }
    { r, e := query(connection, Row, "select %(n /* one */ + 1 // one more\n) as a, 'x' as b"); show("comments inside", r, e); }

    // `%` that isn't a hole.
    { r, e := query(connection, Row, "select %n as a, '%n''%n' as b /* %n */ -- %n\n"); show("quoted and commented", r, e); }
    { r, e := query(connection, Row, "select \"%n\" as a, 'x' as b from (select %n + 1 as \"%n\")"); show("quoted name", r, e); }
    { r, e := query(connection, Row, "select %n %% 4 as a, 'x' as b"); show("modulo", r, e); }
    { r, e := query(connection, Row, "select % * 10 + ? as a, % as b", 4, 2, "z"); show("arguments", r, e); }
    { values := Any.[4, 2, "z"]; r, e := query(connection, Row, "select % * 10 + ? as a, % as b", ..values); show("spread arguments", r, e); }

    { r, e := query(connection, Row, "select %n as a, 'x' as b, 3 as c", allow_extra = true); show("allow_extra", r, e); }
    { r, e := query(connection, Row, "select %n as a, 'x' as b, 3 as c"); show("no allow_extra", r, e); }
    { r, e := query(connection, Row, "select % as a, 'x' as b, 3 as c", 5, allow_extra = true); show("allow_extra, argument", r, e); }
    { evil := "'; drop table users; --"; r, e := query(connection, Row, "select 1 as a, %evil as b"); show("a value is only a value", r, e); }
    { least := 15; r, e := query(connection, User, "select * from users where age > %least", schema = Type.[User]); print("schema: % %\n", r.count, e.kind); free_rows(r); }
}
