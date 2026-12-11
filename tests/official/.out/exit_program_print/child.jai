DIR :: "/projects/jai-bindings/.scratch/build-inproc/repo/tests/official/.out/exit_program_print";
#import "Basic";
#import "File";
#import "Process";
mark :: (stage: string) { write_entire_file(tprint("%/%.txt", DIR, stage), "reached"); }
#run {
    mark("started");
    #if OS == .WINDOWS {
        result, output := run_command("cmd", "/c", "echo from-program", capture_and_return_output = true, timeout_ms = 20000);
    } else {
        result, output := run_command("sh", "-c", "echo from-program", capture_and_return_output = true, timeout_ms = 20000);
    }
    print("@@probe line 1: the program exited % after % bytes\n", result.exit_code, output.count);
    mark("ended");
    exit(7);
}
main :: () {}
