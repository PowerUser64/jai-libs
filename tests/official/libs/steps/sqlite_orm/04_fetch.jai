// Raw SQL into structs, with arguments.
#import "Basic";
#import "sqlite";
#import "sqlite/orm";

Row :: struct { n: int; text: string; }

main :: () {
    db := open_database(":memory:");
    defer close(*db);
    rows, err := fetch(db, Row, "select ? as n, ? as text union all select 2, 'b' order by 1", 1, "a");
    defer free_rows(rows);
    if err.kind || rows.count != 2 || rows[0].text != "a" || rows[1].n != 2 { print("FAIL % %\n", rows, err.message); return; }
    print("PASS 04_fetch\n");
}
