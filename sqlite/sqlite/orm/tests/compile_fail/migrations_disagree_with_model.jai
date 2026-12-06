// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") compile_fail("migrations_disagree_with_model.jai:5:6: error[metaprogram-report]: the migrations and the model disagree about table orgs")
#load "../fail_support/models.jai";
SCHEMA :: Type.[Org];
LIST :: Orm_Migration.[.{1, "1.sql", "create table orgs(id integer primary key, title text not null) strict"}];
#run check_migrations(SCHEMA, LIST);
main :: () {
}
