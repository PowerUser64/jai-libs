// Makes a repository in a temporary folder, commits a file to it, and reads the commit back. No network needed.
//   jaic examples/hello.jai -import_dir .. -exe hello && ./hello
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Extensions/Environment";
#import "Sort";
#import "git2";

main :: () {
    print("libgit2 %, HTTPS through %\n", git2_version(), git2_https_backend());
    path := tprint("%/jai-git2-hello", temporary_folder());
    remove_tree(path); // from an earlier run

    repo, error := init_repository(path, .{ initial_branch = "main" });
    defer close(*repo);
    if error.code != .OK {
        print("%\n", error_text(error));
        exit(1);
    }

    blob:, error = write_blob(repo, "hello\n");
    builder: Git_Tree_Builder;
    builder, error = make_tree_builder(repo);
    defer close(*builder);
    insert(*builder, "hello.txt", blob, .BLOB);
    tree:, error = write_tree(*builder);

    me := Git_Signature.{ name = "Ada Lovelace", email = "ada@example.com", time = 1700000000 };
    commit:, error = create_commit(repo, "HEAD", me, me, "Say hello\n", tree);
    if error.code != .OK {
        print("%\n", error_text(error));
        exit(1);
    }

    print("blob   %\ntree   %\ncommit %\n", to_hex(blob), to_hex(tree), to_hex(commit));
    // `git hash-object` and, with the same names and GIT_AUTHOR_DATE/GIT_COMMITTER_DATE="1700000000 +0000",
    // `git commit-tree -m "Say hello"` give the same IDs.
    assert(to_hex(blob) == "ce013625030ba8dba906f756967f9e9ca394464a");
    assert(to_hex(commit) == "3daf9bcc44f860b288e656802d219596b2324c1f");

    c, lookup_error := lookup_commit(repo, commit);
    defer close(*c);
    assert(lookup_error.code == .OK && summary(c) == "Say hello" && author(c).name == "Ada Lovelace");
    branch, branch_error := head_branch(repo);
    print("HEAD is on %, at %\n", branch, to_hex(commit, 7));

    close(*c);
    close(*builder);
    close(*repo);
    remove_tree(path);
}

// The system's folder for temporary files: $TMPDIR, %TEMP% or %TMP% if it names a folder, else /tmp.
temporary_folder :: () -> string {
    for string.["TMPDIR", "TEMP", "TMP"] {
        folder := copy_string(environment_variable(it));
        if folder && is_directory(folder) return folder;
    }
    return "/tmp";
}

// Deletes the folder `path` and everything in it. Git makes its object files read-only, which stops Windows deleting
// them, so each file is made writable first.
remove_tree :: (path: string) {
    Found :: struct {
        files: [..] string;
        folders: [..] string;
    }
    found: Found;
    found.files.allocator = temp;
    found.folders.allocator = temp;
    visit_files(path, true, *found, (info: *File_Visit_Info, found: *Found) {
        if info.is_directory && !info.is_symlink array_add(*found.folders, copy_string(info.full_name,, temp));
        else array_add(*found.files, copy_string(info.full_name,, temp));
    }, visit_directories = true, follow_directory_symlinks = false);
    for found.files {
        make_writable(it);
        file_delete(it);
    }
    // The deepest first, so each is empty when its turn comes.
    quick_sort(found.folders, (a: string, b: string) -> s64 {
        return b.count - a.count;
    });
    for found.folders delete_directory(it);
    delete_directory(path);
}

make_writable :: (path: string) {
    #if OS == .WINDOWS {
        wide, ok := Windows_Utf8.utf8_to_wide(path,, temp);
        if ok SetFileAttributesW(wide, FILE_ATTRIBUTE_NORMAL);
    } else {
        P :: #import "POSIX";
        P.chmod(temp_c_string(path), 0x1a4); // 0644
    }
}

#scope_file
#if OS == .WINDOWS {
    Windows_Utf8 :: #import "Windows_Utf8";

    kernel32 :: #system_library "kernel32";
    SetFileAttributesW :: (name: *u16, attributes: u32) -> s32 #foreign kernel32;
    FILE_ATTRIBUTE_NORMAL :: 0x80;
}
