// The ggml binding: what it reports, every CPU variant computing the same products as Jai does, backends, logging.
#import "Basic";
#import "String";
#import "Math";
#import "Extensions/Testing";
#import "testkit";
#import "ggml";
C :: #import "ggml/c";

reports_its_version :: (t: *Test) {
    expect_equal(ggml_version(), "1.0.0");
    expect_equal(ggml_commit(), "417a024b");
} @test

lists_the_cpu :: (t: *Test) {
    devices := ggml_devices(,, temp);
    require(devices.count >= 1);
    cpu := devices[devices.count - 1];
    expect_equal(cpu.type, Ggml_Device_Type.CPU);
    expect_equal(cpu.name, "CPU");
    expect_equal(cpu.backend, "CPU");
    expect(cpu.memory_total > 0 && cpu.memory_free <= cpu.memory_total, tprint("memory % of %", cpu.memory_free, cpu.memory_total));
    expect(cpu.handle != null);
} @test

// The names this platform's archive holds, as tools/build_libs.jai lists them.
expected_variants :: () -> [] string {
    #if CPU == .ARM64 && OS == .MACOS return .["apple_m1", "apple_m2_m3"];
    else #if CPU == .ARM64 return .["armv8.0_1", "armv8.2_1", "armv8.2_2", "armv8.6_1"];
    else #if OS == .WINDOWS return .["x64", "sse42", "sandybridge", "haswell", "skylakex", "icelake", "alderlake"];
    else return .["x64", "sse42", "sandybridge", "haswell", "skylakex", "icelake", "zen4", "alderlake", "sapphirerapids"];
}

chooses_the_best_cpu_variant :: (t: *Test) {
    variants := ggml_cpu_variants(,, temp);
    want := expected_variants();
    require(variants.count == want.count, tprint("% variants, expected %", variants.count, want.count));
    best := 0;
    chosen := "";
    for variants {
        expect_equal(it.name, want[it_index]);
        if it.score > best best = it.score;
        if it.chosen { expect(chosen == "", "two chosen"); chosen = it.name; }
    }
    // The baseline runs everywhere: plain x86-64, plain ARMv8, or the first Apple Silicon.
    expect(variants[0].score > 0, "the baseline variant can't run here");
    require(chosen != "");
    expect_equal(ggml_cpu_variant(), chosen);
    for variants if it.chosen expect_equal(it.score, best);
    log("CPU variant: %", chosen);
} @test

reports_cpu_features :: (t: *Test) {
    features := ggml_cpu_features(,, temp);
    expect(features.count > 0);
    names: [..] string;
    names.allocator = temp;
    for features array_add(*names, it.name);
    // The CPU backend always says what it was built with; x86 builds report SSE3 when they have it, ARM ones NEON.
    #if CPU == .X64 {
        if ggml_cpu_variant() != "x64" expect(array_find(names, "SSE3"), tprint("features: %", names));
    } else {
        expect(array_find(names, "NEON"), tprint("features: %", names));
    }
} @test

// a: m×k, b: n×k, both row-major; c[j][i] = Σ a[i][p]·b[j][p], as ggml's mul_mat gives it (ne0 = m).
reference_product :: (a: [] float32, b: [] float32, m: int, n: int, k: int) -> [] float32 {
    c := NewArray(m * n, float32,, temp);
    for j: 0..n - 1 for i: 0..m - 1 {
        sum: float64;
        for p: 0..k - 1 sum += cast(float64) a[i * k + p] * cast(float64) b[j * k + p];
        c[j * m + i] = cast(float32) sum;
    }
    return c;
}

// Multiplies on `backend`, with `a` stored as `type` (F32 or F16) and `b` as F32.
product_on :: (backend: Ggml_Backend, a: [] float32, b: [] float32, m: int, n: int, k: int, type: C.ggml_type, threads: int) -> [] float32 {
    params := C.ggml_init_params.{mem_size = 8 * C.ggml_tensor_overhead() + C.ggml_graph_overhead(), no_alloc = true};
    ctx := C.ggml_init(params);
    defer C.ggml_free(ctx);
    ta := C.ggml_new_tensor_2d(ctx, type, k, m);
    tb := C.ggml_new_tensor_2d(ctx, .F32, k, n);
    tc := C.ggml_mul_mat(ctx, ta, tb);
    graph := C.ggml_new_graph(ctx);
    C.ggml_build_forward_expand(graph, tc);
    buffer := C.ggml_backend_alloc_ctx_tensors(ctx, backend.handle);
    defer C.ggml_backend_buffer_free(buffer);
    if type == .F16 {
        halves := NewArray(a.count, u16,, temp);
        C.ggml_fp32_to_fp16_row(a.data, cast(*C.ggml_fp16_t) halves.data, a.count);
        C.ggml_backend_tensor_set(ta, halves.data, 0, cast(u64) (halves.count * 2));
    } else {
        C.ggml_backend_tensor_set(ta, a.data, 0, cast(u64) (a.count * 4));
    }
    C.ggml_backend_tensor_set(tb, b.data, 0, cast(u64) (b.count * 4));
    set_threads(backend, threads);
    status := C.ggml_backend_graph_compute(backend.handle, graph);
    if status != .SUCCESS return .[];
    c := NewArray(m * n, float32,, temp);
    C.ggml_backend_tensor_get(tc, c.data, 0, cast(u64) (c.count * 4));
    return c;
}

// Small integers, so every sum is exact in float32 and every variant must agree to the bit, whatever its order of
// addition. Values up to 8 are exact in float16 too.
test_matrix :: (rows: int, cols: int, seed: int) -> [] float32 {
    x := NewArray(rows * cols, float32,, temp);
    for *x it.* = cast(float32) (((it_index * 7 + seed * 13) % 17) - 8);
    return x;
}

every_cpu_variant_multiplies_exactly :: (t: *Test) {
    M :: 67; N :: 33; K :: 256;   // odd sizes, to reach the loops' tails
    a := test_matrix(M, K, 1);
    b := test_matrix(N, K, 2);
    want := reference_product(a, b, M, N, K);
    ran := 0;
    for variant: ggml_cpu_variants(,, temp) {
        if variant.score == 0 { log("% can't run here", variant.name); continue; }
        backend, error := open_cpu_variant_backend(variant.name);
        defer close(*backend);
        require(error == "", error);
        for type: C.ggml_type.[.F32, .F16] for threads: int.[1, 3] {
            got := product_on(backend, a, b, M, N, K, type, threads);
            require(got.count == want.count, tprint("% % threads %: compute failed", variant.name, type, threads));
            wrong := 0;
            for got if it != want[it_index] wrong += 1;
            expect(wrong == 0, tprint("% % threads %: % of % values differ, first %", variant.name, type, threads, wrong, got.count, first_difference(got, want)));
        }
        ran += 1;
    }
    expect(ran >= 1);
} @test

first_difference :: (got: [] float32, want: [] float32) -> string {
    for got if it != want[it_index] return tprint("[%] % instead of %", it_index, it, want[it_index]);
    return "none";
}

the_default_backend_is_the_chosen_variant :: (t: *Test) {
    a := test_matrix(5, 64, 3);
    b := test_matrix(4, 64, 4);
    backend, error := open_backend();
    defer close(*backend);
    require(error == "", error);
    got := product_on(backend, a, b, 5, 4, 64, .F32, 2);
    want := reference_product(a, b, 5, 4, 64);
    require(got.count == want.count);
    expect_equal(first_difference(got, want), "none");
} @test

backends_close_safely :: (t: *Test) {
    zero: Ggml_Backend;
    close(*zero);
    close(*zero);
    expect(!set_threads(zero, 2));

    backend, error := open_backend();
    require(error == "");
    expect(backend.handle != null);
    expect(set_threads(backend, 2));
    close(*backend);
    expect(backend.handle == null);
    close(*backend);

    _, unknown := open_cpu_variant_backend("pentium");
    expect_equal(unknown, "ggml: no CPU variant named pentium");
    expect(!prefer_ggml_cpu_variant("pentium"));
    // Too late: ggml has started, so the choice stands.
    expect(!prefer_ggml_cpu_variant(expected_variants()[0]) || ggml_cpu_variant() == expected_variants()[0]);
} @test

Captured :: struct {
    lines: [..] string;
}
captured: Captured;

capture :: (message: string, data: *void, info: Log_Info) {
    array_add(*captured.lines, copy_string(message));
}

logs_to_the_context_logger :: (t: *Test) {
    push_context,defer_pop;
    context.logger = capture;
    use_ggml_context_logger(.ERROR);
    // Loading a backend from a file that isn't there logs an error and fails.
    reg := C.ggml_backend_load("/no/such/backend.so");
    set_ggml_log_level(.WARN);
    expect(reg == null);
    found := false;
    for captured.lines if contains(it, "failed to load") && contains(it, "/no/such/backend.so") found = true;
    expect(found, tprint("logged: %", captured.lines));

    configured := ggml_log_hook();
    expect(configured);
} @test

// Quantized weights, as llama.cpp uses them: Q4_0 and Q8_0, in the CPU's plain buffer and in its repacking buffer,
// which converts them into the layouts the SIMD kernels want. Every variant must agree with the first that runs the
// case (the activations are quantized the same way everywhere, so only rounding differs), and that one with the exact
// float product within the quantization's own error.
// Repacked kernels take rows in fours and run the rest through another function (gemv rather than gemm), so the row
// counts cover both: a whole number of fours, none, and a remainder. A llama model's output layer has one row at a time.
// GCC 11 miscompiles what armv8.6_1 runs on Q8_0 for those (see ARM_MISCOMPILED_BY_GCC_11 in tools/build_libs.jai).
every_cpu_variant_multiplies_quantized_weights :: (t: *Test) {
    M :: 64; K :: 256;
    a := NewArray(M * K, float32,, temp);
    for *a it.* = cast(float32) sin(cast(float64) it_index * 0.37) * 0.5;
    variants := ggml_cpu_variants(,, temp);
    for N: int.[8, 1, 3, 5] {
        b := NewArray(N * K, float32,, temp);
        for *b it.* = cast(float32) cos(cast(float64) it_index * 0.11);
        exact := reference_product(a, b, M, N, K);
        for type: C.ggml_type.[.Q4_0, .Q8_0] for repack: bool.[false, true] {
            base: [] float32;
            base_name := "";
            for variant: variants {
                if variant.score == 0 continue;
                backend, error := open_cpu_variant_backend(variant.name);
                defer close(*backend);
                require(error == "", error);
                got, buffer_name := quantized_product_on(backend, a, b, M, N, K, type, repack);
                if buffer_name == "none" continue;
                require(got.count == M * N, tprint("% % % rows %: compute failed", variant.name, type, buffer_name, N));
                if !base.count {
                    base = got;
                    base_name = variant.name;
                    worst := 0.0;
                    for got worst = max_or_nan(worst, abs(it - exact[it_index]));
                    // Q4_0 keeps 4 bits a weight; the sums are of 256 terms of size up to 0.5.
                    limit := ifx type == .Q4_0 then 0.5 else 0.05;
                    if !assert_that(worst, less_than(limit)) print("% % % rows %: off the exact product by %\n", variant.name, type, buffer_name, N, worst);
                    continue;
                }
                worst := 0.0;
                for got worst = max_or_nan(worst, abs(it - base[it_index]));
                if !assert_that(worst, less_than(0.01)) print("% % in % rows %: differs from % by %\n", variant.name, type, buffer_name, N, base_name, worst);
            }
        }
    }
}  @test

// `a` quantized to `type` as the weights, in the repacking buffer if asked and there is one; `b` as F32.
quantized_product_on :: (backend: Ggml_Backend, a: [] float32, b: [] float32, m: int, n: int, k: int, type: C.ggml_type, repack: bool) -> [] float32, buffer: string {
    params := C.ggml_init_params.{mem_size = 8 * C.ggml_tensor_overhead() + C.ggml_graph_overhead(), no_alloc = true};
    weights_ctx := C.ggml_init(params);
    defer C.ggml_free(weights_ctx);
    ctx := C.ggml_init(params);
    defer C.ggml_free(ctx);
    ta := C.ggml_new_tensor_2d(weights_ctx, type, k, m);
    tb := C.ggml_new_tensor_2d(ctx, .F32, k, n);
    tc := C.ggml_mul_mat(ctx, ta, tb);
    graph := C.ggml_new_graph(ctx);
    C.ggml_build_forward_expand(graph, tc);

    buft := C.ggml_backend_get_default_buffer_type(backend.handle);
    if repack {
        reg := C.ggml_backend_dev_backend_reg(backend.device);
        get := cast(C.ggml_backend_dev_get_extra_bufts_t) C.ggml_backend_reg_get_proc_address(reg, "ggml_backend_dev_get_extra_bufts");
        if get {
            extra := get(backend.device);
            while extra && extra.* {
                if C.ggml_backend_buft_name(extra.*) && to_string(C.ggml_backend_buft_name(extra.*)) == "CPU_REPACK" buft = extra.*;
                extra += 1;
            }
        }
    }
    name := copy_string(to_string(C.ggml_backend_buft_name(buft)),, temp);
    weights := C.ggml_backend_alloc_ctx_tensors_from_buft(weights_ctx, buft);
    defer C.ggml_backend_buffer_free(weights);
    if repack C.ggml_backend_buffer_set_usage(weights, .WEIGHTS);
    // A variant with no repacked kernel for this type leaves the tensor without its repacking traits; llama.cpp then
    // keeps the weights in the plain buffer, as this does.
    if repack && name == "CPU_REPACK" && !ta.extra return .[], "none";
    rest := C.ggml_backend_alloc_ctx_tensors(ctx, backend.handle);
    defer C.ggml_backend_buffer_free(rest);

    bytes := cast(int) C.ggml_row_size(type, k) * m;
    q := NewArray(bytes, u8,, temp);
    C.ggml_quantize_chunk(type, a.data, q.data, 0, m, k, null);
    C.ggml_backend_tensor_set(ta, q.data, 0, cast(u64) bytes);
    C.ggml_backend_tensor_set(tb, b.data, 0, cast(u64) (b.count * 4));
    set_threads(backend, 2);
    if C.ggml_backend_graph_compute(backend.handle, graph) != .SUCCESS return .[], name;
    c := NewArray(m * n, float32,, temp);
    C.ggml_backend_tensor_get(tc, c.data, 0, cast(u64) (c.count * 4));
    return c, name;
}
