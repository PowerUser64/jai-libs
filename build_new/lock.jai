// The lock of a library's archive, lib/<platform>.lock: a folder whose file `pid` says which process on which machine holds it. `libs` holds it while it works on the archive, or looks at it for another
// library or example that needs it. It's the old build.jai's lock too, so the two builds keep out of each other's way. (A run of this build also holds a lock of another kind, on its .build: lock_run.)
//
// There's one moment in which a kill leaves a lock that names nobody: after the folder is made, and before `pid` is in it. It's about a millisecond. Nothing can tell such a lock from that of a run which is
// just starting, so the next run says which folder to delete. Making the folder aside and renaming it into place would have no such moment, but a rename puts a folder in the place of an empty one, and an
// old build that's just starting has one. Letting go has no such moment, as the lock gets another name first: release_lock. (The old build's has.)
//
// A second run fails, naming the first, while that process is alive, and takes the lock over once it isn't, so Ctrl-C needs no cleaning up. It also fails, saying
// what to delete, when the process ID has since gone to another program, or is from another machine or container, where it means nothing here. A lock from this
// computer before it restarted is taken over, where the computer has a machine ID to show that it's the same one.

LOCK_OWNER :: "pid";

// Whether the lock is held now, and if not, why. `can_not_write` is true when there's no lock, yet this process can't make one: then it can't
// change anything there either, and can still use what's there.
take_lock :: (l: Library) -> held: bool, problem: string, can_not_write: bool {
    lock := owned(l.folder, .LIB_LOCK);
    for attempt: 1..2 {
        made_problem, taken := make_place(lock, new = true);
        if !made_problem.count {
            written := write_file(lock, LOCK_OWNER, tprint("%\n%\n", this_process(), this_machine()));
            if !written.count { clear_stale_locks(l); return true, "", false; }
            // A lock that names nobody would stop everyone until it's deleted by hand.
            clear_place(lock);
            return false, written, true;
        }
        // It can be a link, or be in a folder that is one. Then it isn't a lock, and nothing was made.
        if !taken return false, made_problem, kind_of(lock) == .NOTHING;
        path := path_of(lock);
        if kind_of(lock) != .FOLDER return false, tprint("% isn't a lock of this build's, so it stays. Delete it", path), false;
        owner, machine, known := lock_owner(path);
        if !known return false, tprint("another `libs` is working on it, or was stopped just as it started, as its lock names no process. If none is running, delete the folder %", path), false;
        // One from this computer before a restart is taken over, but only if it really was written before this boot. A boot ID can be
        // faked, as in a mount namespace, while its owner runs; and a cloned virtual machine or a sandbox sharing this one's machine
        // ID and host name has its own processes, so an ID dead here may be alive there.
        here := this_machine();
        restarted := machine.count > 0 && restarted_since(machine, here) && written_before_this_boot(tprint("%/%", path, LOCK_OWNER));
        if machine.count && machine != here && !restarted return false, tprint("another `libs` (process %, on %) is working on it, or was: on another machine, in another container, or here before a restart. From here, %, there's no telling if that's still running. If it isn't, delete the folder %", owner, machine, here, path), false;
        if !restarted && process_is_alive(owner) return false, tprint("another `libs` (process %) is working on it. If none is running, that ID has gone to another program: delete the folder %", owner, path), false;
        // Renamed first, as only one can do that, and looked at after: another run may have taken the lock over since it was read, and then it goes back. Should a
        // third run make a lock in that moment, it can't go back, and two would be at work. So the tool that installs an archive looks for its own lock again first.
        stale := owned(l.folder, .LIB_STALE_LOCK, copy_string(tprint("%", this_process())));
        moved := move_place(lock, stale);
        if moved.count return false, tprint("a `libs` that's gone (process %) left a lock that can't be removed: %", owner, moved), false;
        still, still_machine := lock_owner(path_of(stale));
        if !same_owner(owner, machine, still, still_machine) {
            move_place(stale, lock);
            return false, tprint("another `libs` is working on it. If none is running, delete the folder %", path), false;
        }
        leftover := clear_place(stale);
        if leftover.count print("note  %\n", leftover);
        if restarted print("note  % was left locked by a `libs` (process %) on this computer before it restarted, so taking it over\n", l.name, owner);
        else         print("note  % was left locked by a `libs` that's gone (process %), so taking it over\n", l.name, owner);
    }
    return false, tprint("another `libs` is working on it. If none is running, delete the folder %", path_of(lock)), false;
}

// Whether the lock that was moved aside is the one that was looked at.
same_owner :: (id: int, machine: string, still: int, still_machine: string) -> bool { return id == still && machine == still_machine; }

// Out of the way under another name, and then deleted. Deleting it where it is would begin with `pid`, and a kill after that would leave a lock that names nobody.
release_lock :: (l: Library) {
    lock  := owned(l.folder, .LIB_LOCK);
    aside := owned(l.folder, .LIB_STALE_LOCK, copy_string(tprint("%", this_process())));
    problem := move_place(lock, aside);
    if !problem.count problem = clear_place(aside);
    if problem.count print("note  %. The next run takes care of it\n", problem);
}

// Locks that were let go of or taken over by a run that was killed before it had deleted them. Only with the lock held, and not those of a process that's there: it may be about to delete its own.
clear_stale_locks :: (l: Library) {
    for tokens_of(l.folder, .LIB_STALE_LOCK) {
        if process_is_alive(whole_number(it)) continue;
        problem := clear_place(owned(l.folder, .LIB_STALE_LOCK, it));
        if problem.count print("note  %, which a stopped run left\n", problem);
    }
}

// Who a lock says owns it: on one line the process ID, on the next the machine. There's no ID a moment after a lock is made, and
// a lock that names an ID no system has is no use either.
lock_owner :: (lock: string) -> id: int, machine: string, known: bool {
    path := tprint("%/%", lock, LOCK_OWNER);
    if !file_exists(path) return 0, "", false;
    text, ok := read_entire_file(path);
    if !ok return 0, "", false;
    lines := lines_of(text);
    if !lines.count return 0, "", false;
    id := whole_number(trimmed(lines[0]));
    machine := ifx lines.count > 1 then trimmed(lines[1]) else "";
    return id, machine, id > 0 && id <= 0x7fff_ffff;
}

// True when `there`, from a lock, is this computer before a restart: the same in all but its boot ID, with a machine ID to say it's
// the same computer. Without one, a host name and namespace could be another computer's, so that's never assumed.
restarted_since :: (there: string, here: string) -> bool {
    there_at := find(there, " boot ");
    here_at  := find(here, " boot ");
    if there_at < 0 || here_at < 0 return false;
    before := cut(there, 0, there_at);
    return from(there, there_at) != from(here, here_at) && before == cut(here, 0, here_at) && holds(before, " machine ");
}

#scope_file

#if OS == .WINDOWS {
    kernel32_for_lock :: #system_library "kernel32";
    OpenProcess        :: (access: u32, inherit: s32, id: u32) -> *void #foreign kernel32_for_lock;
    GetExitCodeProcess :: (process: *void, code: *u32) -> s32 #foreign kernel32_for_lock;
    GetComputerNameA   :: (name: *u8, size: *u32) -> s32 #foreign kernel32_for_lock;
    advapi32_for_lock :: #system_library "advapi32";
    RegGetValueA       :: (key: *void, subkey: *u8, value: *u8, flags: u32, type: *u32, data: *void, size: *u32) -> s32 #foreign advapi32_for_lock;
} else {
    libc_for_lock :: #system_library "libc";
    c_gethostname :: (name: *u8, size: u64) -> s32 #foreign libc_for_lock "gethostname";
    c_time        :: (result: *s64) -> s64 #foreign libc_for_lock "time";
    #if OS == .MACOS {
        c_sysctlbyname :: (name: *u8, data: *void, size: *u64, new_data: *void, new_size: u64) -> s32 #foreign libc_for_lock "sysctlbyname";
        c_gethostuuid  :: (id: *u8, wait: *[2] s64) -> s32 #foreign libc_for_lock "gethostuuid";
    }
}

// When it can't tell, it says alive: taking a lock from a running `libs` could damage its work, while the worst of leaving one is a
// message saying what to delete.
process_is_alive :: (id: int) -> bool {
    #if OS == .WINDOWS {
        QUERY_LIMITED_INFORMATION :: 0x1000;
        INVALID_PARAMETER :: 87;  // what OpenProcess says of an ID no process has
        STILL_ACTIVE :: 259;
        process := OpenProcess(QUERY_LIMITED_INFORMATION, 0, cast(u32) id);
        if !process return GetLastError() != INVALID_PARAMETER;
        defer CloseHandle(process);
        code: u32;
        return GetExitCodeProcess(process, *code) == 0 || code == STILL_ACTIVE;
    } else {
        if Posix.kill(cast(s32) id, 0) == 0 return true;
        return Posix.errno() != Posix.ESRCH;
    }
}

// Where a process ID means something: this computer since it last started, and on Linux its PID namespace, as a container has its
// own. An owner elsewhere looks dead from here. A host name alone isn't enough, as two computers can share one, and so can a Linux
// PID namespace's number, the same for every computer's first. So it also has the computer's machine ID where one can be read, fixed for
// its life (Linux's /etc/machine-id, the Mac's hardware UUID, Windows' MachineGuid), and last, after " boot ", an ID made afresh
// each time it starts (Linux and macOS).
this_machine :: () -> string {
    parts: [..] string;
    name: [256] u8;
    #if OS == .WINDOWS {
        size: u32 = name.count;
        if GetComputerNameA(name.data, *size) && size add_part(*parts, "", to_string(name.data, size));
        guid: [128] u8;
        guid_size: u32 = guid.count;
        LOCAL_MACHINE :: 0x8000_0002;
        ONLY_TEXT :: 0x2;
        if RegGetValueA(cast(*void) LOCAL_MACHINE, temp_c_string("SOFTWARE\\Microsoft\\Cryptography"), temp_c_string("MachineGuid"), ONLY_TEXT, null, guid.data, *guid_size) == 0
            add_machine(*parts, to_string(guid.data));
    } else {
        if c_gethostname(name.data, name.count - 1) == 0 add_part(*parts, "", to_string(name.data));
        #if OS == .LINUX {
            link: [256] u8;
            length := c_readlink(temp_c_string("/proc/self/ns/pid"), link.data, link.count);
            if length > 0 add_part(*parts, "", to_string(link.data, length));
            if !add_machine(*parts, read_unsized_file("/etc/machine-id")) add_machine(*parts, read_unsized_file("/var/lib/dbus/machine-id"));
            add_part(*parts, "boot ", read_unsized_file("/proc/sys/kernel/random/boot_id"));
        }
        #if OS == .MACOS {
            // Not kern.uuid, which is the kernel build's, the same on every Mac running it.
            uuid: [16] u8;
            wait: [2] s64;  // a timespec: one second
            wait[0] = 1;
            if c_gethostuuid(uuid.data, *wait) == 0 {
                b: String_Builder;
                for uuid {
                    print_to_builder(*b, "%", formatInt(it, base = 16, minimum_digits = 2));
                    if it_index == 3 || it_index == 5 || it_index == 7 || it_index == 9 append(*b, "-");
                }
                add_machine(*parts, builder_to_string(*b));
            }
            boot: [128] u8;
            size: u64 = boot.count - 1;
            if c_sysctlbyname(temp_c_string("kern.bootsessionuuid"), boot.data, *size, null, 0) == 0 && size > 0 add_part(*parts, "boot ", to_string(boot.data));
        }
    }
    return joined(parts, " ");
}

add_part :: (parts: *[..] string, label: string, value: string) {
    text := trimmed(value);
    if text.count array_add(parts, copy_string(tprint("%1%2", label, text)));
}

// systemd writes "uninitialized" until a first boot finishes, the same on every computer then.
add_machine :: (parts: *[..] string, id: string) -> bool {
    text := trimmed(id);
    if !text.count || text == "uninitialized" return false;
    add_part(parts, "machine ", text);
    return true;
}

// Whether the file was last written before this computer started: so a lock naming a live process ID is from before a restart, and
// that ID is someone else's now. Unknown counts as no.
written_before_this_boot :: (path: string) -> bool {
    #if OS == .WINDOWS { return false; }
    else {
        boot := 0;
        #if OS == .LINUX {
            for lines_of(read_unsized_file("/proc/stat")) if begins(it, "btime ") boot = whole_number(trimmed(from(it, 6)));
        } else {
            started_at: [2] s64;  // a timeval
            size: u64 = size_of([2] s64);
            if c_sysctlbyname(temp_c_string("kern.boottime"), *started_at, *size, null, 0) == 0 boot = started_at[0];
        }
        if boot <= 0 return false;
        uptime := c_time(null) - boot;
        modified, _, exists := file_modtime_and_size(path);
        if !exists || uptime < 0 return false;
        // A few seconds' margin, for the clocks' rounding.
        started := current_time_consensus() - seconds_to_apollo(uptime + 5);
        return modified < started;
    }
}
