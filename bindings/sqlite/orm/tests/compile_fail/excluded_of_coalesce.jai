// test: compile_fail("excluded(...) takes a column")
#load "../fail_support/models.jai";
main :: () {
    db: Sqlite_Db; state := Status.ACTIVE;
    row, err := upsert(db, User.{}, #code it.id, set = #code it.state = excluded(coalesce(it.state, state)));
}
