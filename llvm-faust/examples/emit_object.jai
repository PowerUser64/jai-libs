// Compiles a function to a native object file, shows what the verifier says about broken IR, and cross-compiles.
#import "Basic";
#import "llvm-faust";

main :: () {
    init_all_targets();
    ctx := context_create();
    defer dispose(ctx);

    m := module_create(ctx, "answer");
    defer dispose(m);
    b := builder_create(ctx);
    defer dispose(b);
    i32 := int_type(ctx, 32);
    fn := add_function(m, "answer", function_type(i32));
    position_at_end(b, append_block(ctx, fn, "entry"));
    build_ret(b, const_int(i32, 42));

    tm, error := target_machine_create();
    if error {
        print("no target machine: %\n", error);
        exit(1);
    }
    defer dispose(tm);
    configure_module(m, tm);

    path := "answer.tmp.o";
    write_error := emit_object_file(tm, m, path);
    if write_error {
        print("cannot write %: %\n", path, write_error);
        exit(1);
    }
    print("wrote % for %\n", path, host_triple());

    bytes, emit_error := emit_to_memory(tm, m);
    if emit_error {
        print("cannot emit: %\n", emit_error);
        exit(1);
    }
    symbols := object_symbols(bytes);
    print("% bytes, symbols: %\n", bytes.count, symbols);

    other, other_error := target_machine_create("wasm32-unknown-unknown");
    if other_error {
        print("no wasm target: %\n", other_error);
        exit(1);
    }
    defer dispose(other);
    configure_module(m, other);
    wasm := emit_to_memory(other, m);
    print("the same function for wasm32: % bytes\n", wasm.count);

    broken := module_create(ctx, "broken");
    defer dispose(broken);
    append_block(ctx, add_function(broken, "no_terminator", function_type(i32)), "entry");
    print("verifier on broken IR: %", verify_module(broken));
}
