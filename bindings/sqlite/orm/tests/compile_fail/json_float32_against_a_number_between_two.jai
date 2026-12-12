// test: compile_fail("isn't a float32, so it can't be compared with one inside JSON")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := count(db, Holder, #code it.v.f < 0.10000000149);
}
