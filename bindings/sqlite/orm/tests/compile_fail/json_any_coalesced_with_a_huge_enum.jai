// test: compile_fail("is an enum with a value of 2^63 or more")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := count(db, Holder, #code coalesce(it.data.x, it.top) == .ONE);
}
