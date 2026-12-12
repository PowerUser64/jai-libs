// test: compile_fail("offset: `TOP` is 9223372036854775808")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    rows := select(db, Holder, #code it.n > 1, #code it.n, false, 5, TOP);
}
