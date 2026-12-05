// Builds a loop with phi nodes, optimizes it, and compares the JIT-compiled result with the same loop in Jai.
#import "Basic";
#import "llvm-faust";

Sum_To :: #type (n: s64) -> s64 #c_call;

main :: () {
    jit, error := jit_create();
    if error {
        print("cannot start the JIT: %\n", error);
        exit(1);
    }
    defer dispose(*jit);
    ctx := jit.llvm_context;

    m := module_create(ctx, "loop");
    defer dispose(m);
    b := builder_create(ctx);
    defer dispose(b);

    i64 := int_type(ctx, 64);
    fn := add_function(m, "sum_to", function_type(i64, .[i64]));
    entry := append_block(ctx, fn, "entry");
    loop := append_block(ctx, fn, "loop");
    done := append_block(ctx, fn, "done");

    position_at_end(b, entry);
    build_br(b, loop);

    position_at_end(b, loop);
    i := build_phi(b, i64, "i");
    total := build_phi(b, i64, "total");
    next_total := build_add(b, total, i, "next_total");
    next_i := build_add(b, i, const_int(i64, 1), "next_i");
    build_cond_br(b, build_icmp(b, .IntSLE, next_i, function_param(fn, 0), "more"), loop, done);
    add_incoming(i, const_int(i64, 1), entry);
    add_incoming(i, next_i, loop);
    add_incoming(total, const_int(i64, 0), entry);
    add_incoming(total, next_total, loop);

    position_at_end(b, done);
    build_ret(b, next_total);

    verify_error := verify_module(m);
    if verify_error {
        print("invalid module: %\n", verify_error);
        exit(1);
    }
    print("%", print_ir(m));

    optimize_error := optimize(m, "default<O2>");
    if optimize_error {
        print("cannot optimize: %\n", optimize_error);
        exit(1);
    }

    add_error := jit_add_module(*jit, *m);
    if add_error {
        print("cannot add the module: %\n", add_error);
        exit(1);
    }
    sum_to, lookup_error := jit_lookup(*jit, "sum_to", Sum_To);
    if lookup_error {
        print("lookup failed: %\n", lookup_error);
        exit(1);
    }

    for n: s64.[1, 10, 100, 1000000] {
        expected: s64;
        for 1..n expected += it;
        result := sum_to(n);
        print("sum_to(%) = %\n", n, result);
        if result != expected {
            print("expected %\n", expected);
            exit(1);
        }
    }
}
