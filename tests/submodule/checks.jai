// Running commands and counting failures, for check.jai and network.jai.
failures := 0;

fail :: (format: string, args: ..Any) {
    print("FAIL  ");
    print(format, ..args);
    print("\n");
    failures += 1;
}

Ran :: struct { ok: bool; output: string; }

// Runs a command and returns whether it succeeded and all it printed.
run :: (cwd: string, args: ..string) -> Ran {
    result, out, err := run_command(..args, working_directory = cwd, capture_and_return_output = true);
    return .{result.type == .EXITED && result.exit_code == 0, tprint("%\n%", out, err)};
}

passes :: (what: string, cwd: string, args: ..string) -> Ran {
    ran := run(cwd, ..args);
    if ran.ok print("ok    %\n", what);
    else fail("% should have worked:\n%", what, ran.output);
    return ran;
}

check :: (condition: bool, what: string, detail := "") {
    if condition print("ok    %\n", what);
    else fail("%: %", what, detail);
}
