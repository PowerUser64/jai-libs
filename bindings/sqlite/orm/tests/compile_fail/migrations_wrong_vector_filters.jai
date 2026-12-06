// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") compile_fail("migrations_wrong_vector_filters.jai:10:6: error[metaprogram-report]: the migrations give the vector table docs_embedding the columns (vector), and the model's @vector_filter members want (vector,year)")
#load "../fail_support/models.jai";
Doc :: struct @table(docs) { id: s64; @primary_key year: int; @vector_filter embedding: [4] float32; @vector(4,cos) }
MIGRATIONS :: Orm_Migration.[
    .{1, "0001.sql", #string SQL
CREATE TABLE docs (id INTEGER PRIMARY KEY, year INTEGER NOT NULL) STRICT;
CREATE VIRTUAL TABLE docs_embedding USING vec1(vector);
SQL},
];
#run check_migrations(Type.[Doc], MIGRATIONS);
main :: () { }
