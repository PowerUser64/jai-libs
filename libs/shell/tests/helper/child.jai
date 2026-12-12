// A small program for tests/processes.jai to run as a real child process. helper/build_child.jai compiles it along with the
// tests, so the same checks run on every platform with no outside tools. Its standard handles are used directly, unbuffered, so a
// closed pipe is seen at the very write that hits it. The first argument says what to do.
#import "Basic";
#import "String";
#import "File";
#import "System";
#load "../../module.jai";   // as part of this program, for what it reads of its environment and for its Io
#if OS != .WINDOWS Child_POSIX :: #import "POSIX";     // module.jai's files have a POSIX and a libc of their own

WRITE_FAILED :: 7;

main :: () {
    args := get_command_line_arguments();
    if args.count < 2 fail("no command");
    // Nothing of a test that was given up goes on for long: the system ends this process then, and only this one. No test needs one for as long.
    #if OS != .WINDOWS child_alarm(60);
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
            else child_kill(child_getpid(), 11);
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
            #if OS != .WINDOWS for s32.[1, 2, 3, 15] child_signal(it, null);
            program := ifx rest.count > 3 then rest[3] else args[0];
            c := cmd(program, "beat", rest[0], rest[1]);
            c.stdin = ifx rest.count > 4 then INHERIT else NULL_DEVICE;
            c.stdout = INHERIT;
            c.stderr = INHERIT;
            #if OS != .WINDOWS { if rest.count > 2 write_entire_file(rest[2], tprint("%", child_getpid())); }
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
        case "catching-up";
            // What counts as only catching up once the time is up: see [only_catching_up]. Each answer with what it should be.
            check :: (what: string, got: bool, want: bool) { out(tprint("% %\n", what, ifx got == want then "ok" else "WRONG")); }
            p: Pump;
            idle :: (thread: *Thread) -> s64 { sleep_milliseconds(60_000); return 0; }
            thread_init(*p.thread, idle);
            thread_start(*p.thread);
            for Pump_Kind.[.COLLECT, .TEE_TAIL] {
                p.kind = it;
                #if OS == .WINDOWS {
                    // By what it reads, at so many ms past the time.
                    p.reads = 0;
                    p.reads_seen = 0;
                    p.reads_seen_at = 0;
                    check("at once:", only_catching_up(*p, 0), true);
                    check("nothing read for 60 ms:", only_catching_up(*p, 60), false);
                    p.reads += 1;
                    check("something read:", only_catching_up(*p, 100), true);
                    check("and a little later:", only_catching_up(*p, 140), true);
                    check("nothing more since:", only_catching_up(*p, 160), false);
                    p.reads += 1;
                    check("still reading after 300 ms:", only_catching_up(*p, 300), false);
                } else {
                    write_end: Fd;
                    p.input, write_end = os_pipe();
                    check("empty, with a writer:", only_catching_up(*p, 0), false);
                    os_write_all(write_end, "x".data, 1);
                    check("holding data, with a writer:", only_catching_up(*p, 0), false);
                    os_close(*write_end);
                    check("holding data, no writer:", only_catching_up(*p, 1000), true);
                    buffer: [4] u8;
                    os_read(p.input, buffer.data, 4);
                    check("empty, no writer:", only_catching_up(*p, 1000), true);
                    os_close(*p.input);
                }
            }
            p.kind = .FEED;
            read_end: Fd;
            read_end, p.output = os_pipe();
            check("feeding a reader:", only_catching_up(*p, 0), false);
            os_close(*read_end);
            check("feeding nobody:", only_catching_up(*p, 0), OS != .WINDOWS);
            p.kind = .FILTER;
            check("a Jai stage:", only_catching_up(*p, 0), false);
            p.kind = .OPENER;
            check("what starts a process:", only_catching_up(*p, 0), true);
            out("all asked\n");
        case "partly-started";
            // The caller's temporary storage is gone by the time it waits.
            c := cmd(args[0], "exit", "5");
            codes := NewArray(1, int,, temp);
            codes[0] = 5;
            c.ok_exit_codes = codes;
            job, error := start(c | cmd("jai-shell-surely-no-such-program"));
            if error fail(error);
            reset_temporary_storage();
            for 1..20_000 tprint("something else % ", it);
            result, wait_error := wait(*job);
            out(tprint("%\n", wait_error));
        case "asking-on-a-thread";
            // `set -e` is for the whole program. What's asked about on one thread doesn't change it for the others.
            shell_options.exit_on_error = true;
            asker :: (thread: *Thread) -> s64 { succeeds(cmd((cast(*string) thread.data).*, "sleep", "600")); return 0; }
            thread: Thread;
            thread_init(*thread, asker);
            thread.data = *args[0];
            thread_start(*thread);
            sleep_milliseconds(200);
            meanwhile := shell_options.exit_on_error;
            thread_is_done(*thread, -1);
            out(tprint("% %\n", meanwhile, shell_options.exit_on_error));
        case "both-to-my-stdout";
            c := cmd(args[0], "both");
            c.stderr = TO_STDOUT;
            result, error := run(c);
            if error fail(error);
        case "stage-to-my-stdout";
            // A Jai stage writes to this program's stdout, and nobody reads that.
            endless :: (input: *Shell_Reader, output: *Shell_Writer, data: *int) -> string { while write(output, "y\n") {} return ""; }
            a_word :: (input: *Shell_Reader, output: *Shell_Writer, data: *int) -> string { write(output, "hi\n"); return ""; }
            nothing: int;
            p := to_pipeline(stage(endless, *nothing, "endless"));
            #if OS != .WINDOWS {
                if rest[1] == "a word" {
                    // There isn't room for a single byte, and all that the stage has to say is three.
                    p = to_pipeline(stage(a_word, *nothing, "a_word"));
                    filling := talloc_string(4096);
                    memset(filling.data, #char "x", filling.count);
                    os_prepare_stoppable_write(1);
                    while child_write(1, filling.data, 4096) > 0 {}
                    while child_write(1, filling.data, 1) > 0 {}
                    os_give_away(1);
                }
            }
            p.timeout_ms = 300;
            began := current_time_monotonic();
            result, error := run(p);
            write_entire_file(rest[0], tprint("% %", result.status, ifx to_milliseconds(current_time_monotonic() - began) < 4000 then "in time" else "late"));
        case "nothing-in-between";
            // A write of no bytes isn't the end of anything.
            // With pauses, so that the reader is waiting each time: on Windows that's when it's given nothing.
            out("one ");
            sleep_milliseconds(200);
            write_nothing();
            sleep_milliseconds(200);
            out("two\n");
        case "utf-8";
            check :: (what: string, got: bool) { if !got out(tprint("WRONG %\n", what)); }
            for string.["", "plain", "é", "日本", "😀", "\xF4\x8F\xBF\xBF", "\xED\x9F\xBF", "\xE0\xA0\x80"] check(tprint("% is valid", it_index), is_utf8(it));
            for string.["\xFF", "\x80", "a\xC3", "\xC0\xAF", "\xE0\x9F\x80", "\xED\xA0\x80", "\xF4\x90\x80\x80", "\xE6\x97", "\xF0\x9F\x98", "\xC3(", "\xF5\x80\x80\x80"] check(tprint("% isn't valid", it_index), !is_utf8(it));
            check("units", utf16_units("aé日😀") == 5 && utf16_units("") == 0);
            stage: Shell_Stage;
            stage.command = cmd("x", "ok", "\xFF");
            check("an argument", contains(not_utf8(stage), "argument 2"));
            stage.command = cmd("x", "é");
            check("none", not_utf8(stage) == "");
            out("all asked\n");
        case "leave-behind-holding-stdout";
            // The same with stdout, which the test captures. The first thing written is this process's number.
            #if OS != .WINDOWS write_entire_file(rest[2], tprint("%", child_getpid()));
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
            catch_ctrl_c();
            c := cmd(args[0], "sleep", "20000");
            if rest[0] == "stopped" c = cmd("sh", "-c", "kill -STOP $$");
            if rest[0] == "draining" c = cmd("sh", "-c", "\"$0\" sleep-taking-interrupts 20000 & exit 0", args[0]);
            if rest[0] == "named-pipe" c.stdin = from_file(rest[1]);     // which nobody ever writes to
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
            write_string(tprint("% % % %\n", result.status, result.signal, caught_ctrl_c(), ifx to_milliseconds(current_time_monotonic() - began) < 10000 then "in time" else "late"));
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
            #if OS != .WINDOWS child_signal(2, null);
            sleep_milliseconds(number(rest[0]));
        case "stopped-by-hand";
            // The signal a terminal would send, sent by hand. With no terminal it's only a stop.
            c := cmd("sh", "-c", "kill -TTOU $$");
            c.timeout_ms = 1000;
            result, error := run(c);
            out(tprint("%\n", result.status));
        case "stopped-job-then-signalled";
            // A job stopped, and this program signalled, with a subreaper taking the job over when this ends.
            #if OS != .WINDOWS for s32.[1, 2, 3, 15] child_signal(it, null);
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
                ours: Child_POSIX.sigaction_t;
                ours.sa_handler = cast(type_of(ours.sa_handler)) noted;
                ours.sa_flags = SA_SIGINFO;
                Child_POSIX.sigaction(2, *ours, null);
                ignored: Child_POSIX.sigaction_t;
                ignored.sa_handler = cast(type_of(ignored.sa_handler)) cast(*void) 1;
                Child_POSIX.sigaction(1, *ignored, null);
                before_int, before_hup: Child_POSIX.sigaction_t;
                Child_POSIX.sigaction(2, null, *before_int);
                Child_POSIX.sigaction(1, null, *before_hup);
                job, error := start(cmd(args[0], "exit", "0"));
                if error fail(error);
                wait(*job);
                after_int, after_hup, after_term: Child_POSIX.sigaction_t;
                Child_POSIX.sigaction(2, null, *after_int);
                Child_POSIX.sigaction(1, null, *after_hup);
                Child_POSIX.sigaction(15, null, *after_term);
                out(tprint("int % % hup % term %\n",
                    cast(*void) after_int.sa_handler == cast(*void) before_int.sa_handler, after_int.sa_flags == before_int.sa_flags,
                    cast(*void) after_hup.sa_handler == cast(*void) 1,
                    cast(*void) after_term.sa_handler != null));
            }
        case "many-jobs-then-a-tree";
            // More jobs, one after another, than there are places for groups to be remembered.
            #if OS != .WINDOWS for s32.[1, 2, 3, 15] child_signal(it, null);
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
            #if OS != .WINDOWS for s32.[1, 2, 3, 15] child_signal(it, null);
            write_entire_file(rest[1], tprint("%", c_getpid_any()));
            c := cmd("sh", "-c", tprint("echo $$ > '%'; kill -STOP $$", rest[0]));
            c.stdin = NULL_DEVICE;
            job, error := start(c);
            if error fail(error);
            sleep_milliseconds(60000);
        case "lines-to-stderr";
            // `n` numbered lines, and a failure.
            for 1..number(rest[0]) err(tprint("line %\n", it));
            exit(4);
        case "exit-on-error";
            // `set -e`: what's asked about may fail, and what's run may not.
            shell_options.exit_on_error = true;
            out(tprint("asked: %\n", succeeds(cmd(args[0], "exit", "1"))));
            run(cmd(args[0], "exit", "3"));
            out("still here\n");
        case "trace";
            shell_options.trace = true;
            run(cmd(args[0], "args", "a b") | map_lines((line: string) -> string { return line; }));
        case "die";
            die("the reason", number(rest[0]));
        case "echo";
            echo("one", "two  words", "", "end");
            echo();
        case "prompt";
            for 1..3 {
                answer, ok := prompt(tprint("question %? ", it));
                out(tprint("[%] %\n", answer, ok));
            }
        case "colored";
            out(tprint("%|%|%", colored("red", .RED), colored("err", .BOLD, .STDERR), is_terminal(.STDOUT)));
        case "job-reading-stdin";
            // A job with no stdin of its own has this program's, when that's not a terminal.
            job, error := start(cmd(args[0], "cat"), capture_output = true);
            if error fail(error);
            result, wait_error := wait(*job);
            out(tprint("%[%]", result.output, wait_error));
        case "capture-three-ways";
            // For a program started with some of its standard handles closed. The answers go to a file.
            b: String_Builder;
            text, error := output(cmd(args[0], "args", "x"));
            print_to_builder(*b, "[%] [%]\n", text, error);
            c := cmd(args[0], "cat");
            c.stdin = from_text("text");
            text, error = output(c);
            print_to_builder(*b, "[%] [%]\n", text, error);
            c = cmd(args[0], "both");
            c.stderr = CAPTURE;
            result: Shell_Result;
            result, error = capture(c | cmd(args[0], "cat") | sort());
            print_to_builder(*b, "[%] [%] [%]\n", trim(result.output), trim(result.stderr), error);
            // Nothing captured: it writes to this program's own two.
            result, error = run(cmd(args[0], "both"));
            print_to_builder(*b, "[%]\n", error);
            text, error = output(cmd(args[0], "count"));
            print_to_builder(*b, "[%] [%]\n", text, error);
            text, error = output(to_pipeline(sort()));
            print_to_builder(*b, "[%] [%]\n", text, error);
            if !write_entire_file(rest[0], builder_to_string(*b)) exit(98);
        case "timeout-reading-stdin";
            // A Jai stage reading this program's stdin, which never ends, with a timeout on the pipeline.
            pass :: (line: string) -> string { return line; }
            p := to_pipeline(map_lines(pass));
            p.timeout_ms = number(rest[0]);
            began := current_time_monotonic();
            result, error := run(p);
            out(tprint("% %\n", result.status, ifx to_milliseconds(current_time_monotonic() - began) < 3000 then "in time" else "late"));
        case "process-group";
            #if OS != .WINDOWS out(tprint("%\n", child_getpgrp()));
        case "process-group-and-input";
            #if OS != .WINDOWS {
                copy_input(-1);
                out(tprint("%\n", child_getpgrp()));
            }
        case "stdin-through-a-filter";
            // A Jai stage first in a pipeline with no stdin set reads this program's own.
            shout :: (line: string) -> string { return to_upper_copy(line,, temp); }
            text, error := output(to_pipeline(map_lines(shout)));
            if error fail(error);
            out(tprint("%\n", text));
        case;
            #if OS != .WINDOWS { if unix_command(args, rest) return; }
            fail(tprint("unknown command %", args[1]));
    }
}

// Extensions/Io is Jacket's alone. BUILD_OS is a name that only Jacket declares.
#if #exists(BUILD_OS) {
    catch_ctrl_c :: () { Io.catch_interrupts(); }
    caught_ctrl_c :: () -> bool { return Io.interrupted(); }
} else {
    catch_ctrl_c :: () { fail("this needs Jacket's Extensions/Io"); }
    caught_ctrl_c :: () -> bool { return false; }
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
    noted :: (signal: s32, info: *void, context_: *void) #c_call {}
    c_getpid_any :: () -> s32 { return child_getpid(); }
} else {
    c_getpid_any :: () -> s32 { return 0; }
}

file_is_there :: (path: string) -> bool { text, ok := read_entire_file(path, log_errors = false); if !ok return false; n := text.count; free(text); return n > 0; }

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
    if !write_handle(2, text) exit(WRITE_FAILED);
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

    write_nothing :: () { wrote: u32; if !WriteFile(GetStdHandle(cast,no_check(u32) -11), "x".data, 0, *wrote, null) fail("a write of no bytes failed"); }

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
    child_libc :: #system_library "libc";
    child_read :: (fd: s32, buffer: *void, count: u64) -> s64 #foreign child_libc "read";
    child_write :: (fd: s32, buffer: *void, count: u64) -> s64 #foreign child_libc "write";
    write_nothing :: () { child_write(1, "".data, 0); }
    child_fork :: () -> s32 #foreign child_libc "fork";
    child_exit :: (code: s32) #foreign child_libc "_exit";
    child_raise :: (signal: s32) -> s32 #foreign child_libc "raise";
    child_waitpid :: (id: s32, status: *s32, options: s32) -> s32 #foreign child_libc "waitpid";

    never_stop: bool;
    piping: bool;
    piper :: (thread: *Thread) -> s64 {
        while piping { r, w, e := os_pipe(); os_close(*r); os_close(*w); reset_temporary_storage(); }
        return 0;
    }
    child_alarm :: (seconds: u32) -> u32 #foreign child_libc "alarm";
    child_getpgrp :: () -> s32 #foreign child_libc "getpgrp";
    child_getpid :: () -> s32 #foreign child_libc "getpid";
    child_kill :: (pid: s32, signal: s32) -> s32 #foreign child_libc "kill";
    child_signal :: (signal: s32, handler: *void) -> *void #foreign child_libc "signal";
    child_getrlimit :: (what: s32, limit: *[2] u64) -> s32 #foreign child_libc "getrlimit";
    child_setrlimit :: (what: s32, limit: *[2] u64) -> s32 #foreign child_libc "setrlimit";
    #if OS == .MACOS { RLIMIT_NOFILE :: 8; SA_SIGINFO :: 0x40; CHLD :: 20; NOCLDWAIT :: 0x20; } else { RLIMIT_NOFILE :: 7; SA_SIGINFO :: 4; CHLD :: 17; NOCLDWAIT :: 2; }
    // A C procedure that the library or a module of the compiler's declares as well has to have the same types here. So this isn't pthread_sigmask.
    child_sigprocmask :: (how: s32, set: *void, old: *void) -> s32 #foreign child_libc "sigprocmask";

    starter_program, starter_folder: string;
    starter :: (thread: *Thread) -> s64 {
        for 1..40 {
            c := cmd(starter_program, "beat", tprint("%/%-%", starter_folder, (cast(*int) thread.data).*, it), "20000");
            c.stdin = NULL_DEVICE;
            c.stdout = NULL_DEVICE;
            c.stderr = NULL_DEVICE;
            start(c);
        }
        return 0;
    }

    unix_command :: (args: [] string, rest: [] string) -> bool {
        if args[1] == {
            case "start-on-threads";
                // Eight threads start jobs as fast as they can, and whichever thread the signal comes to isn't all of them.
                for s32.[1, 2, 3, 15] child_signal(it, null);
                starter_program, starter_folder = args[0], rest[0];
                threads: [8] Thread;
                numbers: [8] int;
                for *threads { numbers[it_index] = it_index; thread_init(it, starter); it.data = *numbers[it_index]; thread_start(it); }
                write_entire_file(tprint("%/pid", rest[0]), tprint("%", child_getpid()));
                sleep_milliseconds(30000);
            case "few-descriptors";
                // With room for fewer and fewer descriptors, a pipeline works or fails with an error. It never loses the data
                // quietly, or reads this program's own stdin. The limit is this process's own.
                worked, failed := 0;
                for < room: 3..30 {
                    limit: [2] u64;
                    child_getrlimit(RLIMIT_NOFILE, *limit);
                    limit[0] = cast(u64) room;
                    child_setrlimit(RLIMIT_NOFILE, *limit);
                    result, error := capture(cmd(args[0], "args", "x") | cmd(args[0], "cat") | sort() | cmd(args[0], "cat"));
                    if !error && result.output == "[x]\n" worked += 1;
                    else if error && result.output == "" failed += 1;
                    else out(tprint("with %: [%] [%]\n", room, result.output, error));
                // One Jai stage, which reads this program's own stdin: that's "not this", once.
                result, error = capture(to_pipeline(sort()));
                wrong := result.output != "";
                if !error && result.output == "not this\n" wrong = false;
                if wrong out(tprint("a stage, with %: [%] [%]\n", room, result.output, error));
                // One program, with both its outputs captured.
                c := cmd(args[0], "both");
                c.stderr = CAPTURE;
                result, error = capture(c);
                if !error && (result.output != "to-out\n" || result.stderr != "to-err\n") out(tprint("both, with %: [%] [%]\n", room, result.output, result.stderr));
                }
                out(tprint("% %\n", worked > 5, failed > 3));
            case "pipes-and-starts";
                // Other threads make pipes all the time. None of the programs started meanwhile gets an end of one.
                usual, _ := output(cmd(args[0], "open-descriptors"));
                piping = true;
                threads: [4] Thread;
                for *threads { thread_init(it, piper); thread_start(it); }
                leaked := 0;
                for 1..300 {
                    text, error := output(cmd(args[0], "open-descriptors"));
                    if error || text != usual leaked += 1;
                    free(text);
                }
                piping = false;
                for *threads thread_is_done(it, -1);
                out(tprint("% of 300\n", leaked));
            case "forked";
                // A process forked from this one has copies of the handlers, the list and the job, and the job isn't its own. It's alive
                // throughout, and this program's, so what's signalled by mistake is nobody else's.
                for s32.[1, 2, 3, 15] child_signal(it, null);
                job, error := start(cmd(args[0], "sleep", "20000"));
                if error fail(error);
                for step: 1..3 {
                    id := child_fork();
                    if id == 0 {
                        if step == 1 child_raise(15);
                        if step == 2 {
                            mine := is_our_child(job.state.group.id);
                            running := is_running(*job);
                            kill(*job, force = true);
                            result, wait_error := wait(*job);
                            out(tprint("% % % [%]\n", mine, running, result.status, wait_error));
                        }
                        if step == 3 {
                            // Its own job does get its signal.
                            own, own_error := start(cmd(args[0], "beat", rest[0], "20000"));
                            if own_error fail(own_error);
                            while !file_is_there(rest[0]) sleep_milliseconds(5);
                            child_raise(15);
                        }
                        child_exit(0);
                    }
                    status: s32;
                    child_waitpid(id, *status, 0);
                    sleep_milliseconds(100);
                    out(tprint("step %: ended %, the job is running %\n", step, status & 0x7f, is_running(*job)));
                }
                close(*job);
            case "collected-elsewhere";
                // As a program that waits for any child does. Nothing is signalled here: only the decision is asked for.
                for checked: bool.[true, false] {
                    c := cmd(args[0], "exit", "0");
                    c.check = checked;
                    job, error := start(c);
                    if error fail(error);
                    id := job.state.group.id;
                    before := is_our_child(id);
                    status: s32;
                    child_waitpid(-1, *status, 0);
                    after := is_our_child(id);
                    running := is_running(*job);
                    group := job.state.group.id;
                    result, wait_error := wait(*job);
                    out(tprint("% % % % % [%]\n", before, after, running, group, result.status, ifx contains(wait_error, "something else in this program had collected it") then "said" else wait_error));
                }
            case "started-after-the-first-was-collected";
                last := cmd(args[0], "cat");
                last.stdin = from_file(rest[0]);
                first := cmd(args[0], "exit", "0");
                job, error := start(first | last, capture_output = true);
                if error fail(error);
                status: s32;
                child_waitpid(-1, *status, 0);
                _, error = run(cmd("sh", "-c", "echo late > \"$0\"", rest[0]));
                if error fail(error);
                sleep_milliseconds(200);     // it's started before anyone here looks at the first
                result, wait_error := wait(*job);
                out(tprint("% % [%]\n", result.stages[0].status, result.stages[1].status, result.output));
            case "sigchld";
                action: Child_POSIX.sigaction_t;
                default_one: Child_POSIX.sigaction_t;
                for way: 1..2 {
                    action = default_one;
                    if way == 1 action.sa_handler = cast(type_of(action.sa_handler)) cast(*void) 1;
                    else action.sa_flags = NOCLDWAIT;
                    Child_POSIX.sigaction(CHLD, *action, null);
                    result, error := run(cmd(args[0], "exit", "0"));
                    out(tprint("% %\n", result.status, contains(error, "ignores SIGCHLD")));
                    // With no process there's nothing to wait for.
                    p := to_pipeline(sort());
                    p.stdin = from_text("b\na\n");
                    text, sort_error := output(p);
                    out(tprint("% [%]\n", replace(text, "\n", " ",, temp), sort_error));
                }
                Child_POSIX.sigaction(CHLD, *default_one, null);
                result, error := run(cmd(args[0], "exit", "0"));
                out(tprint("% [%]\n", result.status, error));
            case "who-has-a-named-pipe";
                // What the waiting for a named pipe is made of, one by one. Each is asked three times, as it is while waiting, and nothing may get lost by that.
                check :: (what: string, got: bool, want := true) { out(tprint("% %\n", what, ifx got == want then "ok" else "WRONG")); }
                asked :: (fd: Fd, probe: [2] Fd) -> bool, bool, bool { a := os_has_writer(fd, probe); b := os_has_writer(fd, probe); c := os_has_writer(fd, probe); return a, b, c; }
                probe: [2] Fd;
                error := os_open_probe(*probe);
                reading, read_error, named := os_open_read(rest[0]);
                check("opened for reading with nobody there:", !error && !read_error && named);
                a, b, c := asked(reading, probe);
                check("nobody has ever opened it for writing:", !a && !b && !c);
                writing, write_error, nobody := os_open_for_reader(rest[0]);
                check("opened for writing, as it has a reader:", !write_error && !nobody);
                a, b, c = asked(reading, probe);
                check("a writer that says nothing:", a && b && c);
                os_write_all(writing, "abc".data, 3);
                a, b, c = asked(reading, probe);
                check("a writer that has written:", a && b && c);
                os_close(*writing);
                a, b, c = asked(reading, probe);
                check("written, and gone:", a && b && c);
                buffer: [16] u8;
                n := os_read_stoppable(reading, buffer.data, 16, *never_stop);
                check("all of it is still there:", n == 3 && string.{3, buffer.data} == "abc");
                n = os_read_stoppable(reading, buffer.data, 16, *never_stop);
                check("and then its end:", n == 0);
                // A stage that waits for a writer with nothing to say sees it go.
                writing, write_error, nobody = os_open_for_reader(rest[0]);
                closer :: (thread: *Thread) -> s64 { sleep_milliseconds(300); os_close(cast(*Fd) thread.data); return 0; }
                thread: Thread;
                thread_init(*thread, closer);
                thread.data = *writing;
                thread_start(*thread);
                began := current_time_monotonic();
                n = os_read_stoppable(reading, buffer.data, 16, *never_stop);
                took := to_milliseconds(current_time_monotonic() - began);
                check(tprint("the end comes when the writer goes (after % ms):", took), n == 0 && took >= 200 && took < 5000);
                thread_is_done(*thread, -1);
                // Also if another reader has had it before: select says nothing then on macOS.
                writing, write_error, nobody = os_open_for_reader(rest[0]);
                os_close(*writing);
                first := os_read_stoppable(reading, buffer.data, 16, *never_stop);
                second := os_read_stoppable(reading, buffer.data, 16, *never_stop);
                check("the end can be read twice:", first == 0 && second == 0);
                // One that writes to a full one, and would wait in the write, isn't let in for a single byte of room: there's none for two.
                writing, write_error, nobody = os_open_for_reader(rest[0]);
                filling := talloc_string(4096);
                memset(filling.data, #char "x", filling.count);
                held := 0;
                while true { m := child_write(writing, filling.data, 4096); if m <= 0 break; held += m; }
                while child_write(writing, filling.data, 1) > 0 held += 1;
                os_give_away(writing);
                child_read(reading, filling.data, 1);
                stopper: Thread;
                stop := false;
                stop_it :: (thread: *Thread) -> s64 { sleep_milliseconds(300); (cast(*bool) thread.data).* = true; return 0; }
                thread_init(*stopper, stop_it);
                stopper.data = *stop;
                thread_start(*stopper);
                into_full := os_write_all_stoppable(writing, "ab".data, 2, *stop);
                thread_is_done(*stopper, -1);
                check(tprint("a full one, % bytes, has no room (%):", held, into_full), into_full == .STOPPED);
                for 1..3 child_read(reading, filling.data, 4096);
                into_room := os_write_all_stoppable(writing, "ab".data, 2, *never_stop);
                check(tprint("with some read, it has (%):", into_room), into_room == .ALL);
                os_close(*writing);
                while os_read_stoppable(reading, filling.data, 4096, *never_stop) > 0 {}
                // And one that writes sees its reader go.
                writing, write_error, nobody = os_open_for_reader(rest[0]);
                // As the library's threads do it: on macOS the pipe's end is told not to send SIGPIPE, which would end this program here.
                os_no_sigpipe(writing);
                #if OS == .LINUX os_block_sigpipe_on_this_thread();
                os_close(*reading);
                written := os_write_all_stoppable(writing, "x".data, 1, *never_stop);
                check(tprint("the reader has gone (%):", written), written == .READER_GONE);
                out("all asked\n");
            case "what-may-be-signalled";
                for s32.[-5, -1, 0, 1, 2, 12345] out(tprint("% ", can_be_a_job(it)));
            case "open-descriptors";
                // Those beside the standard ones.
                for 3..255 if os_is_open(cast(s32) it) out(tprint("% ", it));
                out("\n");
            case "signals-set-aside";
                // This program ignores SIGPIPE and has SIGTERM blocked. What it runs starts with neither.
                child_signal(13, cast(*void) 1);
                set: [16] u64;
                set[0] = 1 << 14;         // signal 15's bit
                block: s32 = 0;
                #if OS == .MACOS { block = 1; }
                child_sigprocmask(block, set.data, null);
                for string.["PIPE", "TERM"] {
                    result, error := run(cmd("sh", "-c", tprint("kill -% $$; echo alive", it)));
                    out(tprint("% %\n", result.status, result.signal));
                }
            case; return false;
        }
        return true;
    }

    read_input :: (buffer: *u8, count: int) -> int {
        return child_read(0, buffer, cast(u64) count);
    }

    write_handle :: (which: int, text: string) -> bool {
        done := 0;
        while done < text.count {
            n := child_write(cast(s32) which, text.data + done, cast(u64) (text.count - done));
            if n < 0 return false;
            done += n;
        }
        return true;
    }
}
