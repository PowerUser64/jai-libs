// test: compile_fail("is 18446744073709551615, and `jn` is a s64, so it can't be one")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := update_all(db, Holder, #code it.jn = 0xffff_ffff_ffff_ffff);
}
