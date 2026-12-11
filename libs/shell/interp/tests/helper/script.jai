// A script for tests/scripts.jai to run under the interpreter: where it is, its arguments, and an exit code of its own.
#import "Basic";
#import "String";
#import,dir "../..";

main :: () {
    script_start();
    args := get_command_line_arguments();
    print("%\n", get_working_directory());
    for args if it_index > 0 print("[%]\n", it);
    if args && args[args.count-1] == "fail" exit(7);
}
