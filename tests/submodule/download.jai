// What tools/build_common.jai's `download` tries again, and what it doesn't: no answer, an answer of 502, 503 or
// 504, and nothing else. And that a server which stops sending can't hold it up for ever. A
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
Tls :: #import "Extensions/Tls";
#load "../../tools/build_common.jai";

BODY :: "hello";
How :: enum {
    WHOLE;
    BREAKS_OFF;     // closes the connection in the middle of the file
    STOPS;          // sends nothing more from there, and leaves the connection open
    SLOWLY;         // a byte every half second
}
ALWAYS :: 100;   // more than it ever asks

Server :: struct {
    listener: Net.Socket;
    port: u16;
    tls_port: s64;
    close_first: int;       // connections to close unanswered, as a failed connection
    status: int;            // what it answers instead of the file,
    status_first: int;      // to this many connections after those
    no_page: bool;          // says that more comes with that status, and sends nothing
    silent: bool;           // never answers at all
    how: How;               // how the file comes
    certificate, key: string;   // for serve_tls
    left_open: [..] Net.Socket;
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
        if server.silent { array_add(*server.left_open, client); continue; }
        if n < server.close_first + server.status_first {
            send_text(client, tprint("HTTP/1.1 % Refused\r\nContent-Length: %\r\nConnection: close\r\n\r\n", server.status, ifx server.no_page then 1000 else 0));
            if server.no_page { array_add(*server.left_open, client); continue; }
        } else {
            send_text(client, tprint("HTTP/1.1 200 OK\r\nContent-Length: %\r\nConnection: close\r\n\r\n", BODY.count));
            if #complete server.how == {
                case .WHOLE;      send_text(client, BODY);
                case .BREAKS_OFF; send_text(client, slice(BODY, 0, 2));
                case .STOPS;      send_text(client, slice(BODY, 0, 2)); array_add(*server.left_open, client); continue;
                case .SLOWLY;     for 0..BODY.count-1 { sleep_milliseconds(500); send_text(client, slice(BODY, it, 1)); }
            }
        }
        Net.close_and_reset(*client);
    }
    return 0;
}

send_text :: (client: Net.Socket, text: string) { Net.send(client, text.data, xx text.count, cast(Net.MSG) 0); }

// A server whose certificate nobody signed. It counts the connections, and has the file for whoever trusts the certificate.
serve_tls :: (thread: *Thread) -> s64 {
    Io.io_run((server: *Server) {
        config: Tls.Tls_Config;
        config.certificate_chain_pem = server.certificate;
        config.private_key_pem = server.key;
        if Tls.tls_config_init(*config).kind != .NONE die("the test's certificate can't be used");
        listener, error := Io.tcp_listen("127.0.0.1:0");
        if error != .NONE die("can't listen on loopback");
        address := Io.local_address(listener);
        atomic_write(*server.tls_port, cast(s64) address.port);
        while !atomic_read(*server.stop) {
            stream: Io.Tcp_Stream;
            Io.with_deadline(20, #code { stream, error = Io.accept(listener); });
            if error != .NONE continue;
            atomic_add(*server.connections, 1);
            Io.with_deadline(5000, #code {
                secure, refused := Tls.tls_accept(*config, Io.reader_of(stream), Io.writer_of(stream));
                if refused.kind == .NONE {
                    request: [4096] u8;
                    have := 0;
                    while have < request.count && !contains(string.{have, request.data}, "\r\n\r\n") {
                        got, failed := Tls.read(secure, array_view(request, have));
                        if failed != .NONE || got <= 0 break;
                        have += got;
                    }
                    Tls.write(secure, tprint("HTTP/1.1 200 OK\r\nContent-Length: %\r\nConnection: close\r\n\r\n%", BODY.count, BODY));
                    Tls.close(secure);
                }
            });
            Io.close(stream);
        }
        Io.close(listener);
    }, cast(*Server) thread.data);
    return 0;
}

failures := 0;
check :: (ok: bool, what: string, output := "") {
    print("%  %\n", ifx ok then "ok  " else "FAIL", what);
    if ok return;
    failures += 1;
    if output print("%\n", output);
}

// No case takes this long, unless `download` waits for something that never comes.
TOO_LONG_MS :: 45_000;

// Runs one case against a new server: this program again, in `mode`. The exit code, what it printed, and how many
// connections it made.
run_case :: (mode: string, dest: string, close_first := 0, status := 0, status_first := 0, no_page := false, silent := false, how := How.WHOLE) -> code: s32, output: string, connections: s64 {
    server: Server;
    server.close_first = close_first;
    server.status = status;
    server.status_first = status_first;
    server.no_page = no_page;
    server.silent = silent;
    server.how = how;
    server.listener = Net.socket(Net.AF_INET, .SOCK_STREAM, .TCP);
    if Net.bind(server.listener, "127.0.0.1", 0) != 0 || Net.listen(server.listener, 8) != 0 die("can't listen on loopback");
    Net.set_blocking(server.listener, false);
    server.port = bound_port(server.listener);
    thread: Thread;
    thread_init(*thread, serve);
    thread.data = *server;
    thread_start(*thread);
    code, output := run_itself(mode, tprint("http://127.0.0.1:%/x", server.port), dest);
    atomic_add(*server.stop, 1);
    thread_is_done(*thread, -1);
    thread_deinit(*thread);
    for * server.left_open Net.close_and_reset(it);
    Net.close_and_reset(*server.listener);
    return code, output, server.connections;
}

run_itself :: (mode: string, url: string, dest: string) -> code: s32, output: string {
    result, out, err, too_long := run_command(get_command_line_arguments()[0], mode, url, dest, capture_and_return_output = true, timeout_ms = TOO_LONG_MS);
    if too_long return -1, tprint("%1%2\nstill waiting after % ms, so it was stopped", out, err, TOO_LONG_MS);
    return result.exit_code, tprint("%1%2", out, err);
}

run_tls_case :: (dest: string) -> code: s32, output: string, connections: s64 {
    server: Server;
    folder := tprint("%self_signed", #filepath);
    server.certificate = read_entire_file(tprint("%/certificate.pem", folder));
    server.key = read_entire_file(tprint("%/key.pem", folder));
    thread: Thread;
    thread_init(*thread, serve_tls);
    thread.data = *server;
    thread_start(*thread);
    while !atomic_read(*server.tls_port) sleep_milliseconds(5);
    code, output := run_itself("get", tprint("https://127.0.0.1:%/x", server.tls_port), dest);
    atomic_add(*server.stop, 1);
    thread_is_done(*thread, -1);
    thread_deinit(*thread);
    return code, output, server.connections;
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
    // The servers here may write to a client that has given up, which mustn't end the test. `download` runs as it would elsewhere.
    ignore_broken_pipes(args.count != 4);
    if args.count == 4 {
        // One case. `download` and `fetch_and_unpack` exit with 1 and a message if they fail.
        url, dest := args[2], args[3];
        if args[1] == "offline" { set_offline(); download(url, dest); }
        else if args[1] == "wrong_sum" fetch_and_unpack(url, "0000000000000000000000000000000000000000000000000000000000000000", dest, tprint("%.unpacked", dest));
        else {
            if args[1] == "impatient" download_silence_ms = 2000;
            download(url, dest);
        }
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

    // A server behind the one that answers was away, then wasn't: it gets there, whole.
    for status: int.[502, 503, 504] {
        clear();
        code, output, connections = run_case("get", dest, status = status, status_first = 2);
        check(code == 0, tprint("a % twice, then the file, so it succeeds", status), output);
        check(connections == 3, tprint("connections: %, want 3", connections), output);
        check(count_of(output, tprint("HTTP %, trying again", status)) == 2, "it said so, twice", output);
        body, read_ok = read_entire_file(dest, log_errors = false);
        check(read_ok && body == BODY, "the file arrived", body);

        // It stays away: it gives up after three, and says what the answer was.
        clear();
        code, output, connections = run_case("get", dest, status = status, status_first = ALWAYS);
        check(code != 0 && contains(output, "error: GET") && contains(output, tprint("HTTP %\n", status)), tprint("a % three times is a failure", status), output);
        check(connections == 3, tprint("gave up after % connections, want 3", connections), output);
        check(!file_exists(dest), "no file");
    }

    // Failed connections and such answers count together.
    clear();
    code, output, connections = run_case("get", dest, close_first = 1, status = 504, status_first = ALWAYS);
    check(code != 0 && contains(output, "HTTP 504"), "a failed connection, then a 504 each time, is a failure", output);
    check(connections == 3, tprint("gave up after % connections, want 3", connections), output);

    // Any other answer is final, even a 500.
    for status: int.[400, 403, 404, 429, 500, 501, 505] {
        clear();
        code, output, connections = run_case("get", dest, status = status, status_first = ALWAYS);
        check(code != 0 && contains(output, tprint("HTTP %", status)), tprint("a % is a failure", status), output);
        check(connections == 1, tprint("connections: %, want 1", connections), output);
        check(!file_exists(dest), "no file");
    }

    // The status decides, without the page that should come with it.
    clear();
    code, output, connections = run_case("get", dest, status = 503, status_first = 2, no_page = true);
    check(code == 0, "a 503 whose page never comes, twice, then the file", output);
    check(connections == 3, tprint("connections: %, want 3", connections), output);
    clear();
    code, output, connections = run_case("get", dest, status = 404, status_first = ALWAYS, no_page = true);
    check(code == 1 && contains(output, "HTTP 404"), "a 404 whose page never comes is a failure", output);
    check(connections == 1, tprint("connections: %, want 1", connections), output);

    // A server that sends nothing for too long. With 2 s for that here, a file that takes longer in all still arrives.
    clear();
    code, output, connections = run_case("impatient", dest, how = .SLOWLY);
    body, read_ok = read_entire_file(dest, log_errors = false);
    check(code == 0 && read_ok && body == BODY, "a file that comes slowly, over longer than that", output);
    clear();
    code, output, connections = run_case("impatient", dest, silent = true);
    check(code == 1 && contains(output, "timed out"), "a server that never answers is a failure", output);
    check(connections == 3, tprint("connections: %, want 3", connections), output);

    // Once the file has begun to come, it isn't asked for again.
    for how: How.[.STOPS, .BREAKS_OFF] {
        clear();
        code, output, connections = run_case("impatient", dest, how = how);
        check(code == 1 && contains(output, "error: GET"), tprint("a file that % in the middle is a failure", how), output);
        check(connections == 1, tprint("connections: %, want 1", connections), output);
        check(!file_exists(dest) && !file_exists(tprint("%.part", dest)), "no file, and no part of one");
    }

    // A certificate that nobody signed.
    clear();
    code, output, connections = run_tls_case(dest);
    check(code == 1 && contains(output, "TLS with 127.0.0.1") && contains(output, "certificate verification failed"), "a certificate that doesn't check out is a failure", output);
    check(connections == 1, tprint("connections: %, want 1", connections), output);
    check(!file_exists(dest), "no file");
    // That server is fine but for that. Windows and macOS ask the system instead of this file.
    #if OS == .LINUX {
        clear();
        Posix.setenv("SSL_CERT_FILE", temp_c_string(tprint("%self_signed/certificate.pem", #filepath)), 1);
        code, output, connections = run_tls_case(dest);
        Posix.unsetenv("SSL_CERT_FILE");
        body, read_ok = read_entire_file(dest, log_errors = false);
        check(code == 0 && read_ok && body == BODY, "the same server, once its certificate is trusted", output);
        check(connections == 1, tprint("connections: %, want 1", connections), output);
    }

    // A retry can't hide a checksum failure: after one failed connection the file arrives, doesn't match, and that ends it.
    clear();
    code, output, connections = run_case("wrong_sum", dest, close_first = 1);
    check(code != 0 && contains(output, "sha256 mismatch"), "the wrong checksum is a failure", output);
    check(connections == 2, tprint("connections: %, want 2: the mismatch fetches nothing again", connections), output);
    check(!file_exists(dest), "the file that didn't match is gone");
    clear();
    code, output, connections = run_case("wrong_sum", dest, status = 504, status_first = 1);
    check(code != 0 && contains(output, "sha256 mismatch"), "nor can one after a 504", output);
    check(connections == 2, tprint("connections: %, want 2", connections), output);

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
    ignore_broken_pipes :: (ignore: bool) {}   // no such signal
} else {
    Posix :: #import "POSIX";
    set_offline :: () { Posix.setenv("JAI_LIBS_OFFLINE", "1", 1); }
    ignore_broken_pipes :: (ignore: bool) { Posix.signal(Posix.SIGPIPE, ifx ignore then Posix.SIG_IGN else Posix.SIG_DFL); }
}
