// Run from the binding's folder:
//   jaic examples/hello.jai -import_dir . -exe examples/hello.bin && ./examples/hello.bin
#import "Basic";
#import "sqlite";

Person :: struct {
    name: string;
    age: int;
}

main :: () {
    print("sqlite %\n", sqlite_version());

    db, err := open(":memory:");
    if err.code { print("cannot open: %\n", err.message); exit(1); }
    defer close(*db);

    exec(db, "create table people(name text not null, age int)");

    // One-off statements take their parameters directly.
    exec(db, "insert into people values (?, ?)", "Ada", 36);

    // A prepared statement goes round many times, inside a transaction for speed and atomicity.
    {
        tx := begin(db);
        defer rollback(*tx);
        insert := prepare(db, "insert into people values (:name, :age)");
        defer finalize(*insert);
        bind(insert, ":name", "Alan");
        bind(insert, ":age", 41);
        exec(insert);
        bind_struct(insert, Person.{"Grace", 85});
        exec(insert);
        exec(insert, "Nobody", SQL_NULL);
        commit(*tx);
    }

    // Reading: pick the type you want for each column.
    query := prepare(db, "select name, age from people where age > ? order by age desc");
    defer finalize(*query);
    bind(query, 1, 30);
    for row: rows(*query) {
        print("% is %\n", column(row, 0, string), column(row, 1, int));
    }
    if query.error.code print("query failed: %\n", query.error.message);

    // NULL has its own check, or a fallback.
    print("Nobody's age: %\n", query_value(db, int, "select coalesce(age, -1) from people where name = ?", "Nobody"));

    // One value, or whole rows as structs.
    count := query_value(db, int, "select count(*) from people");
    print("% people\n", count);
    oldest := query_row(db, Person, "select name, age from people order by age desc limit 1");
    print("oldest: %\n", oldest);

    // Errors are values, with SQLite's own message.
    bad := exec(db, "insert into nowhere values (1)");
    print("expected error: % (%)\n", bad.code, bad.message);

    // A Jai procedure as an SQL function.
    create_function(db, "shout", (s: string) -> string { return tprint("%!", s); }, deterministic = true);
    print("%\n", query_value(db, string, "select shout(?)", "hello"));
}
