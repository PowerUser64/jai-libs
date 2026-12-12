// test: compile_fail("`wide` is a float64, and what it takes the place of is a float32")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := count(db, Holder, #code coalesce(it.maybe_f, wide) == 0.1);
}
