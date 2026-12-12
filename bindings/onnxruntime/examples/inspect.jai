// Says what an ONNX model takes and gives, then runs it once on zeros, with every symbolic dimension set to 1, and
// prints the shapes it returns. Optionally on XNNPACK, where the build has it.
//   jaic examples/inspect.jai -import_dir .. -exe examples/inspect.bin && examples/inspect.bin model.onnx [xnnpack]
#import "Basic";
#import "onnxruntime";

main :: () {
    args := get_command_line_arguments();
    if args.count < 2 {
        print("usage: % model.onnx [xnnpack]\n", args[0]);
        exit(2);
    }
    options: Ort_Session_Options;
    if args.count > 2 && args[2] == "xnnpack" options.providers = .[xnnpack_provider()];

    session, error := open_session(args[1], options);
    defer close(*session);
    if error.kind {
        print("%\n", error_text(error));
        exit(1);
    }
    for session.inputs print("input  %: % % %\n", it.name, it.kind, it.element_type, it.shape);
    for session.outputs print("output %: % % %\n", it.name, it.kind, it.element_type, it.shape);

    // Zeros of each input's declared shape.
    inputs: [..] Ort_Input;
    tensors: [..] Ort_Tensor;
    defer {
        for *tensors close(it);
        array_free(tensors);
        array_free(inputs);
    }
    for info: session.inputs {
        if info.kind != .TENSOR {
            print("input % is a %, which this example doesn't make\n", info.name, info.kind);
            exit(1);
        }
        shape := NewArray(info.shape.count, int,, temp);
        count := 1;
        for info.shape {
            shape[it_index] = ifx it.size >= 0 then it.size else 1;
            count *= shape[it_index];
        }
        tensor: Ort_Tensor;
        if info.element_type == {
            case .FLOAT; tensor, error = make_tensor(NewArray(count, float32,, temp), shape, copy = true);
            case .FLOAT16;
                #if #exists(float16) tensor, error = make_tensor(NewArray(count, float16,, temp), shape, copy = true);
                else { print("input % is float16, which this compiler has no type for\n", info.name); exit(1); }
            case .DOUBLE; tensor, error = make_tensor(NewArray(count, float64,, temp), shape, copy = true);
            case .INT64; tensor, error = make_tensor(NewArray(count, s64,, temp), shape, copy = true);
            case .INT32; tensor, error = make_tensor(NewArray(count, s32,, temp), shape, copy = true);
            case .UINT8; tensor, error = make_tensor(NewArray(count, u8,, temp), shape, copy = true);
            case .INT8; tensor, error = make_tensor(NewArray(count, s8,, temp), shape, copy = true);
            case .BOOL; tensor, error = make_tensor(NewArray(count, bool,, temp), shape, copy = true);
            case .STRING; tensor, error = make_tensor(NewArray(count, string,, temp), shape);
            case;
                print("input % holds %, which this example doesn't make\n", info.name, info.element_type);
                exit(1);
        }
        if error.kind {
            print("%\n", error_text(error));
            exit(1);
        }
        array_add(*tensors, tensor);
        array_add(*inputs, .{ info.name, tensor });
    }

    outputs:, error = run(session, inputs);
    defer close(*outputs);
    if error.kind {
        print("%\n", error_text(error));
        exit(1);
    }
    for outputs print("ran: % is % %\n", session.outputs[it_index].name, it.element_type, it.shape);
}
