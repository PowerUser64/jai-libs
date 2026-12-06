// Says what ggml will run on here, then multiplies two small matrices on the CPU with a ggml graph.
//   jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && examples/hello.bin
#import "Basic";
#import "ggml";
C :: #import "ggml/c";

main :: () {
    print("ggml %\n", ggml_version());
    for ggml_devices() print("device %: % (%), % MB\n", it.name, it.description, it.type, it.memory_total / (1024 * 1024));
    print("CPU variant: % (of", ggml_cpu_variant());
    for ggml_cpu_variants() print(" %", it.name);
    print(")\n");

    backend, error := open_backend();
    defer close(*backend);
    if error { print("%\n", error); exit(1); }

    // c = a × bᵀ, with a 2×3 and b 2×3: ggml's mul_mat takes both with rows of the shared dimension.
    a := float32.[1, 2, 3,   4, 5, 6];
    b := float32.[7, 8, 9,   10, 11, 12];
    params := C.ggml_init_params.{mem_size = 8 * C.ggml_tensor_overhead() + C.ggml_graph_overhead(), no_alloc = true};
    ctx := C.ggml_init(params);
    defer C.ggml_free(ctx);
    ta := C.ggml_new_tensor_2d(ctx, .F32, 3, 2);
    tb := C.ggml_new_tensor_2d(ctx, .F32, 3, 2);
    tc := C.ggml_mul_mat(ctx, ta, tb);
    graph := C.ggml_new_graph(ctx);
    C.ggml_build_forward_expand(graph, tc);
    buffer := C.ggml_backend_alloc_ctx_tensors(ctx, backend.handle);
    defer C.ggml_backend_buffer_free(buffer);
    C.ggml_backend_tensor_set(ta, a.data, 0, size_of(type_of(a)));
    C.ggml_backend_tensor_set(tb, b.data, 0, size_of(type_of(b)));
    if C.ggml_backend_graph_compute(backend.handle, graph) != .SUCCESS { print("compute failed\n"); exit(1); }
    c: [4] float32;
    C.ggml_backend_tensor_get(tc, c.data, 0, size_of(type_of(c)));
    print("a × bᵀ = %\n", c);   // [50, 122, 68, 167]
    assert(c[0] == 50 && c[1] == 122 && c[2] == 68 && c[3] == 167);
}
