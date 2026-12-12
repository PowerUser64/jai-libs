// test: compile_fail("so what this gives would be wrong")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    v, err := select_value(db, u64, Holder, #code sum(it.u));
}
