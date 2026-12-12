// test: compile_fail("`it.u` is a u64 stored as its bits, and `it.n` isn't one")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := count(db, Holder, #code it.u == it.n);
}
