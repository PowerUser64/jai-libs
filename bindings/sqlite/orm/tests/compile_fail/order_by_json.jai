// test: compile_fail("`it.list` is JSON, and a filter can't compare all of it")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    rows := select(db, Holder, order_by = #code it.list);
}
