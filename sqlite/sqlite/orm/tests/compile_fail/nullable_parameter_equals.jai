// test: compile_fail("nullable_parameter_equals.jai:4:76: error[metaprogram-report]: In `it.nick == n`, `n` is a Nullable, and SQL's `= NULL` matches nothing, so an empty one would never find the NULL rows. Use is_same(a, b)")
#load "../fail_support/models.jai";
main :: () {
    db: Db; n: Nullable(string); rows := select(db, User, #code it.nick == n);
}
