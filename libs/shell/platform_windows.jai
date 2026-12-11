// SPDX-License-Identifier: MIT
// The Windows side: processes with CreateProcessW, anonymous pipes, files, the environment and the working directory.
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

os_read :: (fd: Fd, buffer: *u8, count: int) -> int {
    got: u32;
    if !ReadFile(fd, buffer, cast(u32) min(count, 0x40000000), *got, null) {
        code := GetLastError();
        if code == ERROR_BROKEN_PIPE || code == ERROR_HANDLE_EOF return 0;
        return -1;
    }
    return got;
}

// As os_read. The stop flag isn't looked at: ReadFile is ended from outside, by os_interrupt_io.
os_read_stoppable :: (fd: Fd, buffer: *u8, count: int, stop: *bool) -> int {
    return os_read(fd, buffer, count);
}

os_write_all_stoppable :: (fd: Fd, data: *u8, count: int, stop: *bool) -> bool {
    return os_write_all(fd, data, count);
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

os_open_read :: (path: string) -> Fd, error: string {
    h := CreateFileW(wide(path), GENERIC_READ, FILE_SHARE_ALL, null, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, null);
    if h == INVALID_HANDLE return INVALID_FD, tprint("can't open % for reading: %", path, os_error_text());
    return h, "";
}

os_open_write :: (path: string, append: bool) -> Fd, error: string {
    access: u32 = ifx append then FILE_APPEND_DATA | SYNCHRONIZE else GENERIC_WRITE;
    h := CreateFileW(wide(path), access, FILE_SHARE_ALL, null, ifx append then OPEN_ALWAYS else CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, null);
    if h == INVALID_HANDLE return INVALID_FD, tprint("can't open % for writing: %", path, os_error_text());
    return h, "";
}

os_open_null :: (for_writing: bool) -> Fd, error: string {
    fd: Fd;
    error: string;
    if for_writing fd, error = os_open_write("NUL", false);
    else           fd, error = os_open_read("NUL");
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
    program := to_backslashes(program_in);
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
    if command_line.count >= 32767 return .{}, "the command line is longer than Windows allows (32767 characters)";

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
    // A handle that can't be duplicated (this program started without it) leaves the child without one.
    this_process := GetCurrentProcess();
    child_handles: [3] Fd;
    inherited: [3] Fd;
    inherited_count := 0;
    defer for 0..inherited_count-1 CloseHandle(inherited[it]);
    parent_handles := Fd.[stdin, stdout, stderr];
    for h, i: parent_handles {
        if !h continue;
        duplicate: *void;
        if !DuplicateHandle(this_process, h, this_process, *duplicate, 0, 1, DUPLICATE_SAME_ACCESS) continue;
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

os_is_fifo :: (path: string) -> bool { return false; }
os_chmod_like :: (from: string, to: string) {}
os_mkfifo_like :: (from: string, to: string) -> error: string { return "named pipes aren't copied on Windows"; }

os_mkdir_for_copy :: (from: string, to: string) -> error: string, restore_mode: u32 {
    if !CreateDirectoryW(wide(to), null) return tprint("cp %: can't create %: %", from, to, os_error_text()), 0;
    return "", 0;
}

Os_Wait :: struct {
    done: bool;
    exited: bool;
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

os_set_env :: (name: string, value: string) -> bool {
    return SetEnvironmentVariableW(wide(name), wide(value)) != 0;
}

os_unset_env :: (name: string) -> bool {
    return SetEnvironmentVariableW(wide(name), null) != 0;
}

os_get_env :: (name: string) -> string, found: bool {
    buffer: [32768] u16;
    SetLastError(0);   // an empty variable also returns 0, and leaves the last error alone
    n := GetEnvironmentVariableW(wide(name), buffer.data, buffer.count);
    if n == 0 && GetLastError() == ERROR_ENVVAR_NOT_FOUND return "", false;
    return narrow(buffer.data, n), true;
}

os_env_list :: () -> [..] string {
    result: [..] string;
    result.allocator = temp;
    block := GetEnvironmentStringsW();
    if !block return result;
    cursor := block;
    while cursor.* {
        n := 0;
        while cursor[n] n += 1;
        entry := narrow(cursor, n);
        if entry && entry[0] != #char "=" array_add(*result, entry);   // "=C:=C:\x" entries are cmd's drive memory
        cursor += n + 1;
    }
    FreeEnvironmentStringsW(block);
    return result;
}

os_cwd :: () -> string {
    buffer: [32768] u16;
    n := GetCurrentDirectoryW(buffer.count, buffer.data);
    return narrow(buffer.data, n);
}

os_chdir :: (path: string) -> error: string {
    if !SetCurrentDirectoryW(wide(path)) return tprint("cd %: %", path, os_error_text());
    return "";
}

os_is_tty :: (fd: Fd) -> bool {
    mode: u32;
    return fd && GetConsoleMode(fd, *mode) != 0;
}

os_symlink :: (target: string, link: string) -> error: string {
    flags: u32 = SYMBOLIC_LINK_FLAG_ALLOW_UNPRIVILEGED_CREATE;
    // A relative target is relative to the link's folder, as on Unix.
    resolved := target;
    if !is_absolute_path(target) {
        slash := max(find_index_from_right(link, #char "/"), find_index_from_right(link, #char "\\"));
        if slash >= 0 resolved = tprint("%/%", slice(link, 0, slash), target);
    }
    attributes := GetFileAttributesW(wide(resolved));
    if attributes != INVALID_FILE_ATTRIBUTES && (attributes & FILE_ATTRIBUTE_DIRECTORY) flags |= SYMBOLIC_LINK_FLAG_DIRECTORY;
    if !CreateSymbolicLinkW(wide(link), wide(to_backslashes(target)), flags) return tprint("ln -s % %: %", target, link, os_error_text());
    return "";
}

// A symbolic link or a junction. Other reparse points (cloud-storage placeholders, app execution aliases, dedup and
// the like) are ordinary files and folders, whose tag is only found through FindFirstFileW.
os_read_link :: (path: string) -> string, is_link: bool {
    trimmed := trim_right(path, "/\\");
    if !trimmed trimmed = path;
    attributes := GetFileAttributesW(wide(trimmed));
    if attributes == INVALID_FILE_ATTRIBUTES || !(attributes & FILE_ATTRIBUTE_REPARSE_POINT) return "", false;
    data: Find_Data;
    h := FindFirstFileW(wide(trimmed), *data);
    if h == INVALID_HANDLE return "", false;
    FindClose(h);
    if data.reparse_tag != IO_REPARSE_TAG_SYMLINK && data.reparse_tag != IO_REPARSE_TAG_MOUNT_POINT return "", false;
    return reparse_target(trimmed, data.reparse_tag), true;
}

// What a link points to, as it was given (its "print name"), or "" if it can't be read.
reparse_target :: (path: string, tag: u32) -> string {
    h := CreateFileW(wide(path), 0, FILE_SHARE_ALL, null, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, null);
    if h == INVALID_HANDLE return "";
    defer CloseHandle(h);
    buffer := talloc(16 * 1024);
    returned: u32;
    if !DeviceIoControl(h, FSCTL_GET_REPARSE_POINT, null, 0, buffer, 16 * 1024, *returned, null) return "";
    // A tag and two sizes, then the offsets and lengths of the two names, then a flags word for symbolic links only.
    fields := cast(*u16) (cast(*u8) buffer + 8);
    print_offset, print_length := fields[2], fields[3];
    names := cast(*u8) buffer + 16 + (ifx tag == IO_REPARSE_TAG_SYMLINK then 4 else 0);
    return to_forward_slashes(narrow(cast(*u16) (names + print_offset), print_length / 2));
}


// Clears the read-only flag, which keeps a file from being deleted on Windows (git's objects carry it).
os_make_deletable :: (path: string) {
    w := wide(path);
    attributes := GetFileAttributesW(w);
    if attributes == INVALID_FILE_ATTRIBUTES || !(attributes & FILE_ATTRIBUTE_READONLY) return;
    attributes &= ~FILE_ATTRIBUTE_READONLY;
    if attributes == 0 attributes = FILE_ATTRIBUTE_NORMAL;
    SetFileAttributesW(w, attributes);
}

// Windows has only a read-only flag: a mode without the owner's write bit sets it, any other clears it.
os_chmod :: (path: string, mode: u32) -> error: string {
    w := wide(path);
    attributes := GetFileAttributesW(w);
    if attributes == INVALID_FILE_ATTRIBUTES return tprint("chmod %: %", path, os_error_text());
    if mode & 0x80 attributes &= ~FILE_ATTRIBUTE_READONLY;
    else attributes |= FILE_ATTRIBUTE_READONLY;
    if attributes == 0 attributes = FILE_ATTRIBUTE_NORMAL;
    if !SetFileAttributesW(w, attributes) return tprint("chmod %: %", path, os_error_text());
    return "";
}

os_realpath :: (path: string) -> string, error: string {
    h := CreateFileW(wide(path), 0, FILE_SHARE_ALL, null, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, null);
    if h == INVALID_HANDLE return "", tprint("realpath %: %", path, os_error_text());
    defer CloseHandle(h);
    buffer: [32768] u16;
    n := GetFinalPathNameByHandleW(h, buffer.data, buffer.count, 0);
    if n == 0 || n >= buffer.count return "", tprint("realpath %: %", path, os_error_text());
    result := narrow(buffer.data, n);
    if begins_with(result, "\\\\?\\UNC\\") result = tprint("\\\\%", slice(result, 8, result.count - 8));
    else if begins_with(result, "\\\\?\\") result = slice(result, 4, result.count - 4);
    return to_forward_slashes(result), "";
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

os_temp_base :: () -> string {
    buffer: [1024] u16;
    n := GetTempPathW(buffer.count, buffer.data);
    return trim_right(to_forward_slashes(narrow(buffer.data, n)), "/");
}

os_make_temp_dir :: (prefix: string) -> string, error: string {
    base := os_temp_base();
    seed := cast(u64) GetTickCount64() ^ ((cast(u64) GetCurrentProcessId()) << 20);
    for 1..100 {
        seed = seed * 6364136223846793005 + 1442695040888963407;
        path := tprint("%/%0%", base, prefix, formatInt(seed >> 24, base = 36));
        if CreateDirectoryW(wide(path), null) return path, "";
        if GetLastError() != ERROR_ALREADY_EXISTS return "", tprint("mkdir %: %", path, os_error_text());
    }
    return "", "couldn't make a temporary folder";
}

os_home :: () -> string {
    value, found := os_get_env("USERPROFILE");
    return to_forward_slashes(value);
}

os_set_modification_time_to_now :: (path: string) -> bool {
    h := CreateFileW(wide(path), FILE_WRITE_ATTRIBUTES, FILE_SHARE_ALL, null, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, null);
    if h == INVALID_HANDLE return false;
    defer CloseHandle(h);
    now: u64;
    GetSystemTimeAsFileTime(*now);
    return SetFileTime(h, null, *now, *now) != 0;
}

os_local_time :: (unix_seconds: s64) -> [8] int {
    utc := cast(u64) ((unix_seconds + 11644473600) * 10000000);
    local: u64;
    FileTimeToLocalFileTime(*utc, *local);
    st: System_Time;
    FileTimeToSystemTime(*local, *st);
    offset := (cast(s64) local - cast(s64) utc) / 10000000;
    return .[st.year, st.month, st.day, st.hour, st.minute, st.second, st.day_of_week, offset];
}

os_error_text :: (code: s32 = -1) -> string {
    if code < 0 code = cast(s32) GetLastError();
    if code == {
        case 2;   return "the file doesn't exist";
        case 3;   return "the path doesn't exist";
        case 5;   return "access is denied";
        case 32;  return "the file is in use by another process";
        case 145; return "the folder isn't empty";
        case 183; return "it already exists";
        case 193; return "not a valid Windows program";
        case 1314; return "this needs a privilege the program doesn't hold (for symbolic links: Developer Mode or an administrator)";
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

to_forward_slashes :: (s: string) -> string {
    result := copy_string(s,, temp);
    for 0..result.count-1 if result[it] == #char "\\" result[it] = #char "/";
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
        if for_cmd && (c == #char "&" || c == #char "|" || c == #char "<" || c == #char ">" || c == #char "^" || c == #char "(" || c == #char ")" || c == #char "," || c == #char ";" || c == #char "=" || c == #char "!") needs = true;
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

is_absolute_path :: (p: string) -> bool {
    if p.count >= 2 && p[1] == #char ":" return true;
    return p.count >= 1 && (p[0] == #char "/" || p[0] == #char "\\");
}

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

Find_Data :: struct {
    attributes: u32;
    times: [6] u32;          // three FILETIMEs, aligned to 4 here
    size_high, size_low: u32;
    reparse_tag: u32;
    reserved: u32;
    name: [260] u16;
    short_name: [14] u16;
}
#assert size_of(Find_Data) == 592;

System_Time :: struct { year, month, day_of_week, day, hour, minute, second, milliseconds: u16; }

INVALID_HANDLE :: cast(*void) -1;
CREATE_SUSPENDED :: 0x4;
IO_REPARSE_TAG_MOUNT_POINT :: 0xA000_0003;
IO_REPARSE_TAG_SYMLINK :: 0xA000_000C;
INVALID_FILE_ATTRIBUTES :: 0xffff_ffff;
STD_INPUT  :: cast,no_check(u32) -10;
STD_OUTPUT :: cast,no_check(u32) -11;
STD_ERROR  :: cast,no_check(u32) -12;
GENERIC_READ :: 0x8000_0000;
GENERIC_WRITE :: 0x4000_0000;
FILE_APPEND_DATA :: 0x4;
FILE_WRITE_ATTRIBUTES :: 0x100;
SYNCHRONIZE :: 0x0010_0000;
FILE_SHARE_ALL :: 0x7;
CREATE_ALWAYS :: 2;
OPEN_EXISTING :: 3;
OPEN_ALWAYS :: 4;
FILE_ATTRIBUTE_READONLY :: 0x1;
FILE_ATTRIBUTE_DIRECTORY :: 0x10;
FILE_ATTRIBUTE_NORMAL :: 0x80;
FILE_ATTRIBUTE_REPARSE_POINT :: 0x400;
FILE_FLAG_BACKUP_SEMANTICS :: 0x0200_0000;
FILE_FLAG_OPEN_REPARSE_POINT :: 0x0020_0000;
FSCTL_GET_REPARSE_POINT :: 0x0009_00A8;
DUPLICATE_SAME_ACCESS :: 0x2;
STARTF_USESTDHANDLES :: 0x100;
CREATE_UNICODE_ENVIRONMENT :: 0x400;
EXTENDED_STARTUPINFO_PRESENT :: 0x80000;
PROC_THREAD_ATTRIBUTE_HANDLE_LIST :: 0x20002;
SYMBOLIC_LINK_FLAG_DIRECTORY :: 0x1;
SYMBOLIC_LINK_FLAG_ALLOW_UNPRIVILEGED_CREATE :: 0x2;
ERROR_HANDLE_EOF :: 38;
ERROR_BROKEN_PIPE :: 109;
ERROR_ALREADY_EXISTS :: 183;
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
FindFirstFileW :: (path: *u16, data: *Find_Data) -> *void #foreign kernel32;
FindClose :: (h: *void) -> s32 #foreign kernel32;
DeviceIoControl :: (h: *void, code: u32, input: *void, input_size: u32, output: *void, output_size: u32, returned: *u32, overlapped: *void) -> s32 #foreign kernel32;
SetEnvironmentVariableW :: (name: *u16, value: *u16) -> s32 #foreign kernel32;
GetEnvironmentVariableW :: (name: *u16, buffer: *u16, size: u32) -> u32 #foreign kernel32;
GetEnvironmentStringsW :: () -> *u16 #foreign kernel32;
FreeEnvironmentStringsW :: (block: *u16) -> s32 #foreign kernel32;
GetCurrentDirectoryW :: (size: u32, buffer: *u16) -> u32 #foreign kernel32;
SetCurrentDirectoryW :: (path: *u16) -> s32 #foreign kernel32;
GetConsoleMode :: (h: *void, mode: *u32) -> s32 #foreign kernel32;
CreateSymbolicLinkW :: (link: *u16, target: *u16, flags: u32) -> u8 #foreign kernel32;
GetFileAttributesW :: (path: *u16) -> u32 #foreign kernel32;
SetFileAttributesW :: (path: *u16, attributes: u32) -> s32 #foreign kernel32;
GetFinalPathNameByHandleW :: (h: *void, buffer: *u16, size: u32, flags: u32) -> u32 #foreign kernel32;
GetTempPathW :: (size: u32, buffer: *u16) -> u32 #foreign kernel32;
CreateDirectoryW :: (path: *u16, security: *void) -> s32 #foreign kernel32;
GetTickCount64 :: () -> u64 #foreign kernel32;
GetCurrentProcessId :: () -> u32 #foreign kernel32;
GetSystemTimeAsFileTime :: (time: *u64) #foreign kernel32;
SetFileTime :: (h: *void, created: *u64, accessed: *u64, written: *u64) -> s32 #foreign kernel32;
FileTimeToLocalFileTime :: (utc: *u64, local: *u64) -> s32 #foreign kernel32;
FileTimeToSystemTime :: (time: *u64, system: *System_Time) -> s32 #foreign kernel32;
MultiByteToWideChar :: (code_page: u32, flags: u32, text: *u8, count: s32, result: *u16, size: s32) -> s32 #foreign kernel32;
WideCharToMultiByte :: (code_page: u32, flags: u32, text: *u16, count: s32, result: *u8, size: s32, default_char: *u8, used_default: *s32) -> s32 #foreign kernel32;
