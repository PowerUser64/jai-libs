// Question: do readlink, realpath, symlink and unlink, declared with #foreign, work in #run? build_new.jai tells with the first two whether its packages hold links, and where
// the home folder really is. Touches only a folder it has just made, in .out/run_links/.
#import "Basic";
#import "File";
#import "File_Utilities";
#if OS != .WINDOWS  Posix :: #import "POSIX";

ID :: "run_links";

#if OS != .WINDOWS {
    libc_for_links :: #system_library "libc";
    our_readlink :: (path: *u8, target: *u8, size: u64) -> s64 #foreign libc_for_links "readlink";
    our_realpath :: (path: *u8, resolved: *u8) -> *u8 #foreign libc_for_links "realpath";
    our_symlink  :: (target: *u8, link: *u8) -> s32 #foreign libc_for_links "symlink";
    our_unlink   :: (path: *u8) -> s32 #foreign libc_for_links "unlink";
}

#run {
    #if OS == .WINDOWS {
        print("INFO %: not this platform, skipped on %\n", ID, OS);
    } else {
        dir := scratch_dir();
        n := 1;
        while file_exists(tprint("%/try_%", dir, n)) n += 1;
        base := tprint("%/try_%", dir, n);
        make_directory_if_it_does_not_exist(base);
        make_directory_if_it_does_not_exist(tprint("%/real", base));
        kept := tprint("%/real/kept.txt", base);
        write_entire_file(kept, "kept");
        link := tprint("%/link", base);
        made := our_symlink(temp_c_string("real"), temp_c_string(link)) == 0;
        space: [4096] u8;
        link_length := our_readlink(temp_c_string(link), space.data, space.count);
        folder_answer := our_readlink(temp_c_string(tprint("%/real", base)), space.data, space.count);
        folder_error := Posix.errno();
        nothing_answer := our_readlink(temp_c_string(tprint("%/nothing", base)), space.data, space.count);
        nothing_error := Posix.errno();
        through := our_realpath(temp_c_string(tprint("%/kept.txt", link)), space.data) != null;
        resolved := ifx through then copy_string(to_string(space.data)) else "";
        direct := our_realpath(temp_c_string(kept), space.data) != null && to_string(space.data) == resolved;
        folder_stays := our_unlink(temp_c_string(tprint("%/real", base))) != 0;
        gone := our_unlink(temp_c_string(link)) == 0 && our_readlink(temp_c_string(link), space.data, space.count) < 0;
        text, ok := read_entire_file(kept);
        good := made && link_length == 4 && folder_answer == -1 && folder_error == 22 && nothing_answer == -1 && nothing_error == 2 && through && direct && folder_stays && gone && ok && text == "kept";
        print("% %: link made %, read % (4 wanted); a folder: % errno % (22); nothing: % errno % (2); realpath through it %, the same %; unlink leaves a folder %, removes the link %, and what it led to stays %\n",
              ifx good then "PASS" else "FAIL", ID, made, link_length, folder_answer, folder_error, nothing_answer, nothing_error, through, direct, folder_stays, gone, ok && text == "kept");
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
