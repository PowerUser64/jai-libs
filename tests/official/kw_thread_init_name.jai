// Question: does thread_init take a parameter named "name", called by keyword as the repository does? Also uses thread_start, thread_is_done and thread_deinit.
// Round 4: keyword arguments to standard-library procedures (a survey of the repository's calls). A compile failure
// means the name is wrong there. The program computes a value and prints it with PASS.
#import "Basic";
#import "Thread";

ID :: "kw_thread_init_name";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    thread: Thread;
    result: int;
    thread.data = *result;
    ok := thread_init(*thread, (t: *Thread) -> s64 { (cast(*int) t.data).* = 42; return 0; }, name = "probe thread");
    if !ok { print("FAIL %: thread_init returned false\n", ID); return; }
    thread_start(*thread);
    while !thread_is_done(*thread, 100) {}
    thread_deinit(*thread);
    if result == 42 print("PASS %: the named thread ran and set 42\n", ID);
    else print("FAIL %: result %\n", ID, result);
}
