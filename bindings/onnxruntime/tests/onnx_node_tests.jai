// ONNX's own backend node tests, vendored from onnx/onnx v1.18.0 (Apache-2.0, see data/onnx_node/LICENSE): each folder
// has a model and test_data_set_0 with its inputs and the outputs ONNX expects, computed by ONNX's reference code.
#import "Basic";
#import "File";
#import "Math";
#import "String";
#import "Extensions/Testing";
#import "onnxruntime";

NODE_TESTS :: string.[
    "test_add_bcast",
    "test_matmul_2d",
    "test_gemm_default_matrix_bias",
    "test_softmax_axis_1",
    "test_cast_FLOAT_to_FLOAT16",
    "test_argmax_default_axis_example",
    "test_not_2d",
    "test_strnormalizer_export_monday_casesensintive_lower",
];

passes_onnx_node_tests :: (t: *Test) {
    compared, left_out := 0, 0;
    for name: NODE_TESTS {
        #if !#exists(float16) if contains(name, "FLOAT16") { left_out += 1; continue; } // the official compiler has no such type
        folder := node_test_folder(name);
        session, error := open_session(tprint("%/model.onnx", folder));
        defer close(*session);
        if !expect(error.kind == .NONE, tprint("%: %", name, error_text(error))) continue;

        protos: [..] Proto_Tensor;
        protos.allocator = temp;
        tensors: [..] Ort_Tensor;
        tensors.allocator = temp;
        defer for *tensors close(it);
        inputs: [..] Ort_Input;
        inputs.allocator = temp;
        for info: session.inputs {
            p, ok := read_tensor_file(tprint("%/test_data_set_0/input_%.pb", folder, it_index));
            if !expect(ok, tprint("%: can't read input %", name, it_index)) continue;
            array_add(*protos, p);
            expect_equal(p.type, info.element_type, name);
            tensor := make_tensor_from_proto(p);
            if !expect(tensor.value != null, tprint("%: input % has a type this test can't make", name, it_index)) continue;
            array_add(*tensors, tensor);
            array_add(*inputs, .{ info.name, tensor });
        }
        if !expect_equal(inputs.count, session.inputs.count, name) continue;

        outputs:, error = run(session, inputs);
        defer close(*outputs);
        if !expect(error.kind == .NONE, tprint("%: %", name, error_text(error))) continue;

        for out: outputs {
            want, ok := read_tensor_file(tprint("%/test_data_set_0/output_%.pb", folder, it_index));
            if !expect(ok, tprint("%: can't read output %", name, it_index)) continue;
            expect_equal(out.element_type, want.type, name);
            expect_equal(out.shape, want.dims, name);
            compare(name, out, want);
        }
        if expect_equal(outputs.count, session.outputs.count, name) compared += 1;
    }
    expect_equal(compared, NODE_TESTS.count - left_out);
} @test

make_tensor_from_proto :: (p: Proto_Tensor) -> Ort_Tensor {
    t: Ort_Tensor;
    if p.type == {
        case .FLOAT; t = make_tensor(raw_as(p, float32), p.dims, copy = true);
        case .FLOAT16;
            #if #exists(float16) t = make_tensor(raw_as(p, float16), p.dims, copy = true);
        case .INT64; t = make_tensor(raw_as(p, s64), p.dims, copy = true);
        case .INT32; t = make_tensor(raw_as(p, s32), p.dims, copy = true);
        case .BOOL; t = make_tensor(raw_as(p, bool), p.dims, copy = true);
        case .STRING; t = make_tensor(p.strings, p.dims);
    }
    return t;
}

// ONNX's backend tests compare floats with rtol 1e-3 and atol 1e-7; this is stricter for the small values here.
compare :: (name: string, got: Ort_Tensor, want: Proto_Tensor) {
    if want.type == {
        case .FLOAT;
            g, error := tensor_data(got, float32);
            w := raw_as(want, float32);
            if !expect_equal(g.count, w.count, name) return;
            for g { if !assert_that(abs(it - w[it_index]), at_most(1.0e-6 + 1.0e-5 * abs(w[it_index]))) print("%: element %: % vs %\n", name, it_index, it, w[it_index]); }
        case .FLOAT16;
            #if #exists(float16) {
                g, error := tensor_data(got, float16);
                w := raw_as(want, u16);
                if !expect_equal(g.count, w.count, name) return;
                for g expect_equal(cast,force(u16) it, w[it_index], name);
            } else expect(false, "this compiler has no float16");
        case .INT64;
            g, error := tensor_data(got, s64);
            w := raw_as(want, s64);
            if !expect_equal(g.count, w.count, name) return;
            for g expect_equal(it, w[it_index], name);
        case .BOOL;
            g, error := tensor_data(got, bool);
            w := raw_as(want, bool);
            if !expect_equal(g.count, w.count, name) return;
            for g expect_equal(it, w[it_index], name);
        case .STRING;
            g, error := tensor_strings(got);
            defer array_free(g);
            if !expect_equal(g.count, want.strings.count, name) return;
            for g expect_equal(it, want.strings[it_index], name);
        case;
            expect(false, tprint("%: no comparison for %", name, want.type));
    }
}
