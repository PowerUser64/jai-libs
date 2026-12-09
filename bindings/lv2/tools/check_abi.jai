// Builds tests/abi/abi_dump.c with this platform's C compiler (cl on Windows, cc elsewhere), runs it, and compares
// what it prints with the reference that tests/abi.jai holds the binding to. Run in CI on every platform, so each
// platform's own compiler confirms the reference. Needs a C compiler, which consumers don't:
//   jaic tools/check_abi.jai -interp
// With `-- write`, it replaces the reference with this compiler's output instead of comparing.
#import "Basic";
#import "String";
#import "File";
#import "Process";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    // One reference for every platform: the headers have no long, wchar_t or packing, so the layout is the same on all
    // five, and so are the enums, constants and URIs.
    reference := "tests/abi/reference.txt";
    make_directory_if_it_does_not_exist(".build");
    #if OS == .WINDOWS {
        exe := ".build/abi_dump.exe";
        // C4116 is the unnamed struct inside ALIGNOF, on purpose.
        build := string.["cl", "/nologo", "/std:c11", "/W3", "/wd4116", "/Ivendor/include", "/Fo.build/abi_dump.obj", "/Fe.build/abi_dump.exe", "tests/abi/abi_dump.c"];
    } else {
        exe := ".build/abi_dump";
        // Some of the headers' declarations are deprecated (the event and uri-map extensions); they're checked anyway.
        build := string.["cc", "-std=c11", "-Wall", "-Wno-deprecated-declarations", "-Ivendor/include", "-o", ".build/abi_dump", "tests/abi/abi_dump.c"];
    }
    print("$ %\n", join(..build, " ",, temp));
    result, out, err, _ := run_command(..build, capture_and_return_output = true);
    print("%%", out, err);
    if result.type != .EXITED || result.exit_code != 0 {
        print("the C compiler failed\n");
        exit(1);
    }

    result, out, err, _ = run_command(exe, capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 {
        print("% failed: %\n%\n", exe, result, err);
        exit(1);
    }
    got := replace(out, "\r\n", "\n");

    for get_command_line_arguments() if it == "write" {
        write_entire_file(reference, got);
        print("wrote % (% bytes)\n", reference, got.count);
        return;
    }

    want, ok := read_entire_file(reference);
    if !ok {
        print("can't read %\n", reference);
        exit(1);
    }
    want = replace(want, "\r\n", "\n");
    got_lines := split(got, "\n");
    want_lines := split(want, "\n");
    differences := 0;
    for i: 0..max(got_lines.count, want_lines.count) - 1 {
        g := ifx i < got_lines.count then got_lines[i] else "(nothing)";
        w := ifx i < want_lines.count then want_lines[i] else "(nothing)";
        if g == w continue;
        if differences < 30 print("line %: this compiler has \"%\", % has \"%\"\n", i + 1, g, reference, w);
        differences += 1;
    }
    if differences {
        print("% lines differ from %\n", differences, reference);
        exit(1);
    }
    print("this C compiler agrees with % on all % lines\n", reference, want_lines.count);
}
