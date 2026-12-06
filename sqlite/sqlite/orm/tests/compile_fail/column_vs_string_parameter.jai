// test: compile_fail("column_vs_string_parameter.jai:4:73: error[metaprogram-report]: `name` is a string, which cannot be compared with `age` (s64)")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; name := "x"; rows := select(db, User, #code it.age > name);
}
