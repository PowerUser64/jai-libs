// test: compile_fail("`TOP` is 9223372036854775808, and SQLite has no integers of 2^63 or more, so nothing here can be one")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := count(db, Holder, #code coalesce(it.n, TOP) == 0);
}
