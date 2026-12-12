// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") compile_fail("the migrations give [UNIQUE(title)], and the model wants [UNIQUE(feed)]")
#load "../fail_support/models.jai";
P :: struct @table(posts) @not_strict { id: s64; @primary_key title: string; feed: s64; @unique }
LIST :: Orm_Migration.[.{1, "0001.sql", "create table posts(id integer primary key, title text not null, feed integer not null, unique(title))"}];
#run check_migrations(Type.[P], LIST);
main :: () {}
