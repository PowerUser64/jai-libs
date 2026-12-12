// test: compile_fail("comes from an Orm_Json, which may hold a text")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db;
    n, err := update_all(db, Holder, #code it.n += it.data);
}
