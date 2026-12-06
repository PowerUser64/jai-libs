// test: compile_fail("non_nullable_compared_with_null.jai:4:51: error[metaprogram-report]: User.age is not Orm_Nullable, so it is never null")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; rows := select(db, User, #code it.age == null);
}
