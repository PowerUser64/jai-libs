// Question: does a declaration of two names work as the body of a one-line #if/else, without braces, in a loop?
// Round 6: run_exit_after_output's child source has this, and no probe that compiled on the official compiler does, so it may
// be why that child printed nothing. (A one-line #if/else declaring one name works: kw_create_process_*.)
#import "Basic";
#import "Process";

ID :: "static_if_two_names";

#run {
    good := 0;
    for 1..2 {
        if it == 1 || it == 2 {
            #if OS == .WINDOWS result, output := run_command("cmd", "/c", "echo from-child", capture_and_return_output = true, timeout_ms = 20000);
            else               result, output := run_command("sh", "-c", "echo from-child", capture_and_return_output = true, timeout_ms = 20000);
            if result.exit_code == 0 && output.count >= 10 good += 1;
        }
    }
    if good == 2 print("PASS %: compiled, and both names hold their values\n", ID);
    else print("FAIL %: compiled, but only % of 2 rounds had the right values\n", ID, good);
}

main :: () {}
