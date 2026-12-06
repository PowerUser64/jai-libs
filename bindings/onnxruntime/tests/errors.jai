// What fails, and with which error kind.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "onnxruntime";

wrong_input_name_is_an_invalid_argument :: (t: *Test) {
    session, error := open_session(add_model());
    defer close(*session);
    require(error.kind == .NONE, error_text(error));
    a := float32.[1, 2, 3, 4, 5, 6];
    ta:, error = make_tensor(a, .[2, 3]);
    defer close(*ta);

    outputs:, error = run(session, .[.{ "A", ta }, .{ "Z", ta }]);
    defer close(*outputs);
    expect_equal(error.kind, Ort_Error_Kind.INVALID_ARGUMENT);
    expect_equal(error.code, 2);
    expect(contains(error.message, "Z"), error.message);
    expect_equal(outputs.count, 0);

    // A missing input is found only when the node needing it runs, so ONNX Runtime reports it as a plain failure.
    _, missing := run(session, .[.{ "A", ta }]);
    expect_equal(missing.kind, Ort_Error_Kind.FAIL);
    expect(contains(missing.message, "Missing Input: B"), missing.message);

    // An output the model doesn't have.
    tb:, error = make_tensor(a, .[2, 3]);
    defer close(*tb);
    _, unknown_output := run(session, .[.{ "A", ta }, .{ "B", tb }], .["nope"]);
    expect_equal(unknown_output.kind, Ort_Error_Kind.INVALID_ARGUMENT);
    expect(contains(unknown_output.message, "nope"), unknown_output.message);
} @test

wrong_shape_is_an_invalid_argument :: (t: *Test) {
    session, error := open_session(add_model());
    defer close(*session);
    require(error.kind == .NONE, error_text(error));
    a := float32.[1, 2, 3, 4];
    ta:, error = make_tensor(a, .[2, 2]);
    defer close(*ta);
    _, wrong := run(session, .[.{ "A", ta }, .{ "B", ta }]);
    expect_equal(wrong.kind, Ort_Error_Kind.INVALID_ARGUMENT);
    expect(contains(wrong.message, "dimensions"), wrong.message);

    // Rank differs too.
    flat:, error = make_tensor(a, .[4]);
    defer close(*flat);
    _, rank := run(session, .[.{ "A", flat }, .{ "B", flat }]);
    expect_equal(rank.kind, Ort_Error_Kind.INVALID_ARGUMENT);

    // A shape that doesn't match the data never reaches ONNX Runtime.
    _, mismatch := make_tensor(a, .[3, 2]);
    expect_equal(mismatch.kind, Ort_Error_Kind.INVALID_ARGUMENT);
    expect(contains(mismatch.message, "6 elements"), mismatch.message);
    _, negative := make_tensor(a, .[-2, -2]);
    expect_equal(negative.kind, Ort_Error_Kind.INVALID_ARGUMENT);
} @test

wrong_element_type_is_an_invalid_argument :: (t: *Test) {
    session, error := open_session(add_model());
    defer close(*session);
    require(error.kind == .NONE, error_text(error));
    ints := s32.[1, 2, 3, 4, 5, 6];
    ti:, error = make_tensor(ints, .[2, 3]);
    defer close(*ti);
    _, wrong := run(session, .[.{ "A", ti }, .{ "B", ti }]);
    expect_equal(wrong.kind, Ort_Error_Kind.INVALID_ARGUMENT);
    expect(contains(wrong.message, "type"), wrong.message);

    // Reading as the wrong type is caught here.
    _, read := tensor_data(ti, float32);
    expect_equal(read.kind, Ort_Error_Kind.INVALID_ARGUMENT);
    _, text := tensor_strings(ti);
    expect_equal(text.kind, Ort_Error_Kind.INVALID_ARGUMENT);
} @test

corrupt_model_is_an_invalid_protobuf :: (t: *Test) {
    model := add_model();

    // Cut short.
    half: [] u8;
    half.data = model.data;
    half.count = model.count / 2;
    s1, e1 := open_session(half);
    defer close(*s1);
    expect_equal(e1.kind, Ort_Error_Kind.INVALID_PROTOBUF);
    expect_equal(s1.handle, null);

    // Not protobuf at all.
    junk: [64] u8;
    for *junk it.* = cast(u8) (0xff - it_index);
    s2, e2 := open_session(junk);
    defer close(*s2);
    expect_equal(e2.kind, Ort_Error_Kind.INVALID_PROTOBUF);

    // Empty.
    s3, e3 := open_session(.[]);
    defer close(*s3);
    expect(e3.kind != .NONE, "an empty model opened");
} @test

invalid_graphs_are_refused :: (t: *Test) {
    // An operator that doesn't exist.
    s1, e1 := open_session(unary_model("NoSuchOperator", .FLOAT, .FLOAT, .[2]));
    defer close(*s1);
    expect(e1.kind == .INVALID_GRAPH || e1.kind == .NOT_IMPLEMENTED || e1.kind == .FAIL, error_text(e1));
    expect_equal(e1.kind, Ort_Error_Kind.INVALID_GRAPH);

    // An output nothing produces.
    s2, e2 := open_session(onnx_model(
        .[.{ op = "Relu", inputs = .["x"], outputs = .["y"] }],
        .[.{ "x", .FLOAT, dims(2) }],
        .[.{ "elsewhere", .FLOAT, dims(2) }]));
    defer close(*s2);
    expect_equal(e2.kind, Ort_Error_Kind.FAIL);
    expect(contains(e2.message, "elsewhere"), e2.message);
    expect_equal(s2.handle, null);
} @test

missing_file_is_no_such_file :: (t: *Test) {
    session, error := open_session(tprint("%no such folder/model.onnx", #filepath));
    defer close(*session);
    expect_equal(error.kind, Ort_Error_Kind.NO_SUCH_FILE);
    expect_equal(error.code, 3);
    expect(contains(error_text(error), "NO_SUCH_FILE: "), error_text(error));
} @test

opens_a_model_file :: (t: *Test) {
    // The same model from a file as from memory, with a non-ASCII name, which takes UTF-16 on Windows.
    path := tprint("%/add \xc3\xa9.onnx", temp_dir(t));
    model := add_model();
    require(write_entire_file(path, model.data, model.count));
    session, error := open_session(path);
    defer close(*session);
    require(error.kind == .NONE, error_text(error));
    expect_equal(session.inputs.count, 2);
    expect_equal(session.outputs[0].name, "C");
} @test

missing_providers_are_not_implemented :: (t: *Test) {
    available, error := available_providers();
    defer array_free(available);
    require(error.kind == .NONE, error_text(error));
    for kind: Ort_Provider_Kind.[.CUDA, .DIRECTML, .COREML, .QNN, .VITIS_AI] {
        if array_find(available, kind) continue;
        session:, error = open_session(add_model(), .{ providers = .[.{ kind = kind }] });
        defer close(*session);
        expect_equal(error.kind, Ort_Error_Kind.NOT_IMPLEMENTED);
        expect(contains(error.message, tprint("%", kind)), error.message);
        expect_equal(session.handle, null);
    }
    // A number outside the enum.
    bad: Ort_Provider;
    bad.kind = cast(Ort_Provider_Kind) 200;
    _, invalid := open_session(add_model(), .{ providers = .[bad] });
    expect_equal(invalid.kind, Ort_Error_Kind.INVALID_ARGUMENT);
    // Negative thread counts.
    _, threads := open_session(add_model(), .{ intra_op_threads = -1 });
    expect_equal(threads.kind, Ort_Error_Kind.INVALID_ARGUMENT);
} @test

bad_options_are_refused :: (t: *Test) {
    // ONNX Runtime accepts unknown configuration keys and values, but not an unknown optimization level.
    session, error := open_session(add_model(), .{ graph_optimization = cast(Ort_Graph_Optimization) 7 });
    defer close(*session);
    expect_equal(error.kind, Ort_Error_Kind.INVALID_ARGUMENT);
    expect_equal(session.handle, null);
} @test
