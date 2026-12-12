// A patch that fails on its way into the index leaves the index in memory as it was, with what the caller has staged and not
// written: the next [write] mustn't save half of the patch.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Extensions/Testing";
#import "git2";
#import,dir "support";

// Every entry, with all that the index keeps of it.
whole_index :: (index: Git_Index) -> string {
    text: String_Builder;
    text.allocator = temp;
    for entries(index) print_to_builder(*text, "%\n", it);
    return builder_to_string(*text,, temp);
}

DELETE_G :: "diff --git a/g.txt b/g.txt\ndeleted file mode 100644\n--- a/g.txt\n+++ /dev/null\n@@ -1 +0,0 @@\n-g\n";
CHANGE_F :: "diff --git a/f.txt b/f.txt\n--- a/f.txt\n+++ b/f.txt\n@@ -1 +1 @@\n-f\n+F\n";
RENAME_H :: "diff --git a/h.txt b/i.txt\nsimilarity index 100%\nrename from h.txt\nrename to i.txt\n";
DELETE_UNSAVED :: "diff --git a/unsaved.txt b/unsaved.txt\ndeleted file mode 100644\n--- a/unsaved.txt\n+++ /dev/null\n@@ -1 +0,0 @@\n-unsaved\n";
FILE_FOR_FOLDER :: "diff --git a/d/x b/d/x\ndeleted file mode 100644\n--- a/d/x\n+++ /dev/null\n@@ -1 +0,0 @@\n-x\ndiff --git a/d b/d\nnew file mode 100644\n--- /dev/null\n+++ b/d\n@@ -0,0 +1 @@\n+d\n";
// Added and deleted again, which libgit2 fails at with `.NOT_FOUND`, after the files before it.
ADD_AND_DELETE :: "diff --git a/n.txt b/n.txt\nnew file mode 100644\n--- /dev/null\n+++ b/n.txt\n@@ -0,0 +1 @@\n+n\ndiff --git a/n.txt b/n.txt\ndeleted file mode 100644\n--- a/n.txt\n+++ /dev/null\n@@ -1 +0,0 @@\n-n\n";

a_failed_apply_leaves_the_index_in_memory_as_it_was :: (t: *Test) {
    pin_temp_dir(t);
    Failure :: enum { HALFWAY; WRITING; }
    patches := string.[DELETE_G, RENAME_H, CHANGE_F, DELETE_UNSAVED, FILE_FOR_FOLDER, join(CHANGE_F, DELETE_G, RENAME_H, DELETE_UNSAVED, FILE_FOR_FOLDER,, temp)];
    for text, number: patches for value: enum_values_as_s64(Failure) {
        failure := cast(Failure) value;
        #if OS != .LINUX if failure == .WRITING continue;
        repo, path := new_repository(t, tprint("failed-%-%", number, failure));
        defer close(*repo);
        make_directory_if_it_does_not_exist(tprint("%/d", path));
        write_file(t, repo, "f.txt", "f\n");
        write_file(t, repo, "g.txt", "g\n");
        write_file(t, repo, "h.txt", "h\n");
        write_file(t, repo, "d/x", "x\n");
        commit_all(t, repo, "Base\n");
        index := open_index(repo);
        defer close(*index);
        expect_equal(read(*index, force = true).code, Git_Error_Code.OK);
        expect_equal(add_data(*index, "unsaved.txt", "unsaved\n").code, Git_Error_Code.OK);
        before := whole_index(index);
        file := read_file(t, tprint("%/.git/index", path));

        diff, parse_error := parse_patch(ifx failure == .HALFWAY then join(text, ADD_AND_DELETE,, temp) else text);
        defer close(*diff);
        expect(parse_error.code == .OK, error_text(parse_error));
        error: Git_Error;
        #if OS == .LINUX {
            if failure == .WRITING error = apply_without_room(repo, diff);
            else error = apply(repo, diff, .INDEX);
        } else {
            error = apply(repo, diff, .INDEX);
        }
        expect(error.code != .OK, tprint("patch %, %: applied", number, failure));
        if failure == .HALFWAY expect(error.code == .NOT_FOUND && contains(error.message, "n.txt"), error_text(error));
        expect(whole_index(index) == before, tprint("patch %, %: the index in memory has changed:\n%\nbefore:\n%", number, failure, whole_index(index), before));
        expect(read_file(t, tprint("%/.git/index", path)) == file, "the index file was written");
        expect(!file_exists(tprint("%/.git/index.lock", path)));

        // And it goes on working.
        expect_equal(write(*index).code, Git_Error_Code.OK);
        again := parse_patch(text);
        defer close(*again);
        error = apply(repo, again, .INDEX);
        expect(error.code == .OK, tprint("patch %, %: afterwards: %", number, failure, error_text(error)));
    }
} @test

#if OS == .LINUX {
    // With `.BOTH`, what the checkout has written by then stays on disk, as a change that isn't staged. The index is as it was.
    a_failed_apply_to_both_leaves_the_index_in_memory_as_it_was :: (t: *Test) {
        pin_temp_dir(t);
        repo, path := new_repository(t, "failed-both");
        defer close(*repo);
        write_file(t, repo, "f.txt", "f\n");
        write_file(t, repo, "g.txt", "g\n");
        write_file(t, repo, "h.txt", "h\n");
        commit_all(t, repo, "Base\n");
        index := open_index(repo);
        defer close(*index);
        expect_equal(read(*index, force = true).code, Git_Error_Code.OK);
        expect_equal(add_data(*index, "unsaved.txt", "unsaved\n").code, Git_Error_Code.OK);
        before := whole_index(index);
        diff := parse_patch(join(CHANGE_F, DELETE_G, RENAME_H,, temp));
        defer close(*diff);
        error := apply_without_room(repo, diff, .BOTH);
        expect(error.code != .OK, "applied");
        expect_equal(read_file(t, tprint("%/f.txt", path)), "F\n"); // So it got that far.
        expect(whole_index(index) == before, tprint("the index in memory has changed:\n%\nbefore:\n%", whole_index(index), before));
        expect_equal(write(*index).code, Git_Error_Code.OK);
        expect_equal(file_status(repo, "f.txt"), Git_Status.WT_MODIFIED);
        expect_equal(file_status(repo, "g.txt"), Git_Status.WT_DELETED);
    } @test

    // With a limit on the size of files that this process writes, as on a full disk: the patch's small objects fit, the index doesn't.
    apply_without_room :: (repo: Git_Repository, diff: Git_Diff, location := Git_Apply_Location.INDEX) -> Git_Error {
        Limit :: struct { now: u64; most: u64; }
        getrlimit :: (what: s32, limit: *Limit) -> s32 #foreign libc;
        setrlimit :: (what: s32, limit: *Limit) -> s32 #foreign libc;
        signal :: (number: s32, handler: *void) -> *void #foreign libc;
        FSIZE :: 1;
        SIGXFSZ :: 25;
        IGNORE := cast(*void) 1;
        limit: Limit;
        expect_equal(getrlimit(FSIZE, *limit), 0);
        old_handler := signal(SIGXFSZ, IGNORE);
        small := Limit.{ 200, limit.most };
        expect_equal(setrlimit(FSIZE, *small), 0);
        error := apply(repo, diff, location);
        setrlimit(FSIZE, *limit);
        signal(SIGXFSZ, old_handler);
        return error;
    }
}
