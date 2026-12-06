// test: warns("SQL is not being checked while compiling")
// With no compile-time library, a checked call still compiles, even with SQL that would have failed the check, and it
// behaves exactly like `fetch` when it runs.
#import "Basic";
#import "sqlite";
#import "sqlite/orm"(BUILD_CHECK_LIBRARY = false, CHECK_LIBRARY = "/nonexistent/libsqlite3_check.so");

Thing :: struct { id: s64; @primary_key name: string; }
SCHEMA :: Type.[Thing];

main :: () {
    db := open_sqlite(":memory:");
    defer close(*db);
    create_table(db, Thing);
    exec(db, "insert into Thing(name) values ('a')");
    rows, err := fetch_checked(db, SCHEMA, Thing, "select id, name from Thing");
    print("% %\n", rows.count, err.kind);
    free_rows(rows);
    _, bad := fetch_checked(db, SCHEMA, Thing, "select nope from Thing");
    print("%\n", bad.kind);
}
