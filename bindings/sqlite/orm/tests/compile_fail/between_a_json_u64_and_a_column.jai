// test: compile_fail("`u` is a u64, and SQLite has no integers of 2^63 or more")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    u: u64; n, err := count(db, Holder, #code between(u, it.v.big, it.n));
}
