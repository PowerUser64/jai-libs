// A script for tests/processes.jai to run under the interpreter, with and without arguments.
#import "Basic";
#import,dir "../..";

main :: () {
    script_start();
    write_string(tprint("%\n", get_working_directory()));
}
