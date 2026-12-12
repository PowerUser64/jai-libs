// test: compile_fail("`wide` is a float64, and it's compared with a float32 inside JSON")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := count(db, Holder, #code coalesce(it.v.f, wide) == x);
}
