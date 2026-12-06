// test: compile_fail("nullable_parameter_equals.jai:4:87: error[metaprogram-report]: In `it.nick == n`, `n` is an Orm_Nullable, and SQL's `= NULL` matches nothing, so an empty one would never find the NULL rows. Use is_same(a, b)")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; n: Orm_Nullable(string); rows := select(db, User, #code it.nick == n);
}
