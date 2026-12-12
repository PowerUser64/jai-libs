// test: compile_fail("Bad.x: @default takes the initializer, and what that is as JSON can't be worked out here")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key x: [] int; @json @default
 }
main :: () {
    db: Sqlite_Db; create_table(db, Bad);
}
