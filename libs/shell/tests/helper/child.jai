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
