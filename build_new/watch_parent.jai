// For a compiled program that the build starts, and that must not outlive it: the test runner, and the archive tool.
#import "Thread";

PARENT_ENDED :: 3;   // the exit code

// From here on this program ends when its parent does, as when the build is killed or stopped with Ctrl-C. On Linux so do the tests that the runner has started (testing/jai_libs_testing/process.jai). It asks who its
// parent is, and doesn't have the system send it a signal when that ends (PR_SET_PDEATHSIG), as the system goes by the parent's thread, and nobody knows how long a compiler's thread lives.
//
// If the parent has ended before this is called, it takes the new parent for the old. Then it only does what it was started for, and each test has its time limit. On Windows the build's job ends it.
end_with_the_parent :: () {
    #if OS != .WINDOWS {
        parent = parent_process();
        if thread_init(*watcher, watch_the_parent) thread_start(*watcher);
    }
}

#scope_file

#if OS != .WINDOWS {
    parent: int;
    watcher: Thread;

    watch_the_parent :: (thread: *Thread) -> s64 {
        while parent_process() == parent sleep_milliseconds(50);
        exit(PARENT_ENDED);
        return 0;
    }
}
