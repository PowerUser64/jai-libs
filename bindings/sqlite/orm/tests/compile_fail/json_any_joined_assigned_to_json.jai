// test: compile_fail("is JSON, so it can be set to a value from your code")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := update_all(db, Holder, #code it.data = coalesce(it.data.x, it.data.y));
}
