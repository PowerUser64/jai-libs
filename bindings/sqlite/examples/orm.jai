// A tour of the ORM, in memory. Run from the binding's folder:
//   jaic examples/orm.jai -import_dir .. -exe examples/orm.bin && ./examples/orm.bin
#import "Basic";
#import "sqlite";
#import "sqlite/orm";

Status :: enum u8 { ACTIVE; BANNED :: 5; }

Org :: struct @table(orgs) {
    id:   s64;    @primary_key
    name: string; @unique
}

User :: struct @table(users) {
    id:      s64;              @primary_key
    email:   string;           @unique
    age:     int = 18;         @index @default(18)
    nick:    Orm_Nullable(string);
    state:   Status;
    org:     Orm_Id(Org);          @on_delete(cascade)
    created: s64;              @db_default(unixepoch())
    cache:   string;           @ignore
}

Post :: struct @table(posts) {
    id:     s64;     @primary_key
    author: Orm_Id(User); @index @on_delete(cascade)
    title:  string;
}

SCHEMA :: Type.[Org, User, Post];

main :: () {
    db, err := open_database(":memory:");
    if err.kind { print("%\n", err.message); exit(1); }
    defer close(*db);

    err = create_tables(db, SCHEMA);
    if err.kind { print("%\n", err.message); exit(1); }

    // Rows go in. A key of 0 means "assign one", and the Jai initializer is the default.
    acme := insert_id(db, Org.{name = "Acme"});
    ada, _  := insert(db, User.{email = "ada@example.com", age = 36, org = acme, nick = some("Ada")});
    defer free_row(*ada);
    bob := insert_id(db, User.{email = "bob@example.com", org = acme, state = .BANNED});
    insert_id(db, User.{email = "cy@example.org", age = 51, org = acme});
    print("ada is number %, created at a real time: %\n", ada.id, ada.created > 1000000000);

    insert_many(db, Post.[.{author = id_of(ada), title = "On engines"}, .{author = id_of(ada), title = "Notes"}, .{author = bob, title = "Hello"}]);

    // A filter is a Jai expression. `it` is the row, other names come from here and are bound, never spliced.
    least := 30;
    domain := "%@example.com";
    rows, select_err := select(db, User, #code it.age >= least && like(it.email, domain) && it.state == .ACTIVE, order_by = #code it.email);
    defer free_rows(rows);
    if select_err.kind print("%\n", select_err.message);
    for rows print("adult: % (%)\n", it.email, ifx it.nick.has_value then it.nick.value else "no nick");
    print("that SQL was: %\n", to_sql(User, #code it.age >= 30 && it.nick != null, #code desc(it.age)));

    // One row, by key. Missing isn't an error, so it can't be mistaken for one.
    _, found := find(db, User, 999);
    print("user 999 found: %\n", found);

    // One at a time, with nothing to free. Strings last until the next iteration.
    loop_err: Sqlite_Error;
    for u: each(db, User, #code it.nick == null, error = *loop_err) print("no nick: %\n", u.email);

    // Change rows. The filter isn't optional: delete_all and update_all are what say "every row".
    bump := 1;
    changed := update_where(db, User, #code it.age += bump, #code it.state == .ACTIVE);
    total := select_value(db, Orm_Nullable(int), User, #code sum(it.age));
    print("% birthdays, ages now add up to %\n", changed, total.value);

    // Relationships load explicitly, in one statement, and reading a member never runs SQL.
    users := select(db, User, order_by = #code it.id);
    defer free_rows(users);
    posts: Loaded_Many(Post);
    statements := count_statements(db, #code { posts = load_many(db, users, Post); });
    defer free_loaded(*posts);
    print("% statement for the posts of % users:\n", statements, users.count);
    for u, i: users for posts.groups[i] print("  % wrote %\n", u.email, it.title);

    // All of it, or none of it.
    tx_err: Sqlite_Error;
    for transaction(db, *tx_err) {
        _, e := delete_all(db, Post);
        if e.kind { tx_err = e; break; }
        print("inside: % posts\n", count(db, Post));
        break;    // Rolls back. So does `return`. Reaching the end commits.
    }
    print("after:  % posts\n", count(db, Post));

    // Raw SQL is always there, and keeps the mapping.
    Row :: struct { name: string; users: int; }
    report, report_err := fetch(db, Row, "select o.name, count(*) as users from users u join orgs o on o.id = u.org group by o.id");
    defer free_rows(report);
    if report_err.kind print("%\n", report_err.message);
    print("% has % users\n", report[0].name, report[0].users);
    print("% total, through the plain binding\n", query_value(db, int, "select count(*) from users"));

    // A value can't change the SQL.
    evil := "'; drop table users; --";
    print("matches for the attack: %, and the table has % rows\n", count(db, User, #code it.email == evil), count(db, User));
}
