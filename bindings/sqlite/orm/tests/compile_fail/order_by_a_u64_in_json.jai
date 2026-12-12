// test: compile_fail("so their order would be wrong")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    rows := select(db, Holder, order_by = #code it.v.big);
}
