// With the ORM's own expansion: SQL in a constant, and `T` baked in. Holes work, and an argument beside them is an error when
// it runs, since the call's syntax doesn't show which of its arguments is the SQL.
#import "Basic";
#import "sqlite";
#import "sqlite/orm"()(ORM_TEST_OWN_HOLES = true);

Row :: struct { a: s64; b: string; }
baked :: #bake_arguments query(T = Row);
SQL_TEXT :: "select %n as a, 'x' as b";

main :: () {
    db := open_sqlite(":memory:");
    defer close(*db);
    n := 7;
    rows, err := baked(db, SQL_TEXT);
    print("% % %\n", rows.count, rows[0].a, err.kind);
    free_rows(rows);
    rows, err = baked(db, SQL_TEXT, 99);
    print("% % %\n", rows.count, err.kind, err.message);
}
