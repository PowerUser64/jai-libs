// test: compile_fail("schema_with_a_bad_model.jai:5:20: error[metaprogram-report]: Bad: a model needs exactly one @primary_key")
#load "../fail_support/models.jai";
Bad :: struct { name: string; }
main :: () {
    db: Sqlite_Db; create_tables(db, Type.[Bad]);
}
