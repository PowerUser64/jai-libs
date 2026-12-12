// test: compile_fail("some: `TOP` is 9223372036854775808, which is 2^63 or more")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := count(db, Holder, #code is_same(it.maybe_f, some(TOP)));
}
