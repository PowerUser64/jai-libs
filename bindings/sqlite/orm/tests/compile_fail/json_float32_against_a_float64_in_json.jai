// test: compile_fail("`it.v.f` is a float32 inside JSON, where it's stored as its shortest decimal")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := count(db, Holder, #code it.v.d == it.v.f);
}
