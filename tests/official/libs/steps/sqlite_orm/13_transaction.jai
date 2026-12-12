// `for transaction`, which reads its body while compiling to see that no error goes unread.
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
    for transaction(db, *err) {
        id, failure := insert_id(it, User.{name = "Dan", age = 1});
        if failure.kind { err = failure; break; }
    }
    n := query_value(db, int, "select count(*) from users");
    if err.kind || n != 4 { print("FAIL % %\n", n, err.message); return; }
    print("PASS 13_transaction\n");
}
