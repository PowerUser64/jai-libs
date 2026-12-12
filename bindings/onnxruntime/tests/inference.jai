// Running models built in tests/models.jai, checked against values computed here in Jai.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "testkit";
#import "onnxruntime";

adds_two_tensors :: (t: *Test) {
    session, error := open_session(add_model());
    defer close(*session);
    require(error.kind == .NONE, error_text(error));

    a := float32.[1, 2, 3, 4, 5, 6];
    b := float32.[0.5, -1, 10, 100, -6, 0.25];
    ta:, error = make_tensor(a, .[2, 3]);
    defer close(*ta);
    tb:, error = make_tensor(b, .[2, 3]);
    defer close(*tb);

    outputs:, error = run(session, .[.{ "A", ta }, .{ "B", tb }]);
    defer close(*outputs);
    require(error.kind == .NONE, error_text(error));
    require_equal(outputs.count, 1);
    expect_equal(outputs[0].element_type, Ort_Element_Type.FLOAT);
    expect_equal(outputs[0].shape, int.[2, 3]);
    c:, error = tensor_data(outputs[0], float32);
    require(error.kind == .NONE, error_text(error));
    require_equal(c.count, 6);
    for c expect_equal(it, a[it_index] + b[it_index]);
} @test

inspects_inputs_and_outputs :: (t: *Test) {
    session, error := open_session(linear_model());
    defer close(*session);
    require(error.kind == .NONE, error_text(error));

    require_equal(session.inputs.count, 1);
    require_equal(session.outputs.count, 1);
    x := session.inputs[0];
    expect_equal(x.name, "X");
    expect_equal(x.kind, Ort_Value_Kind.TENSOR);
    expect_equal(x.element_type, Ort_Element_Type.FLOAT);
    require_equal(x.shape.count, 2);
    expect_equal(x.shape[0].size, -1);
    expect_equal(x.shape[0].symbol, "batch");
    expect_equal(x.shape[1].size, 3);
    expect_equal(x.shape[1].symbol, "");
    y := session.outputs[0];
    expect_equal(y.name, "Y");
    require_equal(y.shape.count, 2);
    expect_equal(y.shape[0].symbol, "batch");
    expect_equal(y.shape[1].size, 2);

    expect(find_value_info(session.inputs, "X") == *session.inputs[0]);
    expect(find_value_info(session.inputs, "Y") == null);
} @test

runs_matmul_and_add_with_any_batch :: (t: *Test) {
    session, error := open_session(linear_model());
    defer close(*session);
    require(error.kind == .NONE, error_text(error));

    for batch: int.[1, 4, 7] {
        x := NewArray(batch * 3, float32,, temp);
        for *x it.* = cast(float32) (it_index % 5) - 1.5 + 0.25 * cast(float32) it_index;
        tx:, error = make_tensor(x, .[batch, 3]);
        defer close(*tx);
        outputs:, error = run(session, .[.{ "X", tx }], .["Y"]);
        defer close(*outputs);
        require(error.kind == .NONE, error_text(error));
        expect_equal(outputs[0].shape, int.[batch, 2]);
        y:, error = tensor_data(outputs[0], float32);
        want := linear_expected(x);
        require_equal(y.count, want.count);
        for y expect_near(it, want[it_index], 1.0e-5);
    }
} @test

computes_softmax :: (t: *Test) {
    session, error := open_session(unary_model("Softmax", .FLOAT, .FLOAT, .[2, 4], .[.{ name = "axis", i = -1 }], opset = 13));
    defer close(*session);
    require(error.kind == .NONE, error_text(error));

    x := float32.[1, 2, 3, 4, -1, 0, 1, 50];
    tx:, error = make_tensor(x, .[2, 4]);
    defer close(*tx);
    outputs:, error = run(session, .[.{ "x", tx }]);
    defer close(*outputs);
    require(error.kind == .NONE, error_text(error));
    y:, error = tensor_data(outputs[0], float32);
    require_equal(y.count, 8);
    for row: 0..1 {
        biggest := x[row * 4];
        for i: 1..3 biggest = max_or_nan(biggest, x[row * 4 + i]);
        sum: float64;
        for i: 0..3 sum += exp(cast(float64) (x[row * 4 + i] - biggest));
        total: float64;
        for i: 0..3 {
            want := exp(cast(float64) (x[row * 4 + i] - biggest)) / sum;
            expect_near(y[row * 4 + i], want, 1.0e-6);
            total += y[row * 4 + i];
        }
        expect_near(total, 1, 1.0e-5);
    }
} @test

runs_every_element_type :: (t: *Test) {
    // int64: Add, against Jai's own sum, with values past 32 bits.
    {
        session, error := open_session(binary_model("Add", .INT64, .INT64, .[3]));
        defer close(*session);
        require(error.kind == .NONE, error_text(error));
        a := s64.[1 << 40, -5, 123456789012];
        b := s64.[3, -(1 << 35), 1];
        ta:, error = make_tensor(a, .[3]);
        defer close(*ta);
        tb:, error = make_tensor(b, .[3]);
        defer close(*tb);
        out:, error = run(session, .[.{ "a", ta }, .{ "b", tb }]);
        defer close(*out);
        require(error.kind == .NONE, error_text(error));
        c:, error = tensor_data(out[0], s64);
        require_equal(c.count, 3);
        for c expect_equal(it, a[it_index] + b[it_index]);
    }
    // int32: Mul.
    {
        session, error := open_session(binary_model("Mul", .INT32, .INT32, .[4]));
        defer close(*session);
        require(error.kind == .NONE, error_text(error));
        a := s32.[3, -7, 1000, 0];
        b := s32.[5, 6, -1000, 99];
        ta:, error = make_tensor(a, .[4]);
        defer close(*ta);
        tb:, error = make_tensor(b, .[4]);
        defer close(*tb);
        out:, error = run(session, .[.{ "a", ta }, .{ "b", tb }]);
        defer close(*out);
        require(error.kind == .NONE, error_text(error));
        c:, error = tensor_data(out[0], s32);
        require_equal(c.count, 4);
        for c expect_equal(it, a[it_index] * b[it_index]);
    }
    // uint8: Max, elementwise.
    {
        session, error := open_session(binary_model("Max", .UINT8, .UINT8, .[4]));
        defer close(*session);
        require(error.kind == .NONE, error_text(error));
        a := u8.[0, 200, 7, 255];
        b := u8.[1, 100, 7, 0];
        ta:, error = make_tensor(a, .[4]);
        defer close(*ta);
        tb:, error = make_tensor(b, .[4]);
        defer close(*tb);
        out:, error = run(session, .[.{ "a", ta }, .{ "b", tb }]);
        defer close(*out);
        require(error.kind == .NONE, error_text(error));
        c:, error = tensor_data(out[0], u8);
        require_equal(c.count, 4);
        for c expect_equal(it, max(a[it_index], b[it_index]));
    }
    // bool: Xor.
    {
        session, error := open_session(binary_model("Xor", .BOOL, .BOOL, .[4]));
        defer close(*session);
        require(error.kind == .NONE, error_text(error));
        a := bool.[false, false, true, true];
        b := bool.[false, true, false, true];
        ta:, error = make_tensor(a, .[4]);
        defer close(*ta);
        tb:, error = make_tensor(b, .[4]);
        defer close(*tb);
        out:, error = run(session, .[.{ "a", ta }, .{ "b", tb }]);
        defer close(*out);
        require(error.kind == .NONE, error_text(error));
        c:, error = tensor_data(out[0], bool);
        require_equal(c.count, 4);
        for c expect_equal(it, a[it_index] != b[it_index]);
    }
    // float16: Add, with values whose sums are exact in half precision. Jacket has the type, and the official compiler doesn't.
    #if #exists(float16) {
        session, error := open_session(binary_model("Add", .FLOAT16, .FLOAT16, .[4]));
        defer close(*session);
        require(error.kind == .NONE, error_text(error));
        a := float16.[1.5, -2, 1024, 0.25];
        b := float16.[0.25, 0.5, 1, -0.125];
        ta:, error = make_tensor(a, .[4]);
        defer close(*ta);
        tb:, error = make_tensor(b, .[4]);
        defer close(*tb);
        out:, error = run(session, .[.{ "a", ta }, .{ "b", tb }]);
        defer close(*out);
        require(error.kind == .NONE, error_text(error));
        expect_equal(out[0].element_type, Ort_Element_Type.FLOAT16);
        c:, error = tensor_data(out[0], float16);
        require_equal(c.count, 4);
        // 1.75, -1.5, 1025 and 0.125 as IEEE half bits (from Python's struct 'e'). Compared as bits, since float16
        // arithmetic in Jai calls libgcc's half helpers on x86-64, which Ubuntu 22.04's static libgcc lacks, and the
        // test program would then need libgcc_s: see tests/linking.jai.
        want := u16.[0x3f00, 0xbe00, 0x6401, 0x3000];
        for c expect_equal(cast,force(u16) it, want[it_index]);
    }
    // float64: Sub.
    {
        session, error := open_session(binary_model("Sub", .DOUBLE, .DOUBLE, .[2]));
        defer close(*session);
        require(error.kind == .NONE, error_text(error));
        a := float64.[1.0e300, 0.1];
        b := float64.[1.0e299, 0.3];
        ta:, error = make_tensor(a, .[2]);
        defer close(*ta);
        tb:, error = make_tensor(b, .[2]);
        defer close(*tb);
        out:, error = run(session, .[.{ "a", ta }, .{ "b", tb }]);
        defer close(*out);
        require(error.kind == .NONE, error_text(error));
        c:, error = tensor_data(out[0], float64);
        require_equal(c.count, 2);
        for c expect_equal(it, a[it_index] - b[it_index]);
    }
    // string: Identity, through ONNX Runtime and back.
    {
        session, error := open_session(unary_model("Identity", .STRING, .STRING, .[2, 2]));
        defer close(*session);
        require(error.kind == .NONE, error_text(error));
        words := string.["zero", "", "two words", "\xc3\xa9t\xc3\xa9"];
        tx:, error = make_tensor(words, .[2, 2]);
        defer close(*tx);
        out:, error = run(session, .[.{ "x", tx }]);
        defer close(*out);
        require(error.kind == .NONE, error_text(error));
        expect_equal(out[0].element_type, Ort_Element_Type.STRING);
        expect_equal(out[0].shape, int.[2, 2]);
        text:, error = tensor_strings(out[0]);
        defer array_free(text);
        require(error.kind == .NONE, error_text(error));
        require_equal(text.count, 4);
        for text expect_equal(it, words[it_index]);
    }
} @test

#if #exists(float16) {
converts_between_types :: (t: *Test) {
    // Cast float32 to float16 rounds to nearest even. Expected bits from Python's struct 'e' (IEEE half).
    session, error := open_session(unary_model("Cast", .FLOAT, .FLOAT16, .[4], .[.{ name = "to", i = cast(int) Ort_Element_Type.FLOAT16 }]));
    defer close(*session);
    require(error.kind == .NONE, error_text(error));
    x := float32.[1.0 / 3.0, 65504, 100000, -0.0001];
    tx:, error = make_tensor(x, .[4]);
    defer close(*tx);
    out:, error = run(session, .[.{ "x", tx }]);
    defer close(*out);
    require(error.kind == .NONE, error_text(error));
    y:, error = tensor_data(out[0], float16);
    require_equal(y.count, 4);
    expect_equal(cast,force(u16) y[0], 0x3555);
    expect_equal(cast,force(u16) y[1], 0x7bff);
    expect_equal(cast,force(u16) y[2], 0x7c00); // infinity
    expect_equal(cast,force(u16) y[3], 0x868e);
} @test
}

copies_when_asked :: (t: *Test) {
    session, error := open_session(add_model());
    defer close(*session);
    require(error.kind == .NONE, error_text(error));

    a := float32.[1, 2, 3, 4, 5, 6];
    b := float32.[1, 1, 1, 1, 1, 1];
    borrowed:, error = make_tensor(a, .[2, 3]);
    defer close(*borrowed);
    copied:, error = make_tensor(b, .[2, 3], copy = true);
    defer close(*copied);
    view:, error = tensor_data(copied, float32);
    expect(view.data != b.data);
    // A borrowed tensor sees later changes to the slice; a copy doesn't.
    a[0] = 100;
    b[0] = 100;
    out:, error = run(session, .[.{ "A", borrowed }, .{ "B", copied }]);
    defer close(*out);
    require(error.kind == .NONE, error_text(error));
    c:, error = tensor_data(out[0], float32);
    require_equal(c.count, 6);
    expect_equal(c[0], 101.0);
    expect_equal(c[5], 7.0);
} @test

io_binding_runs_repeatedly :: (t: *Test) {
    session, error := open_session(add_model());
    defer close(*session);
    require(error.kind == .NONE, error_text(error));

    a := float32.[1, 2, 3, 4, 5, 6];
    b := float32.[10, 20, 30, 40, 50, 60];
    ta:, error = make_tensor(a, .[2, 3]);
    defer close(*ta);
    tb:, error = make_tensor(b, .[2, 3]);
    defer close(*tb);

    binding:, error = make_io_binding(session);
    defer close(*binding);
    require(error.kind == .NONE, error_text(error));
    expect_equal(bind_input(*binding, "A", ta).kind, Ort_Error_Kind.NONE);
    expect_equal(bind_input(*binding, "B", tb).kind, Ort_Error_Kind.NONE);
    expect_equal(bind_output(*binding, "C").kind, Ort_Error_Kind.NONE);

    for round: 0..2 {
        a[0] = cast(float32) round; // borrowed, so each run sees it
        error = run(*binding);
        require(error.kind == .NONE, error_text(error));
        out:, error = bound_outputs(*binding);
        defer close(*out);
        require(error.kind == .NONE, error_text(error));
        require_equal(out.count, 1);
        c:, error = tensor_data(out[0], float32);
        require_equal(c.count, 6);
        expect_equal(c[0], cast(float32) round + 10);
        expect_equal(c[5], 66.0);
    }

    // An output bound to a tensor of ours is written in place.
    result: [6] float32;
    tc:, error = make_tensor(result, .[2, 3]);
    defer close(*tc);
    expect_equal(bind_output(*binding, "C", tc).kind, Ort_Error_Kind.NONE);
    error = run(*binding);
    require(error.kind == .NONE, error_text(error));
    for result expect_equal(it, a[it_index] + b[it_index]);
} @test

options_give_the_same_answers :: (t: *Test) {
    x := float32.[0.5, 1, -2, 3, 0, 0.25];
    want := linear_expected(x);
    tx, error := make_tensor(x, .[2, 3]);
    defer close(*tx);

    variants := Ort_Session_Options.[
        .{},
        .{ intra_op_threads = 1, graph_optimization = .DISABLE_ALL },
        .{ intra_op_threads = 2, inter_op_threads = 2, execution_mode = .PARALLEL, graph_optimization = .BASIC },
        .{ graph_optimization = .EXTENDED, log_id = "variant" },
    ];
    for options: variants {
        session:, error = open_session(linear_model(), options);
        defer close(*session);
        require(error.kind == .NONE, error_text(error));
        out:, error = run(session, .[.{ "X", tx }]);
        defer close(*out);
        require(error.kind == .NONE, error_text(error));
        y:, error = tensor_data(out[0], float32);
        require_equal(y.count, want.count);
        for y expect_near(it, want[it_index], 1.0e-5);
    }

    // With the CPU arena off, and with a session configuration entry.
    providers := Ort_Provider.[cpu_provider(use_arena = false)];
    config := Ort_Option.[.{ "session.use_env_allocators", "0" }];
    session:, error = open_session(linear_model(), .{ providers = providers, config = config });
    defer close(*session);
    require(error.kind == .NONE, error_text(error));
    out:, error = run(session, .[.{ "X", tx }]);
    defer close(*out);
    require(error.kind == .NONE, error_text(error));
    y:, error = tensor_data(out[0], float32);
    for y expect_near(it, want[it_index], 1.0e-5);
} @test
