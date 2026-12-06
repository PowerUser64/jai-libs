// test: compile_fail("migration_repeated_number.jai:3:14: error[metaprogram-report]: load_migrations: 0001_a.sql and 0001_b.sql have the same number")
#load "../fail_support/models.jai";
LIST :: #run load_migrations("../migration_files/duplicate");
main :: () {
}
