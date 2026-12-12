// test: compile_fail("abs: takes something from the row, and `i` isn't")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := count(db, Holder, #code abs(i) == it.n);
}
