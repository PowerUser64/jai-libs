// test: compile_fail("migration_bad_name.jai:3:14: error[metaprogram-report]: load_migrations: first.sql should be named like 0001_add_users.sql")
#load "../fail_support/models.jai";
LIST :: #run load_migrations("../migration_files/bad_name");
main :: () {
}
