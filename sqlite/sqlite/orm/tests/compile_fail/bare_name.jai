// test: compile_fail("bare_name.jai:4:55: error[metaprogram-report]: This filter never mentions `it`")
#load "../fail_support/models.jai";
main :: () {
    db: Db; age := 30; rows := select(db, User, #code age > 30);
}
