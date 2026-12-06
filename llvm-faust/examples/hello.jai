// Builds `add`, verifies it, prints its IR, then JIT-compiles it and calls it.
#import "Basic";
#import "llvm-faust";

Add :: #type (a: s32, b: s32) -> s32 #c_call;

main :: () {
    major, minor, patch := llvm_version();
    print("LLVM %.%.%\n", major, minor, patch);

    jit, jit_error := llvm_jit_create();
    if jit_error {
        print("cannot start the JIT: %\n", jit_error);
        exit(1);
    }
    defer close(*jit);
    ctx := jit.llvm_context;

    m := module_create(ctx, "hello");
    defer close(*m); // does nothing once the JIT has taken it
    b := builder_create(ctx);
    defer close(*b);

    i32 := int_type(ctx, 32);
    add := add_function(m, "add", function_type(i32, .[i32, i32]));
    position_at_end(b, append_block(ctx, add, "entry"));
    build_ret(b, build_add(b, function_param(add, 0), function_param(add, 1), "sum"));

    verify_error := verify_module(m);
    if verify_error {
        print("invalid module: %\n", verify_error);
        exit(1);
    }
    print("%", print_ir(m));

    add_error := jit_add_module(*jit, *m);
    if add_error {
        print("cannot add the module: %\n", add_error);
        exit(1);
    }

    native_add, lookup_error := jit_lookup(*jit, "add", Add);
    if lookup_error {
        print("lookup failed: %\n", lookup_error);
        exit(1);
    }
    print("add(40, 2) = %\n", native_add(40, 2));
}
