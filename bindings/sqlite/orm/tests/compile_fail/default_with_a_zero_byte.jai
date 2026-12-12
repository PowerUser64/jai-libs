// test: compile_fail("Bad.x: @default takes the initializer, and SQL has no literal for text with a zero byte")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key x: string = "a\0b"; @default
 }
main :: () {
    db: Sqlite_Db; create_table(db, Bad);
}
