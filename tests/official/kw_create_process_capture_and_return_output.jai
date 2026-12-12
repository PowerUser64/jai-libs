// Question: does create_process take a parameter named "capture_and_return_output", called by keyword as the repository does? Also uses read_from_process, get_process_result and deinit.
// Round 4: keyword arguments to standard-library procedures (a survey of the repository's calls). A compile failure
// means the name is wrong there. The program computes a value and prints it with PASS.
#import "Basic";
#import "Process";

ID :: "kw_create_process_capture_and_return_output";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    process: Process;
    #if OS == .WINDOWS started := create_process(*process, "cmd", "/c", "echo kw-ok", capture_and_return_output = true);
    else               started := create_process(*process, "sh", "-c", "echo kw-ok", capture_and_return_output = true);
    if !started { print("FAIL %: create_process returned false\n", ID); return; }
    buffer: [64] u8;
    total := 0;
    while true {
        success, got := read_from_process(*process, array_view(buffer, total, buffer.count - total), .[], timeout_ms = 20000);
        if !success || got == 0 break;
        total += got;
        if total >= buffer.count break;
    }
    get_process_result(*process, 20000);
    deinit(*process);
    text: string;
    text.data = buffer.data;
    text.count = total;
    while text.count && (text[text.count-1] == #char "\n" || text[text.count-1] == #char "\r") text.count -= 1;
    if text == "kw-ok" print("PASS %: read \"%\" from the child\n", ID, text);
    else print("FAIL %: read % bytes\n", ID, total);
}
