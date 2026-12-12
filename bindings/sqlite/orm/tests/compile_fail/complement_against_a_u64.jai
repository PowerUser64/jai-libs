// test: compile_fail("`~0` is 18446744073709551615, and SQLite has no integers of 2^63 or more")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := count(db, Holder, #code it.v.big == ~0);
}
