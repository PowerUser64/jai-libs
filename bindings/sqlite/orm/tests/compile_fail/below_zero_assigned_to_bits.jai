// test: compile_fail("`-5` is below zero, and `it.u` is a u64")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := update_all(db, Holder, #code it.u = -5);
}
