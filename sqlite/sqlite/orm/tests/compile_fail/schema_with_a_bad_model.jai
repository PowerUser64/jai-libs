// test: compile_fail("schema_with_a_bad_model.jai:5:13: error[metaprogram-report]: Bad: a model needs exactly one @primary_key")
#load "../fail_support/models.jai";
Bad :: struct { name: string; }
main :: () {
    db: Db; create_tables(db, Type.[Bad]);
}
