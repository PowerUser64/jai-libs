// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") compile_fail("the migrations give [by_feed (feed) WHERE ...], and the model wants [by_feed (feed)]")
#load "../fail_support/models.jai";
P :: struct @table(posts) @not_strict { id: s64; @primary_key title: string; feed: s64; @index(by_feed) }
LIST :: Orm_Migration.[.{1, "0001.sql", "create table posts(id integer primary key, title text not null, feed integer not null); create index by_feed on posts(feed) where feed > 1"}];
#run check_migrations(Type.[P], LIST);
main :: () {}
