// test: compile_fail("order_without_it.jai:4:55: error[metaprogram-report]: `3` does not mention `it`. Order by a column")
#load "../fail_support/models.jai";
main :: () {
    db: Db; rows := select(db, User, order_by = #code 3);
}
