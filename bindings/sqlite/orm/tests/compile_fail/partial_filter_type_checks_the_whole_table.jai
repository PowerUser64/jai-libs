// test: compile_fail("partial_filter_type_checks_the_whole_table.jai:5:64: error[metaprogram-report]: `n` is a s64, which cannot be compared with `nick` (string)")
#load "../fail_support/models.jai";
A :: Orm_Partial(User, "id, email");
main :: () {
    db: Sqlite_Db; n := 1; r := select(db, A, #code it.nick == n);
}
