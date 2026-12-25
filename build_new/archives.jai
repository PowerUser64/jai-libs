// `libs`: provides a library's archive, and those of the libraries it needs. It keeps what's here and good, and otherwise downloads the published
// one. With `force` it builds from source instead: source.jai. It never does that by itself, as it can take hours and needs a C compiler and more.
//
// What can't be had again isn't deleted:
//   - an archive that its user has said to keep stays, whatever is published (`libs <library> keep`);
//   - one with no record may have been unpacked by hand, of any version, or built here. It's compared with the published one. If it's that, it gets the record. If not, or if it can't be compared, `libs` fails
//     and it stays, until its user has deleted it or said to keep it;
//   - a fetched archive that's damaged, or from an older release, stays until the new one is here, checked and unpacked. If putting the new one in its place then fails,
//     the old one goes back (archive_tool.jai). If the build is killed in the middle of that, the next run puts it back;
//   - offline, nothing that a network would be needed to get back goes.
//
// A build from source has lib/<platform> in lib/<platform>.before-build until it's done: the old build.jai from its beginning, and this one while it moves the new files in. If it was killed, the next
// `libs` of either build looks at what's there: with no archive, what was there before comes back; with one that matches its checksums,
// as after a fetch, that stays, and what the build left beside it goes; with any other, nothing says if it's what the build left or one
// made since, so `libs` fails, naming the two choices and deleting nothing. Killed after it finished, while deleting what was there before, the next
// `libs` finishes that.

Provide_Options :: struct {
    prebuilt_only: bool;   // fail on an archive that wasn't fetched
    offline: bool;
    keep: bool;            // write down that what's here is the user's own
    from_source: bool;     // build it from source, whatever is here
    script_options: [] string;  // and what to tell its script
    base: string;          // where to download from instead of the releases. What comes is checked all the same
}

// Whether the archive is here and good. Reports each library once, though several may need it.
provide_archive :: (l: Library, options: Provide_Options) -> bool {
    for provided if it.name == l.name return it.ok;
    what := tprint("archive of %", l.name);
    ok := true;
    for_needed := options;
    for_needed.keep = false;      // only the one that was named
    for_needed.from_source = false;
    for l.needs if ok ok = provide_needed(l, it, for_needed);
    #if OS == .WINDOWS for l.windows_needs if ok ok = provide_needed(l, it, for_needed);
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

// ---- The compiled tool ----

tool_path: string;
tool_tried: bool;

// Compiled the first time it's wanted, and then kept for the run.
run_archive_tool :: (l: Library, args: ..string) -> ok: bool, output: string {
    compile_archive_tool();
    if !tool_path.count return false, "the tool that checks and fetches archives didn't compile";
    command: [..] string;
    array_add(*command, tool_path);
    for args if it.count array_add(*command, it);
    ended, problem := start_and_wait(repository, ..command);
    if problem.count            return false, problem;
    if ended.how == .NOT_STARTED return false, "the tool that checks and fetches archives couldn't be started";
    return ended.how == .EXITED && ended.code == 0, tprint("%1%2", ended.output, ended.error);
}

// Into this run's folder. `all` has it compiled into its own, before its steps, which have folders of their own that are cleared.
compile_archive_tool :: () {
    if !tool_tried {
        tool_tried = true;
        r: Compile_Request;
        r.label  = "archive tool";
        r.files  = string.[copy_string(from_anywhere("build_new/archive_tool.jai"))];
        r.run_in = copy_string(from_anywhere("build_new"));
        r.name   = "archive_tool";
        tool := compile(r);
        if tool.ok tool_path = tool.path;
    }
}

#scope_file

Provided :: struct { name: string; ok: bool; }
provided: [..] Provided;

how_to_build :: (l: Library) -> string {
    return tprint("To build it from source, with a C compiler and what its README lists: <your Jai compiler> \"%/build_new.jai\" - libs % force", repository, l.name);
}

provide_needed :: (l: Library, name: string, options: Provide_Options) -> bool {
    needed := find_library(name);
    if !needed { fail(tprint("archive of %", l.name), tprint("it needs %, and no library has that name", name)); return false; }
    return provide_archive(needed, options);
}

// What's true of the archive now, or what's wrong.
provide_this :: (l: Library, options: Provide_Options) -> good: string, problem: string {
    p, has_package := package_of(l);
    if !has_package return "pure Jai, with nothing to fetch", "";
    // With nothing to lock and no way to make one, lib/ can't be written. Nor can another `libs`, and what's here may be all that's wanted.
    held, lock_problem, can_not_write := take_lock(l);
    if !held && !can_not_write return "", lock_problem;
    defer if held release_lock(l);

    if held {
        problem := tidy_after_fetches(l, p);
        if problem.count return "", problem;
    }
    if l.archive.count {
        problem := tidy_after_old_builds(l, held);
        if problem.count return "", problem;
    }

    if options.from_source {
        if !l.archive.count return "", "it's pure Jai, with no archive to build";
        if !held return "", tprint("% can't be written: %", from_anywhere(tprint("%/lib", l.folder)), lock_problem);
        good, problem := build_from_source(l, options);
        return good, problem;
    }

    folder := from_anywhere(p.folder);
    marker := tprint("%/%", folder, p.marker);
    want, has_list := published_checksum(l, p);
    stamp, stamped := stamped_package(folder);
    here := file_exists(marker);
    if options.keep && !here return "", "it isn't here, so there's nothing to keep";
    if options.keep && stamped return "here, and it was fetched, so it isn't kept as one of your own", "";
    if options.keep {
        if !held return "", tprint("% can't be written: %", from_anywhere(tprint("%/lib", l.folder)), lock_problem);
        kept, output := run_archive_tool(l, "keep", l.name, tprint("%", this_process()));
        if !kept return "", last_line(output);
        return "here, and kept from now on as one of your own", "";
    }
    if here && !stamped && has_built_record(folder) {
        if options.prebuilt_only return "", not_fetched(marker);
        as_kept, details := run_archive_tool(l, "verify-built", folder);
        if !as_kept return "", tprint("%. It's kept as one of your own, and has changed since. If that's right, say so: libs % keep. To have the published one, delete %", one_line(details), l.name, marker);
        return "here, and kept as one of your own", "";
    }
    unknown := here && !stamped;
    if unknown && !want.count && !options.prebuilt_only return tprint("here, with no record of where it's from, and nothing is published for % to compare it with", HOST), "";
    if unknown && (!want.count || options.offline || !held) {
        why := ifx !want.count then tprint("nothing is published for % to compare it with", HOST) else ifx options.offline then "offline it can't be compared with the published one" else tprint("it can't be compared with the published one, as % can't be written", from_anywhere(tprint("%/lib", l.folder)));
        return "", unknown_archive(l, marker, why);
    }
    why := "it isn't here";
    if unknown why = "it has no record of where it's from";
    else if here {
        is_old := has_list && stamp != want;
        if is_old why = "the one here is from an older release";
        else {
            matches, details := fetched_files_match(l, folder);
            if matches return "here, and matches its checksums", "";
            why = tprint("%, so it can't be used as it is", one_line(details));
        }
    }
    if options.offline return "", tprint("%, and offline nothing can be downloaded. What's here has been left as it was. With a network, %", why, how_to_get_archive(l));
    if !want.count return "", tprint("%, and tools/prebuilts.sha256 has none for %. %", why, HOST, how_to_build(l));
    if !held return "", tprint("%, and % can't be written: %", why, from_anywhere(tprint("%/lib", l.folder)), lock_problem);
    if here print("note  %: %: %\n", l.name, why, ifx unknown then "comparing it with the published one" else "getting it again");

    base := "";
    if options.base.count base = tprint("base=%", options.base);
    process := tprint("%", this_process());
    ok, output := run_archive_tool(l, "fetch", l.name, process, base);
    if !ok {
        print("%", output);
        return "", ifx unknown then last_line(output) else tprint("%. %", last_line(output), how_to_build(l));
    }
    // Looked at again as the next run will, rather than taken on trust.
    matches, details := fetched_files_match(l, folder);
    if !matches || !file_exists(marker) return "", tprint("it was fetched, but then: %", one_line(details));
    return ifx unknown then "here, and the same as the published one, so it has its record now" else "fetched, and matches its checksums", "";
}

// ---- What a killed run left ----

// A fetch that was killed: what it had downloaded goes. If it was killed while it put the new files in place, the old ones that it had moved aside go back first.
tidy_after_fetches :: (l: Library, p: Package) -> problem: string {
    for tokens_of(l.folder, .UNPACKING) {
        unpacking := owned(l.folder, .UNPACKING, it);
        if kind_of(unpacking, tprint("%/%", OLD_FILES, p.marker)) == .FILE && kind_of(owned(l.folder, p.place), p.marker) == .NOTHING {
            problem := put_old_files_back(unpacking, owned(l.folder, p.place), p.marker);
            if problem.count return tprint("a fetch was stopped as it put new files in place, and the old ones, in %, can't be put back: %", path_of(unpacking, OLD_FILES), problem);
            print("note  a fetch of % was stopped as it put new files in place, so the old ones are back\n", l.name);
        }
        problem := clear_place(unpacking);
        if problem.count print("note  %, which a stopped fetch left\n", problem);
    }
    return "";
}

tidy_after_old_builds :: (l: Library, held: bool) -> problem: string {
    lib    := owned(l.folder, .LIB);
    before := owned(l.folder, .LIB_BEFORE_BUILD);
    after  := owned(l.folder, .LIB_AFTER_BUILD);
    lib_path, before_path := path_of(lib), path_of(before);
    if kind_of(after) != .NOTHING && kind_of(before) == .NOTHING {
        problem := ifx held then clear_place(after) else "it can't be written here";
        if problem.count return tprint("a build from source finished, but what was there before it, in %, wasn't removed, and can't be now: %. Delete it", path_of(after), problem);
        print("note  a build of % from source had finished, so removing what was there before it\n", l.name);
    }
    if kind_of(before) == .NOTHING return "";
    if !held return tprint("a build from source didn't finish. % holds what it left, and % what was there before, and this can't write there to sort them out", lib_path, before_path);

    if kind_of(lib) == .LINK return tprint("a build from source didn't finish, and % is a link, so nothing is done there. What was there before is in %", lib_path, before_path);
    if kind_of(lib, archive_file(l)) == .NOTHING {
        // Looked at first: with nothing to put back, deleting what's here would only lose it.
        problem := "";
        if kind_of(before) != .FOLDER problem = "it isn't a folder";
        if !problem.count problem = clear_place(lib);
        if !problem.count problem = move_place(before, lib);
        if problem.count return tprint("a build from source was stopped, and what it left in % couldn't be replaced by what was there before it, which is in %: %", lib_path, before_path, problem);
        print("note  a build of % from source didn't finish, so what was there before it is back\n", l.name);
        return "";
    }
    p := package_of(l);
    want, has_list := published_checksum(l, p);
    stamp, stamped := stamped_package(lib_path);
    good := stamped && (!has_list || stamp == want);
    if good good = fetched_files_match(l, lib_path);
    if !good return two_choices(tprint("% can't be checked: it may be what the build left, finished or half written, or one made since", path_of(lib, archive_file(l))), before_path, lib_path);
    // An archive that was fetched can be fetched again. One built here, aside, can't.
    _, before_stamped := stamped_package(before_path);
    if !before_stamped && kind_of(before, archive_file(l)) != .NOTHING
        return two_choices(tprint("% matches its checksums, but what was there before it may be an archive built here", path_of(lib, archive_file(l))), before_path, lib_path);
    // The build began with this folder empty, and a fetch adds files without removing any, so what the fetch didn't list is the build's.
    listed: [..] string;
    array_add(*listed, STAMP);
    stamp_lines := stamp_text(lib_path);
    for lines_of(stamp_lines) {
        _, name, two := checksum_and_name(it);
        if it_index && two array_add(*listed, name);
    }
    problem := delete_unlisted(l.folder, listed);
    if problem.count return tprint("a build from source was stopped, and a good archive has come since, but what the build left beside it in % can't be removed: %. Delete what % there doesn't list", lib_path, problem, STAMP);
    problem = clear_place(before);
    if problem.count return tprint("a build from source was stopped, and a good archive has come since, but what was there before can't be removed: %. Delete it", problem);
    print("note  a build of % from source didn't finish, and a good archive has come since, so keeping that\n", l.name);
    return "";
}

two_choices :: (here: string, before: string, lib: string) -> string {
    return tprint("a build from source was stopped, and %1. Keep it: delete the folder %2 . Or go back to what was there before it: delete the folder %3 and rename %2 to that", here, before, lib);
}

fetched_files_match :: (l: Library, folder: string) -> ok: bool, details: string {
    ok, output := run_archive_tool(l, "verify", folder);
    return ok, output;
}
