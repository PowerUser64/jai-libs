// test: compile_fail("`~0` is 18446744073709551615")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := count(db, Holder, #code coalesce(it.d, 1.5) == ~0);
}
