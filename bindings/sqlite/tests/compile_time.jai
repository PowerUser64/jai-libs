// SQLite inside `#run`, where a shared build sits next to the archive. There's one on linux-x64 only.
#scope_file
#import "File_Utilities";

HAS_SHARED :: #run file_exists(tprint("%../lib/linux-x64/libsqlite3.so", #filepath));
#scope_export

#if OS == .LINUX && CPU == .X64 && HAS_SHARED {
    AT_COMPILE_TIME :: #run compile_time_query();

    compile_time_query :: () -> string {
        db, err := open_sqlite(":memory:");
        defer close(*db);
        assert(err.kind == .NONE);
        exec(db, "create table t(a text); insert into t values ('at compile time')");
        text, query_err := query_value(db, string, "select a from t");
        assert(query_err.kind == .NONE);
        return text;
    }

    queries_run_at_compile_time :: (t: *Test) {
        expect_equal(AT_COMPILE_TIME, "at compile time");
    } @test
}
