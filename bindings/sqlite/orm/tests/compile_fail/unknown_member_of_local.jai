// test: compile_fail("unknown_member_of_local.jai:4:71: error[metaprogram-report]: Unknown name `o.nmae` in this filter")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; o: Org; rows := select(db, User, #code it.email == o.nmae);
}
