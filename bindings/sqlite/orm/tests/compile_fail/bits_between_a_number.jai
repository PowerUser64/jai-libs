// test: compile_fail("`it.u` is a u64 stored as its bits")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    u: u64; n, err := count(db, Holder, #code between(u, it.u, 5));
}
