// test: compile_fail("column_vs_string.jai:4:51: error[metaprogram-report]: `it.age` is an integer and `\"x\"` is text, so they cannot be compared")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; rows := select(db, User, #code it.age > "x");
}
