// `libs`: provides a library's archive, and those of the libraries it needs. It keeps what's here and good, and otherwise downloads the published
// one. Building from source isn't here yet, and it says so; until it is, the old build.jai does that.
//
// It never deletes what it can't replace:
//   - an archive with no stamp was built here. It stays, whatever is published;
//   - a fetched archive that's damaged, or from an older release, stays until the new one is here, checked and unpacked;
//   - offline, nothing that a network would be needed to get back goes.
//
// A build from source, which only the old build.jai does, moves lib/<platform> to lib/<platform>.before-build first. If it was killed, the next
// `libs` of either build looks at what's there: with no archive, what was there before comes back; with one that matches its checksums,
// as after a fetch, that stays, and what the build left beside it goes; with any other, nothing says if it's what the build left or one
// made since, so `libs` fails, naming the two choices and deleting nothing. Killed after it finished, while deleting what was there before, the next
// `libs` finishes that.

Provide_Options :: struct {
    prebuilt_only: bool;   // fail on an archive that wasn't fetched
    offline: bool;
    base: string;          // where to download from instead of the releases. What comes is checked all the same
}

// Whether the archive is here and good. Reports each library once, though several may need it.
provide_archive :: (l: Library, options: Provide_Options) -> bool {
    for provided if it.name == l.name return it.ok;
    what := tprint("archive of %", l.name);
    ok := true;
    for l.needs if ok ok = provide_needed(l, it, options);
    #if OS == .WINDOWS for l.windows_needs if ok ok = provide_needed(l, it, options);
    if ok {
        good, problem := provide_this(l, options);
        if problem.count { fail(what, problem); ok = false; }
        else             pass(tprint("%: %", what, good));
    } else fail(what, "a library it needs has none");
    p: Provided;
    p.name = l.name;
    p.ok = ok;
    array_add(*provided, p);
    return ok;
}

how_to_get_archive :: (l: Library) -> string {
    return tprint("Run: <your Jai compiler> \"%/build_new.jai\" - libs %", repository, l.name);
}

#scope_file

Provided :: struct { name: string; ok: bool; }
provided: [..] Provided;

NO_SOURCE_BUILDS :: "build_new.jai can't build from source yet; the old build.jai can";

provide_needed :: (l: Library, name: string, options: Provide_Options) -> bool {
    needed := find_library(name);
    if !needed { fail(tprint("archive of %", l.name), tprint("it needs %, and no library has that name", name)); return false; }
    return provide_archive(needed, options);
}

// What's true of the archive now, or what's wrong.
provide_this :: (l: Library, options: Provide_Options) -> good: string, problem: string {
    p, has_package := package_of(l);
    if !has_package return "pure Jai, with nothing to fetch", "";
    go_on, held, lock_problem := take_lock(l);
    if !go_on return "", lock_problem;
    defer if held release_lock(l);

    if l.archive.count {
        problem := tidy_after_old_builds(l, held);
        if problem.count return "", problem;
    }

    folder := from_anywhere(p.folder);
    marker := tprint("%/%", folder, p.marker);
    want, has_list := published_checksum(l, p);
    stamp, stamped := stamped_package(folder);
    here := file_exists(marker);
    if here && !stamped {
        if options.prebuilt_only return "", tprint("% wasn't fetched, so nothing can check it. Delete % to fetch one", marker, folder);
        return "here, and built here, so there's no checksum to check it against", "";
    }
    why := "it isn't here";
    if here {
        is_old := has_list && stamp != want;
        if is_old why = "the one here is from an older release";
        else {
            matches, details := fetched_files_match(l, folder);
            if matches return "here, and matches its checksums", "";
            why = tprint("%, so it can't be used as it is", one_line(details));
        }
    }
    if options.offline return "", tprint("%, and offline nothing can be downloaded. What's here has been left as it was. With a network, %", why, how_to_get_archive(l));
    if !want.count return "", tprint("%, and tools/prebuilts.sha256 has none for %. %", why, HOST, NO_SOURCE_BUILDS);
    if !held return "", tprint("%, and % can't be written", why, from_anywhere(tprint("%/lib", l.folder)));
    if here print("note  %: %: getting it again\n", l.name, why);

    base := "";
    if options.base.count base = tprint("base=%", options.base);
    process := tprint("%", this_process());
    ok, output := run_archive_tool(l, "fetch", l.name, process, base);
    if !ok {
        print("%", output);
        return "", tprint("%. %", last_line(output), NO_SOURCE_BUILDS);
    }
    // Looked at again as the next run will, rather than taken on trust.
    matches, details := fetched_files_match(l, folder);
    if !matches || !file_exists(marker) return "", tprint("it was fetched, but then: %", one_line(details));
    return "fetched, and matches its checksums", "";
}

// ---- What a killed build from source left ----

tidy_after_old_builds :: (l: Library, held: bool) -> problem: string {
    before := place_of(l, .LIB_BEFORE_BUILD);
    after  := place_of(l, .LIB_AFTER_BUILD);
    lib    := place_of(l, .LIB);
    if file_exists(after) && !file_exists(before) {
        problem := ifx held then delete_build_folder(l.folder, .LIB_AFTER_BUILD) else "it can't be written here";
        if problem.count return tprint("a build from source finished, but what was there before it, in %, wasn't removed, and can't be now: %. Delete it", after, problem);
        print("note  a build of % from source had finished, so removing what was there before it\n", l.name);
    }
    if !file_exists(before) return "";
    if !held return tprint("a build from source didn't finish. % holds what it left, and % what was there before, and this can't write there to sort them out", lib, before);

    archive := from_anywhere(archive_path(l));
    if !file_exists(archive) {
        // Checked first: with nothing to put back, deleting what's here would only lose it.
        problem := "";
        if file_exists(lib) || link_at(lib) == .LINK problem = delete_build_folder(l.folder, .LIB);
        if !problem.count && !file_move(before, lib) problem = "it can't be moved";
        if problem.count return tprint("a build from source was stopped, and what it left in % couldn't be replaced by what was there before it, which is in %: %", lib, before, problem);
        print("note  a build of % from source didn't finish, so what was there before it is back\n", l.name);
        return "";
    }
    p := package_of(l);
    want, has_list := published_checksum(l, p);
    stamp, stamped := stamped_package(lib);
    good := stamped && (!has_list || stamp == want);
    if good good = fetched_files_match(l, lib);
    if !good return two_choices(tprint("% can't be checked: it may be what the build left, finished or half written, or one made since", archive), before, lib);
    // An archive that was fetched can be fetched again. One built here, aside, can't.
    _, before_stamped := stamped_package(before);
    if !before_stamped && file_exists(tprint("%/%", before, archive_file(l)))
        return two_choices(tprint("% matches its checksums, but what was there before it may be an archive built here", archive), before, lib);
    // The build began with this folder empty, and a fetch adds files without removing any, so what the fetch didn't list is the build's.
    listed: [..] string;
    array_add(*listed, STAMP);
    stamp_lines := stamp_text(lib);
    for lines_of(stamp_lines) {
        _, name, two := checksum_and_name(it);
        if it_index && two array_add(*listed, name);
    }
    problem := delete_unlisted(l.folder, listed);
    if problem.count return tprint("a build from source was stopped, and a good archive has come since, but what the build left beside it in % can't be removed: %. Delete what % there doesn't list", lib, problem, STAMP);
    problem = delete_build_folder(l.folder, .LIB_BEFORE_BUILD);
    if problem.count return tprint("a build from source was stopped, and a good archive has come since, but what was there before can't be removed: %. Delete it", problem);
    print("note  a build of % from source didn't finish, and a good archive has come since, so keeping that\n", l.name);
    return "";
}

two_choices :: (here: string, before: string, lib: string) -> string {
    return tprint("a build from source was stopped, and %1. Keep it: delete the folder %2 . Or go back to what was there before it: delete the folder %3 and rename %2 to that", here, before, lib);
}

place_of :: (l: Library, kind: Folder_Kind) -> string {
    return copy_string(from_anywhere(tprint("%/%", l.folder, place_in_library(kind))));
}

// ---- The compiled tool ----

tool_path: string;
tool_tried: bool;

// Compiled the first time it's wanted, and then kept for the run.
run_archive_tool :: (l: Library, args: ..string) -> ok: bool, output: string {
    if !tool_tried {
        tool_tried = true;
        r: Compile_Request;
        r.label  = "archive tool";
        r.files  = string.[copy_string(from_anywhere("build_new/archive_tool.jai"))];
        r.run_in = copy_string(from_anywhere("build_new"));
        r.folder = copy_string(tprint("%/%", from_anywhere(l.folder), PROGRAMS));
        r.name   = "archive_tool";
        tool := compile(r);
        if tool.ok tool_path = tool.path;
    }
    if !tool_path.count return false, "the tool that checks and fetches archives didn't compile";
    command: [..] string;
    array_add(*command, tool_path);
    for args if it.count array_add(*command, it);
    result, output, error := run_command(..command, working_directory = repository, capture_and_return_output = true);
    return result.type == .EXITED && result.exit_code == 0, tprint("%1%2", output, error);
}

fetched_files_match :: (l: Library, folder: string) -> ok: bool, details: string {
    ok, output := run_archive_tool(l, "verify", folder);
    return ok, output;
}
