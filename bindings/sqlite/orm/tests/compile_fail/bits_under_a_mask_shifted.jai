// test: compile_fail("It can be compared with == and !=, alone or with a mask")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := count(db, Holder, #code ((it.u & 7) << 62) == 5);
}
