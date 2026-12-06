// test: compile_fail("non_nullable_compared_with_null.jai:4:44: error[metaprogram-report]: User.age is not Nullable, so it is never null")
#load "../fail_support/models.jai";
main :: () {
    db: Db; rows := select(db, User, #code it.age == null);
}
