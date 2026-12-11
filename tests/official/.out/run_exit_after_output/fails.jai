LINES :: 200;
#import "Basic";
#import "Process";
#run {
    for 1..LINES {
        if it == 1 || it == LINES {
            #if OS == .WINDOWS result, output := run_command("cmd", "/c", "echo from-child", capture_and_return_output = true, timeout_ms = 20000);
            else               result, output := run_command("sh", "-c", "echo from-child", capture_and_return_output = true, timeout_ms = 20000);
            print("@@probe child % % bytes\n", result.exit_code, output.count);
        }
        print("@@probe line %\n", it);
    }
    exit(1);
}
main :: () {}
