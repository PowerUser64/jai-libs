// test: compile_fail("upsert: the conflict target must be columns")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    row, err := upsert(db, Holder.{}, #code it.v.size);
}
