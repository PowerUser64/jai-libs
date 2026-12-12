// test: compile_fail("`LAST` is below zero, and this is compared with a u64")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    LAST :: -1; n, err := delete_where(db, Holder, #code it.u == LAST);
}
