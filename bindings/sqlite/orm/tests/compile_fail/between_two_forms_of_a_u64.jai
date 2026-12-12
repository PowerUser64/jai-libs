// test: compile_fail("would be compared with the bits of one of")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := count(db, Holder, #code between(i, it.small, it.u));
}
