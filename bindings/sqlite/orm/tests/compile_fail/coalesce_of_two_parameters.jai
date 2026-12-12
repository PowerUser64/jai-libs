// test: compile_fail("coalesce: neither of these is from the row")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := count(db, Holder, #code it.n == coalesce(i, i));
}
