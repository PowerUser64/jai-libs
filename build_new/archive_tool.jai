// Downloads, checks, unpacks and installs a library's published archive, and checks one that's installed. build_new.jai compiles this and
// runs it, as hashing hundreds of megabytes at compile time would take minutes. Nobody else should need to:
//
//     archive_tool verify <folder>                      are the files that its .prebuilt.sha256 lists here, and as they were?
//     archive_tool verify-built <folder>                the same for its .built-here
//     archive_tool fetch <library> <process> [base=<url>]  install this platform's archive for the process that holds the library's lock. If one is here that has no record, it's compared with that,
//                                                       and it has to be the same
//     archive_tool whole <file>                         is it an archive of objects, from its beginning to its end?
//     archive_tool keep <library> <process> [built]     write .built-here for the archive that's here: one that its user keeps, or with `built` one that the build made from source
//
// The system's curl downloads and its tar unpacks, with none of the user's settings for them. What either did is checked:
//
//   1. The package's SHA-256 must be the one in tools/prebuilts.sha256, before anything reads what's inside it.
//   2. Every path that the package lists must be plain, and what's wanted must be files and folders.
//   3. It's unpacked to one side, in a new folder whose name can't be guessed. There must then be exactly the files that it listed, none a link, and the package must still have
//      that SHA-256, in case something put another in its place meanwhile. (Put back again in time, that wouldn't show. Nor would a file that was changed between unpacking it
//      and recording its checksum. Both take a process that writes in that folder just then.)
//   4. Only then do the files move in, all of them or none: install.jai.
//
// With JAI_LIBS_OFFLINE set to anything but empty, it refuses to fetch. Like the rest of the build, it changes the disk only through owned.jai, but for the two files that it has
// curl write and the folder that it has tar fill.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "String";   // for tools/sha256.jai
#load "text.jai";
#load "disk.jai";
#load "libraries.jai";
#load "packages.jai";
#load "owned.jai";
#if OS == .WINDOWS #load "owned_windows.jai";
else               #load "owned_posix.jai";
#load "install.jai";
#load "signals.jai";
#load "lock.jai";
#load "watch_parent.jai";
#load "../tools/sha256.jai";

main :: () {
    end_with_the_parent();   // it would go on downloading, and its library's lock is the build's
    words := get_command_line_arguments();
    here := with_plain_slashes(#filepath);
    while here.count && here[here.count-1] == #char "/" here.count -= 1;
    problem := find_libraries(folder_of(here));
    if problem.count die("%", problem);
    set_working_directory(repository);
    if words.count == 3 && words[1] == "verify"            verify(words[2], STAMP);
    else if words.count == 3 && words[1] == "verify-built" verify(words[2], BUILT_RECORD);
    else if (words.count == 4 || (words.count == 5 && words[4] == "built")) && words[1] == "keep"
        keep_what_is_here(words[2], whole_number(words[3]), built = words.count == 5);
    else if words.count == 3 && words[1] == "whole"        whole(words[2]);
    else if (words.count == 4 || (words.count == 5 && begins(words[4], "base="))) && words[1] == "fetch"
        fetch(words[2], whole_number(words[3]), ifx words.count == 5 then from(words[4], 5) else "");
    else die("usage: archive_tool verify <folder> | verify-built <folder> | whole <file> | keep <library> <process> [built] | fetch <library> <process> [base=<url>]");
}

die :: (format: string, args: ..Any) {
    // Windows doesn't delete a folder that's held.
    for * holding release_folder(it);
    holding.count = 0;
    if give_up_on.library.count {
        unpacking := give_up_on;
        give_up_on = .{};
        problem := clear_place(unpacking);
        if problem.count print("note  %; the next fetch tries again\n", problem);
    }
    print(format, ..args);
    print("\n");
    exit(1);
}

// ---- Checking what's installed ----

verify :: (folder: string, record: string) {
    stamp, ok := stamp_text(folder, record);
    if !ok die("% has no %", folder, record);
    bad := 0;
    listed := 0;
    for lines_of(stamp) {
        if it_index == 0 || !it.count continue;
        want, name, two := checksum_and_name(it);
        if !two || !is_plain_path(name) { print("%/% has a bad line: %\n", folder, record, it); bad += 1; continue; }
        listed += 1;
        path := tprint("%/%", folder, name);
        got := ifx file_exists(path) then checksum_of(path) else "";
        if !got.count       { print("% is missing\n", path); bad += 1; }
        else if got != want { print("% doesn't match its checksum\n", path); bad += 1; }
    }
    if !listed die("%/% lists no files, from an older fetch", folder, record);
    if bad exit(1);
}

// Goes from member to member, so an archive that was cut off is found. A thin one, which only names its objects, begins in another way.
whole :: (path: string) {
    bytes, ok := read_entire_file(path);
    if !ok die("can't read %", path);
    START :: "!<arch>\n";
    HEADER :: 60;
    if !begins(bytes, START) die("% isn't an archive of objects", path);
    at := START.count;
    members := 0;
    while at < bytes.count {
        size := -1;
        if at + HEADER <= bytes.count && bytes[at + 58] == #char "`" && bytes[at + 59] == #char "\n" size = whole_number(trimmed(cut(bytes, at + 48, 10)));
        if size < 0 || at + HEADER + size > bytes.count die("% is broken, or cut off, at byte %", path, at);
        at += HEADER + size + (size & 1);
        members += 1;
    }
    if members < 2 die("% holds no objects", path);   // the first is the list of names
    print("% members\n", members);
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

    destination := owned(l.folder, p.place);
    _, stamped := stamped_package(path_of(destination));
    unknown := kind_of(destination, p.marker) != .NOTHING && !stamped;
    if unknown && has_built_record(path_of(destination)) die("%", not_fetched(path_of(destination, p.marker)));
    must_hold_lock(l, holder);
    if p.place == .LIB {
        problem, _ := make_place(destination, new = false);
        if problem.count die("%", problem);
    }

    token, random := new_token();
    if !random die("can't make a name that nobody can guess");
    unpacking := owned(l.folder, .UNPACKING, token);
    made := make_place(unpacking, new = true);
    if made.count die("%", made);
    held, not_held := hold_folder(unpacking);
    if not_held.count die("%", not_held);
    array_add(*holding, held);
    aside := held.path;      // for curl and tar. They can't be sent elsewhere by a link in its place: see owned.jai

    PACKED :: "package";
    base := ifx base_given.count then base_given else PREBUILT_BASE;
    give_up_on = unpacking;
    version, unclear := version_of_release(l);
    if unclear.count die("%", unclear);
    download(tprint("%/%-%/%", base, l.name, version, p.asset), unpacking, aside, PACKED, only_https = !base_given.count);
    got := checksum_of(path_of(unpacking, PACKED));
    if got != want die("% isn't the package it should be, so nothing was unpacked: its SHA-256 is %, and %/tools/prebuilts.sha256 says %", p.asset, got, l.folder, want);

    names := wanted_files(aside, PACKED, p);
    if !has(names, p.marker) die("% holds no %", p.asset, p.marker);
    problem := make_folders(unpacking, FILES);
    if problem.count die("%", problem);
    new_files := unpack(unpacking, aside, PACKED, p, names);
    for * holding release_folder(it);
    holding.count = 0;
    if kind_of(unpacking) != .FOLDER || kind_of(unpacking, FILES) != .FOLDER die("% isn't the folder that it was when % was unpacked, so something else is changing it", path_of(unpacking), p.asset);

    b: String_Builder;
    print_to_builder(*b, "%\n", want);
    there, same: [..] bool;     // of the files in their place, before anything moves
    for names {
        checksum := checksum_of(path_of(unpacking, tprint("%/%", new_files, it)));
        if !checksum.count die("can't read %", path_of(unpacking, tprint("%/%", new_files, it)));
        print_to_builder(*b, "%  %\n", checksum, it);
        if unknown {
            array_add(*there, kind_of(destination, it) != .NOTHING);
            array_add(*same, kind_of(destination, it) == .FILE && checksum_of(path_of(destination, it)) == checksum);
        }
    }
    if unknown && !is_the_published_one(names, there, same, p.marker) die("%", unknown_archive(l, path_of(destination, p.marker), tprint("it isn't the one in %-%'s %", l.name, version, p.asset)));
    if checksum_of(path_of(unpacking, PACKED)) != want die("% changed while it was unpacked, so it isn't used", p.asset);
    problem = write_file(unpacking, STAMP, builder_to_string(*b));
    if problem.count die("%", problem);

    must_hold_lock(l, holder);
    problem = install_files(unpacking, new_files, names, p.marker, destination);
    if problem.count {
        // With old files in it that couldn't be put back, it's the user's to sort out.
        if kind_of(unpacking, tprint("%/%", OLD_FILES, p.marker)) != .NOTHING give_up_on = .{};
        die("%", problem);
    }
    give_up_on = .{};
    problem = clear_place(unpacking);
    if problem.count print("note  %; the next fetch tries again\n", problem);
    print("installed %\n", path_of(destination, p.marker));
}

// For an archive that its user built: what it is now, so that a change shows later.
keep_what_is_here :: (name: string, holder: int, built: bool) {
    l := find_library(name);
    if !l die("no library is named %", name);
    p, exists := package_of(l);
    if !exists die("% has nothing to keep", name);
    destination := owned(l.folder, p.place);
    must_hold_lock(l, holder);
    if kind_of(destination, p.marker) != .FILE die("there's no %", path_of(destination, p.marker));
    files: [..] string;
    collect_files(path_of(destination), "", *files);
    b: String_Builder;
    print_to_builder(*b, "%: not a published archive. Written by build_new.jai.\n", ifx built then BUILT_FROM_SOURCE else "Kept on purpose");
    for files {
        if it == STAMP || it == BUILT_RECORD || (p.only.count && !holds(it, p.only)) continue;
        checksum := checksum_of(path_of(destination, it));
        if !checksum.count die("can't read %", path_of(destination, it));
        print_to_builder(*b, "%  %\n", checksum, it);
    }
    token, random := new_token();
    if !random die("can't make a name that nobody can guess");
    unpacking := owned(l.folder, .UNPACKING, token);
    problem := make_place(unpacking, new = true);
    if problem.count die("%", problem);
    give_up_on = unpacking;
    problem = write_file(unpacking, BUILT_RECORD, builder_to_string(*b));
    if !problem.count problem = move_file(unpacking, BUILT_RECORD, destination, BUILT_RECORD, replace = true);
    if problem.count die("%", problem);
    give_up_on = .{};
    problem = clear_place(unpacking);
    if problem.count print("note  %; the next fetch tries again\n", problem);
}

FILES :: "files";        // what tar fills, in the folder of an unpacking

give_up_on: Owned;       // what die clears first, when it's set
holding: [..] Held_Folder;   // what it lets go of before that: the folders that curl and tar write in

// The build that started this may be gone, and another may have taken its lock over. Then nothing here is this program's to change.
must_hold_lock :: (l: Library, holder: int) {
    owner, _, known := lock_owner(path_of(owned(l.folder, .LIB_LOCK)));
    if !known || owner != holder die("process % no longer holds %'s lock, so this stops", holder, l.name);
}

// ---- The system's programs ----

// Starts a command with the system's curl or tar, with nothing of the user's that changes what they do: TAR_OPTIONS alone can have tar unpack anywhere. curl
// keeps what says how to reach the network and whom to trust there.
//
// On Windows by their full paths, as Git for Windows has a tar of its own on PATH, which can't read a .zip.
start_with :: (name: string) -> [..] string {
    command: [..] string;
    #if OS == .WINDOWS {
        for string.["TAR_OPTIONS", "TAR_READER_OPTIONS", "TAR_WRITER_OPTIONS", "TAPE", "CURL_HOME"] set_environment(it, "");
        path := tprint("%/System32/%.exe", with_plain_slashes(environment("SystemRoot")), name);
        if !file_exists(path) die("% isn't here. Windows 10 and later have it", path);
        array_add(*command, copy_string(path));
    } else {
        array_add(*command, "/usr/bin/env", "-i", "LC_ALL=C");
        keep(*command, "PATH");
        if name == "curl" for NETWORK_VARIABLES keep(*command, it);
        array_add(*command, name);
    }
    return command;
}

NETWORK_VARIABLES :: string.["https_proxy", "HTTPS_PROXY", "http_proxy", "all_proxy", "ALL_PROXY", "no_proxy", "NO_PROXY", "SSL_CERT_FILE", "SSL_CERT_DIR", "CURL_CA_BUNDLE"];

keep :: (command: *[..] string, name: string) {
    value := environment(name);
    if value.count array_add(command, copy_string(tprint("%1=%2", name, value)));
}

// `env` says that it couldn't find a program with this exit code.
NOT_FOUND :: 127;

// Waits between tries when a download may be tried again, so three tries in all.
RETRY_WAITS_S :: int.[2, 8];

// Downloads to one side, so that being stopped can't leave part of a file under the name that's used.
download :: (url: string, unpacking: Owned, aside: string, name: string, only_https: bool) {
    part := copy_string(tprint("%.part", name));
    get_with_curl(url, tprint("%/%", aside, part), only_https);
    if kind_of(unpacking, part) != .FILE die("GET %: nothing was written", url);
    problem := move_file(unpacking, part, unpacking, name);
    if problem.count die("%", problem);
}

// Returns only if it's all there, as far as curl can say. A connection that fails or breaks off is tried again, since one can be lost on the way, and so is an answer of 502, 503 or 504. Any
// other answer isn't, and neither is a certificate that doesn't check out. tools/build_common_new.jai downloads with this too.
get_with_curl :: (url: string, path: string, only_https: bool) {
    print("GET %\n", url);
    command := start_with("curl");
    array_add(*command, ..curl_arguments(url, path, only_https));
    for attempt: 0..RETRY_WAITS_S.count {
        result, output, error := run_command(..command, capture_and_return_output = true);
        if result.type == .FAILED_TO_LAUNCH || (result.type == .EXITED && result.exit_code == NOT_FOUND) die("can't start curl, which downloads the archives. Is it installed, and on PATH?");
        status := whole_number(trimmed(output));   // 0 if no answer came, and -1 if curl didn't say
        if result.type == .EXITED && result.exit_code == 0 && status < 400 return;
        why := one_line(error);
        if result.type != .EXITED die("GET %: curl was stopped: %", url, why);
        if !why.count why = tprint("HTTP %", status);
        // The answer decides, if it was an error. The exit code can't, as some curls end with another than 22 then, such as 56 over HTTP/2.
        may_pass := ifx status >= 400 then is_passing_status(status) else is_lost_connection(result.exit_code);
        if attempt == RETRY_WAITS_S.count || !may_pass die("GET %: %", url, why);
        print("GET %: %, trying again in % s\n", url, why, RETRY_WAITS_S[attempt]);
        sleep_milliseconds(cast(s32) (RETRY_WAITS_S[attempt] * 1000));
    }
}

// -q must come first: it ignores the user's own settings, which could turn checks off. A redirect may only lead to https, and not for ever.
// The file goes to --output, so all that curl prints to its standard output is the last answer's status, which get_with_curl reads.
curl_arguments :: (url: string, to: string, only_https: bool) -> [..] string {
    a: [..] string;
    array_add(*a, "-q", "--fail", "--location", "--max-redirs", "10", "--silent", "--show-error", "--connect-timeout", "30", "--speed-limit", "1", "--speed-time", "300", "--write-out", "%{http_code}");
    if only_https array_add(*a, "--proto", "=https");
    array_add(*a, "--proto-redir", "=https", "--output", to, url);
    return a;
}

// With no error for an answer, whether curl's exit code says that a connection failed or broke off, rather than that the server's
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

// What a server says when one behind it didn't answer, which passes: bad gateway, service unavailable, gateway timeout.
is_passing_status :: (status: int) -> bool { return status == 502 || status == 503 || status == 504; }

run_tar :: (folder: string, args: ..string) -> string {
    command := start_with("tar");
    array_add(*command, ..args);
    result, output, error := run_command(..command, working_directory = folder, capture_and_return_output = true);
    if result.type == .FAILED_TO_LAUNCH || (result.type == .EXITED && result.exit_code == NOT_FOUND) die("can't start tar, which unpacks the archives. Is it installed, and on PATH?");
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
        bare := ifx ends(name, "/") then cut(name, 0, name.count - 1) else name;   // a folder
        if !is_plain_path(bare) die("unsafe path in %: %", p.asset, it);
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
        // Twice on a disk that takes A and a for one, too.
        for wanted if same_but_for_case(it, relative) die("% holds % twice, so it isn't used", p.asset, relative);
        array_add(*wanted, copy_string(relative));
    }
    return wanted;
}

// Unpacks, and checks that what's there is what was listed. Returns the folder that holds the wanted files, in the folder of the unpacking.
unpack :: (unpacking: Owned, aside: string, packed: string, p: Package, wanted: [] string) -> string {
    inside := cut(p.inside, 0, p.inside.count - 1);
    into, not_held := hold_folder(unpacking, FILES);
    if not_held.count die("%", not_held);
    array_add(*holding, into);
    run_tar(aside, "-x", "-m", "--no-same-owner", "--no-same-permissions", "-f", packed, "-C", into.path, inside);
    // From the folder that tar was given down, as a link could be on the way too.
    found: [..] string;
    collect_files(path_of(unpacking, FILES), "", *found);
    for wanted if !has(found, tprint("%1%2", p.inside, it)) die("% listed %, but unpacking it didn't write it", p.asset, it);
    for found {
        if !begins(it, p.inside) die("unpacking % wrote %, outside what was asked for", p.asset, it);
        relative := from(it, p.inside.count);
        if !has(wanted, relative) && (!p.only.count || holds(relative, p.only)) die("unpacking % wrote %, which it didn't list", p.asset, it);
    }
    return copy_string(tprint("%/%", FILES, inside));
}

same_but_for_case :: (a: string, b: string) -> bool {
    if a.count != b.count return false;
    for i: 0..a.count-1 if lower(a[i]) != lower(b[i]) return false;
    return true;
}
lower :: (c: u8) -> u8 { return ifx c >= #char "A" && c <= #char "Z" then c + 32 else c; }

collect_files :: (folder: string, prefix: string, found: *[..] string) {
    for entries_in(folder) {
        path := tprint("%/%", folder, it.name);
        if link_at(path) != .NOT_A_LINK die("unpacking wrote a link, or something there's no telling about: %", path);
        if it.is_folder collect_files(copy_string(path), copy_string(tprint("%1%2/", prefix, it.name)), found);
        else            array_add(found, copy_string(tprint("%1%2", prefix, it.name)));
    }
}
