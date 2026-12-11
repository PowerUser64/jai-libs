// A small program for tests/processes.jai to run as a real child process, built by the tests with jaic, so the same
// checks run on every platform with no outside tools. Its standard handles are used directly, unbuffered, so a closed
// pipe is seen at the very write that hits it. The first argument says what to do.
#import "Basic";
#import "String";
#import "File";
#import "System";
#load "../../module.jai";   // as part of this program, for what it reads of its environment and for its Io
#if OS != .WINDOWS POSIX :: #import "POSIX";

WRITE_FAILED :: 7;

main :: () {
    args := get_command_line_arguments();
    if args.count < 2 fail("no command");
    rest := array_view(args, 2);
    if args[1] == {
        case "args";
            for rest out(tprint("[%]\n", it));
        case "exit";
            exit(number(rest[0]));
        case "both";
            out("to-out\n");
            err("to-err\n");
        case "fail-noisily";
            err("first line\nsecond line\n");
            exit(number(rest[0]));
        case "gen";
            // Exactly `n` lines of 50 bytes.
            line := "0123456789012345678901234567890123456789012345678\n";
            builder: String_Builder;
            for 1..1024 append(*builder, line);
            block := builder_to_string(*builder);
            lines_left := number(rest[0]);
            while lines_left > 0 {
                n := min(lines_left, 1024);
                out(string.{n * line.count, block.data});
                lines_left -= n;
            }
        case "yes";
            // Writes until the reader goes away. On Linux and macOS that's SIGPIPE; on Windows the write fails.
            while true out("y\n");
        case "cat";
            copy_input(-1);
        case "head";
            copy_input(number(rest[0]));
        case "count";
            buffer: [65536] u8;
            bytes, newlines := 0;
            while true {
                n := read_input(buffer.data, buffer.count);
                if n <= 0 break;
                bytes += n;
                for 0..n-1 if buffer[it] == #char "\n" newlines += 1;
            }
            out(tprint("% %\n", bytes, newlines));
        case "env";
            for rest {
                value, found := os_get_env(it);
                out(tprint("%=%\n", it, ifx found then value else "<unset>"));
            }
        case "env-all";
            for os_env_list() out(tprint("%\n", it));
        case "cwd";
            out(tprint("%\n", get_working_directory()));
        case "program";
            out(tprint("%\n", get_path_of_running_executable()));
        case "sleep";
            sleep_milliseconds(cast(s32) number(rest[0]));
        case "stderr-of-a-child";
            // What this program's own stderr gets from a command it runs, for a test to look at from outside.
            c := cmd(args[0], "fail-noisily", "0");
            if rest[0] == "captured" c.stderr = CAPTURE;
            result, error := run(c);
            if error fail(error);
        case "crash";
            // What the system does to a process on an access violation, by the shortest way: Jai's checks would catch a null pointer.
            #if OS == .WINDOWS TerminateProcess(cast(*void) -1, 0xC000_0005);
            else c_kill(c_getpid(), 11);
        case "big-stderr";
            buffer := talloc_string(number(rest[0]));
            memset(buffer.data, #char "e", buffer.count);
            err(buffer);
        case "beat";
            // Adds a byte to a file every few milliseconds, for `ms`: anyone can see from outside whether it's alive.
            beat(rest[0], number(rest[1]));
        case "tree";
            // A process with a child of its own that holds this one's pipes, as `npm run x`, `make` or `cmd /c` have.
            c := cmd(args[0], "beat", rest[0], rest[1]);
            c.stdout = INHERIT;
            c.stderr = INHERIT;
            _, error := run(c);
            if error fail(error);
        case "tree-with-a-job";
            // Starts a background job, then waits to be signalled or killed. It's in a group of its own, so it escapes a
            // kill of this process's group on Unix, holding this one's stderr. Inner job objects die with outer ones.
            // Whoever started the tests may have left these ignored (`tests &` in a script), which is what stays then.
            #if OS != .WINDOWS for s32.[1, 2, 3, 15] c_signal(it, null);
            program := ifx rest.count > 3 then rest[3] else args[0];
            c := cmd(program, "beat", rest[0], rest[1]);
            c.stdin = ifx rest.count > 4 then INHERIT else NULL_DEVICE;
            c.stdout = INHERIT;
            c.stderr = INHERIT;
            #if OS != .WINDOWS { if rest.count > 2 write_entire_file(rest[2], tprint("%", c_getpid())); }
            job, error := start(c);
            if error fail(error);
            sleep_milliseconds(60000);
        case "leave-behind";
            // Starts something that outlives this process, holding its stderr, and ends at once, as a daemon's starter does.
            c := cmd(args[0], "beat", rest[0], rest[1]);
            c.stdin = NULL_DEVICE;
            c.stdout = NULL_DEVICE;
            c.stderr = INHERIT;
            job, error := start(c);
            if error fail(error);
        case "leave-behind-holding-stdout";
            // The same with stdout, which the test captures. The first thing written is this process's number.
            #if OS != .WINDOWS write_entire_file(rest[2], tprint("%", c_getpid()));
            c := cmd(args[0], "beat", rest[0], rest[1]);
            c.stdin = NULL_DEVICE;
            job, error := start(c);
            if error fail(error);
        case "late-stderr";
            // Writes to stderr some time from now, and only then says it's still alive. A closed stderr would end it first.
            sleep_milliseconds(number(rest[1]));
            err("late\n");
            write_entire_file(rest[0], "alive");
        case "daemon-writing-to-stderr";
            // Ends at once, leaving the above behind.
            c := cmd(args[0], "late-stderr", rest[0], rest[1]);
            c.stdin = NULL_DEVICE;
            c.stdout = NULL_DEVICE;
            job, error := start(c);
            if error fail(error);
            err("early\n");
        case "run-big-stderr";
            // Stderr from a command run in the plain way: what's written has to get there, however slow the reader.
            _, error := run(cmd(args[0], "big-stderr", rest[0]));
            if error fail(error);
        case "catch-and-wait";
            // A program with Extensions/Io's handler, whose job is in a group of its own.
            Io.catch_interrupts();
            c := cmd(args[0], "sleep", "20000");
            if rest[0] == "stopped" c = cmd("sh", "-c", "kill -STOP $$");
            if rest[0] == "draining" c = cmd("sh", "-c", "\"$0\" sleep-taking-interrupts 20000 & exit 0", args[0]);
            result: Shell_Result;
            error: string;
            began := current_time_monotonic();
            write_string("READY\n");
            if rest[0] == "timeout" {
                c.timeout_ms = 60000;
                result, error = run(c);
            } else {
                job, start_error := start(c, capture_output = rest[0] == "draining");
                if start_error fail(start_error);
                result, error = wait(*job);
            }
            write_string(tprint("% % % %\n", result.status, result.signal, Io.interrupted(), ifx to_milliseconds(current_time_monotonic() - began) < 10000 then "in time" else "late"));
            // The flag is still set now, and that's no reason to stop what comes next, such as cleaning up.
            c = cmd(args[0], "sleep", "300");
            c.timeout_ms = 60000;
            result, error = run(c);
            write_string(tprint("afterwards [%]\n", error));
        case "read-the-terminal";
            // A job with no stdin of its own, on a terminal.
            c := cmd("sh", "-c", "read x; echo got=[$x]");
            if rest[0] == "timeout" c.timeout_ms = 20000;
            if rest[0] == "foreground" c.foreground = true;
            write_string("READY\n");
            job, error := start(c);
            if error fail(error);
            result, wait_error := wait(*job);
            write_string(tprint("% [%]\n", result.status, wait_error));
        case "change-the-terminal";
            // A job that changes the terminal's modes is stopped by the system, whatever its stdin.
            c := cmd("stty", "-echo");
            c.stdin = INHERIT;
            write_string("READY\n");
            job, error := start(c);
            if error fail(error);
            result, wait_error := wait(*job);
            write_string(tprint("% %\n", result.status, contains(wait_error, "set `foreground`")));
        case "sleep-taking-interrupts";
            // A shell starts `command &` with SIGINT ignored, which is exactly what this mustn't be.
            #if OS != .WINDOWS c_signal(2, null);
            sleep_milliseconds(number(rest[0]));
        case "stopped-by-hand";
            // The signal a terminal would send, sent by hand. With no terminal it's only a stop.
            c := cmd("sh", "-c", "kill -TTOU $$");
            c.timeout_ms = 1000;
            result, error := run(c);
            out(tprint("%\n", result.status));
        case "stopped-job-then-signalled";
            // A job stopped, and this program signalled, with a subreaper taking the job over when this ends.
            #if OS != .WINDOWS for s32.[1, 2, 3, 15] c_signal(it, null);
            write_entire_file(rest[1], tprint("%", c_getpid_any()));
            c := cmd("sh", "-c", tprint("echo $$ > '%'; kill -STOP $$", rest[0]));
            c.stdin = NULL_DEVICE;
            job, error := start(c);
            if error fail(error);
            sleep_milliseconds(60000);
        case "second-stage-needs-terminal";
            // The first stage just runs. The second is the one the terminal stops.
            a := cmd("sh", "-c", "sleep 30");
            b := cmd("stty", "-echo");
            b.stdin = INHERIT;
            write_string("READY\n");
            job, error := start(a | b);
            if error fail(error);
            result, wait_error := wait(*job);
            write_string(tprint("% %\n", result.status, result.stages[1].status));
            write_string(tprint("[%]\n", wait_error));
        case "one-stage-stopped";
            // Only the first is stopped, so the second is only killed for it.
            write_string("READY\n");
            job, error := start(cmd("sh", "-c", "kill -TTOU $$") | cmd("sh", "-c", "sleep 30"));
            if error fail(error);
            result, wait_error := wait(*job);
            write_string(tprint("% %\n", result.status, result.stages[1].status));
        case "grandchild-needs-terminal";
            // What's stopped isn't this program's child, which is waiting for it.
            c := cmd("sh", "-c", "stty -echo </dev/tty; echo finished");
            c.timeout_ms = 1500;
            write_string("READY\n");
            result, error := run(c);
            write_string(tprint("% [%]\n", result.status, error));
        case "handlers-left-alone";
            #if OS != .WINDOWS {
                // A handler with flags that can't be set through signal(), an ignored signal, and one left at its default.
                ours: POSIX.sigaction_t;
                ours.sa_sigaction = cast(type_of(ours.sa_sigaction)) noted;
                ours.sa_flags = cast(s32) POSIX.SA_SIGINFO;
                POSIX.sigaction(POSIX.SIGINT, *ours, null);
                ignored: POSIX.sigaction_t;
                ignored.sa_handler = cast(type_of(ignored.sa_handler)) cast(*void) 1;
                POSIX.sigaction(POSIX.SIGHUP, *ignored, null);
                before_int, before_hup: POSIX.sigaction_t;
                POSIX.sigaction(POSIX.SIGINT, null, *before_int);
                POSIX.sigaction(POSIX.SIGHUP, null, *before_hup);
                job, error := start(cmd(args[0], "exit", "0"));
                if error fail(error);
                wait(*job);
                after_int, after_hup, after_term: POSIX.sigaction_t;
                POSIX.sigaction(POSIX.SIGINT, null, *after_int);
                POSIX.sigaction(POSIX.SIGHUP, null, *after_hup);
                POSIX.sigaction(POSIX.SIGTERM, null, *after_term);
                out(tprint("int % % hup % term %\n",
                    cast(*void) after_int.sa_sigaction == cast(*void) before_int.sa_sigaction, after_int.sa_flags == before_int.sa_flags,
                    cast(*void) after_hup.sa_handler == cast(*void) 1,
                    cast(*void) after_term.sa_handler != null));
            }
        case "many-jobs-then-a-tree";
            // More jobs, one after another, than there are places for groups to be remembered.
            #if OS != .WINDOWS for s32.[1, 2, 3, 15] c_signal(it, null);
            for 1..1100 {
                job, error := start(cmd(args[0], "exit", "0"));
                if error fail(error);
                wait(*job);
            }
            write_entire_file(rest[2], tprint("%", c_getpid_any()));
            c := cmd(args[0], "beat", rest[0], rest[1]);
            c.stdin = NULL_DEVICE;
            job, error := start(c);
            if error fail(error);
            sleep_milliseconds(60000);
        case "stop-in-a-job";
            // Its job stops itself, as something held by a debugger is, and says where it is; this then waits to be signalled.
            #if OS != .WINDOWS for s32.[1, 2, 3, 15] c_signal(it, null);
            write_entire_file(rest[1], tprint("%", c_getpid_any()));
            c := cmd("sh", "-c", tprint("echo $$ > '%'; kill -STOP $$", rest[0]));
            c.stdin = NULL_DEVICE;
            job, error := start(c);
            if error fail(error);
            sleep_milliseconds(60000);
        case "timeout-reading-stdin";
            // A Jai stage reading this program's stdin, which never ends, with a timeout on the pipeline.
            pass :: (line: string) -> string { return line; }
            p := to_pipeline(map_lines(pass));
            p.timeout_ms = number(rest[0]);
            began := current_time_monotonic();
            result, error := run(p);
            out(tprint("% %\n", result.status, ifx to_milliseconds(current_time_monotonic() - began) < 3000 then "in time" else "late"));
        case "process-group";
            #if OS != .WINDOWS out(tprint("%\n", c_getpgrp()));
        case "process-group-and-input";
            #if OS != .WINDOWS {
                copy_input(-1);
                out(tprint("%\n", c_getpgrp()));
            }
        case "stdin-through-a-filter";
            // A Jai stage first in a pipeline with no stdin set reads this program's own.
            shout :: (line: string) -> string { return to_upper_copy(line,, temp); }
            text, error := output(to_pipeline(map_lines(shout)));
            if error fail(error);
            out(tprint("%\n", text));
        case;
            fail(tprint("unknown command %", args[1]));
    }
}

beat :: (path: string, ms: s32) {
    began := current_time_monotonic();
    file, error := os_open_write(path, true);
    if error fail(error);
    while to_milliseconds(current_time_monotonic() - began) < ms {
        os_write_all(file, ".".data, 1);
        sleep_milliseconds(20);
    }
}

#if OS != .WINDOWS {
    noted :: (signal: s32, info: *POSIX.siginfo_t, context_: *void) #c_call {}
    c_getpid_any :: () -> s32 { return c_getpid(); }
} else {
    c_getpid_any :: () -> s32 { return 0; }
}

number :: (s: string) -> s32 {
    n, ok := string_to_int(s);
    if !ok fail(tprint("not a number: %", s));
    return cast(s32) n;
}

fail :: (message: string) {
    err(tprint("child: %\n", message));
    exit(99);
}

out :: (text: string) {
    if !write_handle(1, text) exit(WRITE_FAILED);
}

err :: (text: string) {
    write_handle(2, text);
}

// Copies stdin to stdout, up to `limit` bytes if it isn't negative.
copy_input :: (limit: int) {
    buffer: [65536] u8;
    left := limit;
    while left != 0 {
        want := ifx left < 0 then buffer.count else min(left, buffer.count);
        n := read_input(buffer.data, want);
        if n <= 0 break;
        out(string.{n, buffer.data});
        if left > 0 left -= n;
    }
}

#if OS == .WINDOWS {
    kernel32 :: #system_library "kernel32";
    GetStdHandle :: (which: u32) -> *void #foreign kernel32;
    ReadFile :: (h: *void, buffer: *void, count: u32, got: *u32, overlapped: *void) -> s32 #foreign kernel32;
    WriteFile :: (h: *void, buffer: *void, count: u32, wrote: *u32, overlapped: *void) -> s32 #foreign kernel32;
    TerminateProcess :: (h: *void, code: u32) -> s32 #foreign kernel32;

    read_input :: (buffer: *u8, count: int) -> int {
        got: u32;
        if !ReadFile(GetStdHandle(cast,no_check(u32) -10), buffer, cast(u32) count, *got, null) return 0;
        return got;
    }

    write_handle :: (which: int, text: string) -> bool {
        h := GetStdHandle(cast,no_check(u32) (ifx which == 1 then -11 else -12));
        done := 0;
        while done < text.count {
            wrote: u32;
            if !WriteFile(h, text.data + done, cast(u32) (text.count - done), *wrote, null) return false;
            done += wrote;
        }
        return true;
    }
} else {
    libc :: #system_library "libc";
    c_read :: (fd: s32, buffer: *void, count: u64) -> s64 #foreign libc "read";
    c_write :: (fd: s32, buffer: *void, count: u64) -> s64 #foreign libc "write";
    c_getpgrp :: () -> s32 #foreign libc "getpgrp";
    c_getpid :: () -> s32 #foreign libc "getpid";
    c_kill :: (pid: s32, signal: s32) -> s32 #foreign libc "kill";
    c_signal :: (signal: s32, handler: *void) -> *void #foreign libc "signal";

    read_input :: (buffer: *u8, count: int) -> int {
        return c_read(0, buffer, cast(u64) count);
    }

    write_handle :: (which: int, text: string) -> bool {
        done := 0;
        while done < text.count {
            n := c_write(cast(s32) which, text.data + done, cast(u64) (text.count - done));
            if n < 0 return false;
            done += n;
        }
        return true;
    }
}
