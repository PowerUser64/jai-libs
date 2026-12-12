// test: compile_fail("Bad.x: @default takes the initializer, and SQL has no literal for infinity or NaN")
#import "Math";
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key x: float64 = FLOAT64_INFINITY; @default
 }
main :: () {
    db: Sqlite_Db; create_table(db, Bad);
}
