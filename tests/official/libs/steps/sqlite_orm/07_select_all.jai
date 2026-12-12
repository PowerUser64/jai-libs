// `select` with no filter. From here on the ORM looks at syntax trees: compiler_get_nodes.
#import "Basic";
#import "sqlite";
#import "sqlite/orm";

User :: struct @table(users) { id: s64; @primary_key name: string; age: int; state: enum u8 { ACTIVE; BANNED; }; }

users :: () -> Orm_Database {
    db := open_database(":memory:");
    create_table(db, User);
    insert_many(db, User.[.{name = "Ada", age = 36}, .{name = "Bob", age = 25, state = .BANNED}, .{name = "Cleo", age = 10}]);
    return db;
}

main :: () {
    db := users();
    defer close(*db);
    rows, err := select(db, User);
    defer free_rows(rows);
    if err.kind || rows.count != 3 { print("FAIL % %\n", rows, err.message); return; }
    print("PASS 07_select_all\n");
}
