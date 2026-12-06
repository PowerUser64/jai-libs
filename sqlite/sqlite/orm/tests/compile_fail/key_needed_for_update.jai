// test: compile_fail("key_needed_for_update.jai:4:13: error[call-mismatch]: in call to `update`: #modify rejected the arguments to `update`: Keyless: a model needs exactly one @primary_key")
#load "../fail_support/models.jai";
main :: () {
    db: Db; update(db, Keyless.{});
}
