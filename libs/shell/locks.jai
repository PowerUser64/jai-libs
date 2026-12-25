// SPDX-License-Identifier: MIT
// A lock for moments: no thread keeps one for longer than it takes to start a process. It's a number, so there's nothing to set up.
#scope_module

// Taken by the number of the process that holds it. One that this process was forked from may have held it at that moment, and the
// thread that did doesn't exist here, so nobody would give it back.
take_lock :: (lock: *s32) {
    me := os_this_process();
    while !compare_and_swap(lock, 0, me) {
        holder := lock.*;
        if holder != 0 && holder != me && compare_and_swap(lock, holder, me) return;
        sleep_milliseconds(1);
    }
}

give_lock :: (lock: *s32) { compare_and_swap(lock, os_this_process(), 0); }

#scope_file

#import "Atomics";
