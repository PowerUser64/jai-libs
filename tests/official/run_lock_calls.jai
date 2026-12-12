// Question: do the POSIX calls behind build.jai's download lock work in #run: mkdir (which must fail with EEXIST on a folder
// that is there), getpid, and kill(pid, 0), which sends no signal and only asks whether the process exists?
#import "Basic";
#import "File";

ID :: "run_lock_calls";

#if OS != .WINDOWS  Posix :: #import "POSIX";

#run {
    #if OS == .WINDOWS {
        print("INFO %: not this platform (uses sh), skipped on %\n", ID, OS);
    } else {
        dir := scratch_dir();
        n := 1;
        path := "";
        made := false;
        while n < 1000 {  // the first lock_<n> that isn't there yet
            path = tprint("%/lock_%", dir, n);
            if Posix.mkdir(temp_c_string(path), 511) == 0 { made = true; break; }
            n += 1;
        }
        again := Posix.mkdir(temp_c_string(path), 511);
        exists := Posix.errno() == Posix.EEXIST;
        pid := Posix.getpid();
        alive := Posix.kill(pid, 0) == 0;
        good := made && again != 0 && exists && pid > 0 && alive;
        print("% %: made a folder %, a second mkdir failed with EEXIST %, getpid gave a process % that kill(pid, 0) finds %\n",
              ifx good then "PASS" else "FAIL", ID, made, again != 0 && exists, pid > 0, alive);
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
