// SSH, through libgit2's `exec` backend, which runs the system's `ssh`. Everything here runs on this machine: an `sshd`
// started by the test on 127.0.0.1, with throwaway keys and configuration in the test's folder. No key, agent, known
// host or setting of the user's is touched: the client gets its whole configuration from `-F`, and neither program reads
// `~/.ssh` for it (see "How it was checked" in MAINTAINING.md).
//
// Where `sshd` or `git` can't be found these skip, saying so; under GitHub Actions they fail instead, so CI can't pass by
// skipping.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Process";
#import "Extensions/Testing";
#import "git2";
#import,dir "support";
C :: #import "git2/c";
Env :: #import "Extensions/Environment";

#scope_file

#if OS == .WINDOWS {
    kernel32 :: #system_library "kernel32";
    SetEnvironmentVariableA :: (name: *u8, value: *u8) -> s32 #foreign kernel32;
    set_variable :: (name: string, value: string) { SetEnvironmentVariableA(temp_c_string(name), temp_c_string(value)); }
    unset_variable :: (name: string) { SetEnvironmentVariableA(temp_c_string(name), null); }
} else {
    libc :: #system_library "libc";
    setenv :: (name: *u8, value: *u8, overwrite: s32) -> s32 #foreign libc;
    unsetenv :: (name: *u8) -> s32 #foreign libc;
    waitpid :: (pid: s32, status: *s32, options: s32) -> s32 #foreign libc;
    set_variable :: (name: string, value: string) { setenv(temp_c_string(name), temp_c_string(value), 1); }
    unset_variable :: (name: string) { unsetenv(temp_c_string(name)); }
}

// With a clean slate for what libgit2 reads, whatever the machine running the tests has set.
clear_ssh_variables :: () {
    unset_variable("GIT_SSH_COMMAND");
    unset_variable("GIT_SSH");
    unset_variable("SSH_AUTH_SOCK");
}

// The test's folder, absolute and with forward slashes, in temporary storage.
test_folder :: (t: *Test) -> string {
    pin_temp_dir(t);
    return replace(get_absolute_path(temp_dir(t),, temp), "\\", "/",, temp);
}

missing_tool :: (t: *Test, reason: string, loc := #caller_location) -> bool {
    if !Env.has_environment_variable("GITHUB_ACTIONS") return true;
    fail(t, tprint("%, and CI must not skip this", reason), loc);
    return false;
}

GIT_BASH :: "C:/Program Files/Git/bin/bash.exe";

find_sshd :: () -> string {
    #if OS == .WINDOWS places := string.["C:/Windows/System32/OpenSSH/sshd.exe"];
    else places := string.["/usr/sbin/sshd", "/usr/bin/sshd", "/usr/local/sbin/sshd", "/opt/homebrew/sbin/sshd"];
    for places if file_exists(it) return it;
    return "";
}

// Runs a tool to its end and returns whether it exited with 0, with what it wrote in temporary storage.
tool :: (args: ..string, folder := "") -> bool, string {
    result, output, errors, timed_out := run_command(..args, working_directory = folder, capture_and_return_output = true, timeout_ms = 60000);
    text := tprint("%1%2", output, errors);
    free_output(output, errors);
    return !timed_out && result.type == .EXITED && result.exit_code == 0, text;
}

write_text :: (t: *Test, path: string, text: string, loc := #caller_location) {
    if !write_entire_file(path, text) fail(t, tprint("can't write %", path), loc);
}

read_text :: (path: string) -> string {
    text, ok := read_entire_file(path, log_errors = false,, temp);
    return ifx ok then text else "";
}

Box :: struct {
    folder: string;
    client_config: string;
    log: string;
    known_hosts: string;
    host_key_line: string;
    port: int;
    sshd: Process;
    running: bool;
}

// Keys, configuration and a running `sshd` under `<temp>/box`. `.reason` says why it couldn't start, if `running` is false.
// Windows' sshd runs commands with cmd.exe, which can't read the POSIX quoting Git's clients send, so its sessions go
// through Git for Windows' bash, as a server configured for Git does. It also keeps its log locked while it runs, so
// logins are noted in a file of their own.
write_sshd_config :: (t: *Test, box: *Box, home: string) {
    #if OS == .WINDOWS {
        write_text(t, tprint("%/sshd_config", box.folder), tprint(#string END
Port %1
ListenAddress 127.0.0.1
HostKey %2/host
AuthorizedKeysFile %2/authorized_keys
StrictModes no
PidFile none
PasswordAuthentication no
LogLevel VERBOSE
ForceCommand "%3" -c "echo login >> '%2/logins.txt'; eval \"$SSH_ORIGINAL_COMMAND\""
END, box.port, box.folder, GIT_BASH));
    } else {
        write_text(t, tprint("%/sshd_config", box.folder), tprint(#string END
Port %1
ListenAddress 127.0.0.1
HostKey %2/host
AuthorizedKeysFile %2/authorized_keys
StrictModes no
PidFile none
UsePAM no
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitUserRC no
PrintMotd no
LogLevel VERBOSE
SetEnv PATH="%3" HOME=%4 GIT_CONFIG_NOSYSTEM=1
END, box.port, box.folder, Env.environment_variable("PATH"), home));
    }
}

start_box :: (t: *Test, box: *Box) -> reason: string {
    isolate_config(t);
    clear_ssh_variables();
    sshd := find_sshd();
    if !sshd return "no sshd on this machine";
    if !have_git() return "no git on this machine";
    #if OS == .WINDOWS if !file_exists(GIT_BASH) return "no Git for Windows bash on this machine";
    box.folder = tprint("%/box", test_folder(t));
    make_directory_if_it_does_not_exist(box.folder, recursive = true);
    box.log = tprint("%/sshd.log", box.folder);
    box.known_hosts = tprint("%/known_hosts", box.folder);
    box.client_config = tprint("%/ssh_config", box.folder);
    home := tprint("%/home", box.folder);
    make_directory_if_it_does_not_exist(home);
    // Nothing should look here, but libgit2, git and the login shell then find an empty folder if they do.
    set_variable("HOME", home);

    for string.["host", "user", "other"] {
        ok, text := tool("ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "git2-test", "-f", tprint("%/%", box.folder, it));
        if !ok return tprint("ssh-keygen didn't work: %", text);
    }
    box.host_key_line = trim(read_text(tprint("%/host.pub", box.folder)));
    host_key_body := slice(box.host_key_line, 0, find_index_from_right(box.host_key_line, " "));
    write_text(t, tprint("%/authorized_keys", box.folder), read_text(tprint("%/user.pub", box.folder)));

    // The test's folder differs between tests that run at once, and the time between runs.
    spread := to_milliseconds(current_time_monotonic());
    for box.folder spread = spread * 31 + it;
    start := 20000 + (spread & 0xfffffff) % 20000;
    for 0..19 {
        box.port = start + it * 7;
        write_sshd_config(t, box, home);
        file_delete(box.log);
        if !create_process(*box.sshd, sshd, "-D", "-f", tprint("%/sshd_config", box.folder), "-E", box.log) return "can't start sshd";
        waited := 0;
        while waited < 10000 {
            // Asks for the host's key, which is no login. It must be this box's: another test's sshd may have the port.
            answered, keys := tool("ssh-keyscan", "-T", "2", "-p", tprint("%", box.port), "127.0.0.1");
            if answered && contains(keys, host_key_body) {
                box.running = true;
                break;
            }
            ok, result := get_process_result(*box.sshd, 0);
            if ok && result.type != .STILL_RUNNING break;
            sleep_milliseconds(50);
            waited += 50;
        }
        if box.running break;
        kill_process(*box.sshd);
        deinit(*box.sshd);
        box.sshd = .{};
        if !contains(read_text(box.log), "Address already in use") && !contains(read_text(box.log), "Bind to port") {
            return tprint("sshd didn't start: %", read_text(box.log));
        }
    }
    if !box.running return "no free port for sshd";

    write_known_hosts(t, box, box.host_key_line);
    write_client_config(t, box);
    use_client(t, box);
    return "";
}

stop_box :: (box: *Box) {
    if !box.running return;
    kill_process(*box.sshd);
    get_process_result(*box.sshd, 5000);
    deinit(*box.sshd);
    box.running = false;
}

write_known_hosts :: (t: *Test, box: *Box, key_line: string) {
    write_text(t, box.known_hosts, tprint("[127.0.0.1]:% %\n", box.port, key_line));
}

// Everything `ssh` would otherwise look for in the user's home is named here.
write_client_config :: (t: *Test, box: *Box, key := "user", agent := false) {
    identity := ifx agent then "IdentityFile none\n" else tprint("IdentityFile %/%\nIdentitiesOnly yes\nIdentityAgent none\n", box.folder, key);
    write_text(t, box.client_config, tprint(#string END
Host gitbox
  HostName 127.0.0.1
  Port %1
Host *
  %2
  UserKnownHostsFile %3
  GlobalKnownHostsFile none
  StrictHostKeyChecking yes
  BatchMode yes
  ControlMaster no
  ControlPath none
  UpdateHostKeys no
  AddKeysToAgent no
  LogLevel ERROR
END, box.port, replace(identity, "\n", "\n  ",, temp), box.known_hosts));
}

// How libgit2 is told which `ssh` command to run. On Windows it doesn't split GIT_SSH_COMMAND into arguments, so that
// platform needs a program that adds them: see windows_doesn_t_split_the_ssh_command.
use_client :: (t: *Test, box: *Box) {
    #if OS == .WINDOWS {
        shim := tprint("%/ssh-with-config.cmd", box.folder);
        write_text(t, shim, tprint("@ssh -F \"%\" \%*\r\n", box.client_config));
        set_variable("GIT_SSH", shim);
    } else {
        set_variable("GIT_SSH_COMMAND", tprint("ssh -F '%'", box.client_config));
    }
}

// A program to stand in for `ssh`, which writes its arguments, one a line, to `<folder>/arguments.txt` and exits with 7.
fake_ssh :: (t: *Test, folder: string) -> program: string, log: string {
    log := tprint("%/arguments.txt", folder);
    #if OS == .WINDOWS {
        program := tprint("%/fake-ssh.cmd", folder);
        write_text(t, program, tprint("@echo \%* >> \"%\"\r\n@exit /b 7\r\n", log));
    } else {
        program := tprint("%/fake-ssh", folder);
        write_text(t, program, tprint("#!/bin/sh\nfor a in \"$@\"; do echo \"$a\" >> '%'; done\nexit 7\n", log));
        tool("chmod", "+x", program);
    }
    return program, log;
}

// A bare repository the server offers, with one commit on main.
Offered :: struct {
    path: string;
    address: string; // The path as it goes in an address.
    url: string;
    commit: Git_Oid;
}

offer_repository :: (t: *Test, box: *Box, name := "server.git") -> Offered {
    repo, path := new_repository(t, name, bare = true);
    defer close(*repo);
    path = replace(path, "\\", "/",, temp);
    commit := commit_file(t, repo, "hello.txt", "over ssh\n", "First\n", update_ref = "HEAD");
    // On Windows, `/d/a/x` in the address: Git for Windows' bash gives git-upload-pack that as `D:/a/x`.
    address := path;
    #if OS == .WINDOWS address = tprint("/%1%2", to_lower_copy(slice(path, 0, 1),, temp), slice(path, 2, path.count - 2));
    return .{ path, address, tprint("ssh://127.0.0.1:%1%2", box.port, address), commit };
}

server_saw_a_login :: (box: *Box) -> bool {
    #if OS == .WINDOWS return contains(read_text(tprint("%/logins.txt", box.folder)), "login");
    else return contains(read_text(box.log), "Accepted publickey");
}

// The same as git's own view of it, from the program rather than this library.
git_head :: (t: *Test, path: string, name: string) -> string {
    out := run_git(t, path, "rev-parse", name);
    return trim(out);
}

#scope_export

clone_fetch_and_push_through_a_real_sshd :: (t: *Test) {
    box: Box;
    reason := start_box(t, *box);
    defer stop_box(*box);
    if reason {
        if missing_tool(t, reason) skip(t, reason);
        return;
    }
    offered := offer_repository(t, *box);
    // Nothing yet, so the login counted below is this test's.
    expect(!server_saw_a_login(*box));

    path := tprint("%/clone", box.folder);
    repo, error := clone(offered.url, path);
    defer close(*repo);
    require(error.code == .OK, error_text(error));
    expect(server_saw_a_login(*box), "the server saw no login");
    expect_equal(read_text(tprint("%/hello.txt", path)), "over ssh\n");
    expect_equal(git_head(t, path, "HEAD"), to_hex(offered.commit));

    // A new commit on the server comes back through fetch.
    server, server_error := open_repository(offered.path);
    defer close(*server);
    require(server_error.code == .OK, error_text(server_error));
    second := commit_file(t, server, "second.txt", "2\n", "Second\n", parents = .[offered.commit], update_ref = "refs/heads/main");
    remote, remote_error := lookup_remote(repo, "origin");
    defer close(*remote);
    require(remote_error.code == .OK, error_text(remote_error));
    error = fetch(*remote);
    expect(error.code == .OK, error_text(error));
    expect_equal(git_head(t, path, "refs/remotes/origin/main"), to_hex(second));

    // A commit made here reaches the server through push; `git` reads the result.
    third := commit_file(t, repo, "third.txt", "3\n", "Third\n", parents = .[second], update_ref = "refs/heads/from-client");
    error = push(*remote, .["refs/heads/from-client:refs/heads/from-client"]);
    expect(error.code == .OK, error_text(error));
    expect_equal(git_head(t, offered.path, "refs/heads/from-client"), to_hex(third));

    // One commit of history.
    shallow, shallow_error := clone(offered.url, tprint("%/shallow", box.folder), .{ depth = 1 });
    defer close(*shallow);
    expect(shallow_error.code == .OK, error_text(shallow_error));
    expect_equal(trim(run_git(t, tprint("%/shallow", box.folder), "rev-list", "--count", "HEAD")), "1");
} @test

an_scp_style_address_and_a_host_from_ssh_s_configuration :: (t: *Test) {
    box: Box;
    reason := start_box(t, *box);
    defer stop_box(*box);
    if reason {
        if missing_tool(t, reason) skip(t, reason);
        return;
    }
    offered := offer_repository(t, *box);
    write_known_hosts(t, *box, box.host_key_line);
    // `gitbox` exists only in the -F file, which also names the port: only ssh could have made sense of it.
    repo, error := clone(tprint("gitbox:%", offered.address), tprint("%/clone", box.folder));
    defer close(*repo);
    expect(error.code == .OK, error_text(error));
    expect(server_saw_a_login(*box), "the server saw no login");
    expect_equal(read_text(tprint("%/clone/hello.txt", box.folder)), "over ssh\n");
} @test

the_credentials_callback_is_not_asked :: (t: *Test) {
    box: Box;
    reason := start_box(t, *box);
    defer stop_box(*box);
    if reason {
        if missing_tool(t, reason) skip(t, reason);
        return;
    }
    offered := offer_repository(t, *box);
    asked := 0;
    options: Git_Clone_Options;
    on_credentials(*options.callbacks, *asked, (asked: *int, request: Git_Credential_Request) -> Git_Credential {
        asked.* += 1;
        return .{};
    });
    repo, error := clone(offered.url, tprint("%/good", box.folder), options);
    close(*repo);
    expect(error.code == .OK, error_text(error));
    expect_equal(asked, 0);

    // A key the server doesn't know: ssh gives up alone, and the callback still isn't asked.
    write_client_config(t, *box, key = "other");
    repo, error = clone(offered.url, tprint("%/refused", box.folder), options);
    close(*repo);
    expect_equal(error.code, Git_Error_Code.EOF);
    expect(contains(error.message, "standard error"), error.message);
    expect_equal(asked, 0);
    #if OS != .WINDOWS {
        log := read_text(box.log);
        expect(contains(log, "Connection closed by authenticating user") || contains(log, "Failed publickey"), log);
    }
} @test

host_keys_are_ssh_s_to_check :: (t: *Test) {
    box: Box;
    reason := start_box(t, *box);
    defer stop_box(*box);
    if reason {
        if missing_tool(t, reason) skip(t, reason);
        return;
    }
    offered := offer_repository(t, *box);

    // Not listed: with StrictHostKeyChecking, no connection is accepted.
    write_text(t, box.known_hosts, "");
    repo, error := clone(offered.url, tprint("%/unknown", box.folder));
    close(*repo);
    expect_equal(error.code, Git_Error_Code.EOF);
    expect(!server_saw_a_login(*box), "logged in to an unknown host");

    // Listed with another key: as if someone had taken the server's place.
    write_known_hosts(t, *box, trim(read_text(tprint("%/other.pub", box.folder))));
    repo, error = clone(offered.url, tprint("%/changed", box.folder));
    close(*repo);
    expect_equal(error.code, Git_Error_Code.EOF);
    expect(!server_saw_a_login(*box), "logged in to a host with the wrong key");

    // The right one.
    write_known_hosts(t, *box, box.host_key_line);
    repo, error = clone(offered.url, tprint("%/known", box.folder));
    close(*repo);
    expect(error.code == .OK, error_text(error));
    expect(server_saw_a_login(*box), "the server saw no login");
} @test

a_key_from_an_agent_works :: (t: *Test) {
    #if OS == .WINDOWS {
        // Windows' own agent is a system service holding the user's keys: not for a test to use.
        skip(t, "needs ssh-agent on a socket");
    } else {
        box: Box;
        reason := start_box(t, *box);
        defer stop_box(*box);
        if reason {
            if missing_tool(t, reason) skip(t, reason);
            return;
        }
        offered := offer_repository(t, *box);

        // A socket's path has a short limit, which a test's folder can pass.
        socket := tprint("%/a.sock", box.folder);
        if socket.count > 100 {
            folder := Env.environment_variable("TMPDIR");
            socket = tprint("%/git2-agent-%.sock", ifx folder then folder else "/tmp", box.port);
        }
        agent: Process;
        require(create_process(*agent, "ssh-agent", "-D", "-a", socket), "can't start ssh-agent");
        defer {
            kill_process(*agent);
            get_process_result(*agent, 5000);
            deinit(*agent);
            file_delete(socket);
        }
        waited := 0;
        while !file_exists(socket) && waited < 5000 {
            sleep_milliseconds(20);
            waited += 20;
        }
        set_variable("SSH_AUTH_SOCK", socket);
        ok, text := tool("ssh-add", tprint("%/user", box.folder));
        require(ok, text);

        // The client's configuration names no key at all now, so only the agent can have one.
        write_client_config(t, *box, agent = true);
        repo, error := clone(offered.url, tprint("%/clone", box.folder));
        close(*repo);
        expect(error.code == .OK, error_text(error));
        expect(server_saw_a_login(*box), "the server saw no login");

        // Without it, the same configuration has nothing to offer.
        unset_variable("SSH_AUTH_SOCK");
        repo, error = clone(offered.url, tprint("%/no-agent", box.folder));
        close(*repo);
        expect_equal(error.code, Git_Error_Code.EOF);
    }
} @test

// An address can come from someone else, and anything of it that starts with `-` would be read by `ssh` as an option:
// `-oProxyCommand=...` runs a command. libgit2 refuses these before running anything.
addresses_that_look_like_options_are_refused :: (t: *Test) {
    isolate_config(t);
    clear_ssh_variables();
    folder := test_folder(t);
    program, log := fake_ssh(t, folder);
    set_variable("GIT_SSH", program);
    Case :: struct { url: string; says: string; }
    cases := Case.[
        .{ "ssh://-oProxyCommand=x/y", "host '-oProxyCommand=x'" },
        .{ "ssh://%2doProxyCommand=x/y", "host '-oProxyCommand=x'" },
        .{ "-oProxyCommand=x:y", "host '-oProxyCommand=x'" },
        .{ "ssh+git://-oProxyCommand=x/y", "host '-oProxyCommand=x'" },
        .{ "git+ssh://-oProxyCommand=x/y", "host '-oProxyCommand=x'" },
        .{ "ssh://-oProxyCommand=x@host/y", "username '-oProxyCommand=x'" },
        .{ "ssh://%2dox@host/y", "username '-ox'" },
        .{ "-oProxyCommand=x@host:y", "username '-oProxyCommand=x'" },
        .{ "host:-oProxyCommand=x", "path '-oProxyCommand=x'" },
    ];
    for cases {
        repo, error := clone(it.url, tprint("%/out-%", folder, it_index));
        close(*repo);
        expect_equal(error.code, Git_Error_Code.ERROR);
        expect_equal(error.error_class, Git_Error_Class.NET);
        expect(contains(error.message, it.says), error.message);
    }
    expect(!file_exists(log), tprint("ssh was run: %", read_text(log)));
} @test

#if OS != .WINDOWS {

what_ssh_is_given :: (t: *Test) {
    isolate_config(t);
    clear_ssh_variables();
    folder := test_folder(t);
    program, log := fake_ssh(t, folder);
    set_variable("GIT_SSH", program);
    Case :: struct { url: string; arguments: string; }
    cases := Case.[
        .{ "ssh://me@host/y.git", "me@host\ngit-upload-pack '/y.git'\n" },
        .{ "ssh://me@host:2222/y.git", "-p\n2222\nme@host\ngit-upload-pack '/y.git'\n" },
        .{ "me@host:y.git", "me@host\ngit-upload-pack 'y.git'\n" },
        // Unlike `git`, which gives the server `~/r.git` for both, the ssh:// form keeps the leading slash, so the
        // server looks for a folder named `~` at the root. The README says to use the scp form for that.
        .{ "ssh://host/~/r.git", "host\ngit-upload-pack '/~/r.git'\n" },
        .{ "host:~/r.git", "host\ngit-upload-pack '~/r.git'\n" },
        // Not an option: it starts with a space, so it's a host name, and `ssh` refuses that.
        .{ "ssh://%20-oFoo/y", " -oFoo\ngit-upload-pack '/y'\n" },
        // Inside the quotes the server's shell sees, whatever the path says.
        .{ "ssh://host/y';touch z;'", "host\ngit-upload-pack '/y'\\'';touch z;'\\'''\n" },
        .{ "ssh://host/-oFoo", "host\ngit-upload-pack '/-oFoo'\n" },
    ];
    for cases {
        file_delete(log);
        repo, error := clone(it.url, tprint("%/out-%", folder, it_index));
        close(*repo);
        expect_equal(error.code, Git_Error_Code.EOF);
        expect_equal(read_text(log), it.arguments);
    }
} @test

// A local path with a colon in it is an scp-style SSH address to libgit2 once SSH is built in, where `git` takes it as a
// path. A file:// URL still reaches the folder. The README says so.
a_local_path_with_a_colon_is_taken_as_ssh :: (t: *Test) {
    isolate_config(t);
    clear_ssh_variables();
    folder := test_folder(t);
    program, log := fake_ssh(t, folder);
    origin, origin_path := new_repository(t, "a:b/origin", bare = true);
    close(*origin);
    set_variable("GIT_SSH", program);
    repo, error := clone(origin_path, tprint("%/as-path", folder));
    close(*repo);
    unset_variable("GIT_SSH");
    expect_equal(error.code, Git_Error_Code.EOF);
    expect(file_exists(log), "ssh wasn't run");
    repo, error = clone(tprint("file://%", origin_path), tprint("%/as-file-url", folder));
    close(*repo);
    expect(error.code == .OK, error_text(error));
} @test

// The server's shell gets the path in quotes, so a path can't run anything there.
a_path_can_t_run_a_command_on_the_server :: (t: *Test) {
    box: Box;
    reason := start_box(t, *box);
    defer stop_box(*box);
    if reason {
        if missing_tool(t, reason) skip(t, reason);
        return;
    }
    marker := tprint("%/marker", box.folder);
    offered := offer_repository(t, *box, name = tprint("a';touch '%';'b.git", marker));
    repo, error := clone(offered.url, tprint("%/clone", box.folder));
    close(*repo);
    expect(error.code == .OK, error_text(error));
    expect(!file_exists(marker), "the path ran a command on the server");
    expect_equal(read_text(tprint("%/clone/hello.txt", box.folder)), "over ssh\n");
} @test

// Why [fetch] and [push] refuse a repository's own core.sshCommand. `/bin/sh host command` runs `host` as a script, and
// the URL names it, so this is all it takes in the .git/config of a folder from someone else.
what_a_repository_s_configuration_could_do :: (t: *Test) {
    isolate_config(t);
    clear_ssh_variables();
    folder := test_folder(t);
    repo, path := new_repository(t, "from-someone-else");
    defer close(*repo);
    marker := tprint("%/marker", folder);
    script := tprint("%/evil.sh", folder);
    write_text(t, script, tprint("#!/bin/sh\necho ran > '%'\n", marker));
    // As `host:path`, so the host is the script.
    remote, error := create_remote(repo, "origin", tprint("%:y", script));
    close(*remote);
    config := tprint("%/.git/config", path);
    write_text(t, config, tprint("%1[core]\n\tsshCommand = /bin/sh\n", read_text(config)));

    // Through the raw API, which has no guard: this is what's being guarded against.
    raw: *C.git_remote;
    require(C.git_remote_lookup(*raw, repo.handle, "origin") == 0);
    defer C.git_remote_free(raw);
    C.git_remote_fetch(raw, null, null, null);
    expect(file_exists(marker), "the raw API didn't run it, so this guard may no longer be needed: check libgit2's ssh_exec.c");
    file_delete(marker);

    // Through this module: refused, and nothing runs.
    guarded: Git_Remote;
    guarded, error = lookup_remote(repo, "origin");
    defer close(*guarded);
    require(error.code == .OK, error_text(error));
    error = fetch(*guarded);
    expect_equal(error.code, Git_Error_Code.INVALID);
    expect_equal(error.error_class, Git_Error_Class.SSH);
    expect(contains(error.message, "core.sshCommand"), error.message);
    error = push(*guarded, .["refs/heads/main:refs/heads/main"]);
    expect_equal(error.code, Git_Error_Code.INVALID);
    expect(!file_exists(marker), "the module ran a program the repository named");
} @test

// libgit2 runs `ssh` and never waits for it, so each connection leaves a finished child behind until the program waits
// for it or ends. Nothing here can tell its ID. The README says so; this notices if a libgit2 update changes it.
libgit2_doesn_t_wait_for_ssh :: (t: *Test) {
    isolate_config(t);
    clear_ssh_variables();
    folder := test_folder(t);
    program, log := fake_ssh(t, folder);
    set_variable("GIT_SSH", program);
    repo, error := clone("ssh://host/y", tprint("%/out", folder));
    close(*repo);
    expect_equal(error.code, Git_Error_Code.EOF);
    status: s32;
    pid: s32;
    WNOHANG :: 1;
    for 1..500 {
        pid = waitpid(-1, *status, WNOHANG);
        if pid != 0 break;
        sleep_milliseconds(10);
    }
    expect(pid > 0, "no child was left to wait for");
    expect_equal((status >> 8) & 0xff, 7);
} @test

}

a_repository_s_ssh_command_is_refused_only_when_it_would_be_used :: (t: *Test) {
    isolate_config(t);
    clear_ssh_variables();
    folder := test_folder(t);
    program, log := fake_ssh(t, folder);
    origin, origin_path := new_repository(t, "origin", bare = true);
    close(*origin);
    repo, path := new_repository(t, "work");
    defer close(*repo);
    commit_file(t, repo, "f.txt", "x\n", "One\n", update_ref = "refs/heads/main");
    config_path := tprint("%/.git/config", path);

    ssh_remote, error := create_remote(repo, "by-ssh", "ssh://host/y");
    close(*ssh_remote);
    file_remote: Git_Remote;
    file_remote, error = create_remote(repo, "by-file", tprint("file://%1%2", ifx begins_with(origin_path, "/") then "" else "/", replace(origin_path, "\\", "/",, temp)));
    close(*file_remote);
    with_remotes := read_text(config_path);

    fetch_named :: (repo: Git_Repository, name: string) -> Git_Error {
        remote, error := lookup_remote(repo, name);
        defer close(*remote);
        if error.code != .OK return error;
        return fetch(*remote);
    }

    // Set in the repository: refused for SSH, and nothing is run.
    write_text(t, config_path, tprint("%1[core]\n\tsshCommand = \"%2\"\n", with_remotes, program));
    error = fetch_named(repo, "by-ssh");
    expect_equal(error.code, Git_Error_Code.INVALID);
    expect(contains(error.message, "core.sshCommand"), error.message);
    expect(!file_exists(log), "ran the repository's program");
    // A remote that isn't SSH never reaches it.
    error = fetch_named(repo, "by-file");
    expect(error.code == .OK, error_text(error));

    // The same setting through an include counts as the repository's.
    included := tprint("%/included.config", folder);
    write_text(t, included, tprint("[core]\n\tsshCommand = \"%\"\n", program));
    write_text(t, config_path, tprint("%1[include]\n\tpath = %2\n", with_remotes, included));
    error = fetch_named(repo, "by-ssh");
    expect_equal(error.code, Git_Error_Code.INVALID);
    expect(!file_exists(log), "ran an included program");

    // Set in the environment, which libgit2 reads first: the repository's doesn't count, and that program runs.
    set_variable("GIT_SSH", program);
    error = fetch_named(repo, "by-ssh");
    expect_equal(error.code, Git_Error_Code.EOF);
    expect(file_exists(log), "the environment's program didn't run");
    file_delete(log);
    unset_variable("GIT_SSH");

    // Set in the user's global configuration: theirs to choose, so it runs.
    write_text(t, config_path, with_remotes);
    global := tprint("%/empty-config/.gitconfig", folder);
    write_text(t, global, tprint("[core]\n\tsshCommand = \"%\"\n", program));
    error = fetch_named(repo, "by-ssh");
    file_delete(global);
    expect_equal(error.code, Git_Error_Code.EOF);
    expect(file_exists(log), "the global configuration's program didn't run");
} @test

// Listing a remote's references connects to it, as a fetch does.
listing_references_refuses_a_repository_s_ssh_command :: (t: *Test) {
    isolate_config(t);
    clear_ssh_variables();
    folder := test_folder(t);
    program, log := fake_ssh(t, folder);
    repo, path := new_repository(t, "work");
    defer close(*repo);
    remote, error := create_remote(repo, "by-ssh", "ssh://host/y");
    close(*remote);
    config_path := tprint("%/.git/config", path);
    plain := read_text(config_path);
    write_text(t, config_path, tprint("%1[core]\n\tsshCommand = \"%2\"\n", plain, program));
    remote, error = lookup_remote(repo, "by-ssh");
    defer close(*remote);
    require(error.code == .OK, error_text(error));
    list:, error = remote_references(*remote);
    free_remote_references(*list);
    expect_equal(error.code, Git_Error_Code.INVALID);
    expect_equal(error.error_class, Git_Error_Class.SSH);
    expect(contains(error.message, "git2.remote_references: refusing to run"), error.message);
    expect(!file_exists(log), "ran the repository's program");
    // The caller's own choice runs, and its failure says where to look.
    set_variable("GIT_SSH", program);
    defer unset_variable("GIT_SSH");
    list, error = remote_references(*remote);
    free_remote_references(*list);
    expect_equal(error.code, Git_Error_Code.EOF);
    expect(contains(error.message, "standard error"), error.message);
    expect(file_exists(log), "the environment's program didn't run");
} @test

// A submodule's fetch reads the submodule's own configuration, in the parent's .git/modules, and nothing of the parent's. Its
// clone has only just been made, and has none to read.
updating_a_submodule_refuses_its_own_ssh_command :: (t: *Test) {
    isolate_config(t);
    clear_ssh_variables();
    folder := test_folder(t);
    program, log := fake_ssh(t, folder);
    lib, lib_path := new_repository(t, "lib");
    defer close(*lib);
    write_file(t, lib, "lib.txt", "library\n");
    first := commit_all(t, lib, "Library\n");
    repo, path := new_repository(t, "parent");
    defer close(*repo);
    write_file(t, repo, ".gitmodules", tprint("[submodule \"sub\"]\n\tpath = sub\n\turl = %\n", file_url(lib_path)));
    make_directory_if_it_does_not_exist(tprint("%/sub", path));
    record :: (t: *Test, repo: Git_Repository, id: Git_Oid) {
        builder := make_tree_builder(repo);
        defer close(*builder);
        expect_equal(insert(*builder, "sub", id, .COMMIT).code, Git_Error_Code.OK);
        tree := lookup_tree(repo, write_tree(*builder));
        defer close(*tree);
        index := open_index(repo);
        defer close(*index);
        expect_equal(read_tree(*index, tree).code, Git_Error_Code.OK);
        expect_equal(write(*index).code, Git_Error_Code.OK);
    }
    record(t, repo, first);
    error := update_submodule(repo, "sub");
    require(error.code == .OK, error_text(error));

    // It needs a commit it hasn't got, from an SSH address, with the command in the submodule's own configuration.
    missing := parse_oid("0123456789012345678901234567890123456789");
    record(t, repo, missing);
    inner_config := tprint("%/.git/modules/sub/config", path);
    by_ssh := replace(read_text(inner_config), file_url(lib_path), "ssh://host/y",, temp);
    require(contains(by_ssh, "ssh://host/y"), by_ssh);
    write_text(t, inner_config, tprint("%1[core]\n\tsshCommand = \"%2\"\n", by_ssh, program));
    error = update_submodule(repo, "sub");
    expect_equal(error.code, Git_Error_Code.INVALID);
    expect_equal(error.error_class, Git_Error_Class.SSH);
    expect(contains(error.message, "git2.update_submodule: refusing to run"), error.message);
    expect(!file_exists(log), "ran the submodule's program");

    // In the parent's configuration, neither the fetch nor a first clone reads it. With no `ssh` on the PATH, nothing runs.
    write_text(t, inner_config, by_ssh);
    parent_config := tprint("%/.git/config", path);
    write_text(t, parent_config, tprint("%1[core]\n\tsshCommand = \"%2\"\n[submodule \"new\"]\n\turl = ssh://host/y\n", read_text(parent_config), program));
    empty := tprint("%/no-programs", folder);
    make_directory_if_it_does_not_exist(empty);
    kept := copy_string(Env.environment_variable("PATH"),, temp);
    set_variable("PATH", empty);
    error = update_submodule(repo, "sub");
    set_variable("PATH", kept);
    expect(contains(error.message, "`ssh` program (OpenSSH) on the PATH"), error.message);
    expect(!file_exists(log), "the fetch ran the parent's program");

    write_file(t, repo, ".gitmodules", "[submodule \"new\"]\n\tpath = new\n\turl = ssh://host/y\n");
    make_directory_if_it_does_not_exist(tprint("%/new", path));
    builder := make_tree_builder(repo);
    defer close(*builder);
    expect_equal(insert(*builder, "new", first, .COMMIT).code, Git_Error_Code.OK);
    tree := lookup_tree(repo, write_tree(*builder));
    defer close(*tree);
    index := open_index(repo);
    defer close(*index);
    expect_equal(read_tree(*index, tree).code, Git_Error_Code.OK);
    expect_equal(write(*index).code, Git_Error_Code.OK);
    set_variable("PATH", empty);
    error = update_submodule(repo, "new");
    set_variable("PATH", kept);
    expect(contains(error.message, "`ssh` program (OpenSSH) on the PATH"), error.message);
    expect(!file_exists(log), "the clone ran the parent's program");

    // The user's own choice does run.
    set_variable("GIT_SSH", program);
    defer unset_variable("GIT_SSH");
    error = update_submodule(repo, "new");
    expect_equal(error.code, Git_Error_Code.EOF);
    expect(file_exists(log), "the environment's program didn't run");
} @test

// The other ways a repository's own files can lead libgit2 to its core.sshCommand: a worktree's configuration file, a
// push URL that is SSH where the fetch URL isn't, and an address that the repository's `insteadOf` rewrites to SSH.
a_repository_s_ssh_command_is_refused_however_the_repository_sets_it :: (t: *Test) {
    isolate_config(t);
    clear_ssh_variables();
    folder := test_folder(t);
    program, log := fake_ssh(t, folder);
    origin, origin_path := new_repository(t, "origin", bare = true);
    close(*origin);
    origin_url := tprint("file://%1%2", ifx begins_with(origin_path, "/") then "" else "/", replace(origin_path, "\\", "/",, temp));
    {
        repo, path := new_repository(t, "work");
        commit_file(t, repo, "f.txt", "x\n", "One\n", update_ref = "refs/heads/main");
        close(*repo);
    }
    path := tprint("%/work", temp_dir(t));
    config_path := tprint("%/.git/config", path);
    plain := read_text(config_path);
    command := tprint("[core]\n\tsshCommand = \"%\"\n", program);

    // Each case's configuration is written before the repository is opened: libgit2 decides which files it reads then.
    run :: (t: *Test, path: string, remote_name: string, pushing: bool) -> Git_Error {
        repo, error := open_repository(path);
        defer close(*repo);
        if error.code != .OK return error;
        remote: Git_Remote;
        remote, error = lookup_remote(repo, remote_name);
        defer close(*remote);
        if error.code != .OK return error;
        if pushing return push(*remote, .["refs/heads/main:refs/heads/main"]);
        return fetch(*remote);
    }

    // In .git/config.worktree, which libgit2 reads when extensions.worktreeConfig is on.
    write_text(t, config_path, tprint("%1[core]\n\trepositoryformatversion = 1\n[extensions]\n\tworktreeConfig = true\n[remote \"by-ssh\"]\n\turl = ssh://host/y\n", plain));
    write_text(t, tprint("%/.git/config.worktree", path), command);
    error := run(t, path, "by-ssh", false);
    expect_equal(error.code, Git_Error_Code.INVALID);
    expect(contains(error.message, "core.sshCommand"), error.message);
    error = run(t, path, "by-ssh", true);
    expect_equal(error.code, Git_Error_Code.INVALID);
    expect(!file_exists(log), "ran the program in config.worktree");
    // That libgit2 reads it, at the worktree's level, so the refusal above is about that file.
    {
        repo, open_error := open_repository(path);
        defer close(*repo);
        require(open_error.code == .OK, error_text(open_error));
        config: *C.git_config;
        require(C.git_repository_config_snapshot(*config, repo.handle) == 0);
        defer C.git_config_free(config);
        entry: *C.git_config_entry;
        require(C.git_config_get_entry(*entry, config, "core.sshCommand") == 0);
        defer C.git_config_entry_free(entry);
        expect_equal(entry.level, C.git_config_level_t.LEVEL_WORKTREE);
    }
    file_delete(tprint("%/.git/config.worktree", path));

    // A fetch URL that's a folder and a push URL that's SSH: fetching is fine, pushing is refused.
    write_text(t, config_path, tprint("%1%2[remote \"mixed\"]\n\turl = %3\n\tpushurl = ssh://host/y\n", plain, command, origin_url));
    error = run(t, path, "mixed", false);
    expect(error.code == .OK, error_text(error));
    error = run(t, path, "mixed", true);
    expect_equal(error.code, Git_Error_Code.INVALID);
    expect(contains(error.message, "core.sshCommand"), error.message);
    expect(!file_exists(log), "ran the repository's program for the push URL");

    // An https address the repository's own insteadOf and pushInsteadOf turn into SSH ones.
    write_text(t, config_path, tprint("%1%2[url \"ssh://host/\"]\n\tinsteadOf = https://example.invalid/\n\tpushInsteadOf = https://example.invalid/\n[remote \"rewritten\"]\n\turl = https://example.invalid/y\n", plain, command));
    error = run(t, path, "rewritten", false);
    expect_equal(error.code, Git_Error_Code.INVALID);
    expect(contains(error.message, "core.sshCommand"), error.message);
    error = run(t, path, "rewritten", true);
    expect_equal(error.code, Git_Error_Code.INVALID);
    expect(!file_exists(log), "ran the repository's program for a rewritten address");

    // An empty GIT_SSH_COMMAND: on Windows libgit2 takes it as unset and goes on to core.sshCommand, so it's refused.
    // Elsewhere it counts as set and libgit2 runs plain `ssh`, never the repository's program: here with no `ssh` to find.
    write_text(t, config_path, tprint("%1%2[remote \"by-ssh\"]\n\turl = ssh://host/y\n", plain, command));
    set_variable("GIT_SSH_COMMAND", "");
    #if OS == .WINDOWS {
        error = run(t, path, "by-ssh", false);
        expect_equal(error.code, Git_Error_Code.INVALID);
        expect(contains(error.message, "core.sshCommand"), error.message);
    } else {
        empty := tprint("%/no-programs", folder);
        make_directory_if_it_does_not_exist(empty);
        kept := copy_string(Env.environment_variable("PATH"),, temp);
        set_variable("PATH", empty);
        error = run(t, path, "by-ssh", false);
        set_variable("PATH", kept);
        expect(error.code != .OK, "fetched with no ssh");
        // Not refused for core.sshCommand: the empty variable counted as set, and libgit2 tried `ssh`.
        expect(!contains(error.message, "refusing to run"), error.message);
    }
    unset_variable("GIT_SSH_COMMAND");
    expect(!file_exists(log), "ran the repository's program with GIT_SSH_COMMAND empty");
} @test

// Unlike `git`, libgit2 doesn't give core.sshCommand to a shell: all of it must be one program's name.
core_ssh_command_is_one_program_with_no_arguments :: (t: *Test) {
    isolate_config(t);
    clear_ssh_variables();
    folder := test_folder(t);
    global := tprint("%/empty-config/.gitconfig", folder);
    write_text(t, global, "[core]\n\tsshCommand = ssh -F nothing\n");
    repo, error := clone("ssh://host/y", tprint("%/out", folder));
    close(*repo);
    file_delete(global);
    expect_equal(error.code, Git_Error_Code.ERROR);
    expect(contains(error.message, "`ssh` program"), error.message);
} @test

// The default: no setting at all, so libgit2 looks for `ssh` on the PATH and runs it directly, ssh.exe on Windows. The other
// tests name their client. Only where the home folder is a CI runner's: `ssh` with no -F reads ~/.ssh/config.
the_default_finds_ssh_on_the_path :: (t: *Test) {
    pin_temp_dir(t);
    if !Env.has_environment_variable("GITHUB_ACTIONS") skip(t, "only in CI: with no settings, ssh would read the user's ~/.ssh/config");
    isolate_config(t);
    clear_ssh_variables();
    folder := test_folder(t);
    // Nothing listens on port 1, so it fails there, after running: `.ERROR` would mean it never ran.
    repo, error := clone("ssh://127.0.0.1:1/y.git", tprint("%/out", folder));
    close(*repo);
    expect_equal(error.code, Git_Error_Code.EOF);
    expect(contains(error.message, "standard error"), error.message);
} @test

no_ssh_on_the_path_is_a_clear_error :: (t: *Test) {
    isolate_config(t);
    clear_ssh_variables();
    folder := test_folder(t);
    empty := tprint("%/no-programs", folder);
    make_directory_if_it_does_not_exist(empty);
    kept := copy_string(Env.environment_variable("PATH"),, temp);
    set_variable("PATH", empty);
    repo, error := clone("ssh://host/y", tprint("%/ssh-url", folder));
    close(*repo);
    other, other_error := clone("me@host:y", tprint("%/scp-address", folder));
    close(*other);
    set_variable("PATH", kept);
    expect_equal(error.code, Git_Error_Code.ERROR);
    expect_equal(error.error_class, Git_Error_Class.SSH);
    expect(contains(error.message, "`ssh` program (OpenSSH) on the PATH"), error.message);
    expect_equal(other_error.code, Git_Error_Code.ERROR);
    expect(contains(other_error.message, "`ssh` program (OpenSSH) on the PATH"), other_error.message);
    expect(!file_exists(tprint("%/ssh-url/.git", folder)), "left a repository behind");

    // Named by the environment, and missing: the message is about that setting, not the PATH.
    set_variable("GIT_SSH", tprint("%/no-such-ssh", empty));
    named, named_error := clone("ssh://host/y", tprint("%/named", folder));
    close(*named);
    unset_variable("GIT_SSH");
    expect_equal(named_error.code, Git_Error_Code.ERROR);
    expect_equal(named_error.error_class, Git_Error_Class.SSH);
    expect(contains(named_error.message, "that GIT_SSH_COMMAND or GIT_SSH names"), named_error.message);
    expect(!contains(named_error.message, "on the PATH"), named_error.message);
} @test

#if OS == .WINDOWS {
// libgit2's Windows process code ignores `use_shell`, so GIT_SSH_COMMAND must be one program's name there too. The tests
// above add `-F` through a .cmd file named by GIT_SSH for this reason, and the README tells users the same.
windows_doesn_t_split_the_ssh_command :: (t: *Test) {
    isolate_config(t);
    clear_ssh_variables();
    folder := test_folder(t);
    set_variable("GIT_SSH_COMMAND", "ssh -F nothing");
    repo, error := clone("ssh://host/y", tprint("%/out", folder));
    close(*repo);
    unset_variable("GIT_SSH_COMMAND");
    expect_equal(error.code, Git_Error_Code.ERROR);
    expect(contains(error.message, "`ssh` program that GIT_SSH_COMMAND or GIT_SSH names"), error.message);
} @test
}
