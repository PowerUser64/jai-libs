// Sessions running at the same time on two threads.
#import "Basic";
#import "Thread";
#import "Extensions/Testing";
#import "onnxruntime";

Worker :: struct {
    session: Ort_Session;
    seed: int;
    rounds: int;
    batch: int;
    mismatches: int;
    failures: int;
    first_error: [256] u8;
    first_error_count: int;
}

work :: (thread: *Thread) -> s64 {
    w := cast(*Worker) thread.data;
    for round: 0..w.rounds - 1 {
        x := NewArray(w.batch * 3, float32,, temp);
        for *x it.* = cast(float32) ((it_index * 7 + round * 3 + w.seed * 11) % 17) * 0.125 - 1;
        tx, error := make_tensor(x, .[w.batch, 3]);
        defer close(*tx);
        outputs:, error = run(w.session, .[.{ "X", tx }]);
        defer close(*outputs);
        if error.kind {
            if !w.failures {
                n := min(error.message.count, w.first_error.count);
                memcpy(w.first_error.data, error.message.data, n);
                w.first_error_count = n;
            }
            w.failures += 1;
            continue;
        }
        y, read_error := tensor_data(outputs[0], float32);
        want := linear_expected(x);
        if read_error.kind || y.count != want.count {
            w.mismatches += 1;
            continue;
        }
        for y { if abs(it - want[it_index]) <= 1.0e-5 continue; w.mismatches += 1; }  // so that a NaN counts
        reset_temporary_storage();
    }
    return 0;
}

run_two_workers :: (t: *Test, a: *Worker, b: *Worker) {
    threads: [2] Thread;
    workers := (*Worker).[a, b];
    for *threads {
        require(thread_init(it, work));
        it.data = workers[it_index];
    }
    for *threads thread_start(it);
    for *threads {
        expect(thread_is_done(it, -1));
        thread_deinit(it);
    }
    for workers {
        expect_equal(it.failures, 0, to_string(it.first_error.data, it.first_error_count));
        expect_equal(it.mismatches, 0);
    }
}

one_session_runs_on_two_threads :: (t: *Test) {
    session, error := open_session(linear_model(), .{ intra_op_threads = 2 });
    defer close(*session);
    require(error.kind == .NONE, error_text(error));
    a := Worker.{ session = session, seed = 1, rounds = 200, batch = 5 };
    b := Worker.{ session = session, seed = 2, rounds = 200, batch = 9 };
    run_two_workers(t, *a, *b);
} @test

two_sessions_run_on_two_threads :: (t: *Test) {
    s1, e1 := open_session(linear_model());
    defer close(*s1);
    require(e1.kind == .NONE, error_text(e1));
    s2, e2 := open_session(linear_model(), .{ intra_op_threads = 1, graph_optimization = .DISABLE_ALL });
    defer close(*s2);
    require(e2.kind == .NONE, error_text(e2));
    a := Worker.{ session = s1, seed = 3, rounds = 200, batch = 2 };
    b := Worker.{ session = s2, seed = 4, rounds = 200, batch = 33 };
    run_two_workers(t, *a, *b);
} @test
