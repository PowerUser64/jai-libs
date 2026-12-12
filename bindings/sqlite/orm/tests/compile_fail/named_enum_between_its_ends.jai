// test: compile_fail("so SQLite would order it by the alphabet")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := count(db, Holder, #code between(Size.LARGE, it.size, Size.SMALL));
}
