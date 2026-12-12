// test: compile_fail("Bad.x: initializer is NaN but @default says 1.5")
#import "Math";
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key x: float64 = FLOAT64_NAN; @default(1.5)
}
main :: () { db: Sqlite_Db; create_table(db, Bad); }
