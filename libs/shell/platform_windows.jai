// SPDX-License-Identifier: MIT
// The Windows side: processes with CreateProcessW, anonymous pipes, redirection and the environment.
// Declared here rather than taken from the stdlib's Windows module, whose types differ between Jacket releases.
#scope_module

Fd :: *void;
Os_Process :: struct { handle: *void; }
Os_Group :: struct { job: *void; incomplete: bool; }    // a job object: what a process starts stays in it
INVALID_FD :: cast(Fd) null;
PATH_LIST_SEPARATOR :: #char ";";

os_stdin  :: () -> Fd { return valid_or_null(GetStdHandle(STD_INPUT)); }
os_stdout :: () -> Fd { return valid_or_null(GetStdHandle(STD_OUTPUT)); }
os_stderr :: () -> Fd { return valid_or_null(GetStdHandle(STD_ERROR)); }

os_pipe :: () -> read_end: Fd, write_end: Fd, error: string {
    r, w: *void;
    if !CreatePipe(*r, *w, null, 65536) return INVALID_FD, INVALID_FD, tprint("CreatePipe: %", os_error_text());
    return r, w, "";
}

os_close :: (fd: *Fd) {
    if fd.* CloseHandle(fd.*);
    fd.* = INVALID_FD;
}

// A process can't be copied here, so nobody has to ask whose a job is.
os_this_process :: () -> s32 { return 1; }
os_cannot_have_children :: () -> string { return ""; }
os_group_look_for_loss :: (group: *Os_Group, process: Os_Process) {}

// Whether this program has the handle: it may have been started without some of its standard ones.
os_is_open :: (fd: Fd) -> bool { return fd != INVALID_FD; }

// -1 with an error, 0 at the end. -1 without one when os_interrupt_io ended it.
os_read :: (fd: Fd, buffer: *u8, count: int) -> int, error: string {
    got: u32;
    while true {
        if !ReadFile(fd, buffer, cast(u32) min(count, 0x40000000), *got, null) {
            code := GetLastError();
            if code == ERROR_BROKEN_PIPE || code == ERROR_HANDLE_EOF return 0, "";
            if code == ERROR_OPERATION_ABORTED return -1, "";
            return -1, os_error_text(cast(s32) code);
        }
        // Somebody can write nothing to a pipe, and that's read as nothing. A pipe's end is an error, above.
        if got > 0 || true return got, "";
    }
    return 0, "";
}

// As os_read. The stop flag isn't looked at: ReadFile is ended from outside, by os_interrupt_io.
os_read_stoppable :: (fd: Fd, buffer: *u8, count: int, stop: *bool) -> int, error: string {
    n, error := os_read(fd, buffer, count);
    return n, error;
}

Os_Written :: enum u8 { ALL; READER_GONE; STOPPED; FAILED; }

// WriteFile is ended from outside too.
os_write_all_stoppable :: (fd: Fd, data: *u8, count: int, stop: *bool) -> Os_Written, error: string {
    done := 0;
    while done < count {
        wrote: u32;
        if !WriteFile(fd, data + done, cast(u32) min(count - done, 0x40000000), *wrote, null) {
            code := GetLastError();
            if code == ERROR_BROKEN_PIPE || code == ERROR_NO_DATA return .READER_GONE, "";
            if code == ERROR_OPERATION_ABORTED return .STOPPED, "";
            return .FAILED, os_error_text(cast(s32) code);
        }
        done += wrote;
    }
    return .ALL, "";
}

os_prepare_stoppable_write :: (fd: Fd) {}

// Ends whatever ReadFile or WriteFile the thread is blocked in (a pipe's other end is held open by something that
// escaped a kill). The caller repeats this until the thread has finished, since it may not be blocked yet.
os_interrupt_io :: (thread: *Thread) {
    CancelSynchronousIo(thread.windows_thread);
}

os_write_all :: (fd: Fd, data: *u8, count: int) -> bool {
    done := 0;
    while done < count {
        wrote: u32;
        if !WriteFile(fd, data + done, cast(u32) min(count - done, 0x40000000), *wrote, null) return false;
        done += wrote;
    }
    return true;
}

// Opening a pipe never waits here, so these never say that nobody's at its other end.
os_open_read :: (path: string) -> Fd, error: string, named_pipe: bool {
    h := CreateFileW(wide(path), GENERIC_READ, FILE_SHARE_ALL, null, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, null);
    if h == INVALID_HANDLE return INVALID_FD, tprint("can't open % for reading: %", path, os_error_text()), false;
    return h, "", false;
}

os_open_write :: (path: string, append: bool) -> Fd, error: string, nobody_reads: bool {
    access: u32 = GENERIC_WRITE;
    if append access = FILE_APPEND_DATA | SYNCHRONIZE;
    h := CreateFileW(wide(path), access, FILE_SHARE_ALL, null, cast(u32) (ifx append then OPEN_ALWAYS else CREATE_ALWAYS), FILE_ATTRIBUTE_NORMAL, null);
    if h == INVALID_HANDLE return INVALID_FD, tprint("can't open % for writing: %", path, os_error_text()), false;
    return h, "", false;
}

os_open_for_reader :: (path: string) -> Fd, error: string, nobody_reads: bool {
    fd, error, _ := os_open_write(path, true);
    return fd, error, false;
}
os_has_writer :: (fd: Fd, probe: [2] Fd) -> bool { return true; }
os_open_probe :: (probe: *[2] Fd) -> error: string { return ""; }
os_give_away :: (fd: Fd) {}

os_nobody_reads :: (fd: Fd) -> bool { return false; }

os_open_null :: (for_writing: bool) -> Fd, error: string {
    fd: Fd;
    error: string;
    if for_writing fd, error, _ = os_open_write("NUL", false);
    else           fd, error, _ = os_open_read("NUL");
    return fd, error;
}

os_block_sigpipe_on_this_thread :: () {}
os_no_sigpipe :: (fd: Fd) {}

// Starts `program` with `argv` quoted into one command line by the rules the Microsoft C runtime uses to split it
// again. A .bat or .cmd file runs through cmd.exe, which re-parses the line, so arguments that cmd could read as
// syntax (`%`, `"`, line breaks) are refused rather than escaped. With `script`, the last argument is text for cmd.exe
// itself (see [system_shell]): it follows `/c` in one pair of quotes, untouched, since cmd doesn't use the C runtime's rules.
// With a `group`, it runs in that job object from its first instruction: it starts suspended until it's been assigned.
os_spawn :: (program_in: string, argv: [] string, environment: [] string, use_environment: bool, directory: string, stdin: Fd, stdout: Fd, stderr: Fd, script := false, group: *Os_Group = null) -> Os_Process, error: string {
    // Windows drops dots and spaces at the end, so "x.cmd." is the batch file x.cmd and has to be seen as one here.
    program := trim_right(to_backslashes(program_in), ". ");
    builder: String_Builder;
    builder.allocator = temp;
    lower := to_lower_copy(program,, temp);
    if ends_with(lower, ".bat") || ends_with(lower, ".cmd") {
        batch_refused :: (s: string) -> string {
            for c: cast([] u8) s if c == #char "%" || c == #char "\"" || c == #char "\n" || c == #char "\r" return string.{1, *c};
            return "";
        }
        bad := batch_refused(program);
        if bad return .{}, tprint("% is a batch file, which cmd.exe re-parses, and its path holds %", program, bad);
        for argv if it_index > 0 {
            bad = batch_refused(it);
            if bad return .{}, tprint("% is a batch file, which cmd.exe re-parses, and argument % holds % : pass such text another way", program, it_index, bad);
        }
        system_root, _ := os_get_env("SystemRoot");
        append(*builder, "cmd.exe /d /e:ON /v:OFF /s /c \"");
        append_windows_quoted(*builder, program, for_cmd = true);
        for argv if it_index > 0 { append(*builder, " "); append_windows_quoted(*builder, it, for_cmd = true); }
        append(*builder, "\"");
        program = tprint("%\\System32\\cmd.exe", system_root);
    } else {
        for argv {
            if it_index > 0 append(*builder, " ");
            if script && it_index == argv.count - 1 { append(*builder, "\""); append(*builder, it); append(*builder, "\""); }
            else append_windows_quoted(*builder, it);
        }
    }
    command_line := builder_to_string(*builder,, temp);
    if utf16_units(command_line) >= 32767 return .{}, "the command line is longer than Windows allows (32767 characters)";

    env_block: *u16;
    flags: u32 = CREATE_UNICODE_ENVIRONMENT;
    if use_environment {
        env_builder: String_Builder;
        env_builder.allocator = temp;
        for environment { append(*env_builder, it); append(*env_builder, "\0"); }
        append(*env_builder, "\0");
        text := builder_to_string(*env_builder,, temp);
        env_block = wide(text, terminate = false);
    }

    // The child inherits private duplicates, and only those (PROC_THREAD_ATTRIBUTE_HANDLE_LIST), so a pipe end being set
    // up for another stage or job can't leak into it, and spawns on other threads never see a shared handle's flags change.
    this_process := GetCurrentProcess();
    child_handles: [3] Fd;
    inherited: [3] Fd;
    inherited_count := 0;
    defer for 0..inherited_count-1 CloseHandle(inherited[it]);
    parent_handles := Fd.[stdin, stdout, stderr];
    for h, i: parent_handles {
        if !h continue;
        duplicate: *void;
        if !DuplicateHandle(this_process, h, this_process, *duplicate, 0, 1, DUPLICATE_SAME_ACCESS) return .{}, tprint("DuplicateHandle: %", os_error_text());
        child_handles[i] = duplicate;
        inherited[inherited_count] = duplicate;
        inherited_count += 1;
    }

    startup: Startup_Info_Ex;
    startup.info.cb = size_of(Startup_Info);
    startup.info.dwFlags = STARTF_USESTDHANDLES;
    startup.info.hStdInput = child_handles[0];
    startup.info.hStdOutput = child_handles[1];
    startup.info.hStdError = child_handles[2];

    inherit: s32 = 0;
    list: *void;
    list_ready := false;
    defer if list_ready DeleteProcThreadAttributeList(list);
    if inherited_count > 0 {
        list_bytes: u64;
        InitializeProcThreadAttributeList(null, 1, 0, *list_bytes);
        list = talloc(cast(s64) list_bytes);
        if !InitializeProcThreadAttributeList(list, 1, 0, *list_bytes) return .{}, tprint("InitializeProcThreadAttributeList: %", os_error_text());
        list_ready = true;
        if !UpdateProcThreadAttribute(list, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST, inherited.data, cast(u64) inherited_count * size_of(Fd), null, null)
            return .{}, tprint("UpdateProcThreadAttribute: %", os_error_text());
        startup.info.cb = size_of(Startup_Info_Ex);
        startup.attributes = list;
        flags |= EXTENDED_STARTUPINFO_PRESENT;
        inherit = 1;
    }

    info: Process_Information;
    wide_directory: *u16;
    if directory wide_directory = wide(to_backslashes(directory));
    if group && group.job flags |= CREATE_SUSPENDED;
    if !CreateProcessW(wide(program), wide(command_line), null, null, inherit, flags, env_block, wide_directory, *startup, *info)
        return .{}, os_error_text();
    if group && group.job {
        // Failing to assign it (an outer job that forbids this) only means a kill reaches this process alone.
        if !AssignProcessToJobObject(group.job, info.hProcess) group.incomplete = true;
        ResumeThread(info.hThread);
    }
    CloseHandle(info.hThread);
    return .{info.hProcess}, "";
}

os_group_create :: (group: *Os_Group) {
    group.job = CreateJobObjectW(null, null);
}

// Whether every process was reached this way, else the caller terminates them one by one. A closed job doesn't end
// its processes, so whatever is still running after [os_group_close] goes on.
os_group_kill :: (group: *Os_Group, force: bool) -> bool {
    if !group.job return false;
    TerminateJobObject(group.job, 1);
    return !group.incomplete;
}

os_group_close :: (group: *Os_Group) {
    if group.job CloseHandle(group.job);
    group.job = null;
}

os_group_is_closed :: (group: *Os_Group) -> bool { return group.job == null; }

// Windows' Extensions/Io has no signals to catch, but a program can still set its flag by hand.
os_group_interrupt :: (group: *Os_Group) {
    if group.job TerminateJobObject(group.job, 1);
}

Os_End :: enum u8 { RUNNING; ENDED; NEEDS_TERMINAL; }

// Waits up to `timeout_ms` (-1: for ever) for the process to end, leaving its handle for os_wait.
os_wait_end :: (process: *Os_Process, timeout_ms: int, watch_stops: bool) -> Os_End {
    if !process.handle return .ENDED;
    wait := ifx timeout_ms < 0 then 0xffff_ffff else cast(u32) min(timeout_ms, 0xffff_fffe);
    return ifx WaitForSingleObject(process.handle, wait) == 0 then .ENDED else .RUNNING;
}

Os_Wait :: struct {
    done: bool;
    exited: bool;
    lost: bool;        // never, here
    exit_code: int;
    signal: int;
}

os_wait :: (process: *Os_Process, timeout_ms: int) -> Os_Wait {
    if !process.handle return .{done = true, exited = true, exit_code = -1};
    wait := ifx timeout_ms < 0 then 0xffff_ffff else cast(u32) min(timeout_ms, 0xffff_fffe);
    if WaitForSingleObject(process.handle, wait) != 0 return .{};
    code: u32;
    GetExitCodeProcess(process.handle, *code);
    CloseHandle(process.handle);
    process.handle = null;
    return .{done = true, exited = true, exit_code = cast(int) code};
}

os_kill :: (process: *Os_Process, force: bool) {
    if process.handle TerminateProcess(process.handle, 1);
}

os_get_env :: (name: string) -> string, found: bool {
    buffer: [32768] u16;
    SetLastError(0);   // an empty variable also returns 0, and leaves the last error alone
    n := GetEnvironmentVariableW(wide(name), buffer.data, buffer.count);
    if n == 0 && GetLastError() == ERROR_ENVVAR_NOT_FOUND return "", false;
    return narrow(buffer.data, n), true;
}

os_env_list :: () -> [..] string, error: string {
    result: [..] string;
    result.allocator = temp;
    block := GetEnvironmentStringsW();
    if !block return result, "can't read this program's environment";
    cursor := block;
    while cursor.* {
        n := 0;
        while cursor[n] n += 1;
        entry := narrow(cursor, n);
        if entry && entry[0] != #char "=" array_add(*result, entry);   // "=C:=C:\x" entries are cmd's drive memory
        cursor += n + 1;
    }
    FreeEnvironmentStringsW(block);
    return result, "";
}

os_is_tty :: (fd: Fd) -> bool {
    mode: u32;
    return fd && GetConsoleMode(fd, *mode) != 0;
}

// Not a folder, nor a stream within a file ("x.cmd::$DATA"), whose name would hide what the file is.
os_is_plain_file :: (path: string) -> bool {
    if contains(shell_basename(path), ":") return false;
    attributes := GetFileAttributesW(wide(path));
    return attributes != INVALID_FILE_ATTRIBUTES && !(attributes & FILE_ATTRIBUTE_DIRECTORY);
}

os_is_executable :: (path: string) -> bool {
    attributes := GetFileAttributesW(wide(path));
    if attributes == INVALID_FILE_ATTRIBUTES || (attributes & FILE_ATTRIBUTE_DIRECTORY) return false;
    lower := to_lower_copy(path,, temp);
    for os_executable_suffixes() if it && ends_with(lower, it) return true;
    return false;
}

// PATHEXT in lower case, in its order.
os_executable_suffixes :: () -> [] string {
    value, found := os_get_env("PATHEXT");
    if !found || !value value = ".COM;.EXE;.BAT;.CMD";
    result: [..] string;
    result.allocator = temp;
    for split(to_lower_copy(value,, temp), ";",, temp) if it array_add(*result, it);
    return result;
}

os_error_text :: (code: s32 = -1) -> string {
    if code < 0 code = cast(s32) GetLastError();
    if code == {
        case 2;   return "the file doesn't exist";
        case 3;   return "the path doesn't exist";
        case 5;   return "access is denied";
        case 32;  return "the file is in use by another process";
        case 112; return "the disk is full";
        case 145; return "the folder isn't empty";
        case 183; return "it already exists";
        case 193; return "not a valid Windows program";
        case 1314; return "this needs a privilege the program doesn't hold (an administrator may)";
    }
    return tprint("Windows error %", code);
}

// UTF-8 to NUL-terminated UTF-16, in temporary storage.
wide :: (s: string, terminate := true) -> *u16 {
    n := MultiByteToWideChar(CP_UTF8, 0, s.data, cast(s32) s.count, null, 0);
    result := cast(*u16) talloc((n + 1) * 2);
    if n > 0 MultiByteToWideChar(CP_UTF8, 0, s.data, cast(s32) s.count, result, n);
    result[n] = 0;
    return result;
}

// UTF-16 to UTF-8, in temporary storage.
narrow :: (s: *u16, count: int) -> string {
    if count <= 0 return "";
    n := WideCharToMultiByte(CP_UTF8, 0, s, cast(s32) count, null, 0, null, null);
    result := talloc_string(n);
    WideCharToMultiByte(CP_UTF8, 0, s, cast(s32) count, result.data, n, null, null);
    return result;
}

to_backslashes :: (s: string) -> string {
    result := copy_string(s,, temp);
    for 0..result.count-1 if result[it] == #char "/" result[it] = #char "\\";
    return result;
}

// Appends `s` so that CommandLineToArgvW and the C runtime read it back as one argument.
append_windows_quoted :: (builder: *String_Builder, s: string, for_cmd := false) {
    needs := s.count == 0;
    for c: cast([] u8) s {
        if c == #char " " || c == #char "\t" || c == #char "\n" || c == 11 || c == #char "\"" needs = true;
        if for_cmd && (c == #char "&" || c == #char "|" || c == #char "<" || c == #char ">" || c == #char "^" || c == #char "(" || c == #char ")" || c == #char "," || c == #char ";" || c == #char "=" || c == #char "!" || c == 12 || c >= 0x80) needs = true;    // a form feed, and U+00A0, which is past ASCII
    }
    if !needs { append(builder, s); return; }
    append(builder, "\"");
    slashes := 0;
    for c: cast([] u8) s {
        if c == #char "\\" { slashes += 1; continue; }
        if c == #char "\"" for 1..slashes * 2 + 1 append(builder, "\\");
        else for 1..slashes append(builder, "\\");
        slashes = 0;
        append(builder, c);
    }
    for 1..slashes * 2 append(builder, "\\");
    append(builder, "\"");
}

#scope_file

valid_or_null :: (h: *void) -> *void { return ifx h == INVALID_HANDLE then null else h; }

Startup_Info :: struct {
    cb: u32;
    lpReserved: *u16;
    lpDesktop: *u16;
    lpTitle: *u16;
    dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags: u32;
    wShowWindow: u16;
    cbReserved2: u16;
    lpReserved2: *u8;
    hStdInput: *void;
    hStdOutput: *void;
    hStdError: *void;
}
Startup_Info_Ex :: struct {
    info: Startup_Info;
    attributes: *void;
}
#assert size_of(Startup_Info) == 104;

Process_Information :: struct {
    hProcess: *void;
    hThread: *void;
    dwProcessId: u32;
    dwThreadId: u32;
}

INVALID_HANDLE :: cast(*void) -1;
CREATE_SUSPENDED :: 0x4;
INVALID_FILE_ATTRIBUTES :: 0xffff_ffff;
STD_INPUT  :: cast,no_check(u32) -10;
STD_OUTPUT :: cast,no_check(u32) -11;
STD_ERROR  :: cast,no_check(u32) -12;
GENERIC_READ :: 0x8000_0000;
GENERIC_WRITE :: 0x4000_0000;
FILE_APPEND_DATA :: 0x4;
SYNCHRONIZE :: 0x0010_0000;
FILE_SHARE_ALL :: 0x7;
CREATE_ALWAYS :: 2;
OPEN_EXISTING :: 3;
OPEN_ALWAYS :: 4;
FILE_ATTRIBUTE_DIRECTORY :: 0x10;
FILE_ATTRIBUTE_NORMAL :: 0x80;
DUPLICATE_SAME_ACCESS :: 0x2;
STARTF_USESTDHANDLES :: 0x100;
CREATE_UNICODE_ENVIRONMENT :: 0x400;
EXTENDED_STARTUPINFO_PRESENT :: 0x80000;
PROC_THREAD_ATTRIBUTE_HANDLE_LIST :: 0x20002;
ERROR_HANDLE_EOF :: 38;
ERROR_BROKEN_PIPE :: 109;
ERROR_NO_DATA :: 232;              // the reader of a pipe has gone
ERROR_OPERATION_ABORTED :: 995;
ERROR_ENVVAR_NOT_FOUND :: 203;
CP_UTF8 :: 65001;

kernel32 :: #system_library "kernel32";

GetStdHandle :: (which: u32) -> *void #foreign kernel32;
CreatePipe :: (read: **void, write: **void, attributes: *void, size: u32) -> s32 #foreign kernel32;
CloseHandle :: (h: *void) -> s32 #foreign kernel32;
ReadFile :: (h: *void, buffer: *void, count: u32, got: *u32, overlapped: *void) -> s32 #foreign kernel32;
WriteFile :: (h: *void, buffer: *void, count: u32, wrote: *u32, overlapped: *void) -> s32 #foreign kernel32;
CreateFileW :: (name: *u16, access: u32, share: u32, security: *void, disposition: u32, flags: u32, template: *void) -> *void #foreign kernel32;
GetLastError :: () -> u32 #foreign kernel32;
SetLastError :: (code: u32) #foreign kernel32;
GetCurrentProcess :: () -> *void #foreign kernel32;
DuplicateHandle :: (from_process: *void, h: *void, to_process: *void, duplicate: **void, access: u32, inherit: s32, options: u32) -> s32 #foreign kernel32;
InitializeProcThreadAttributeList :: (list: *void, count: u32, flags: u32, size: *u64) -> s32 #foreign kernel32;
UpdateProcThreadAttribute :: (list: *void, flags: u32, attribute: u64, value: *void, size: u64, previous: *void, returned: *u64) -> s32 #foreign kernel32;
DeleteProcThreadAttributeList :: (list: *void) #foreign kernel32;
CreateProcessW :: (application: *u16, command_line: *u16, process_security: *void, thread_security: *void, inherit: s32, flags: u32, environment: *void, directory: *u16, startup: *Startup_Info_Ex, info: *Process_Information) -> s32 #foreign kernel32;
WaitForSingleObject :: (h: *void, milliseconds: u32) -> u32 #foreign kernel32;
GetExitCodeProcess :: (h: *void, code: *u32) -> s32 #foreign kernel32;
TerminateProcess :: (h: *void, code: u32) -> s32 #foreign kernel32;
CreateJobObjectW :: (security: *void, name: *u16) -> *void #foreign kernel32;
AssignProcessToJobObject :: (job: *void, process: *void) -> s32 #foreign kernel32;
TerminateJobObject :: (job: *void, code: u32) -> s32 #foreign kernel32;
ResumeThread :: (thread: *void) -> u32 #foreign kernel32;
CancelSynchronousIo :: (thread: *void) -> s32 #foreign kernel32;
GetEnvironmentVariableW :: (name: *u16, buffer: *u16, size: u32) -> u32 #foreign kernel32;
GetEnvironmentStringsW :: () -> *u16 #foreign kernel32;
FreeEnvironmentStringsW :: (block: *u16) -> s32 #foreign kernel32;
GetConsoleMode :: (h: *void, mode: *u32) -> s32 #foreign kernel32;
FILE_TYPE_PIPE :: 3;
GetFileType :: (h: *void) -> u32 #foreign kernel32;
GetFileAttributesW :: (path: *u16) -> u32 #foreign kernel32;
MultiByteToWideChar :: (code_page: u32, flags: u32, text: *u8, count: s32, result: *u16, size: s32) -> s32 #foreign kernel32;
WideCharToMultiByte :: (code_page: u32, flags: u32, text: *u16, count: s32, result: *u8, size: s32, default_char: *u8, used_default: *s32) -> s32 #foreign kernel32;
