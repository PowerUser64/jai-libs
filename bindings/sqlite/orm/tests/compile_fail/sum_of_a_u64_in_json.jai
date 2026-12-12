// test: compile_fail("`it.v.big` is a u64 inside JSON")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    v, err := select_value(db, float64, Holder, #code sum(it.v.big));
}
