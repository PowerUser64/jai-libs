// Filters built when the program runs: operators on columns, and no syntax trees.
#import "Basic";
#import "sqlite";
#import "sqlite/orm";

User :: struct @table(users) { id: s64; @primary_key age: int; }

main :: () {
    db := open_database(":memory:");
    defer close(*db);
    create_table(db, User);
    insert_many(db, User.[.{age = 10}, .{age = 20}, .{age = 30}]);
    Users: Orm_Columns(User);
    rows, err := select_dynamic(db, User, sorted((Users.age > 10) & (Users.age < 40), Users.age, .DESC));
    defer free_rows(rows);
    if err.kind || rows.count != 2 || rows[0].age != 30 { print("FAIL % %\n", rows, err.message); return; }
    print("PASS 05_dynamic\n");
}
