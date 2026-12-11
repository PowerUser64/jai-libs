// Callbacks run in the caller's context, through set_clientdata. Every one of these failed when a callback got a fresh
// context each time.
#import "Thread";

#add_context request_id: int;

// What a function reads out of its context.
request_of :: () -> int { return context.request_id; }

functions_see_the_callers_context_on_every_path :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_function(db, "request", request_of);
    context.request_id = 7;

    expect_equal(query_value(db, int, "select request()"), 7);    // step

    exec(db, "create table seen(id)");
    expect_equal(exec(db, "insert into seen values (request())").kind, Sqlite_Error_Kind.NONE);    // exec, no arguments
    expect_equal(query_value(db, int, "select id from seen"), 7);

    expect_equal(exec(db, "update seen set id = request() + ?", 1).kind, Sqlite_Error_Kind.NONE);    // exec, arguments
    expect_equal(query_value(db, int, "select id from seen"), 8);

    q := prepare(db, "select request()");
    defer close(*q);
    for row: rows(*q) expect_equal(column(row, 0, int), 7);    // rows

    has_row, err := step(q);    // step, called directly
    expect(has_row);
    expect_equal(err.kind, Sqlite_Error_Kind.NONE);
    expect_equal(column(q, 0, int), 7);
    reset(q);

    {
        push_context,defer_pop;
        context.request_id = 9;
        expect_equal(query_value(db, int, "select request()"), 9);    // The current caller's, not the one that registered it.
    }
    expect_equal(query_value(db, int, "select request()"), 7);
} @test

collations_see_the_callers_context :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_collation(db, "noticing", (a: string, b: string) -> int {
        seen := cast(*int) context.logger_data;
        seen.* = context.request_id;
        return compare(a, b);
    });
    exec(db, "create table w(s); insert into w values ('b'), ('a')");
    seen: int;
    context.logger_data = *seen;
    context.request_id = 11;
    expect_equal(query_value(db, string, "select s from w order by s collate noticing",, temp), "a");
    expect_equal(seen, 11);

    // A collation over an index runs inside `exec`.
    seen = 0;
    context.request_id = 12;
    expect_equal(exec(db, "create index w_s on w(s collate noticing)").kind, Sqlite_Error_Kind.NONE);
    expect_equal(seen, 12);
} @test

functions_see_the_callers_logger_and_allocator :: (t: *Test) {
    db := memory_db(); defer close(*db);
    Heard :: struct { message: string; }
    listener :: (message: string, data: *void, info: Log_Info) {
        (cast(*Heard) data).message = copy_string(message,, temp);
    }
    create_function(db, "note", (s: string) -> int {
        log("heard %", s);
        return 1;
    });
    heard: Heard;
    context.logger = listener;
    context.logger_data = *heard;
    expect_equal(query_value(db, int, "select note('this')"), 1);
    expect_equal(heard.message, "heard this");

    counter: Counting;
    counter.inner = context.allocator;
    create_function(db, "allocates", () -> int {
        free(alloc(8));
        return 1;
    });
    {
        push_allocator(Allocator.{counting_proc, *counter});
        expect_equal(query_value(db, int, "select allocates()"), 1);
    }
    expect(counter.allocations > 0);
} @test

a_function_can_query_its_own_connection_and_its_caller_stays :: (t: *Test) {
    db := memory_db(); defer close(*db);
    db_copy := db;
    create_function(db, "nested_then_request", (call: *Sqlite_Function_Call, x: int) -> int {
        inner := (cast(*Sqlite_Db) call.user_data).*;
        one, err := query_value(inner, int, "select plain_request()");
        assert(err.kind == .NONE, err.message);
        return one * 100 + context.request_id;
    }, user_data = *db_copy);
    create_function(db, "plain_request", request_of);
    exec(db, "create table n(x); insert into n values (1), (2), (3)");
    context.request_id = 5;
    q := prepare(db, "select nested_then_request(x), plain_request() from n");
    defer close(*q);
    count := 0;
    for row: rows(*q) {
        // Each of these runs after the nested query in the same statement, and in the rows after it.
        expect_equal(column(row, 0, int), 505);
        expect_equal(column(row, 1, int), 5);
        count += 1;
    }
    expect_equal(q.error.kind, Sqlite_Error_Kind.NONE);
    expect_equal(count, 3);
} @test

what_a_function_puts_in_temp_ends_with_the_call :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_function(db, "padded", (n: int) -> string {
        b: String_Builder;
        b.allocator = temp;
        for 1..n append(*b, "0123456789");
        return builder_to_string(*b,, temp);
    });
    before := get_temporary_storage_mark();
    expect_equal(query_value(db, int, "with recursive n(x) as (select 1 union all select x + 1 from n where x < 2000) select sum(length(padded(1000))) from n"), 20000000);
    after := get_temporary_storage_mark();
    // All the calls made 20 MB between them, and the caller's temporary storage isn't any further on.
    expect(after.total_bytes_occupied - before.total_bytes_occupied < 65536);
} @test

what_the_caller_put_in_temp_survives_a_function :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_function(db, "scribble", () -> int {
        for 1..64 talloc(4096);
        return 1;
    });
    mine := tprint("mine %", 42);
    expect_equal(query_value(db, int, "select scribble()"), 1);
    expect_equal(mine, "mine 42");
} @test

stepping_through_the_raw_api_gets_a_fresh_context :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_function(db, "request", request_of);
    context.request_id = 7;
    q := prepare(db, "select request()");
    defer close(*q);
    expect_equal(C.step(q.handle), C.ROW);
    expect_equal(column(q, 0, int), 0);    // A fresh context, and a call that doesn't crash.
} @test

Shared_Stepper :: struct {
    db: Sqlite_Db;
    id: int;
    wrong: int;
    failed: int;
}

shared_stepper :: (thread: *Thread) -> s64 {
    work := cast(*Shared_Stepper) thread.data;
    context.request_id = work.id;
    for 1..2000 {
        n, err := query_value(work.db, int, "select request()");
        if err.kind work.failed += 1;
        else if n != work.id work.wrong += 1;
        reset_temporary_storage();
    }
    return 0;
}

two_threads_sharing_a_connection_keep_their_own_context :: (t: *Test) {
    db := memory_db(); defer close(*db);
    create_function(db, "request", request_of);
    threads: [4] Thread;
    work: [4] Shared_Stepper;
    for * threads {
        work[it_index] = .{db = db, id = it_index + 1};
        thread_init(it, shared_stepper);
        it.data = *work[it_index];
        thread_start(it);
    }
    for * threads {
        while !thread_is_done(it) sleep_milliseconds(1);
        thread_deinit(it);
    }
    for work {
        expect_equal(it.failed, 0);
        expect_equal(it.wrong, 0);
    }
} @test

connections_keep_their_callers_apart :: (t: *Test) {
    a := memory_db(); defer close(*a);
    b := memory_db(); defer close(*b);
    create_function(a, "request", request_of);
    create_function(b, "request", request_of);
    context.request_id = 3;
    expect_equal(query_value(a, int, "select request()"), 3);
    {
        push_context,defer_pop;
        context.request_id = 4;
        expect_equal(query_value(b, int, "select request()"), 4);
    }
    expect_equal(query_value(a, int, "select request()"), 3);
} @test

// ---- SQLite's log -----------------------------------------------------------------------------------------------------

Log_Heard :: struct { count: int; last: string; flags: Log_Flags; }

log_listener :: (message: string, data: *void, info: Log_Info) {
    heard := cast(*Log_Heard) data;
    heard.count += 1;
    heard.last = copy_string(message,, allocator = default_allocator_for_log);
    heard.flags = info.common_flags;
}
default_allocator_for_log: Allocator;

sqlite_logs_reach_the_captured_logger :: (t: *Test) {
    heard: Log_Heard;
    default_allocator_for_log = context.allocator;
    context.logger = log_listener;
    context.logger_data = *heard;
    expect_equal(use_sqlite_context_logger().kind, Sqlite_Error_Kind.NONE);
    db := memory_db(); defer close(*db);
    exec(db, "nonsense");
    expect_equal(heard.count, 1);
    expect(contains(heard.last, "syntax error"));
    expect_equal(heard.flags, Log_Flags.ERROR);
    free(heard.last);
} @test

use_sqlite_context_logger_works_with_connections_open :: (t: *Test) {
    db := memory_db(); defer close(*db);
    heard: Log_Heard;
    default_allocator_for_log = context.allocator;
    context.logger = log_listener;
    context.logger_data = *heard;
    expect_equal(use_sqlite_context_logger().kind, Sqlite_Error_Kind.NONE);
    exec(db, "nonsense");
    expect_equal(heard.count, 1);
    free(heard.last);
} @test
