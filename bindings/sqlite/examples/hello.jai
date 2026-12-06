// Run from the binding's folder:
//   jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin
#import "Basic";
#import "sqlite";

Person :: struct {
    name: string;
    age: int;
}

main :: () {
    print("sqlite %\n", sqlite_version());

    db, err := open_sqlite(":memory:");
    if err.kind { print("cannot open: %\n", error_text(err)); exit(1); }
    defer close(*db);

    exec(db, "create table people(name text not null, age int)");

    // One-off statements take their parameters directly.
    exec(db, "insert into people values (?, ?)", "Ada", 36);

    // A prepared statement goes round many times, inside a transaction for speed and atomicity.
    {
        tx := begin(db);
        defer rollback(*tx);
        insert := prepare(db, "insert into people values (:name, :age)");
        defer close(*insert);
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
    defer close(*query);
    bind(query, 1, 30);
    for row: rows(*query) {
        print("% is %\n", column(row, 0, string), column(row, 1, int));
    }
    if query.error.kind print("query failed: %\n", error_text(query.error));

    // NULL has its own check, or a fallback.
    print("Nobody's age: %\n", query_value(db, int, "select coalesce(age, -1) from people where name = ?", "Nobody"));

    // One value, or whole rows as structs. What they return is yours: free it, or ask for `,, temp` at the call.
    count := query_value(db, int, "select count(*) from people");
    print("% people\n", count);
    oldest := query_row(db, Person, "select name, age from people order by age desc limit 1");
    defer free_row(*oldest);
    print("oldest: %\n", oldest);

    // Errors are values, with SQLite's own message.
    bad := exec(db, "insert into nowhere values (1)");
    print("expected error: %\n", error_text(bad));

    // A Jai procedure as an SQL function.
    create_function(db, "shout", (s: string) -> string { return tprint("%!", s); }, deterministic = true);
    print("%\n", query_value(db, string, "select shout(?)", "hello",, temp));
}
