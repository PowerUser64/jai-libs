// test: compile_fail("order_without_it.jai:4:62: error[metaprogram-report]: `3` does not mention `it`. Order by a column")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; rows := select(db, User, order_by = #code 3);
}
