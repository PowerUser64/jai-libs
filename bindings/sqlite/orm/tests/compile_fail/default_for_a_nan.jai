// test: compile_fail("Bad.ratio: initializer is NaN but @default says 1.5")
#load "../fail_support/models.jai";
#import "Math";
Bad :: struct { id: s64; @primary_key ratio: float64 = FLOAT64_NAN; @default(1.5) }
main :: () {
    db: Sqlite_Db; create_table(db, Bad);
}
