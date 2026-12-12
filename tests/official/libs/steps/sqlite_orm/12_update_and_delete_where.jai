// Assignments as SQL.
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
    bump := 5;
    changed, err := update_where(db, User, #code { it.age += bump; it.state = .BANNED; }, #code it.name == "Ada");
    gone, err2 := delete_where(db, User, #code it.age < 18);
    n := query_value(db, int, "select sum(age) * 10 + sum(state) from users");
    if err.kind || err2.kind || changed != 1 || gone != 1 || n != 662 { print("FAIL % % % % %\n", changed, gone, n, err.message, err2.message); return; }
    print("PASS 12_update_and_delete_where\n");
}
