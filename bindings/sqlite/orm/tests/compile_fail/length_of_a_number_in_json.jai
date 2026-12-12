// test: compile_fail("length: needs text or bytes, and `it.jn` is an integer")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := count(db, Holder, #code length(it.jn) > 3);
}
