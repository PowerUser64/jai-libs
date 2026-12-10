// Zero values, closing twice, the library-wide calls, providers and logging.
#import "Basic";
#import "String";
#import "Atomics";
#import "Extensions/Testing";
#import "onnxruntime";

zero_values_fail_clearly_and_close_twice :: (t: *Test) {
    session: Ort_Session;
    _, run_error := run(session, .[]);
    expect_equal(run_error.kind, Ort_Error_Kind.INVALID_ARGUMENT);
    expect(contains(run_error.message, "closed or was never opened"), run_error.message);
    close(*session);
    close(*session);

    tensor: Ort_Tensor;
    _, data_error := tensor_data(tensor, float32);
    expect_equal(data_error.kind, Ort_Error_Kind.INVALID_ARGUMENT);
    _, strings_error := tensor_strings(tensor);
    expect_equal(strings_error.kind, Ort_Error_Kind.INVALID_ARGUMENT);
    expect_equal(element_count(tensor), 1); // a zero tensor has the empty shape of a scalar
    close(*tensor);
    close(*tensor);

    binding: Ort_Io_Binding;
    expect_equal(bind_input(*binding, "x", tensor).kind, Ort_Error_Kind.INVALID_ARGUMENT);
    expect_equal(bind_output(*binding, "y").kind, Ort_Error_Kind.INVALID_ARGUMENT);
    expect_equal(run(*binding).kind, Ort_Error_Kind.INVALID_ARGUMENT);
    _, bound_error := bound_outputs(*binding);
    expect_equal(bound_error.kind, Ort_Error_Kind.INVALID_ARGUMENT);
    close(*binding);
    close(*binding);
    _, binding_error := make_io_binding(session);
    expect_equal(binding_error.kind, Ort_Error_Kind.INVALID_ARGUMENT);

    list: [] Ort_Tensor;
    close(*list);
    close(*list);
} @test

closed_values_fail_clearly :: (t: *Test) {
    session, error := open_session(add_model());
    require(error.kind == .NONE, error_text(error));
    a := float32.[1, 2, 3, 4, 5, 6];
    ta:, error = make_tensor(a, .[2, 3]);
    require(error.kind == .NONE, error_text(error));
    outputs:, error = run(session, .[.{ "A", ta }, .{ "B", ta }]);
    require(error.kind == .NONE, error_text(error));

    close(*ta);
    expect_equal(ta.value, null);
    expect_equal(ta.shape.count, 0);
    _, after := run(session, .[.{ "A", ta }, .{ "B", ta }]);
    expect_equal(after.kind, Ort_Error_Kind.INVALID_ARGUMENT);
    expect(contains(after.message, "\"A\""), after.message);

    // Outputs outlive the session.
    close(*session);
    expect_equal(session.handle, null);
    expect_equal(session.inputs.count, 0);
    c:, error = tensor_data(outputs[0], float32);
    require(error.kind == .NONE, error_text(error));
    expect_equal(c[5], 12.0);

    close(*outputs);
    expect_equal(outputs.count, 0);
    close(*outputs);
} @test

failed_opens_leave_zero_values :: (t: *Test) {
    session, error := open_session("nowhere.onnx");
    expect(error.kind != .NONE);
    expect_equal(session.handle, null);
    expect_equal(session.inputs.count, 0);
    close(*session);
    close(*session);

    tensor:, error = make_tensor(float32.[1, 2], .[3]);
    expect_equal(error.kind, Ort_Error_Kind.INVALID_ARGUMENT);
    expect_equal(tensor.value, null);
    close(*tensor);
} @test

scalars_and_empty_tensors :: (t: *Test) {
    one := float32.[2.5];
    scalar, error := make_tensor(one, .[]);
    defer close(*scalar);
    require(error.kind == .NONE, error_text(error));
    expect_equal(scalar.shape.count, 0);
    expect_equal(element_count(scalar), 1);
    v:, error = tensor_data(scalar, float32);
    require_equal(v.count, 1);
    expect_equal(v[0], 2.5);

    nothing: [] float32;
    empty:, error = make_tensor(nothing, .[0, 4]);
    defer close(*empty);
    require(error.kind == .NONE, error_text(error));
    expect_equal(element_count(empty), 0);
    e:, error = tensor_data(empty, float32);
    expect_equal(e.count, 0);
} @test

reports_version_and_providers :: (t: *Test) {
    expect_equal(onnxruntime_version(), "1.28.2");
    providers, error := available_providers();
    defer array_free(providers);
    require(error.kind == .NONE, error_text(error));
    expect(array_find(providers, .CPU));
    for providers expect(provider_name(it).count > 0);
    expect_equal(provider_name(.XNNPACK), "XnnpackExecutionProvider");
    api:, error = onnxruntime_api();
    expect(api != null);
} @test

xnnpack_matches_the_cpu :: (t: *Test) {
    providers, error := available_providers();
    defer array_free(providers);
    require(error.kind == .NONE, error_text(error));
    if !array_find(providers, .XNNPACK) {
        // What a build without it does when asked: a clear error, never a silent fallback to the CPU.
        session:, error = open_session(linear_model(), .{ providers = .[xnnpack_provider(threads = 2)] });
        defer close(*session);
        expect_equal(error.kind, Ort_Error_Kind.NOT_IMPLEMENTED);
        expect(contains(error.message, "XNNPACK"), error.message);
        expect_equal(session.handle, null);
        skip(t, "XNNPACK isn't in this build of ONNX Runtime");
    }

    // Softmax and MatMul are among the operators XNNPACK takes.
    x := NewArray(4 * 3, float32,, temp);
    for *x it.* = cast(float32) it_index * 0.37 - 2;
    tx:, error = make_tensor(x, .[4, 3]);
    defer close(*tx);
    cpu:, error = open_session(linear_model());
    defer close(*cpu);
    require(error.kind == .NONE, error_text(error));
    fast:, error = open_session(linear_model(), .{ intra_op_threads = 1, providers = .[xnnpack_provider()] });
    defer close(*fast);
    require(error.kind == .NONE, error_text(error));
    a:, error = run(cpu, .[.{ "X", tx }]);
    defer close(*a);
    b:, error = run(fast, .[.{ "X", tx }]);
    defer close(*b);
    require(error.kind == .NONE, error_text(error));
    ya:, error = tensor_data(a[0], float32);
    yb:, error = tensor_data(b[0], float32);
    require_equal(ya.count, yb.count);
    for ya expect_near(it, yb[it_index], 1.0e-5);
} @test

// The logger the next test installs. Process-wide, so it keeps only global state.
log_lines: s64;

log_mentions_onnxruntime: s64;

counting_logger :: (message: string, data: *void, info: Log_Info) {
    atomic_add(*log_lines, 1);
    if begins_with(message, "onnxruntime: ") atomic_store(*log_mentions_onnxruntime, 1);
}

routes_the_log_to_the_context_logger :: (t: *Test) {
    context.logger = counting_logger;
    context.logger_data = null;
    use_onnxruntime_context_logger();
    require(set_onnxruntime_log_level(.VERBOSE).kind == .NONE);
    defer set_onnxruntime_log_level(.WARNING);
    before := atomic_load(*log_lines);
    session, error := open_session(add_model());
    defer close(*session);
    require(error.kind == .NONE, error_text(error));
    expect(atomic_load(*log_lines) > before, "opening a session logged nothing at VERBOSE");
    expect_equal(atomic_load(*log_mentions_onnxruntime), 1);
} @test

prints_readably :: (t: *Test) {
    info := Ort_Dimension.{ -1, "batch" };
    expect_equal(tprint("%", info), "{-1, \"batch\"}");
    expect_equal(tprint("%", Ort_Error_Kind.INVALID_PROTOBUF), "INVALID_PROTOBUF");
    expect_equal(tprint("%", cpu_provider().kind), "CPU");
} @test
