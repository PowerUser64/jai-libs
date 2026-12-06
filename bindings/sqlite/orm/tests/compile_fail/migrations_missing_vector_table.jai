// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") compile_fail("migrations_missing_vector_table.jai:5:6: error[metaprogram-report]: the models have a vector table docs_embedding (for docs.embedding) that the migrations never create")
#load "../fail_support/models.jai";
Doc :: struct @table(docs) { id: s64; @primary_key title: string; embedding: [4] float32; @vector(4,cos) }
LIST :: Orm_Migration.[.{1, "1.sql", "create table docs(id integer primary key, title text not null) strict"}];
#run check_migrations(Type.[Doc], LIST);
main :: () {
}
