// Loaded by fixture.jai only on macOS: a framework keeps its name, a plain library needs its prefix.
appkit :: #system_library "AppKit";
objc :: #system_library "objc";   // expect: P8
