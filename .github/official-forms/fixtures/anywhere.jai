// Loaded by fixture.jai on every system, and by nothing else.
kernel32 :: #system_library "kernel32";   // expect: P8
#if OS == .WINDOWS ok32 :: #system_library "kernel32";
