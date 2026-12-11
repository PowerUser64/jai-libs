// Shared by the test files: ONNX models written byte by byte, and a reader for the TensorProto files that ONNX's own
// node tests ship. Nothing here uses ONNX Runtime, so the models and expected values are independent of it.
//
// Field numbers are from onnx/onnx.proto (ModelProto, GraphProto, NodeProto, ...). Everything allocates from temporary
// storage, which the test runner resets before each test.

#import "Basic";
#import "File";
#import "Math";
#import "String";
#import "onnxruntime";

// ---- Writing protobuf ---------------------------------------------------------------------------------------------

Pb :: struct {
    bytes: [..] u8;
}

pb_varint :: (pb: *Pb, value: u64) {
    v := value;
    while v >= 0x80 {
        array_add(*pb.bytes, cast(u8) ((v & 0x7f) | 0x80));
        v >>= 7;
    }
    array_add(*pb.bytes, cast(u8) v);
}

pb_tag :: (pb: *Pb, field: int, wire: int) {
    pb_varint(pb, cast(u64) ((field << 3) | wire));
}

pb_int :: (pb: *Pb, field: int, value: int) {
    pb_tag(pb, field, 0);
    pb_varint(pb, cast,no_check(u64) value);
}

pb_bytes :: (pb: *Pb, field: int, data: [] u8) {
    pb_tag(pb, field, 2);
    pb_varint(pb, cast(u64) data.count);
    array_add(*pb.bytes, ..data);
}

pb_string :: (pb: *Pb, field: int, text: string) {
    pb_bytes(pb, field, cast([] u8) text);
}

pb_message :: (pb: *Pb, field: int, inner: Pb) {
    pb_bytes(pb, field, inner.bytes);
}

pb_float :: (pb: *Pb, field: int, value: float32) {
    pb_tag(pb, field, 5);
    bits := (cast(*u32) *value).*;
    for 0..3 array_add(*pb.bytes, cast(u8) ((bits >> (8 * it)) & 0xff));
}

new_pb :: () -> Pb {
    pb: Pb;
    pb.bytes.allocator = temp;
    return pb;
}

// ---- Describing a model -------------------------------------------------------------------------------------------

// A dimension: `size`, or a symbol when `symbol` is set.
Dim :: struct {
    size: int;
    symbol: string;
}

// A graph input or output.
Value :: struct {
    name: string;
    type: Ort_Element_Type;
    dims: [] Dim;
}

Attribute :: struct {
    name: string;
    i: int; // An INT attribute, unless `ints` or `is_float`.
    f: float32;
    is_float: bool;
    ints: [] int;
}

Node :: struct {
    op: string;
    inputs: [] string;
    outputs: [] string;
    attributes: [] Attribute;
}

// A float32 constant in the graph.
Initializer :: struct {
    name: string;
    dims: [] int;
    values: [] float32;
}

// Fixed dimensions, from sizes.
dims :: (sizes: ..int) -> [] Dim {
    result := NewArray(sizes.count, Dim,, temp);
    for sizes result[it_index].size = it;
    return result;
}

// The bytes of a model with one graph, in the default ONNX domain at `opset`.
onnx_model :: (nodes: [] Node, inputs: [] Value, outputs: [] Value, initializers: [] Initializer = .[], opset := 17) -> [] u8 {
    graph := new_pb();
    for node: nodes {
        n := new_pb();
        for node.inputs pb_string(*n, 1, it);
        for node.outputs pb_string(*n, 2, it);
        pb_string(*n, 3, tprint("node%", it_index));
        pb_string(*n, 4, node.op);
        for a: node.attributes {
            attr := new_pb();
            pb_string(*attr, 1, a.name);
            if a.is_float {
                pb_float(*attr, 2, a.f);
                pb_int(*attr, 20, 1); // AttributeProto.FLOAT
            } else if a.ints.count {
                for a.ints pb_int(*attr, 8, it);
                pb_int(*attr, 20, 7); // AttributeProto.INTS
            } else {
                pb_int(*attr, 3, a.i);
                pb_int(*attr, 20, 2); // AttributeProto.INT
            }
            pb_message(*n, 5, attr);
        }
        pb_message(*graph, 1, n);
    }
    pb_string(*graph, 2, "test");
    for init: initializers {
        t := new_pb();
        for init.dims pb_int(*t, 1, it);
        pb_int(*t, 2, cast(int) Ort_Element_Type.FLOAT);
        for init.values pb_float(*t, 4, it);
        pb_string(*t, 8, init.name);
        pb_message(*graph, 5, t);
    }
    for value: inputs pb_message(*graph, 11, value_info(value));
    for value: outputs pb_message(*graph, 12, value_info(value));

    model := new_pb();
    pb_int(*model, 1, 8); // ir_version
    pb_string(*model, 2, "jai-libs tests");
    pb_message(*model, 7, graph);
    opset_id := new_pb();
    pb_string(*opset_id, 1, "");
    pb_int(*opset_id, 2, opset);
    pb_message(*model, 8, opset_id);
    return model.bytes;
}

value_info :: (value: Value) -> Pb {
    shape := new_pb();
    for value.dims {
        d := new_pb();
        if it.symbol pb_string(*d, 2, it.symbol);
        else pb_int(*d, 1, it.size);
        pb_message(*shape, 1, d);
    }
    tensor := new_pb();
    pb_int(*tensor, 1, cast(int) value.type);
    pb_message(*tensor, 2, shape);
    type := new_pb();
    pb_message(*type, 1, tensor);
    info := new_pb();
    pb_string(*info, 1, value.name);
    pb_message(*info, 2, type);
    return info;
}

// ---- Models used by several tests ---------------------------------------------------------------------------------

// C = A + B, all float32 [2, 3].
add_model :: () -> [] u8 {
    return onnx_model(
        .[.{ op = "Add", inputs = .["A", "B"], outputs = .["C"] }],
        .[.{ "A", .FLOAT, dims(2, 3) }, .{ "B", .FLOAT, dims(2, 3) }],
        .[.{ "C", .FLOAT, dims(2, 3) }]);
}

// The weights of [linear_model]: W is 3x2, row-major, and b has 2.
LINEAR_W :: float32.[0.5, -1, 2, 0.25, -0.75, 1.5];
LINEAR_B :: float32.[0.1, -0.2];

// Y = X W + b, with X float32 [batch, 3] and Y [batch, 2], where "batch" is symbolic.
linear_model :: () -> [] u8 {
    batch := NewArray(2, Dim,, temp);
    batch[0].symbol = "batch";
    batch[1].size = 3;
    out := NewArray(2, Dim,, temp);
    out[0].symbol = "batch";
    out[1].size = 2;
    return onnx_model(
        .[.{ op = "MatMul", inputs = .["X", "W"], outputs = .["XW"] }, .{ op = "Add", inputs = .["XW", "b"], outputs = .["Y"] }],
        .[.{ "X", .FLOAT, batch }],
        .[.{ "Y", .FLOAT, out }],
        .[.{ "W", .[3, 2], LINEAR_W }, .{ "b", .[2], LINEAR_B }]);
}

// X W + b, computed here.
linear_expected :: (x: [] float32) -> [] float32 {
    rows := x.count / 3;
    y := NewArray(rows * 2, float32,, temp);
    for r: 0..rows - 1 for c : 0..1 {
        sum: float32 = LINEAR_B[c];
        for k: 0..2 sum += x[r * 3 + k] * LINEAR_W[k * 2 + c];
        y[r * 2 + c] = sum;
    }
    return y;
}

// One op with one input and one output of `type` and fixed shape `shape`.
unary_model :: (op: string, in_type: Ort_Element_Type, out_type: Ort_Element_Type, shape: [] int, attributes: [] Attribute = .[], opset := 17) -> [] u8 {
    d := NewArray(shape.count, Dim,, temp);
    for shape d[it_index].size = it;
    inputs := NewArray(1, string,, temp);
    inputs[0] = "x";
    outputs := NewArray(1, string,, temp);
    outputs[0] = "y";
    nodes := NewArray(1, Node,, temp);
    nodes[0] = .{ op = op, inputs = inputs, outputs = outputs, attributes = attributes };
    ins := NewArray(1, Value,, temp);
    ins[0] = .{ "x", in_type, d };
    outs := NewArray(1, Value,, temp);
    outs[0] = .{ "y", out_type, d };
    return onnx_model(nodes, ins, outs, opset = opset);
}

// One op taking two inputs of `type`, "a" and "b", with fixed shape `shape`, giving "c" of `out_type`.
binary_model :: (op: string, type: Ort_Element_Type, out_type: Ort_Element_Type, shape: [] int) -> [] u8 {
    d := NewArray(shape.count, Dim,, temp);
    for shape d[it_index].size = it;
    nodes := NewArray(1, Node,, temp);
    nodes[0] = .{ op = op, inputs = .["a", "b"], outputs = .["c"] };
    ins := NewArray(2, Value,, temp);
    ins[0] = .{ "a", type, d };
    ins[1] = .{ "b", type, d };
    outs := NewArray(1, Value,, temp);
    outs[0] = .{ "c", out_type, d };
    return onnx_model(nodes, ins, outs);
}

// ---- Reading TensorProto ------------------------------------------------------------------------------------------

// A tensor as ONNX's node tests store it. Numbers end up in `raw`, little-endian, whichever field held them.
Proto_Tensor :: struct {
    name: string;
    type: Ort_Element_Type;
    dims: [..] int;
    raw: [..] u8;
    strings: [..] string;
}

pb_read_varint :: (b: [] u8, at: *int) -> u64 {
    result: u64;
    shift: u64;
    while at.* < b.count {
        byte := b[at.*];
        at.* += 1;
        result |= (cast(u64) (byte & 0x7f)) << shift;
        if !(byte & 0x80) break;
        shift += 7;
    }
    return result;
}

// Parses a TensorProto. Handles the fields node tests use: dims, data_type, float_data, int32_data, string_data,
// int64_data, name and raw_data.
read_tensor_proto :: (b: [] u8) -> Proto_Tensor, ok: bool {
    t: Proto_Tensor;
    t.dims.allocator = temp;
    t.raw.allocator = temp;
    t.strings.allocator = temp;
    at := 0;
    while at < b.count {
        key := pb_read_varint(b, *at);
        field := cast(int) (key >> 3);
        wire := cast(int) (key & 7);
        if wire == 0 {
            v := pb_read_varint(b, *at);
            if field == 1 array_add(*t.dims, cast,no_check(int) v);
            else if field == 2 t.type = cast(Ort_Element_Type) v;
            else if field == 5 append_int32(*t, cast,no_check(s64) v);
            else if field == 7 append_int64(*t, cast,no_check(s64) v);
        } else if wire == 2 {
            n := cast(int) pb_read_varint(b, *at);
            if at + n > b.count return t, false;
            part: [] u8;
            part.data = b.data + at;
            part.count = n;
            at += n;
            if field == 1 {
                p := 0;
                while p < n array_add(*t.dims, cast,no_check(int) pb_read_varint(part, *p));
            } else if field == 4 array_add(*t.raw, ..part); // packed floats
            else if field == 5 {
                p := 0;
                while p < n append_int32(*t, cast,no_check(s64) pb_read_varint(part, *p));
            } else if field == 6 array_add(*t.strings, copy_temporary_string(cast(string) part));
            else if field == 7 {
                p := 0;
                while p < n append_int64(*t, cast,no_check(s64) pb_read_varint(part, *p));
            } else if field == 8 t.name = copy_temporary_string(cast(string) part);
            else if field == 9 array_add(*t.raw, ..part);
        } else if wire == 5 {
            if at + 4 > b.count return t, false;
            if field == 4 for 0..3 array_add(*t.raw, b[at + it]);
            at += 4;
        } else if wire == 1 {
            at += 8;
        } else {
            return t, false;
        }
    }
    return t, true;
}

// int32_data holds int32, and also float16, bool, uint8 and the other small types, one per entry.
append_int32 :: (t: *Proto_Tensor, v: s64) {
    size := 4;
    if t.type == .FLOAT16 || t.type == .BFLOAT16 || t.type == .UINT16 || t.type == .INT16 size = 2;
    if t.type == .BOOL || t.type == .UINT8 || t.type == .INT8 size = 1;
    for 0..size - 1 array_add(*t.raw, cast,no_check(u8) ((v >> (8 * it)) & 0xff));
}

append_int64 :: (t: *Proto_Tensor, v: s64) {
    for 0..7 array_add(*t.raw, cast,no_check(u8) ((v >> (8 * it)) & 0xff));
}

read_tensor_file :: (path: string) -> Proto_Tensor, ok: bool {
    bytes, ok := read_entire_file(path,, temp);
    if !ok return .{}, false;
    result, the_ok := read_tensor_proto(cast([] u8) bytes);
    return result, the_ok;
}

// A view of the raw bytes as `T`.
raw_as :: (t: Proto_Tensor, $T: Type) -> [] T {
    result: [] T;
    result.data = cast(*T) t.raw.data;
    result.count = t.raw.count / size_of(T);
    return result;
}

// Where the vendored ONNX node tests are.
node_test_folder :: (name: string) -> string {
    return tprint("%data/onnx_node/%", #filepath, name);
}
