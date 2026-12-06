// test: compile_fail("update_set_null_on_plain.jai:4:54: error[metaprogram-report]: User.age is not Orm_Nullable, so it cannot be set to null")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; n := update_where(db, User, #code it.age = null, #code it.id == 1);
}
