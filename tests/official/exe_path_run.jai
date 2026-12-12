// Question: inside #run, what does get_path_of_running_executable() return? BUILD_PLAN.md would hand it to tests
// as the compiler to run. Prints only the file name, without its folder. Jacket: jaic.
#import "Basic";
#import "System";

ID :: "exe_path_run";

#run {
    path := get_path_of_running_executable();
    i := path.count - 1;
    while i >= 0 {
        if path[i] == #char "/" || path[i] == #char "\\" break;
        i -= 1;
    }
    name: string;
    name.data = path.data + i + 1;
    name.count = path.count - i - 1;
    print("INFO %: file name \"%\"\n", ID, name);
}

main :: () {}
