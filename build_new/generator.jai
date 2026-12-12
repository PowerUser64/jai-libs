// What depends on whose Bindings_Generator it is: Jacket's, or the official compiler's. The scripts' part is in tools/generator.jai.
//
//                                            Jacket 0.45.0                                        the official compiler, linux-x64 (rounds 6 to 8)
//     how a generator runs                   as a compiled program, helped to find libclang.       in #run. As a compiled program hasn't been tried: the module brings
//                                            In #run, most fail when libclang calls back          libclang, and where a program would look for it isn't known
//     is its text what's in git?             yes, on linux-x64, where the committed files are     no: the same declarations in another layout
//                                            made. On other platforms it can differ
//     what its scripts may use               all that they use                                    everything that sherpa-onnx's and ebur128's use. `visitor` hasn't been tried there, and seven
//                                                                                                 scripts have one: ffmpeg, kbtextshape, llama, llvm-faust, opus, sodium and sqlite
//
// Where the text isn't what's in git, a generator can still run, and what it writes be type-checked. But then nothing is replaced.

// Jacket has a folder of modules of its own, beside its compiler. (Its import path is empty in a build's options, and the official compiler's isn't.)
on_jacket :: () -> bool {
    folder := compilers_folder();
    return folder.count && file_exists(tprint("%/stdlib/Extensions/Testing", folder));
}

compilers_folder :: () -> string {
    compiler, found := resolved_path(Running.get_path_of_running_executable());
    return ifx found then copy_string(folder_of(compiler)) else "";
}

Running :: #import "System";

// Whether what's generated here is meant to be what's in git, byte for byte.
text_is_comparable :: () -> bool { return on_jacket() && HOST == "linux-x64"; }

// Jacket's module calls libclang, which Jacket has beside its compiler, and a program that it has built doesn't look there. On Linux it looks for a file with the name that's inside the library, such as
// libclang.so.23.1, and Jacket's is called libclang.so, so a link in this run's folder has that name. On macOS it's Xcode's, and it hasn't been tried whether a program finds it.
// Returns which environment variable it has changed, and what that was.
let_it_find_libclang :: (program: string) -> variable: string, before: string, problem: string {
    folder := environment("JAIC_NATIVE_LIBS");
    if !folder.count folder = copy_string(tprint("%/native-libs/%", compilers_folder(), HOST));
    #if OS == .LINUX {
        library := copy_string(tprint("%/libclang.so", folder));
        if !file_exists(library) return "", "", "";    // one may be installed. If not, the program says what it's missing
        text, ok := read_entire_file(program);
        NAME :: "libclang.so.";
        at: *u8;
        if ok at = c_memmem(text.data, cast(u64) text.count, NAME.data, cast(u64) NAME.count);
        if !at return "", "", "";                       // nothing in it asks for one
        name := from(text, at - text.data);
        name.count = find_byte(name, 0);
        problem := link_into_run(this_run, tprint("libraries/%", name), library);
        if problem.count return "", "", problem;
        before := environment("LD_LIBRARY_PATH");
        paths := tprint("%:%", path_of(this_run, "libraries"), folder);
        set_environment("LD_LIBRARY_PATH", ifx before.count then tprint("%:%", paths, before) else paths);
        return "LD_LIBRARY_PATH", before, "";
    } else #if OS == .WINDOWS {
        if !file_exists(tprint("%/libclang.dll", folder)) return "", "", "";
        before := whole_environment("PATH");
        if !before.count return "", "", "PATH can't be read";
        set_environment("PATH", tprint("%;%", folder, before));
        return "PATH", before, "";
    } else return "", "", "";
}

#if OS == .LINUX {
    libc_for_generator :: #system_library "libc";
    c_memmem :: (text: *u8, count: u64, part: *u8, part_count: u64) -> *u8 #foreign libc_for_generator "memmem";   // a program has millions of bytes, too many to look through in #run
}

// The slowest takes well under a second.
GENERATOR_TIME_LIMIT_S :: 120;

// Runs the generator of a library that's in this run's folder, where it finds and writes everything. `beside` is a folder there for a file of the build's own.
run_generator :: (library: string, beside: string) -> problem: string {
    script := path_of(this_run, tprint("%/%/tools/generate.jai", beside, library));
    r: Compile_Request;
    r.label  = copy_string(tprint("the generator of %", library));
    r.run_in = path_of(this_run, tprint("%/%", beside, library));
    if on_jacket() {
        r.files = string.[script];
        r.name  = "generate";
        program := compile(r);
        if !program.ok return "its tools/generate.jai doesn't compile: see the compiler's messages above";
        variable, before, problem := let_it_find_libclang(program.path);
        if problem.count return problem;
        defer if variable.count set_environment(variable, before);
        result, output, error, timed_out := run_command(program.path, working_directory = r.run_in, capture_and_return_output = true, timeout_ms = GENERATOR_TIME_LIMIT_S * 1000);
        if !timed_out && result.type == .EXITED && result.exit_code == 0 return "";
        print("---- what it printed ----\n%\n---- standard error ----\n%\n", output, error);
        if timed_out return tprint("it was stopped after % s", GENERATOR_TIME_LIMIT_S);
        if result.type == .FAILED_TO_LAUNCH return "it was built, and couldn't be started";
        if result.type != .EXITED return tprint("it was ended by signal %", result.signal);
        return tprint("it ended with exit code %", result.exit_code);
    }
    // A script that stops itself with exit stops this whole run, with nothing but the results file to say where it was.
    runner := tprint("%/run_generator.jai", beside);
    problem := write_file(this_run, runner, tprint("#load \"%/tools/generate.jai\";\n#run main();\n", library));
    if problem.count return problem;
    r.files = string.[path_of(this_run, runner)];
    program := compile(r);
    if !program.ok return "it doesn't compile, or failed as it ran: see the compiler's messages above";
    return "";
}
