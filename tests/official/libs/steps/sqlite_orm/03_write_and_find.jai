// Rows in and out by key: `#modify`, and code inserted for each model. No filter anywhere.
#import "Basic";
#import "sqlite";
#import "sqlite/orm";

User :: struct @table(users) {
    id:    s64;    @primary_key
    email: string; @unique
    age:   int = 18;
    nick:  Orm_Nullable(string);
}

main :: () {
    db := open_database(":memory:");
    defer close(*db);
    err := create_table(db, User);
    if err.kind { print("FAIL create_table: %\n", err.message); return; }
    id, insert_err := insert_id(db, User.{email = "ada@x", age = 36, nick = some("A")});
    if insert_err.kind { print("FAIL insert_id: %\n", insert_err.message); return; }
    user, found, find_err := find(db, User, id.value);
    defer free_row(*user);
    if !found || user.email != "ada@x" || user.age != 36 || user.nick.value != "A" { print("FAIL find: % %\n", user, find_err.message); return; }
    err = update(db, User.{id = id.value, email = "new@x"});
    stored, insert_err2 := insert(db, User.{email = "bob@x"});
    defer free_row(*stored);
    err2 := insert_many(db, User.[.{email = "c"}, .{email = "d"}]);
    err3 := delete_by_id(db, User, 1);
    n := query_value(db, int, "select count(*) * 100 + max(age) from users");
    if err.kind || insert_err2.kind || err2.kind || err3.kind || stored.id != 2 || n != 318 { print("FAIL afterwards: % %\n", stored, n); return; }
    print("PASS 03_write_and_find\n");
}
