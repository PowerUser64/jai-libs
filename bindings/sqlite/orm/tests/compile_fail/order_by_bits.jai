// test: compile_fail("To order by it: .[sql(\"%(it.u) < 0\"), sql(\"%(it.u)\")]")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    rows := select(db, Holder, order_by = #code desc(it.u));
}
