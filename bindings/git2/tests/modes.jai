// A patch that doesn't say a file's mode leaves it as it is: an executable file stays one. libgit2's git_apply makes it one that isn't.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Extensions/Testing";
#import "git2";
#import,dir "support";

RUN_RENAMED :: "diff --git a/run.sh b/new.sh\nsimilarity index 100%\nrename from run.sh\nrename to new.sh\n";
RUN_COPIED :: "diff --git a/run.sh b/new.sh\nsimilarity index 100%\ncopy from run.sh\ncopy to new.sh\n";
RUN_CHANGED :: "diff --git a/run.sh b/run.sh\n--- a/run.sh\n+++ b/run.sh\n@@ -1 +1 @@\n-run\n+ran\n";
RUN_CHANGED_AGAIN :: "diff --git a/run.sh b/run.sh\n--- a/run.sh\n+++ b/run.sh\n@@ -1 +1 @@\n-ran\n+run again\n";
MODE_ON :: "diff --git a/run.sh b/run.sh\nold mode 100644\nnew mode 100755\n";
MODE_OFF :: "diff --git a/run.sh b/run.sh\nold mode 100755\nnew mode 100644\n";

// run.sh and g.txt are committed, run.sh as an executable file or not, and it's the same on disk.
mode_case :: (t: *Test, name: string, executable: bool) -> Git_Repository, path: string {
    repo, path := new_repository(t, name);
    write_file(t, repo, "run.sh", "run\n");
    write_file(t, repo, "g.txt", "g\n");
    if executable set_executable(t, tprint("%/run.sh", path), true);
    index := open_index(repo);
    defer close(*index);
    expect_equal(add_all(*index).code, Git_Error_Code.OK);
    if executable set_staged_mode(*index, "run.sh", .BLOB_EXECUTABLE); // Windows has none on disk.
    expect_equal(write(*index).code, Git_Error_Code.OK);
    return repo, path;
}

set_staged_mode :: (index: *Git_Index, path: string, mode: Git_File_Mode) {
    entry := C.git_index_get_bypath(index.handle, temp_c_string(path), 0).*;
    entry.mode = cast(u32) mode;
    expect(C.git_index_add(index.handle, *entry) == 0);
}

staged_mode :: (repo: Git_Repository, path: string) -> Git_File_Mode {
    index := open_index(repo);
    defer close(*index);
    for entries(index) if it.path == path return cast(Git_File_Mode) it.mode;
    return .UNREADABLE;
}

set_executable :: (t: *Test, path: string, on: bool) {
    #if OS != .WINDOWS {
        chmod :: (path: *u8, mode: u32) -> s32 #foreign libc_for_modes;
        expect(begins_with(path, temp_dir(t)), path);
        expect_equal(chmod(temp_c_string(path), ifx on then cast(u32) 0x1ed else 0x1a4), 0);
    }
}

is_executable_on_disk :: (path: string) -> bool {
    #if OS == .WINDOWS return false;
    else {
        access :: (path: *u8, mode: s32) -> s32 #foreign libc_for_modes;
        return access(temp_c_string(path), 1) == 0;
    }
}

#if OS != .WINDOWS libc_for_modes :: #system_library "libc";

a_patch_without_a_mode_keeps_the_files :: (t: *Test) {
    pin_temp_dir(t);
    Mode_Case :: struct { patch: string; path: string; keeps := true; executable: bool; copy: bool; }
    cases := Mode_Case.[
        .{ patch = RUN_RENAMED, path = "new.sh" },
        .{ patch = RUN_COPIED, path = "new.sh", copy = true },
        .{ patch = RUN_CHANGED, path = "run.sh" },
        .{ patch = join(RUN_CHANGED, RUN_CHANGED_AGAIN,, temp), path = "run.sh" },
        // One that says it's otherwise, before one that doesn't.
        .{ patch = join(MODE_ON, RUN_CHANGED,, temp), path = "run.sh", keeps = false, executable = true },
        .{ patch = join(MODE_OFF, RUN_CHANGED,, temp), path = "run.sh", keeps = false, executable = false },
    ];
    for c, number: cases for executable: bool.[true, false] for location: Git_Apply_Location.[.WORKDIR, .INDEX, .BOTH] for by_hunk: bool.[false, true] {
        if c.copy && location != .INDEX continue; // Refused: see copies.jai.
        if !c.keeps && executable == c.executable continue; // Its "old mode" isn't so.
        if by_hunk && number != 2 continue;
        if OS == .WINDOWS && location == .WORKDIR continue;
        repo, path := mode_case(t, tprint("modes-%-%-%-%", number, executable, location, by_hunk), executable);
        defer close(*repo);
        diff, parse_error := parse_patch(c.patch);
        defer close(*diff);
        expect(parse_error.code == .OK, tprint("case %: %", number, error_text(parse_error)));
        options: Git_Apply_Options;
        if by_hunk options.only_hunks = .[0];
        error := apply(repo, diff, location, options);
        if OS == .WINDOWS && location == .BOTH && executable {
            // No file on disk is executable there, and libgit2 finds that it isn't the staged one, with any patch: see the README.
            expect(error.code == .APPLY_FAIL && contains(error.message, "does not match index"), tprint("case %: %", number, error_text(error)));
            expect(staged_mode(repo, "run.sh") == .BLOB_EXECUTABLE);
            expect_equal(read_file(t, tprint("%/run.sh", path)), "run\n");
            continue;
        }
        expect(error.code == .OK, tprint("case %, %, %: %", number, executable, location, error_text(error)));
        wanted := ifx c.keeps then executable else c.executable;
        if location != .WORKDIR expect(staged_mode(repo, c.path) == (ifx wanted then Git_File_Mode.BLOB_EXECUTABLE else .BLOB), tprint("case %, %, %: staged as %", number, executable, location, staged_mode(repo, c.path)));
        if location != .INDEX && OS != .WINDOWS expect(is_executable_on_disk(tprint("%/%", path, c.path)) == wanted, tprint("case %, %, %: on disk", number, executable, location));
    }
} @test

// The same diff, applied to one repository and then to another, takes each one's mode.
a_mode_isnt_kept_in_the_diff :: (t: *Test) {
    pin_temp_dir(t);
    diff := parse_patch(RUN_RENAMED);
    defer close(*diff);
    for executable: bool.[true, false, true] {
        repo := mode_case(t, tprint("twice-%-%", it_index, executable), executable);
        defer close(*repo);
        expect_equal(apply(repo, diff, .INDEX).code, Git_Error_Code.OK);
        expect(staged_mode(repo, "new.sh") == (ifx executable then Git_File_Mode.BLOB_EXECUTABLE else .BLOB), tprint("%", executable));
    }
} @test

#if OS != .WINDOWS {
    // For the working tree it's the file's own, whatever is staged. With `core.fileMode` off, `git apply` makes one that isn't executable.
    the_working_trees_mode_is_the_files :: (t: *Test) {
        pin_temp_dir(t);
        for file_modes: bool.[true, false] for on_disk: bool.[true, false] {
            repo, path := mode_case(t, tprint("disk-%-%", file_modes, on_disk), !on_disk);
            set_executable(t, tprint("%/run.sh", path), on_disk);
            config := open_config(repo, .LOCAL);
            expect_equal(set_bool(config, "core.filemode", file_modes).code, Git_Error_Code.OK);
            close(*config);
            close(*repo);
            repo = open_repository(path);
            defer close(*repo);
            diff := parse_patch(RUN_CHANGED);
            defer close(*diff);
            error := apply(repo, diff, .WORKDIR);
            expect(error.code == .OK, tprint("%, %: %", file_modes, on_disk, error_text(error)));
            expect(is_executable_on_disk(tprint("%/run.sh", path)) == (file_modes && on_disk), tprint("%, on disk %", file_modes, on_disk));
            expect_equal(read_file(t, tprint("%/run.sh", path)), "ran\n");
            // And for the index it's the staged one, whatever is on disk: here the other.
            set_executable(t, tprint("%/run.sh", path), on_disk);
            error = apply(repo, diff, .INDEX);
            expect(error.code == .OK, error_text(error));
            expect(staged_mode(repo, "run.sh") == (ifx on_disk then Git_File_Mode.BLOB else .BLOB_EXECUTABLE), tprint("%, on disk %: staged as %", file_modes, on_disk, staged_mode(repo, "run.sh")));
        }
    } @test
}
