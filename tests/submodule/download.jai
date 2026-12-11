// What tools/build_common.jai's `download` tries again, and what it doesn't: a failed connection, and nothing else. A
// server on this machine (loopback only, nothing here reaches a network) stands in for the release host, and each case
// runs in a process of its own, since `download` ends its process on failure. It counts the connections, so a retry
// that shouldn't happen shows up. From the repository's root:
//   jaic tests/submodule/download.jai -exe .build/download_check && .build/download_check
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "String";
#import "Thread";
#import "Atomics";
Net :: #import "Socket";
#load "../../tools/build_common.jai";

BODY :: "hello";
Answer :: enum { BODY; SERVER_ERROR; }

Server :: struct {
    listener: Net.Socket;
    port: u16;
    close_first: int;       // connections to close unanswered, as a failed connection
    answer: Answer;
    connections: s64;
    stop: s64;
}

serve :: (thread: *Thread) -> s64 {
    server := cast(*Server) thread.data;
    while !atomic_read(*server.stop) {
        client := Net.accept(server.listener);
        if client == Net.INVALID_SOCKET { sleep_milliseconds(5); continue; }
        n := atomic_add(*server.connections, 1);
        Net.set_blocking(client, true);
        if n < server.close_first { Net.close_and_reset(*client); continue; }
        // The request, up to its blank line.
        request: [4096] u8;
        have := 0;
        while have < request.count {
            got := Net.recv(client, request.data + have, xx (request.count - have), cast(Net.MSG) 0);
            if got <= 0 break;
            have += got;
            if contains(string.{have, request.data}, "\r\n\r\n") break;
        }
        reply := ifx server.answer == .BODY
            then tprint("HTTP/1.1 200 OK\r\nContent-Length: %\r\nConnection: close\r\n\r\n%", BODY.count, BODY)
            else "HTTP/1.1 500 Internal Server Error\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
        Net.send(client, reply.data, xx reply.count, cast(Net.MSG) 0);
        Net.close_and_reset(*client);
    }
    return 0;
}

failures := 0;
check :: (ok: bool, what: string, output := "") {
    print("%  %\n", ifx ok then "ok  " else "FAIL", what);
    if ok return;
    failures += 1;
    if output print("%\n", output);
}

// Runs one case against a new server: this program again, in `mode`. The exit code, what it printed, and how many
// connections it made.
run_case :: (mode: string, dest: string, close_first := 0, answer := Answer.BODY) -> code: s32, output: string, connections: s64 {
    server: Server;
    server.close_first = close_first;
    server.answer = answer;
    server.listener = Net.socket(Net.AF_INET, .SOCK_STREAM, .TCP);
    if Net.bind(server.listener, "127.0.0.1", 0) != 0 || Net.listen(server.listener, 8) != 0 die("can't listen on loopback");
    Net.set_blocking(server.listener, false);
    server.port = bound_port(server.listener);
    thread: Thread;
    thread_init(*thread, serve);
    thread.data = *server;
    thread_start(*thread);
    result, out, err := run_command(get_command_line_arguments()[0], mode, tprint("http://127.0.0.1:%/x", server.port), dest, capture_and_return_output = true);
    atomic_add(*server.stop, 1);
    thread_is_done(*thread, -1);
    thread_deinit(*thread);
    Net.close_and_reset(*server.listener);
    return result.exit_code, tprint("%1%2", out, err), server.connections;
}

bound_port :: (s: Net.Socket) -> u16 {
    address: Net.sockaddr_in;
    length: Net.socklen_t = size_of(Net.sockaddr_in);
    if Net.getsockname(s, cast(*Net.sockaddr) *address, *length) != 0 die("getsockname failed");
    return (address.sin_port >> 8) | (address.sin_port << 8);
}

count_of :: (text: string, part: string) -> int {
    n := 0;
    found, _, rest := split_from_left(text, part);
    while found {
        n += 1;
        found, _, rest = split_from_left(rest, part);
    }
    return n;
}

main :: () {
    args := get_command_line_arguments();
    if args.count == 4 {
        // One case. `download` and `fetch_and_unpack` exit with 1 and a message if they fail.
        url, dest := args[2], args[3];
        if args[1] == "offline" { set_offline(); download(url, dest); }
        else if args[1] == "wrong_sum" fetch_and_unpack(url, "0000000000000000000000000000000000000000000000000000000000000000", dest, tprint("%.unpacked", dest));
        else download(url, dest);
        return;
    }

    Net.socket_init();
    scratch := tprint("%/.build/download_check_files", get_working_directory());
    make_directory_if_it_does_not_exist(scratch, recursive = true);
    dest := tprint("%/file", scratch);
    clear :: () #expand { file_delete(dest); file_delete(tprint("%.part", dest)); }

    // A connection that fails, then one that works: it gets there, whole.
    clear();
    code, output, connections := run_case("get", dest, close_first = 2);
    check(code == 0, "the third connection answers, so it succeeds", output);
    check(connections == 3, tprint("connections: %, want 3", connections), output);
    check(count_of(output, "trying again") == 2, "it said so, twice", output);
    body, read_ok := read_entire_file(dest, log_errors = false);
    check(read_ok && body == BODY, "the file arrived", body);

    // Every connection fails: it gives up after three, with the connection's error.
    clear();
    code, output, connections = run_case("get", dest, close_first = 100);
    check(code != 0, "three failed connections are a failure", output);
    check(connections == 3, tprint("gave up after % connections, want 3", connections), output);
    check(contains(output, "error: GET"), "the error names the request", output);
    check(!file_exists(dest), "no file");

    // An answer isn't a failed connection: it isn't asked again, even a 500.
    clear();
    code, output, connections = run_case("get", dest, answer = .SERVER_ERROR);
    check(code != 0 && contains(output, "HTTP 500"), "a 500 is a failure", output);
    check(connections == 1, tprint("connections: %, want 1", connections), output);

    // A retry can't hide a checksum failure: after one failed connection the file arrives, doesn't match, and that ends it.
    clear();
    code, output, connections = run_case("wrong_sum", dest, close_first = 1);
    check(code != 0 && contains(output, "sha256 mismatch"), "the wrong checksum is a failure", output);
    check(connections == 2, tprint("connections: %, want 2: the mismatch fetches nothing again", connections), output);
    check(!file_exists(dest), "the file that didn't match is gone");

    // Offline never connects, so there's nothing to try again.
    clear();
    code, output, connections = run_case("offline", dest);
    check(code != 0 && contains(output, "offline"), "offline refuses", output);
    check(connections == 0, tprint("connections: %, want 0", connections), output);
    check(!contains(output, "trying again"), "and tried nothing again", output);

    if failures { print("% FAILED\n", failures); exit(1); }
    print("ALL PASSED\n");
}

#if OS == .WINDOWS {
    SetEnvironmentVariableA :: (name: *u8, value: *u8) -> s32 #foreign kernel32_for_test;
    kernel32_for_test :: #system_library "kernel32";
    set_offline :: () { SetEnvironmentVariableA("JAI_LIBS_OFFLINE", "1"); }
} else {
    Posix :: #import "POSIX";
    set_offline :: () { Posix.setenv("JAI_LIBS_OFFLINE", "1", 1); }
}
