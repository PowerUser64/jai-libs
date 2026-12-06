// The probe's switch for allocating in process: the environment variable AUDIO_PLUGIN_PROBE_ALLOCATE, read when the
// probe activates. It's deliberately not a parameter, a state or an event, so that no host, validator or fuzzer can
// reach it through any format's API; only the tests/probe/allocates*.jai programs set it, before loading the probe.
// #loaded by probe.jai and by those programs.

PROBE_ALLOCATE_VARIABLE :: "AUDIO_PLUGIN_PROBE_ALLOCATE";

#if OS == .WINDOWS {
    #scope_file
    probe_kernel32 :: #system_library "kernel32";
    GetEnvironmentVariableA :: (name: *u8, buffer: *u8, size: u32) -> u32 #foreign probe_kernel32;
    SetEnvironmentVariableA :: (name: *u8, value: *u8) -> s32 #foreign probe_kernel32;
    #scope_export

    // Whether the variable is set to "1" in this process.
    probe_allocation_requested :: () -> bool {
        buffer: [8] u8;
        n := GetEnvironmentVariableA(PROBE_ALLOCATE_VARIABLE.data, buffer.data, buffer.count);
        return n == 1 && buffer[0] == #char "1";
    }

    // Sets the variable to "1" for this process, and plugins it loads.
    request_probe_allocation :: () {
        SetEnvironmentVariableA(PROBE_ALLOCATE_VARIABLE.data, "1".data);
    }
} else {
    #scope_file
    Probe_Posix :: #import "POSIX";
    #scope_export

    probe_allocation_requested :: () -> bool {
        value := Probe_Posix.getenv(PROBE_ALLOCATE_VARIABLE.data);
        return value != null && value[0] == #char "1" && value[1] == 0;
    }

    request_probe_allocation :: () {
        Probe_Posix.setenv(PROBE_ALLOCATE_VARIABLE.data, "1".data, 1);
    }
}
