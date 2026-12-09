// Runs JIT code on this CPU and says whether it crashed: for CI, on a CPU emulated with AVX-512 hidden, where this must
// crash with libfaust's own choice of target and must work with the binding's. See .github/workflows/faust-jit-target.yml.
//   jaic tools/hidden_avx512_check.jai -import_dir .. -exe hidden_avx512_check
//   qemu-x86_64 -cpu EPYC-Genoa hidden_avx512_check <file.dsp> libfaust|default
// Exits 132 on an illegal instruction, as a shell reports it, and 0 if the output matches libfaust's interpreter, which
// generates no machine code. Linux only.
#import "Basic";
#import "File";
#import "Math";
#import "POSIX";
#import "faust";

on_illegal_instruction :: (signal: s32, info: *siginfo_t, ucontext: *void) #c_call {
    new_context: #Context;
    push_context new_context {
        print("SIGILL at page offset 0x%\n", formatInt(cast(u64) info.si_addr & 0xfff, base = 16));
        _exit(132);
    }
}

main :: () {
    arguments := get_command_line_arguments();
    assert(arguments.count == 3, "wants a .dsp file, and libfaust or default");
    action: sigaction_t;
    action.sa_sigaction = on_illegal_instruction;
    action.sa_flags = SA_SIGINFO;
    sigaction(SIGILL, *action, null);

    source, read := read_entire_file(arguments[1]);
    assert(read, "can't read %", arguments[1]);
    target := ifx arguments[2] == "libfaust" then faust_machine_target() else "";
    dsp, error := compile_dsp(source, target = target);
    assert(!error, error);
    print("machine %, compiled for %\n", faust_machine_target(), factory_target(dsp.factory));

    // The other ways in, when they're asked for the default, must choose the same as the compile above did.
    if !target {
        // The factory table keeps one factory per program and target, so these work from another program's.
        chosen := faust_runnable_target();
        assert(factory_target(dsp.factory) == chosen);
        other, other_error := compile_factory("process = *(3);");
        assert(!other_error, other_error);
        ir := write_ir(other);
        bitcode := write_bitcode(other);
        machine_code := write_machine_code(other);
        close(*other);
        from_ir := read_ir(ir);
        assert(factory_target(from_ir) == chosen, "read_ir: %", factory_target(from_ir));
        close(*from_ir);
        from_bitcode := read_bitcode(bitcode);
        assert(factory_target(from_bitcode) == chosen, "read_bitcode: %", factory_target(from_bitcode));
        close(*from_bitcode);
        from_machine_code := read_machine_code(machine_code);
        assert(factory_target(from_machine_code) == chosen, "read_machine_code: %", factory_target(from_machine_code));
        close(*from_machine_code);
        from_file := compile_factory_from_file(arguments[1]);
        assert(factory_target(from_file) == chosen, "compile_factory_from_file: %", factory_target(from_file));
        close(*from_file);
    }

    interpreted, interpreter_error := compile_dsp(source, backend = .INTERPRETER);
    assert(!interpreter_error, interpreter_error);

    input := NewArray(64, float32);
    input[0] = 0.5;
    inputs: [2] [] float32;
    outputs, expected: [2] [] float32;
    for 0..1 {
        inputs[it] = input;
        outputs[it] = NewArray(64, float32);
        expected[it] = NewArray(64, float32);
    }
    assert(compute(*dsp, inputs, outputs));
    assert(compute(*interpreted, inputs, expected));
    for 0..1 for frame: 0..63 {
        difference := abs(outputs[it][frame] - expected[it][frame]);
        assert(difference < 1.0e-5, "channel % frame %: % against the interpreter's %", it, frame, outputs[it][frame], expected[it][frame]);
    }
    print("% matches the interpreter: first sample %\n", factory_target(dsp.factory), outputs[0][0]);
}
