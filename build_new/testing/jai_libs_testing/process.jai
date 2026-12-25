// How a test and what it starts end together, and when the build does.
//
//   - On Linux and macOS the build starts the test as the leader of a process group, and ends that group when the test has ended or is out of time (build_new/test_process.jai). Nothing to do here
//     for that. On Linux the system is asked to end the test when the build's process ends, as a Ctrl-C or a kill doesn't reach a group of its own. What the test had started goes on then.
//     macOS has nothing as simple: there a test goes on until it ends by itself, as with `jacket test` on both.
//   - On Windows the test puts itself in a job that ends every process in it once nobody holds it open, and only this process does. So they go when it does, however it ends. It's a new job without
//     a name, so nothing is in it but this process and what that starts from here on. All of it is in the build's own job too (end_children_with_this), so it ends when the build does.
//
// On Linux a test asks for that itself, so if the runner ends between starting it and this, the test goes on until it ends by itself. The time is short, and nothing that counts is lost: the build is gone by then.
//
// A child that makes a group or session of its own gets away, as it would from a terminal.

#scope_module

end_with_the_build :: () {
    #if OS == .WINDOWS {
        job := CreateJobObjectW(null, null);
        if !job return;
        limits: [18] u64;   // JOBOBJECT_EXTENDED_LIMIT_INFORMATION, 144 bytes; LimitFlags is the 32 bits at byte 16
        KILL_ON_JOB_CLOSE :: 0x2000;
        limits[2] = KILL_ON_JOB_CLOSE;
        EXTENDED_LIMITS :: 9;
        // The job stays open until the process ends: that's the point of it.
        if SetInformationJobObject(job, EXTENDED_LIMITS, limits.data, size_of(type_of(limits))) AssignProcessToJobObject(job, GetCurrentProcess());
    } else #if OS == .LINUX {
        WHEN_THE_PARENT_ENDS :: 1;   // PR_SET_PDEATHSIG: for this process only
        KILL :: 9;
        c_prctl(WHEN_THE_PARENT_ENDS, KILL, 0, 0, 0);
    }
}

#scope_file

#if OS == .WINDOWS {
    kernel32_for_jobs :: #system_library "kernel32";
    CreateJobObjectW         :: (security: *void, name: *u16) -> *void #foreign kernel32_for_jobs;
    SetInformationJobObject  :: (job: *void, kind: s32, information: *void, size: u32) -> s32 #foreign kernel32_for_jobs;
    AssignProcessToJobObject :: (job: *void, process: *void) -> s32 #foreign kernel32_for_jobs;
    GetCurrentProcess        :: () -> *void #foreign kernel32_for_jobs;
} else #if OS == .LINUX {
    libc_for_prctl :: #system_library "libc";
    c_prctl :: (what: s32, a: u64, b: u64, c: u64, d: u64) -> s32 #foreign libc_for_prctl "prctl";
}
