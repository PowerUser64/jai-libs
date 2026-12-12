// Question: do the calls that name something in an open folder, declared with #foreign, work in #run: openat, mkdirat, renameat, unlinkat, readlinkat, fdopendir, readdir, linkat and flock? Everything that
// build_new.jai writes, moves or deletes on Linux and macOS goes through them, so that a link can't send it elsewhere. Touches only a new folder in .out/run_openat/. The only link it makes leads
// to a folder beside that one, which it made too and which must stay as it is.
#import "Basic";
#import "File";
#import "File_Utilities";
#if OS != .WINDOWS  Posix :: #import "POSIX";

ID :: "run_openat";

#if OS != .WINDOWS {
    libc_for_openat :: #system_library "libc";
    our_openat     :: (folder: s32, path: *u8, flags: s32, mode: u32) -> s32 #foreign libc_for_openat "openat";
    our_mkdirat    :: (folder: s32, path: *u8, mode: u32) -> s32 #foreign libc_for_openat "mkdirat";
    our_renameat   :: (a: s32, a_path: *u8, b: s32, b_path: *u8) -> s32 #foreign libc_for_openat "renameat";
    our_unlinkat   :: (folder: s32, path: *u8, flags: s32) -> s32 #foreign libc_for_openat "unlinkat";
    our_readlinkat :: (folder: s32, path: *u8, target: *u8, size: u64) -> s64 #foreign libc_for_openat "readlinkat";
    our_symlinkat  :: (target: *u8, folder: s32, path: *u8) -> s32 #foreign libc_for_openat "symlinkat";
    our_fdopendir  :: (folder: s32) -> *void #foreign libc_for_openat "fdopendir";
    our_readdir    :: (stream: *void) -> *u8 #foreign libc_for_openat "readdir";
    our_closedir   :: (stream: *void) -> s32 #foreign libc_for_openat "closedir";
    our_linkat     :: (a: s32, a_path: *u8, b: s32, b_path: *u8, flags: s32) -> s32 #foreign libc_for_openat "linkat";
    our_flock      :: (file: s32, what: s32) -> s32 #foreign libc_for_openat "flock";
    our_write      :: (file: s32, data: *void, size: u64) -> s64 #foreign libc_for_openat "write";
    our_close      :: (file: s32) -> s32 #foreign libc_for_openat "close";
}

#run {
    #if OS != .LINUX || CPU != .X64 {
        print("INFO %: its constants are for Linux x64, skipped on % %\n", ID, OS, CPU);
    } else {
        FOLDER :: 0x1_0000 | 0x2_0000 | 0x8_0000;   // O_DIRECTORY, O_NOFOLLOW, O_CLOEXEC
        NEW_FILE :: 1 | 0x40 | 0x80 | 0x2_0000;      // O_WRONLY, O_CREAT, O_EXCL, O_NOFOLLOW
        NAME_IN_ENTRY :: 19;
        dir := scratch_dir();
        n := 1;
        while file_exists(tprint("%/try_%", dir, n)) n += 1;
        base := tprint("%/try_%", dir, n);
        make_directory_if_it_does_not_exist(base);
        make_directory_if_it_does_not_exist(tprint("%/outside", base));
        kept := tprint("%/outside/kept.txt", base);
        write_entire_file(kept, "kept");

        root := our_openat(-100, temp_c_string(base), FOLDER, 0);
        made := our_mkdirat(root, temp_c_string("work"), 511) == 0;
        again := our_mkdirat(root, temp_c_string("work"), 511) != 0 && Posix.errno() == 17;
        work := our_openat(root, temp_c_string("work"), FOLDER, 0);
        file := our_openat(work, temp_c_string("new"), NEW_FILE, 0x1a4);
        wrote := our_write(file, "text".data, 4) == 4 && our_close(file) == 0;
        linked := our_symlinkat(temp_c_string("../outside"), work, temp_c_string("link")) == 0;
        refused := our_openat(work, temp_c_string("link"), FOLDER, 0) < 0;
        error := Posix.errno();
        space: [64] u8;
        is_link := our_readlinkat(work, temp_c_string("link"), space.data, space.count) == 10;
        renamed := our_renameat(work, temp_c_string("new"), work, temp_c_string("final")) == 0;
        // A lock that the system takes back when a process ends: the same file opened twice can't be locked twice.
        linked_again := our_linkat(work, temp_c_string("final"), work, temp_c_string("lock"), 0) == 0;
        one, two := our_openat(work, temp_c_string("lock"), 0x2_0000, 0), our_openat(work, temp_c_string("lock"), 0x2_0000, 0);
        locked := our_flock(one, 6) == 0;
        not_twice := our_flock(two, 6) != 0 && Posix.errno() == 11;
        our_close(one);
        then_free := our_flock(two, 6) == 0;
        our_close(two);
        locks := linked_again && locked && not_twice && then_free && our_unlinkat(work, temp_c_string("lock"), 0) == 0;
        stream := our_fdopendir(our_openat(work, temp_c_string("."), FOLDER, 0));
        names := 0;
        right := 0;
        while stream {
            entry := our_readdir(stream);
            if !entry break;
            name := to_string(entry + NAME_IN_ENTRY);
            names += 1;
            if name == "final" || name == "link" right += 1;
        }
        if stream our_closedir(stream);
        text, ok := read_entire_file(tprint("%/work/final", base));
        full := our_unlinkat(root, temp_c_string("work"), 0x200) != 0;
        gone := our_unlinkat(work, temp_c_string("link"), 0) == 0 && our_unlinkat(work, temp_c_string("final"), 0) == 0 && our_unlinkat(root, temp_c_string("work"), 0x200) == 0;
        our_close(work);
        our_close(root);
        stays, stays_ok := read_entire_file(kept);
        good := locks && made && again && wrote && linked && refused && is_link && renamed && names == 4 && right == 2 && ok && text == "text" && full && gone && stays_ok && stays == "kept";
        print("% %: made %, a second time refused %; wrote %, renamed %, read back %; a link isn't opened as a folder % (errno %), and is told apart %; % names listed (4), % as they should be (2); a full folder stays %, then all is removed %; what the link led to stays %; flock keeps a second one out until the first is closed %\n",
              ifx good then "PASS" else "FAIL", ID, made, again, wrote, renamed, ok && text == "text", refused, error, is_link, names, right, full, gone, stays_ok && stays == "kept", locks);
    }
}

here :: () -> string {
    dir := #filepath;
    if dir.count && dir[dir.count-1] != #char "/" && dir[dir.count-1] != #char "\\" return tprint("%/", dir);
    return dir;
}

scratch_dir :: () -> string {
    out := tprint("%.out", here());
    make_directory_if_it_does_not_exist(out);
    dir := tprint("%/%", out, ID);
    make_directory_if_it_does_not_exist(dir);
    return dir;
}

main :: () {}
