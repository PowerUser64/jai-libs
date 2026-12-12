// test: compile_fail("SQLite can't compare values of 2^63 or more inside JSON")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := count(db, Holder, #code coalesce(it.v.n, it.data.x) == it.v.big);
}
