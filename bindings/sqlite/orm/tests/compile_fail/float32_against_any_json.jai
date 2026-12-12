// test: compile_fail("so they can't be compared. Use a float64")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := count(db, Holder, #code it.f == it.data.f);
}
