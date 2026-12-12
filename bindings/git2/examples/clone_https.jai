// Clones a small public repository over HTTPS and checks its known history. Given local servers with a self-signed
// and an expired certificate, it checks both are refused; on Linux, given the authority that signed the expired one
// and a server with a good certificate from it, that a trusted certificate gets past the check, so the refusals are
// about the certificates. Needs the network, so it isn't one of the examples `build.jai` runs; CI runs it on every
// platform, with the servers from tests/tls/serve.py:
//   jaic examples/clone_https.jai -import_dir .. -exe clone_https && ./clone_https
//   python tests/tls/serve.py ./clone_https       (adds <self-signed URL> <expired URL> <CA file> <good URL>)
//   python tests/tls/serve.py ./clone_https local (only those servers, so no network)
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Extensions/Environment";
#import "Sort";
#import "String";
#import "git2";

URL :: "https://github.com/libgit2/TestGitRepository";
// What `git ls-remote https://github.com/libgit2/TestGitRepository` reports for refs/heads/master and
// refs/tags/annotated_tag^{}. The repository is libgit2's own test fixture and doesn't change.
MASTER :: "49322bb17d3acc9146f98c97d078513228bbf3c0";
ANNOTATED_TAG_COMMIT :: "c070ad8c08840c8116da865b2d65593a6bb9cd2a";

main :: () {
    args := get_command_line_arguments();
    local := args.count > 1 && args[1] == "local";
    servers := args;
    servers.data += 1 + cast(int) local;
    servers.count -= 1 + cast(int) local;
    if servers.count != 4 && (local || servers.count != 0) {
        print("usage: % [[local] <self-signed URL> <expired URL> <CA file> <good URL>]\n", args[0]);
        exit(2);
    }
    print("libgit2 %, HTTPS through %\n", git2_version(), git2_https_backend());
    #if OS == .LINUX {
        print("CA certificates from %\n", git2_certificate_location());
        // A bundle that isn't there is refused, and the system's stays in use: the clone below still works.
        missing := git2_set_certificate_locations("/no/such/bundle.pem");
        if missing.code == .OK {
            print("FAIL: a missing certificate bundle was accepted\n");
            exit(1);
        }
    }
    git2_set_timeouts(connect_ms = 30_000, io_ms = 60_000);

    failures := 0;
    if local print("skipped: the clone, which needs the network\n");
    else failures += clone_known_repository();

    if servers.count == 4 {
        #if OS == .LINUX {
            // Trust the test authority: the good certificate then passes, and the expired one fails only for its dates.
            trust_error := git2_set_certificate_locations(servers[2]);
            if trust_error.code != .OK {
                print("FAIL: couldn't trust %: %\n", servers[2], error_text(trust_error));
                failures += 1;
            }
            good_path := tprint("%/jai-git2-good-certificate", temporary_folder());
            remove_tree(good_path);
            good, good_error := clone(servers[3], good_path);
            close(*good);
            remove_tree(good_path);
            // It isn't a Git server, so the clone fails, but after the certificate check: on HTTP's 404.
            if good_error.code != .CERTIFICATE && good_error.code != .OK && contains(good_error.message, "404") {
                print("ok: % passed the certificate check, then: %\n", servers[3], good_error.message);
            } else {
                print("FAIL: % gave %, not a 404 past the certificate check\n", servers[3], error_text(good_error));
                failures += 1;
            }
        }
        for url: string.[servers[0], servers[1]] {
            bad_path := tprint("%/jai-git2-bad-certificate-%", temporary_folder(), it_index);
            remove_tree(bad_path);
            bad, bad_error := clone(url, bad_path);
            close(*bad);
            if bad_error.code == .CERTIFICATE {
                print("ok: % refused: %\n", url, bad_error.message);
            } else {
                print("FAIL: % gave %, not a CERTIFICATE error\n", url, error_text(bad_error));
                failures += 1;
            }
            remove_tree(bad_path);
        }
    } else {
        print("skipped: the certificate refusals, with no local servers given\n");
    }

    if failures {
        print("% checks failed\n", failures);
        exit(1);
    }
    print("all HTTPS checks passed\n");
}

// Clones URL and checks what came. Returns how many checks failed.
clone_known_repository :: () -> int {
    failures := 0;
    path := tprint("%/jai-git2-clone-https", temporary_folder());
    remove_tree(path);

    Progress :: struct {
        calls: int;
        objects: int;
    }
    progress: Progress;
    options: Git_Clone_Options;
    on_progress(*options.callbacks, *progress, (p: *Progress, transfer: Git_Transfer_Progress) -> bool {
        p.calls += 1;
        p.objects = transfer.received_objects;
        return true;
    });

    repo, error := clone(URL, path, options);
    defer close(*repo);
    if error.code != .OK {
        print("FAIL: cloning %: %\n", URL, error_text(error));
        exit(1);
    }
    print("cloned % objects, % progress reports\n", progress.objects, progress.calls);

    head, head_error := head_id(repo);
    if head_error.code != .OK || to_hex(head) != MASTER {
        print("FAIL: HEAD is % (%), expected %\n", to_hex(head), error_text(head_error), MASTER);
        failures += 1;
    } else {
        print("ok: HEAD is %\n", MASTER);
    }

    tagged, tag_error := resolve_revision(repo, "annotated_tag^{commit}");
    if tag_error.code != .OK || to_hex(tagged) != ANNOTATED_TAG_COMMIT {
        print("FAIL: annotated_tag is % (%), expected %\n", to_hex(tagged), error_text(tag_error), ANNOTATED_TAG_COMMIT);
        failures += 1;
    } else {
        print("ok: annotated_tag is on %\n", ANNOTATED_TAG_COMMIT);
    }

    if progress.calls == 0 {
        print("FAIL: the progress callback never ran\n");
        failures += 1;
    }

    // Every file of HEAD's tree is in the working tree.
    commit, commit_error := lookup_commit(repo, head);
    defer close(*commit);
    tree, tree_error := lookup_tree(repo, tree_id(commit));
    defer close(*tree);
    checked := 0;
    for entries(tree) {
        if it.type != .BLOB continue;
        if !file_exists(tprint("%/%", path, it.name)) {
            print("FAIL: % wasn't checked out\n", it.name);
            failures += 1;
        }
        checked += 1;
    }
    if commit_error.code != .OK || tree_error.code != .OK || checked == 0 {
        print("FAIL: couldn't read HEAD's tree: % / %\n", error_text(commit_error), error_text(tree_error));
        failures += 1;
    } else {
        print("ok: % files checked out\n", checked);
    }

    close(*tree);
    close(*commit);
    close(*repo);
    remove_tree(path);
    return failures;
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
