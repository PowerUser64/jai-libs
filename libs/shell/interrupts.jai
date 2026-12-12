// SPDX-License-Identifier: MIT
// A program's own Ctrl-C handler from Extensions/Io, which only Jacket has. BUILD_OS is a name only Jacket declares.
#scope_module

#if #exists(BUILD_OS) {
    Io :: #import "Extensions/Io";

    // Whether that handler has caught one.
    program_was_interrupted :: () -> bool { return Io.interrupted(); }
} else {
    // There's no such handler, so nothing to see. A program's own can call [kill].
    program_was_interrupted :: () -> bool { return false; }
}
