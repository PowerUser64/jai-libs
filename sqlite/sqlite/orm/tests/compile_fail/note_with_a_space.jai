// test: compile_fail("note")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key s: string = "a b"; @default(a b) }
main :: () {
    db: Sqlite_Db; create_table(db, Bad);
}
