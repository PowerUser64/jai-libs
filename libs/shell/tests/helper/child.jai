// A small program for tests/processes.jai to run as a real child process, built by the tests with jaic, so the same
// checks run on every platform with no outside tools. Its standard handles are used directly, unbuffered, so a closed
// pipe is seen at the very write that hits it. The first argument says what to do.
#import "Basic";
#import "String";
#import,dir "../..";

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
            for rest out(tprint("%=%\n", it, ifx has_env(it) then env(it) else "<unset>"));
        case "env-all";
            for shell_env() out(tprint("%\n", it));
        case "cwd";
            out(tprint("%\n", shell_cwd()));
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
            c.stdin = NULL_DEVICE;
            c.stdout = INHERIT;
            c.stderr = INHERIT;
            #if OS != .WINDOWS { if rest.count > 2 write_file(rest[2], tprint("%", c_getpid())); }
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
    while to_milliseconds(current_time_monotonic() - began) < ms {
        append_file(path, ".");
        sleep_milliseconds(20);
    }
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
