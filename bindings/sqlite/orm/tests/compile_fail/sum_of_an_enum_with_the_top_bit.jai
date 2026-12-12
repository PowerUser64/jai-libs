// test: compile_fail("sum: needs a number, and `it.top` is an enum with a value of 2^63 or more")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    v, err := select_value(db, float64, Holder, #code sum(it.top));
}
