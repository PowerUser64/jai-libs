// Without enable_sqlite_vectors, vec1 isn't there, and the errors say what to call. Its own program, because enabling is
// process-wide. It also shows that importing sqlite/vector alone registers nothing.
#import "Basic";
#import "sqlite";
#import "sqlite/vector";

main :: () {
    db := open_sqlite(":memory:");
    defer close(*db);
    print("%\n", error_text(create_vector_table(db, "v")));
    _, info_err := vector_info(db);
    print("%\n", error_text(info_err));
    print("tables left: %\n", query_value(db, int, "select count(*) from sqlite_schema"));

    // enable_vectors turns it on for this one connection.
    print("%\n", error_text(enable_vectors(db)));
    print("%\n", error_text(create_vector_table(db, "v")));
    other := open_sqlite(":memory:");
    defer close(*other);
    print("%\n", error_text(create_vector_table(other, "v")));
}
