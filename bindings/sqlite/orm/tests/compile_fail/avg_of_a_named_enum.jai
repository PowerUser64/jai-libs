// test: compile_fail("avg: needs a number, and `it.size` is an enum stored by its name")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    v, err := select_value(db, float64, Holder, #code avg(it.size));
}
