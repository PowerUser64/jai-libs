// test: compile_fail("load_many_ambiguous_key.jai:5:30: error[metaprogram-report]: Two has more than one Id(User): a and b")
#load "../fail_support/models.jai";
Two :: struct { id: s64; @primary_key a: Id(User); b: Id(User); }
main :: () {
    db: Db; u: [] User; l := load_many(db, u, Two);
}
