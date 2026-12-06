// Jai procedures as SQL functions.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "sqlite";

add_ints :: (a: int, b: int) -> int { return a + b; }

functions_take_and_return_each_type :: (t: *Test) {
    db := memory_db(); defer close(*db);
    expect_equal(create_function(db, "add_ints", add_ints, deterministic = true).kind, Sqlite_Error_Kind.NONE);
    expect_equal(query_value(db, int, "select add_ints(2, 40)"), 42);

    create_function(db, "half", (x: float64) -> float64 { return x / 2; });
    expect_equal(query_value(db, float64, "select half(5)"), 2.5);

    create_function(db, "greet", (name: string, times: s32) -> string {
        push_allocator(temp);
        b: String_Builder;
        for 1..times print_to_builder(*b, "hi % ", name);
        return builder_to_string(*b);
    });
    expect_equal(query_value(db, string, "select greet('ada', 2)",, temp), "hi ada hi ada ");

    create_function(db, "flip", (data: [] u8) -> [] u8 {
        push_allocator(temp);
        out := NewArray(data.count, u8);
        for data out[data.count - 1 - it_index] = it;
        return out;
    });
    expect_equal(query_value(db, string, "select hex(flip(x'010203'))",, temp), "030201");

    create_function(db, "negate", (b: bool) -> bool { return !b; });
    expect_equal(query_value(db, int, "select negate(0)"), 1);
    expect_equal(query_value(db, int, "select negate(5)"), 0);

    create_function(db, "small", (x: u8) -> s16 { return cast(s16) x - 300; });
    expect_equal(query_value(db, int, "select small(44)"), -256);

    create_function(db, "forty_two", () -> int { return 42; });
    expect_equal(query_value(db, int, "select forty_two()"), 42);

    create_function(db, "no_result", (x: int) { });
    expect_equal(query_value(db, string, "select typeof(no_result(1))",, temp), "null");

    create_function(db, "single", (x: float32) -> float32 { return x * 2; });
    expect_equal(query_value(db, float64, "select single(1.5)"), 3.0);
} @test

functions_have_temporary_storage :: (t: *Test) {
    db := memory_db(); defer close(*db);
    // Bigger than a callback's first page of temporary storage, so it must overflow and be released again.
    create_function(db, "pad", (n: int) -> string {
        push_allocator(temp);
        b: String_Builder;
        for 1..n append(*b, "0123456789");
        return builder_to_string(*b);
    });
    expect_equal(query_value(db, int, "select length(pad(5000))"), 50000);
    expect_equal(query_value(db, string, "select substr(pad(5000), 49991)",, temp), "0123456789");
    expect_equal(query_value(db, int, "with recursive n(x) as (select 1 union all select x + 1 from n where x < 1000) select sum(length(pad(1000))) from n"), 10000000);
} @test

functions_see_null_through_values :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_function(db, "kind", (v: Sqlite_Value) -> string {
        if v.type == {
            case .INTEGER; return tprint("int %", v.integer);
            case .FLOAT;   return tprint("real %", v.real);
            case .TEXT;    return tprint("text %", v.text);
            case .BLOB;    return tprint("blob %", v.blob.count);
        }
        return "null";
    });
    expect_equal(query_value(db, string, "select kind(1)",, temp), "int 1");
    expect_equal(query_value(db, string, "select kind(2.5)",, temp), "real 2.5");
    expect_equal(query_value(db, string, "select kind('x')",, temp), "text x");
    expect_equal(query_value(db, string, "select kind(x'0102')",, temp), "blob 2");
    expect_equal(query_value(db, string, "select kind(null)",, temp), "null");

    // Values go back out, including NULL. Plain parameters read NULL as zero.
    create_function(db, "same", (v: Sqlite_Value) -> Sqlite_Value { return v; });
    expect_equal(query_value(db, string, "select typeof(same(null))",, temp), "null");
    expect_equal(query_value(db, string, "select same('abc')",, temp), "abc");
    create_function(db, "plus_one", (x: int) -> int { return x + 1; });
    expect_equal(query_value(db, int, "select plus_one(null)"), 1);

    create_function(db, "always_null", () -> Sql_Null { return SQL_NULL; });
    expect_equal(query_value(db, string, "select typeof(always_null())",, temp), "null");
} @test

functions_report_errors :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_function(db, "careful_sqrt", (call: *Sqlite_Function_Call, x: float64) -> float64 {
        if x < 0 {
            set_error(call, "careful_sqrt: negative input");
            return 0;
        }
        return x;
    });
    expect_equal(query_value(db, float64, "select careful_sqrt(4)"), 4.0);
    _, err := query_value(db, float64, "select careful_sqrt(-1)");
    expect_equal(err.kind, Sqlite_Error_Kind.ERROR);
    expect_equal(err.message, "careful_sqrt: negative input");

    // The wrong number of arguments cannot get through; nor can an unknown name.
    _, arity := query_value(db, float64, "select careful_sqrt(1, 2)");
    expect_equal(arity.kind, Sqlite_Error_Kind.ERROR);
    expect_equal(arity.message, "wrong number of arguments to function careful_sqrt()");
    _, unknown := query_value(db, int, "select never_registered()");
    expect(contains(unknown.message, "no such function"));
} @test

functions_get_user_data :: (t: *Test) {
    db := memory_db(); defer close(*db);
    total: int;
    create_function(db, "accumulate", (call: *Sqlite_Function_Call, x: int) -> int {
        running := cast(*int) call.user_data;
        running.* += x;
        return running.*;
    }, user_data = *total);
    exec(db, "create table t(x); insert into t values (1), (2), (3)");
    q := prepare(db, "select accumulate(x) from t order by x");
    defer close(*q);
    results: [3] int;
    for row: rows(*q) results[it_index] = column(row, 0, int);
    expect_equal(results[0], 1);
    expect_equal(results[1], 3);
    expect_equal(results[2], 6);
    expect_equal(total, 6);
} @test

functions_can_interrupt_their_query :: (t: *Test) {
    db := memory_db(); defer close(*db);
    db_copy := db;
    create_function(db, "stop", (call: *Sqlite_Function_Call) -> int {
        interrupt((cast(*Sqlite_Db) call.user_data).*);
        return 1;
    }, user_data = *db_copy);
    _, err := query_value(db, int, "with recursive n(x) as (select stop() union all select x from n) select count(*) from n");
    expect_equal(err.kind, Sqlite_Error_Kind.INTERRUPT);
    expect_equal(err.message, "interrupted");
} @test

deterministic_functions_can_be_indexed :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_function(db, "det", (x: int) -> int { return x * 2; }, deterministic = true);
    create_function(db, "nondet", (x: int) -> int { return x * 2; });
    exec(db, "create table t(x)");
    expect_equal(exec(db, "create index ok on t(det(x))").kind, Sqlite_Error_Kind.NONE);
    err := exec(db, "create index bad on t(nondet(x))");
    expect_equal(err.kind, Sqlite_Error_Kind.ERROR);
    expect(contains(err.message, "non-deterministic"));
} @test

functions_can_be_replaced_and_are_freed :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_function(db, "f", () -> int { return 1; });
    create_function(db, "f", () -> int { return 2; });
    expect_equal(query_value(db, int, "select f()"), 2);
    // Overloads by argument count are separate functions.
    create_function(db, "f", (a: int) -> int { return a + 100; });
    expect_equal(query_value(db, int, "select f()"), 2);
    expect_equal(query_value(db, int, "select f(1)"), 101);
} @test

collations_order_rows :: (t: *Test) {
    db := memory_db(); defer close(*db);
    expect_equal(create_collation(db, "by_length", (a: string, b: string) -> int { return a.count - b.count; }).kind, Sqlite_Error_Kind.NONE);
    exec(db, "create table w(s); insert into w values ('ccc'), ('a'), ('bb')");
    q := prepare(db, "select s from w order by s collate by_length desc");
    defer close(*q);
    words: [3] string;
    for row: rows(*q) {
        push_allocator(temp);
        words[it_index] = copy_string(column(row, 0, string));
    }
    expect_equal(words[0], "ccc");
    expect_equal(words[1], "bb");
    expect_equal(words[2], "a");
} @test
