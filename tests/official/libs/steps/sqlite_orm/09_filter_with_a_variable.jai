// A filter that reads a variable and an expression of its caller: #insert,scope(call).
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

Limit :: struct { low: int; }

main :: () {
    db := users();
    defer close(*db);
    low := 20;
    limit := Limit.{9};
    a, err := count(db, User, #code it.age > low);
    b, err2 := count(db, User, #code it.age > limit.low && it.age < low * 2 - 5);
    if err.kind || err2.kind || a != 2 || b != 2 { print("FAIL % % % %\n", a, b, err.message, err2.message); return; }
    print("PASS 09_filter_with_a_variable\n");
}
