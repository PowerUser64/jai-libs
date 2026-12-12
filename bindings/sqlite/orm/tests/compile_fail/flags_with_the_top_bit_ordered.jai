// test: compile_fail("which SQLite has as a negative number, so its order would be wrong")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := count(db, Holder, #code (it.bits & .TOP) > 0);
}
