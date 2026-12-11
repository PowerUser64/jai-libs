// Downloads, checks, unpacks and installs a library's published archive, and checks one that's installed. build_new.jai compiles this and
// runs it, as hashing hundreds of megabytes at compile time would take minutes. Nobody else should need to:
//
//     archive_tool verify <folder>                      are the files that its .prebuilt.sha256 lists here, and as they were?
//     archive_tool fetch <library> <process> [base=<url>]  install this platform's archive for the process that holds the library's lock
//
// The system's curl downloads and its tar unpacks. What either did is checked:
//
//   1. The package's SHA-256 must be the one in tools/prebuilts.sha256, before anything reads what's inside it.
//   2. Every path the package lists must stay inside the folder it's unpacked into, and what's wanted must be plain files and folders.
//   3. It's unpacked to one side, in lib/<platform>.unpacking, and there must then be exactly the files that it listed, none a link.
//   4. Only then do the files move in: first the old archive goes, then come the record, the other files, and the archive last. Stopped
//      before that, what was here is untouched; stopped during it, the archive is missing, and the next run fetches it.
//
// With JAI_LIBS_OFFLINE set to anything but empty, it refuses to fetch.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "String";   // for tools/sha256.jai
#load "text.jai";
#load "disk.jai";
#load "libraries.jai";
#load "packages.jai";
#load "deleting.jai";
#load "lock.jai";
#load "../tools/sha256.jai";

main :: () {
    words := get_command_line_arguments();
    here := with_plain_slashes(#filepath);
    while here.count && here[here.count-1] == #char "/" here.count -= 1;
    problem := find_libraries(folder_of(here));
    if problem.count die("%", problem);
    set_working_directory(repository);
    if words.count == 3 && words[1] == "verify" verify(words[2]);
    else if (words.count == 4 || (words.count == 5 && begins(words[4], "base="))) && words[1] == "fetch"
        fetch(words[2], whole_number(words[3]), ifx words.count == 5 then from(words[4], 5) else "");
    else die("usage: archive_tool verify <folder> | fetch <library> <process> [base=<url>]");
}

die :: (format: string, args: ..Any) {
    print(format, ..args);
    print("\n");
    exit(1);
}

// ---- Checking what's installed ----

verify :: (folder: string) {
    stamp, ok := stamp_text(folder);
    if !ok die("% has no %", folder, STAMP);
    bad := 0;
    listed := 0;
    for lines_of(stamp) {
        if it_index == 0 || !it.count continue;
        want, name, two := checksum_and_name(it);
        if !two || !is_safe_path(name) { print("%/% has a bad line: %\n", folder, STAMP, it); bad += 1; continue; }
        listed += 1;
        path := tprint("%/%", folder, name);
        got := ifx file_exists(path) then checksum_of(path) else "";
        if !got.count       { print("% is missing\n", path); bad += 1; }
        else if got != want { print("% doesn't match its checksum\n", path); bad += 1; }
    }
    if !listed die("%/% lists no files, from an older fetch", folder, STAMP);
    if bad exit(1);
}

checksum_of :: (path: string) -> string {
    bytes, ok := read_entire_file(path);
    if !ok return "";
    result := sha256_hex(cast([] u8) bytes);
    free(bytes);
    return result;
}

// ---- Fetching ----

fetch :: (name: string, holder: int, base_given: string) {
    l := find_library(name);
    if !l die("no library is named %", name);
    p, exists := package_of(l);
    if !exists die("% has nothing to fetch", name);
    want, has_list := published_checksum(l, p);
    if !want.count die("%/tools/prebuilts.sha256 has no line for %", l.folder, p.asset);
    if !l.version.count die("%/% has no version", l.folder, MANIFEST);
    if environment("JAI_LIBS_OFFLINE").count die("offline, so not downloading %, since JAI_LIBS_OFFLINE is set", p.asset);

    destination := from_anywhere(p.folder);
    marker := tprint("%/%", destination, p.marker);
    _, stamped := stamped_package(destination);
    if file_exists(marker) && !stamped die("% was built here, not fetched, so it can't be got back, and nothing replaces it. Delete % to fetch one", marker, destination);
    // Agents and people link big archives in from elsewhere. Writing through such a link would change that place.
    for string.[folder_of(destination), destination] {
        if link_at(it) == .LINK    die("% is a link, so nothing is written there", it);
        if link_at(it) == .UNKNOWN die("there's no telling whether % is a link, so nothing is written there", it);
    }
    must_hold_lock(l, holder);

    aside := from_anywhere(tprint("%/%", l.folder, place_in_library(.UNPACKING)));
    leftover := delete_build_folder(l.folder, .UNPACKING);
    if leftover.count die("%", leftover);
    if !make_folder(aside) die("can't make the folder %", aside);

    PACKED :: "package";
    packed := tprint("%/%", aside, PACKED);
    base := ifx base_given.count then base_given else PREBUILT_BASE;
    download(tprint("%/%-%/%", base, l.name, l.version, p.asset), packed, only_https = !base_given.count);
    got := checksum_of(packed);
    if got != want {
        clear_aside(l);
        die("% isn't the package it should be, so nothing was unpacked: its SHA-256 is %, and %/tools/prebuilts.sha256 says %", p.asset, got, l.folder, want);
    }

    names := wanted_files(aside, PACKED, p);
    has_marker := false;
    for names if it == p.marker has_marker = true;
    if !has_marker die("% holds no %", p.asset, p.marker);
    unpacked := unpack(aside, PACKED, p, names);

    b: String_Builder;
    print_to_builder(*b, "%\n", want);
    for names {
        checksum := checksum_of(tprint("%/%", unpacked, it));
        if !checksum.count die("can't read %/%", unpacked, it);
        print_to_builder(*b, "%  %\n", checksum, it);
    }
    new_stamp := tprint("%/stamp", aside);
    stamp_lines := builder_to_string(*b);
    if !write_entire_file(new_stamp, stamp_lines) || !same_text(new_stamp, stamp_lines) die("can't write %, is the disk full?", new_stamp);

    // Every folder first, so that nothing but moves is left to go wrong.
    for names if !make_folder(folder_of(tprint("%/%", destination, it))) die("can't make the folder of %/%", destination, it);
    must_hold_lock(l, holder);
    if file_exists(marker) && !file_delete(marker) die("can't replace %", marker);
    move_into_place(new_stamp, tprint("%/%", destination, STAMP));
    for names if it != p.marker move_into_place(tprint("%/%", unpacked, it), tprint("%/%", destination, it));
    move_into_place(tprint("%/%", unpacked, p.marker), marker);
    clear_aside(l);
    print("installed %\n", marker);
}

same_text :: (path: string, text: string) -> bool {
    there, ok := read_entire_file(path);
    return ok && there == text;
}

clear_aside :: (l: Library) {
    problem := delete_build_folder(l.folder, .UNPACKING);
    if problem.count print("note  %; the next fetch tries again\n", problem);
}

// The build that started this may be gone, and another may have taken its lock over. Then nothing here is this program's to change.
must_hold_lock :: (l: Library, holder: int) {
    owner, _, known := lock_owner(from_anywhere(tprint("%/%", l.folder, place_in_library(.LOCK))));
    if !known || owner != holder die("process % no longer holds %'s lock, so this stops", holder, l.name);
}

// A move that takes the old file's place. Windows may not do that in one step.
move_into_place :: (from: string, to: string) {
    if file_move(from, to) && !file_exists(from) return;
    if file_exists(to) && !file_delete(to) die("can't replace %", to);
    if !file_move(from, to) die("can't move % to %", from, to);
}

// ---- The system's programs ----

// On Windows by their full paths: Git for Windows has a tar of its own on PATH, which can't read a .zip.
system_program :: (name: string) -> string {
    #if OS == .WINDOWS {
        path := tprint("%/System32/%.exe", with_plain_slashes(environment("SystemRoot")), name);
        if file_exists(path) return path;
        die("% isn't here. Windows 10 and later have it", path);
    }
    return name;
}

// Waits between tries when a connection fails, so three tries in all.
RETRY_WAITS_S :: int.[2, 8];

// Downloads to one side, so that being stopped can't leave part of a file under the name that's used. A failed connection is tried
// again, since one can be lost on the way; an answer from the server isn't, whatever it says, and neither is a certificate that doesn't check out.
download :: (url: string, to: string, only_https: bool) {
    print("GET %\n", url);
    part := tprint("%.part", to);
    command: [..] string;
    // -q first: it ignores the user's own settings, which could turn checks off.
    array_add(*command, system_program("curl"), "-q", "--fail", "--location", "--silent", "--show-error", "--connect-timeout", "30", "--speed-limit", "1", "--speed-time", "300");
    if only_https array_add(*command, "--proto", "=https");
    array_add(*command, "--proto-redir", "=https", "--output", part, url);
    for attempt: 0..RETRY_WAITS_S.count {
        result, output, error := run_command(..command, capture_and_return_output = true);
        if result.type == .FAILED_TO_LAUNCH die("can't start curl, which downloads the archives. Is it installed, and on PATH?");
        if result.type == .EXITED && result.exit_code == 0 {
            if !file_exists(part) die("GET %: nothing was written", url);
            if !file_move(part, to) die("can't move % to %", part, to);
            return;
        }
        why := one_line(error);
        if result.type != .EXITED die("GET %: curl was stopped: %", url, why);
        if attempt == RETRY_WAITS_S.count || !is_lost_connection(result.exit_code) die("GET %: %", url, why);
        print("GET %: %, trying again in % s\n", url, why, RETRY_WAITS_S[attempt]);
        sleep_milliseconds(cast(s32) (RETRY_WAITS_S[attempt] * 1000));
    }
}

// Whether curl's exit code says that a connection failed or broke off, rather than that the server answered with an error (22), its
// certificate is wrong (60), or the disk is full (23).
is_lost_connection :: (code: s32) -> bool {
    for s32.[
        5,   // the proxy's name can't be found
        6,   // the host's name can't be found
        7,   // can't connect
        16,  // HTTP/2 broke
        18,  // only part of the file came
        28,  // too slow
        35,  // the TLS handshake broke off
        52,  // no answer
        55,  // sending failed
        56,  // receiving failed
        92,  // an HTTP/2 stream broke
    ] if code == it return true;
    return false;
}

run_tar :: (folder: string, args: ..string) -> string {
    command: [..] string;
    array_add(*command, system_program("tar"));
    array_add(*command, ..args);
    result, output, error := run_command(..command, working_directory = folder, capture_and_return_output = true);
    if result.type == .FAILED_TO_LAUNCH die("can't start tar, which unpacks the archives. Is it installed, and on PATH?");
    if result.type != .EXITED || result.exit_code != 0 die("tar % failed in %: %", args[0], folder, one_line(error));
    return output;
}

// The files wanted from the package, relative to `inside`. Ends the program if any path in the package could lead outside, or if
// anything wanted is a link or something stranger.
wanted_files :: (folder: string, packed: string, p: Package) -> [..] string {
    names := lines_of(run_tar(folder, "-tf", packed));
    // The same entries in the same order, as `ls -l` would print them: the first letter says what each is.
    details := lines_of(run_tar(folder, "-tvf", packed));
    if names.count != details.count die("% lists % entries one way and % another, so it isn't used", p.asset, names.count, details.count);
    wanted: [..] string;
    for names {
        name := ifx begins(it, "./") then from(it, 2) else it;
        if !name.count continue;
        if !is_safe_path(name) die("unsafe path in %: %", p.asset, it);
        if !begins(name, p.inside) continue;
        detail := details[it_index];
        kind := ifx detail.count then detail[0] else #char "?";
        is_link := kind == #char "l" || kind == #char "h" || holds(detail, " -> ") || holds(detail, " link to ");
        if is_link die("% holds a link, %, so it isn't used", p.asset, name);
        if kind != #char "-" && kind != #char "d" die("% holds something that isn't a file or a folder, %, so it isn't used", p.asset, name);
        relative := from(name, p.inside.count);
        if kind == #char "d" || !relative.count || relative[relative.count-1] == #char "/" continue;
        if p.only.count && !holds(relative, p.only) continue;
        if relative == STAMP die("% holds a %, so it isn't used", p.asset, STAMP);
        if has(wanted, relative) die("% holds % twice, so it isn't used", p.asset, relative);
        array_add(*wanted, copy_string(relative));
    }
    return wanted;
}

// Unpacks, and checks that what's there is what was listed. Returns the folder that holds the wanted files.
unpack :: (aside: string, packed: string, p: Package, wanted: [] string) -> string {
    FILES :: "files";
    if !make_folder(tprint("%/%", aside, FILES)) die("can't make a folder in %", aside);
    inside := cut(p.inside, 0, p.inside.count - 1);
    run_tar(aside, "-x", "-m", "--no-same-owner", "--no-same-permissions", "-f", packed, "-C", FILES, inside);
    top := copy_string(tprint("%/%/%", aside, FILES, inside));
    // From the folder that tar was given down, as a link could be on the way too.
    found: [..] string;
    collect_files(tprint("%/%", aside, FILES), "", *found);
    for wanted if !has(found, tprint("%1%2", p.inside, it)) die("% listed %, but unpacking it didn't write it", p.asset, it);
    for found {
        if !begins(it, p.inside) die("unpacking % wrote %, outside what was asked for", p.asset, it);
        relative := from(it, p.inside.count);
        if !has(wanted, relative) && (!p.only.count || holds(relative, p.only)) die("unpacking % wrote %, which it didn't list", p.asset, it);
    }
    return top;
}

collect_files :: (folder: string, prefix: string, found: *[..] string) {
    for entries_in(folder) {
        path := tprint("%/%", folder, it.name);
        if link_at(path) != .NOT_A_LINK die("unpacking wrote a link, or something there's no telling about: %", path);
        if it.is_folder collect_files(copy_string(path), copy_string(tprint("%1%2/", prefix, it.name)), found);
        else            array_add(found, copy_string(tprint("%1%2", prefix, it.name)));
    }
}
