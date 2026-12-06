// test: compile_fail("load_many_ambiguous_key.jai:5:37: error[metaprogram-report]: Two has more than one Orm_Id(User): a and b")
#load "../fail_support/models.jai";
Two :: struct { id: s64; @primary_key a: Orm_Id(User); b: Orm_Id(User); }
main :: () {
    db: Sqlite_Db; u: [] User; l := load_many(db, u, Two);
}
