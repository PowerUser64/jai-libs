// `for each(...)`: a filter inside a struct parameter and a for_expansion.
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
    err: Sqlite_Error;
    low := 20;
    total := 0;
    for each(db, User, #code it.age > low, error = *err) total += it.age;
    if err.kind || total != 61 { print("FAIL % %\n", total, err.message); return; }
    print("PASS 11_each\n");
}
