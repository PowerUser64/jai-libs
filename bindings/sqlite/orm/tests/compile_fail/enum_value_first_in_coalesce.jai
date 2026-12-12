// test: compile_fail("cannot be compared")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := count(db, Holder, #code coalesce(.LARGE, it.size) == it.v.n);
}
