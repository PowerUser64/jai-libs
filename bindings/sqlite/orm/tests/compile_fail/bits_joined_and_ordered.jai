// test: compile_fail("`it.u & 0x8000000000000001` is a u64 stored as its bits")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := count(db, Holder, #code (it.u & 0x8000_0000_0000_0001) > 1);
}
