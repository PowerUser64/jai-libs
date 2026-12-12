// test: compile_fail("comes from an Orm_Json, which may hold a text")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := update_all(db, Holder, #code it.n = coalesce(it.data.x, 5) + 1);
}
