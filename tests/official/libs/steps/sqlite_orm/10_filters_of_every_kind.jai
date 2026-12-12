// Enums, lists, LIKE, an order, a limit, sums.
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
    ages := int.[10, 36];
    a, e1 := count(db, User, #code it.state == .BANNED);
    b, e2 := count(db, User, #code in(it.age, ages));
    c, e3 := count(db, User, #code like(it.name, "%o%"));
    rows, e4 := select(db, User, order_by = #code desc(it.age), limit = 1);
    defer free_rows(rows);
    sum_of_ages, e5 := select_value(db, Orm_Nullable(int), User, #code sum(it.age));
    if e1.kind || e2.kind || e3.kind || e4.kind || e5.kind { print("FAIL %\n", e1.message); return; }
    if a != 1 || b != 2 || c != 2 || rows[0].age != 36 || sum_of_ages.value != 71 { print("FAIL % % % % %\n", a, b, c, rows, sum_of_ages); return; }
    print("PASS 10_filters_of_every_kind\n");
}
