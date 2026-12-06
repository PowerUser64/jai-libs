// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") compile_fail("migrations_missing_filter_trigger.jai:10:6: error[metaprogram-report]: the migrations never create the trigger docs_embedding_key, which copies the @vector_filter columns of docs into docs_embedding. A plan for an empty database prints it: plan_as_sql(plan_schema(db, schema))")
#load "../fail_support/models.jai";
Doc :: struct @table(docs) { id: s64; @primary_key year: int; @vector_filter embedding: [4] float32; @vector(4,cos) }
MIGRATIONS :: Orm_Migration.[
    .{1, "0001.sql", #string SQL
CREATE TABLE docs (id INTEGER PRIMARY KEY, year INTEGER NOT NULL) STRICT;
CREATE VIRTUAL TABLE docs_embedding USING vec1(vector, year);
SQL},
];
#run check_migrations(Type.[Doc], MIGRATIONS);
main :: () { }
