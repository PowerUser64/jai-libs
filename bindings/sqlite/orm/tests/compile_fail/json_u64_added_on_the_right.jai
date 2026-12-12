// test: compile_fail("`it.v.big` is a u64 inside JSON, and SQLite has no integers of 2^63 or more, so it would count wrongly with one")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := count(db, Holder, #code 1 + it.v.big == 5);
}
