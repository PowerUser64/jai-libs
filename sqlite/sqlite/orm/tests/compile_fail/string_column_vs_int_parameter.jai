// test: compile_fail("string_column_vs_int_parameter.jai:4:72: error[metaprogram-report]: `min` is a s64, which cannot be compared with `email` (string)")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; min := 3; rows := select(db, User, #code it.email > min);
}
