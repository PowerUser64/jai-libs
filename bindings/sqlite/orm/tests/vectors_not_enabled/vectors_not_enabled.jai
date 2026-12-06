// A model with @vector needs vec1 on the connection. Without it, creating the model's tables fails with a message
// saying what to call, and leaves nothing behind. Its own program, because enabling vec1 is process-wide.
#import "Basic";
#import "sqlite";
#import "sqlite/orm";

Doc :: struct @table(docs) {
    id:        s64;          @primary_key
    title:     string;
    embedding: [4] float32;  @vector(4,cos)
}

main :: () {
    db := open_database(":memory:");
    defer close(*db);
    print("%\n", error_text(create_table(db, Doc)));
    print("%\n", error_text(create_tables(db, Type.[Doc])));
    print("tables left: %\n", query_value(db.db, int, "select count(*) from sqlite_schema"));
}
