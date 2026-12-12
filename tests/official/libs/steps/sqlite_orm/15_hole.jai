// Values written into raw SQL: the ORM expands the holes itself where the compiler has no @Interpolates.
#import "Basic";
#import "sqlite";
#import "sqlite/orm";

Row :: struct { n: int; text: string; }

main :: () {
    db := open_database(":memory:");
    defer close(*db);
    a := 20;
    name := "x'y";
    rows, err := query(db, Row, "select %(a * 2) + 2 as n, %name as text");
    defer free_rows(rows);
    if err.kind || rows.count != 1 || rows[0].n != 42 || rows[0].text != "x'y" { print("FAIL % %\n", rows, err.message); return; }
    print("PASS 15_hole\n");
}
