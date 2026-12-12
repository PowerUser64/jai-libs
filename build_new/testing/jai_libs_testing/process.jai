// What makes a timeout end everything that a test started, and not only the test. build_new.jai can only stop the process that it started itself, so
// the test's process gathers its own:
//
//   - on Linux and macOS it leads a process group, which whatever it starts is in too, and writes its ID to a file. The build sends that group a signal;
//   - on Windows it's in a job that ends every process in it once nobody holds it open, and only this process does. So they go when it does,
//     however it ends.
//
// The same for a build that's killed, or stopped with Ctrl-C, which a test doesn't hear of in a group of its own: it would go on, and one that never ends would do so past its time limit too.
//
//   - on Linux the system kills the test when the build's process ends. What the test had started goes on;
//   - on Windows the test and what it started are in the build's own job as well (end_children_with_this), so all of it ends;
//   - macOS has nothing as simple. There a test goes on until it ends by itself, as with `jacket test` on both.
//
// A child that makes a group or session of its own gets away, as it would from a terminal.

#scope_module

lead_own_processes :: (process_file: string) {
    #if OS == .WINDOWS {
        job := CreateJobObjectW(null, null);
        if !job return;
        limits: [18] u64;   // JOBOBJECT_EXTENDED_LIMIT_INFORMATION, 144 bytes; LimitFlags is the 32 bits at byte 16
        KILL_ON_JOB_CLOSE :: 0x2000;
        limits[2] = KILL_ON_JOB_CLOSE;
        EXTENDED_LIMITS :: 9;
        // The job stays open until the process ends: that's the point of it.
        if SetInformationJobObject(job, EXTENDED_LIMITS, limits.data, size_of(type_of(limits))) AssignProcessToJobObject(job, GetCurrentProcess());
    } else {
        #if OS == .LINUX {
            WHEN_THE_PARENT_ENDS :: 1;   // PR_SET_PDEATHSIG
            KILL :: 9;
            c_prctl(WHEN_THE_PARENT_ENDS, KILL, 0, 0, 0);
        }
        if c_setpgid(0, 0) == 0 write_entire_file(process_file, tprint("%\n", c_getpid()));
    }
}

#scope_file

#if OS == .WINDOWS {
    kernel32_for_jobs :: #system_library "kernel32";
    CreateJobObjectW         :: (security: *void, name: *u16) -> *void #foreign kernel32_for_jobs;
    SetInformationJobObject  :: (job: *void, kind: s32, information: *void, size: u32) -> s32 #foreign kernel32_for_jobs;
    AssignProcessToJobObject :: (job: *void, process: *void) -> s32 #foreign kernel32_for_jobs;
    GetCurrentProcess        :: () -> *void #foreign kernel32_for_jobs;
} else {
    libc_for_groups :: #system_library "libc";
    c_setpgid :: (process: s32, group: s32) -> s32 #foreign libc_for_groups "setpgid";
    c_getpid  :: () -> s32 #foreign libc_for_groups "getpid";
    #if OS == .LINUX c_prctl :: (what: s32, a: u64, b: u64, c: u64, d: u64) -> s32 #foreign libc_for_groups "prctl";
}
