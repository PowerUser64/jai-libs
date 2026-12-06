// test: compile_fail("comma_comma_after_code.jai:4:64: error[metaprogram-report]: `,,` right after a #code goes inside the #code, and the filter is lost. Put the #code in parentheses")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; rows := select(db, User, #code it.age > 3,, temp);
}
