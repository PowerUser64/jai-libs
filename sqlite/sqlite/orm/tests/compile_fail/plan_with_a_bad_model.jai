// test: compile_fail("plan_with_a_bad_model.jai:5:13: error[metaprogram-report]: Bad: a model needs exactly one @primary_key")
#load "../fail_support/models.jai";
Bad :: struct { name: string; }
main :: () {
    db: Db; plan_schema(db, Type.[Bad]);
}
