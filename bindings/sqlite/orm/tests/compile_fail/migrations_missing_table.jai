// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") compile_fail("migrations_missing_table.jai:5:6: error[metaprogram-report]: the models have a table users that the migrations never create")
#load "../fail_support/models.jai";
SCHEMA :: Type.[Org, User];
LIST :: Orm_Migration.[.{1, "1.sql", "create table orgs(id integer primary key, name text not null) strict"}];
#run check_migrations(SCHEMA, LIST);
main :: () {
}
