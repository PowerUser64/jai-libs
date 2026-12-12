// A filter with nothing but columns and literals in it.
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
    SQL :: #run filter_sql(User, #code it.age > 18 && it.name != "Bob");
    db := users();
    defer close(*db);
    rows, err := select(db, User, #code it.age > 18 && it.name != "Bob");
    defer free_rows(rows);
    if err.kind || rows.count != 1 || rows[0].name != "Ada" { print("FAIL % %\n", rows, err.message); return; }
    print("PASS 08_filter\n");
}
