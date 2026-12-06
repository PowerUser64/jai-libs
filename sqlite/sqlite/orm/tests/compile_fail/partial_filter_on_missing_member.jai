// test: compile_fail("partial_filter_on_missing_member.jai:5:38: error[metaprogram-report]: Partial has no column `age`")
#load "../fail_support/models.jai";
A :: Partial(User, "id, email");
main :: () {
    db: Db; r := select(db, A, #code it.age > 1);
}
