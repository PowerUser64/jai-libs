// Children loaded for their parents in one statement.
#import "Basic";
#import "sqlite";
#import "sqlite/orm";

User :: struct @table(users) { id: s64; @primary_key name: string; }
Post :: struct @table(posts) { id: s64; @primary_key author: Orm_Id(User); title: string; }

main :: () {
    db := open_database(":memory:");
    defer close(*db);
    create_tables(db, Type.[User, Post]);
    insert_many(db, User.[.{name = "Ada"}, .{name = "Bob"}]);
    insert_many(db, Post.[.{author = .{1}, title = "a"}, .{author = .{1}, title = "b"}]);
    authors := select(db, User, order_by = #code it.id);
    defer free_rows(authors);
    posts, err := load_many(db, authors, Post);
    defer free_loaded(*posts);
    if err.kind || posts.groups.count != 2 || posts.groups[0].count != 2 || posts.groups[1].count != 0 { print("FAIL %\n", err.message); return; }
    print("PASS 14_relations\n");
}
