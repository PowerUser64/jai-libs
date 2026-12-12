// The build system for the whole repository. Run it from anywhere:
//
//     jaic build.jai -interp                     everything: archives, tests, examples, integration test, demo
//     jaic build.jai -interp -- <command> [binding...] [force] [prebuilt-only] [offline]
//
// Commands:
//     list         the bindings, and whether this platform's archive is in place
//     libs         provide archives: keep what exists, else download a published one, checked against the library's
//                  tools/prebuilts.sha256, else build from source. Archives are never committed
//     test         each binding's `jacket test`
//     examples     build each binding's examples, and run those needing no downloads or input. An example folder's own
//                  jai-libs.toml says what else it needs, which this provides first
//     integration  tests/integration/all_bindings.jai: every binding in one program, checked. Its models are optional: it
//                  says what it skipped without them, or fails with JAI_LIBS_REQUIRE_MODELS set
//     demo         tests/demo/demo.jai: every binding working together on one job
//     all          all of the above, in order (the default)
//
// Libraries live in bindings/<name>/, ports/<name>/ and libs/<name>/. Name them to limit `libs`, `test` and `examples`, such as `-- test sqlite faust`. With `force`, `libs` rebuilds
// from source even when an archive exists. With `prebuilt-only`, `libs` fails rather than building anything. Building from source needs a C/C++ compiler and the tools each binding's
// README lists; everything else needs only Jacket and a linker.
//
// With `offline`, nothing this starts connects to the network, on any command. `libs` uses an archive that's here and matches its
// checksums. Without one it builds from source if what that needs is already in the library's .build folder, and otherwise fails, saying what
// to do. It never downloads, and it never deletes what it can't replace. With `prebuilt-only` too, it needs the archive here; with `force`, it
// rebuilds, so it needs that download here. Tests and examples never download, so they don't change: a test whose data isn't here skips and says
// why. Setting JAI_LIBS_OFFLINE to anything but empty does the same, even 0, which suits a whole CI job; set but empty counts as unset.
//
// A build from source, with or without `offline`, moves the library's lib/<platform> aside first, and what was there comes back if it fails or
// doesn't produce the archive. If it's killed, the next `libs` looks at what's there: with no archive, what was there before comes back; with one
// that matches its checksums, as after running a fetch by hand, that stays, and what else the build left beside it goes; with any other, nothing says
// if it's what the build left, finished or half written, or one made by hand since, so `libs` fails, naming the two choices and deleting nothing.
// Killed after it finished, while deleting what was there before, the next `libs` finishes that. After a rebuild, that folder holds only what
// the build wrote: a published .so, made from other code, is gone, so `#run` can't use it, and tools/make_shared.jai makes a new one.
//
// While `libs` works on a library it holds <folder>/lib/<platform>.lock, a folder saying which process on which machine owns it. A second `libs` fails,
// naming it, while that process is alive, and takes the lock over once it isn't, so Ctrl-C needs no cleaning up: what `libs` starts dies with it. If
// the ID has since gone to another process, or the owner is on another machine or in another container, where its ID means nothing here, it
// fails too, saying what to delete. A lock from this computer before it restarted is taken over, where it has a machine ID to tell it's the same. A lib/ that can't be written can't be locked either: `libs` goes on, and can use what's there.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "String";
#import "Sort";
#import "Extensions/Environment";
Lexing :: #import "Jai_Lexer";

#if OS == .WINDOWS {
    kernel32 :: #system_library "kernel32";
    SetEnvironmentVariableA :: (name: *u8, value: *u8) -> s32 #foreign kernel32;
    CreateDirectoryA :: (name: *u8, security: *void) -> s32 #foreign kernel32;
    GetCurrentProcessId :: () -> u32 #foreign kernel32;
    OpenProcess :: (access: u32, inherit: s32, id: u32) -> *void #foreign kernel32;
    GetExitCodeProcess :: (process: *void, code: *u32) -> s32 #foreign kernel32;
    CloseHandle :: (handle: *void) -> s32 #foreign kernel32;
    GetLastError :: () -> u32 #foreign kernel32;
    GetComputerNameA :: (name: *u8, size: *u32) -> s32 #foreign kernel32;
    advapi32 :: #system_library "advapi32";
    RegGetValueA :: (key: *void, subkey: *u8, value: *u8, flags: u32, type: *u32, data: *void, size: *u32) -> s32 #foreign advapi32;
} else {
    Posix :: #import "POSIX";
    #if OS == .MACOS {
        libc_for_uuid :: #system_library "libc";
        gethostuuid :: (id: *u8, wait: *Posix.timespec) -> s32 #foreign libc_for_uuid;
    }
}

Binding :: struct {
    name: string;          // the folder's name
    folder: string;        // relative to the repo root: bindings/<name>, ports/<name> for a library rewritten in Jai, or libs/<name> for one written in Jai
    archive: string;       // file base name: lib<archive>.a, or <archive>.lib on Windows. Empty for pure Jai: nothing to provide
    run: [] string;        // examples that run with no arguments, needing no downloads
    compile: [] string;    // examples that only compile here, since they need a model or an input file
    windows_needs: [] string;  // other libraries whose archives this one's programs also link on Windows
    needs: [] string;      // other libraries its module imports, on every platform
    shared: [] string;     // platforms whose published archive also holds a .so, for `#run`. Read by publish-prebuilts.yml
    example_folders: [..] Binding;  // its examples with a jai-libs.toml of their own. Each has `needs`, `run` and `compile`
}

// Every library, found by its jai-libs.toml: bindings/, then libs/, then ports/, each in name order. Adding a library
// means adding its folder; nothing here changes, so other libraries' workflows aren't restarted. The file holds:
//
//     archive = "blake3"                  # optional: the archive's base name; leave it out for pure Jai
//     run = ["hello"]                     # examples run with no arguments
//     compile = ["transcode"]             # examples that only compile here
//     windows_needs = ["onnxruntime"]     # optional
//     needs = ["miniaudio"]               # optional: libraries its module imports, which `libs` provides too
//     shared = ["linux-x64"]              # optional: also publish a .so from tools/make_shared.jai, for `#run`
//     tests_need = ["tests/probe/build"]  # optional: programs and build scripts that build_new.jai builds before the tests
//     version = "1.2.3-1"                 # the release this library is published as: tag <folder name>-<version>
//     license = "MIT"                     # for the package index
//     source = ["<url>#<sha256>"]         # copyleft libraries: upstream's archives, attached to each release
//     license_files = ["vendor/licenses/x"]  # with an archive: every upstream license text its compiled code needs
//
// one key per line, each value a quoted string or a list of them, `#` starting a comment. Ports are never on the
// combined programs' import path: a GPL port must stay out of them.
//
// `needs` means only what the library itself imports, so that's all `libs` fetches. An example is a project of its own: one
// that imports anything else is a folder, <folder>/examples/<name>/, with a jacket.toml for its import paths and a jai-libs.toml
// in this format:
//
//     needs = ["rnnoise", "soxr"]         # every library its files import, its own included. `examples` provides them first
//     run = ["resample"]                  # programs in this folder to run with no arguments
//     compile = ["build"]                 # programs in this folder that only compile here
//
// and the library's own lists don't mention it. `examples` fails if a program imports a library it hasn't declared.
BINDINGS: [..] Binding;

MANIFEST :: "jai-libs.toml";

find_libraries :: () {
    for kind: string.["bindings", "libs", "ports"] {
        folders: [..] string;
        visit_files(kind, false, *folders, (info: *File_Visit_Info, folders: *[..] string) {
            if info.is_directory array_add(folders, copy_string(info.short_name));
        }, visit_files = false, visit_directories = true);
        quick_sort(folders, compare_strings);
        for folders {
            folder := tprint("%/%", kind, it);
            text, ok := read_entire_file(tprint("%/%", folder, MANIFEST), log_errors = false);
            if !ok continue;
            b, error := parse_manifest(text);
            if error { print("%/%: %\n", folder, MANIFEST, error); exit(2); }
            b.name = it;
            b.folder = folder;
            find_example_folders(*b);
            array_add(*BINDINGS, b);
        }
    }
}

find_example_folders :: (b: *Binding) {
    names: [..] string;
    visit_files(tprint("%/examples", b.folder), false, *names, (info: *File_Visit_Info, names: *[..] string) {
        if info.is_directory array_add(names, copy_string(info.short_name));
    }, visit_files = false, visit_directories = true);
    quick_sort(names, compare_strings);
    for names {
        folder := tprint("%/examples/%", b.folder, it);
        text, ok := read_entire_file(tprint("%/%", folder, MANIFEST), log_errors = false);
        if !ok continue;
        example, error := parse_manifest(text);
        if error { print("%/%: %\n", folder, MANIFEST, error); exit(2); }
        example.name = it;
        example.folder = folder;
        array_add(*b.example_folders, example);
    }
}

parse_manifest :: (text: string) -> Binding, error: string {
    b: Binding;
    for line_raw: split(text, "\n") {
        line := trim(line_raw);
        if !line || line[0] == #char "#" continue;
        found, key, value := split_from_left(line, #char "=");
        if !found return b, tprint("expected key = value, got: %", line);
        key = trim(key);
        value = trim(value);
        hash := find_index_from_left(value, " #");
        if hash >= 0 value = trim(slice(value, 0, hash));
        strings: [..] string;
        if value && value[0] == #char "[" {
            if value[value.count - 1] != #char "]" return b, tprint("unterminated list for %", key);
            inner := trim(slice(value, 1, value.count - 2));
            if inner for part: split(inner, ",") {
                item, error := unquote(trim(part));
                if error return b, tprint("%: %", key, error);
                array_add(*strings, item);
            }
        } else {
            item, error := unquote(value);
            if error return b, tprint("%: %", key, error);
            array_add(*strings, item);
        }
        if key == {
            case "archive";
                if strings.count != 1 return b, "archive takes one string";
                b.archive = strings[0];
            case "run";           b.run = strings;
            case "compile";       b.compile = strings;
            case "windows_needs"; b.windows_needs = strings;
            case "needs";         b.needs = strings;
            case "shared";        b.shared = strings;
            case "tests_need";    // read by build_new.jai: what it builds before the tests. Here the tests do that
            case "version";       // read by tools/package.jai and publish-prebuilts.yml
            case "license";       // the same
            case "source";        // the same
            case "license_files"; // the same: the upstream license texts its package must hold
            case; return b, tprint("unknown key %", key);
        }
    }
    return b, "";
}

unquote :: (s: string) -> string, error: string {
    if s.count < 2 || s[0] != #char "\"" || s[s.count - 1] != #char "\"" return "", tprint("expected a quoted string, got %", s);
    return copy_string(slice(s, 1, s.count - 2)), "";
}

#if OS == .LINUX && CPU == .X64        HOST :: "linux-x64";
else #if OS == .LINUX && CPU == .ARM64 HOST :: "linux-arm64";
else #if OS == .MACOS && CPU == .ARM64 HOST :: "macos-arm64";
else #if OS == .MACOS && CPU == .X64   HOST :: "macos-x64";
else #if OS == .WINDOWS && CPU == .X64 HOST :: "windows-x64";
else #assert false "no prebuilt archives exist for this OS and CPU";

root: string;
failed: [..] string;
passed := 0;
offline := false;

// What tools/build_common.jai refuses to download on, so that it holds for every program started from here.
go_offline :: () {
    offline = true;
    #if OS == .WINDOWS SetEnvironmentVariableA("JAI_LIBS_OFFLINE", "1");
    else Posix.setenv("JAI_LIBS_OFFLINE", "1", 1);
}

// `path` is relative to the repository: as a user can act on it from any folder, such as a project holding this as a submodule.
from_anywhere :: (path: string) -> string { return tprint("%/%", root, path); }

fail_offline :: (b: Binding, problem: string) -> bool {
    print("FAIL  %: %, and offline nothing can be downloaded. With a network, run: jaic \"%/build.jai\" -interp -- libs %\n", b.name, problem, root, b.name);
    array_add(*failed, tprint("% offline", b.name));
    return false;
}

// Replaces lib/<platform> from source. It moves aside first, so a failed build can't cost what was here, and so an archive
// there afterwards can only be the one this built. The folder aside also says a build is under way: see provide_archive.
build_from_source :: (b: Binding, lib_folder: string) -> bool {
    kept := before_build(lib_folder);
    make_directory_if_it_does_not_exist(path_strip_filename(kept), recursive = true);
    moved := ifx file_exists(lib_folder) then file_move(lib_folder, kept) else make_directory_if_it_does_not_exist(kept);
    if !moved || !make_directory_if_it_does_not_exist(lib_folder) return fail_build(b, tprint("couldn't move % aside", from_anywhere(lib_folder)));
    built := step(tprint("% built from source", b.name), "jaic", "tools/build_libs.jai", "-interp", "--", "force", cwd = b.folder);
    if built && !file_exists(archive_path(b)) built = fail_build(b, tprint("the build reported success, but % isn't there", from_anywhere(archive_path(b))));
    if !built {
        put_back := put_back_from_before_build(lib_folder);
        if !put_back {
            if file_exists(kept) fail_build(b, tprint("couldn't put back what was there, which is still in %", from_anywhere(kept)));
            else fail_build(b, tprint("% is gone, so something else has dealt with what was there, while this was building. See what's in %, and run `libs` again", from_anywhere(kept), from_anywhere(lib_folder)));
        }
        if offline fail_offline(b, "it couldn't be built from what's here");
        return false;
    }
    // Renamed first, in one step, so that if this is killed while deleting, the next `libs` knows the build had finished.
    done := after_build(lib_folder);
    if !file_move(kept, done) return fail_build(b, tprint("it built, but couldn't remove %. Delete that before the next `libs`", from_anywhere(kept)));
    if !delete_directory_tree(done) return fail_build(b, tprint("it built, but couldn't remove %. Delete that before the next `libs`", from_anywhere(done)));
    if file_exists(tprint("%/tools/make_shared.jai", b.folder)) print("% has no shared build now, so `#run` can't call it. tools/make_shared.jai makes one\n", b.name);
    return true;
}

fail_build :: (b: Binding, problem: string) -> bool {
    print("FAIL  %: %\n", b.name, problem);
    array_add(*failed, tprint("% build", b.name));
    return false;
}

before_build :: (lib_folder: string) -> string { return tprint("%.before-build", lib_folder); }

// What was there before a build that has finished, on its way to being deleted.
after_build :: (lib_folder: string) -> string { return tprint("%.after-build", lib_folder); }

// Checked first: with nothing aside, deleting what's here would only lose it.
put_back_from_before_build :: (lib_folder: string) -> bool {
    if !file_exists(before_build(lib_folder)) return false;
    return (!file_exists(lib_folder) || delete_directory_tree(lib_folder)) && file_move(before_build(lib_folder), lib_folder);
}

// A build from source was killed, and the caller holds the lock, so it isn't running. Only what's known to be worthless is deleted.
recover_from_killed_build :: (b: Binding, lib_folder: string) -> bool {
    kept := before_build(lib_folder);
    choose :: (b: Binding, lib_folder: string, kept: string, here: string) -> bool {
        return fail_build(b, tprint("a build from source was stopped, and %1. Keep it: delete the folder %2 . Or go back to what was there before it: delete the folder %3 and rename %2 to that", here, from_anywhere(kept), from_anywhere(lib_folder)));
    }
    if !file_exists(archive_path(b)) {
        if !put_back_from_before_build(lib_folder) return fail_build(b, tprint("a build from source was stopped, and what it left in % couldn't be replaced by what was there before it, which is in %", from_anywhere(lib_folder), from_anywhere(kept)));
        print("note  a build of % from source didn't finish, so what was there before it is back\n", b.name);
        return true;
    }
    _, fetched := stamp_asset(lib_folder);
    if !fetched || fetched_is_old(b, lib_folder) || !fetched_files_match(lib_folder)
        return choose(b, lib_folder, kept, tprint("% can't be checked: it may be what the build left, finished or half written, or one made since", from_anywhere(archive_path(b))));
    // An archive that was fetched can be fetched again. One built here, aside, can't.
    _, kept_was_fetched := stamp_asset(kept);
    if !kept_was_fetched && file_exists(tprint("%/%", kept, path_filename(archive_path(b))))
        return choose(b, lib_folder, kept, tprint("% matches its checksums, but what was there before it may be an archive built here", from_anywhere(archive_path(b))));
    // The build began with this folder empty, and a fetch adds files without removing any, so what the fetch didn't list is the build's.
    if !remove_unlisted(lib_folder) return fail_build(b, tprint("a build from source was stopped, and a good archive has come since, but what the build left beside it in % can't be removed. Delete what %/.prebuilt.sha256 doesn't list", from_anywhere(lib_folder), from_anywhere(lib_folder)));
    if !delete_directory_tree(kept) return fail_build(b, tprint("a build from source was stopped, and a good archive has come since, but % can't be removed. Delete it", from_anywhere(kept)));
    print("note  a build of % from source didn't finish, and a good archive has come since, so keeping that\n", b.name);
    return true;
}

// Deletes what's in a fetched folder that its stamp doesn't list, saying what, and folders left empty by that.
remove_unlisted :: (folder: string) -> bool {
    Walk :: struct { folder: string; listed: [..] string; ok := true; folders: [..] string; }
    walk: Walk;
    walk.folder = folder;
    array_add(*walk.listed, ".prebuilt.sha256");
    stamp := read_entire_file(tprint("%/.prebuilt.sha256", folder), log_errors = false);
    for line, number: split(stamp, "\n") {
        found, _, name := split_from_left(line, "  ");
        if number && found array_add(*walk.listed, trim(name));
    }
    visit_files(folder, true, *walk, (info: *File_Visit_Info, walk: *Walk) {
        name := slice(info.full_name, walk.folder.count + 1, info.full_name.count - walk.folder.count - 1);
        // A link is removed, never followed: what it leads to may be anywhere.
        if info.is_directory && !info.is_symlink { array_add(*walk.folders, copy_string(info.full_name)); return; }
        if array_find(walk.listed, name) return;
        print("note  removing %, which the stopped build left\n", from_anywhere(info.full_name));
        if !file_delete(info.full_name) walk.ok = false;
    }, visit_directories = true, follow_directory_symlinks = false);
    // Deepest first, so that a folder emptied by removing its own empty folders goes too.
    for < walk.folders if !file_list(it, true).count && !delete_directory_tree(it) walk.ok = false;
    return walk.ok;
}

// Creates a folder, and fails if it's already there, unlike make_directory_if_it_does_not_exist.
make_new_directory :: (path: string) -> bool {
    #if OS == .WINDOWS return CreateDirectoryA(temp_c_string(path), null) != 0;
    else return Posix.mkdir(temp_c_string(path), 511) == 0;
}

this_process :: () -> s64 {
    #if OS == .WINDOWS return GetCurrentProcessId();
    else return Posix.getpid();
}

// When it can't tell, it says alive: taking a lock from a running `libs` could damage its work, while the worst of leaving
// one is a message saying what to delete.
process_is_alive :: (id: s64) -> bool {
    #if OS == .WINDOWS {
        PROCESS_QUERY_LIMITED_INFORMATION :: 0x1000;
        ERROR_INVALID_PARAMETER :: 87;  // what OpenProcess says of an ID no process has
        STILL_ACTIVE :: 259;
        process := OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, cast(u32) id);
        if !process return GetLastError() != ERROR_INVALID_PARAMETER;
        defer CloseHandle(process);
        code: u32;
        return GetExitCodeProcess(process, *code) == 0 || code == STILL_ACTIVE;
    } else {
        if Posix.kill(cast(s32) id, 0) == 0 return true;
        return Posix.errno() != Posix.ESRCH;
    }
}

LOCK_OWNER :: "pid";

// Where a process ID means something: this computer since it last started, and on Linux its PID namespace, as a container has
// its own. An owner elsewhere looks dead from here. A host name alone isn't enough, as two computers can share one, and so can
// a Linux PID namespace's number, the same for every computer's first. So it also has the computer's machine ID where one can be
// read, fixed for its life (Linux's /etc/machine-id, the Mac's hardware UUID from gethostuuid, Windows' MachineGuid), and last,
// after " boot ", an ID made afresh each time it starts (Linux and macOS). A lock that differs from this only in that boot ID was
// left by this computer before a restart: see restarted_since.
this_machine :: () -> string {
    parts: [..] string;
    add :: (parts: *[..] string, part: string) { if trim(part) array_add(parts, copy_string(trim(part))); }
    name: [256] u8;
    #if OS == .WINDOWS {
        size: u32 = name.count;
        if !GetComputerNameA(name.data, *size) size = 0;
        add(*parts, to_string(name.data, size));
        guid: [128] u8;
        guid_size: u32 = guid.count;
        HKEY_LOCAL_MACHINE :: cast(*void) 0x8000_0002;
        RRF_RT_REG_SZ :: 0x2;
        if RegGetValueA(HKEY_LOCAL_MACHINE, "SOFTWARE\\Microsoft\\Cryptography", "MachineGuid", RRF_RT_REG_SZ, null, guid.data, *guid_size) == 0 && machine_id_usable(to_string(guid.data))
            add(*parts, tprint("machine %", to_string(guid.data)));
    } else {
        if Posix.gethostname(name.data, name.count - 1) != 0 name[0] = 0;
        add(*parts, to_string(name.data));
        #if OS == .LINUX {
            link: [256] u8;
            length := Posix.readlink("/proc/self/ns/pid", link.data, link.count);
            if length > 0 add(*parts, to_string(link.data, length));
            id := read_small_file("/etc/machine-id");
            if !machine_id_usable(id) id = read_small_file("/var/lib/dbus/machine-id");
            if machine_id_usable(id) add(*parts, tprint("machine %", id));
            boot := read_small_file("/proc/sys/kernel/random/boot_id");
            if boot add(*parts, tprint("boot %", boot));
        }
        #if OS == .MACOS {
            // Not kern.uuid, which is the kernel build's, the same on every Mac running it.
            uuid: [16] u8;
            wait := Posix.timespec.{tv_sec = 1};
            if gethostuuid(uuid.data, *wait) == 0 {
                hex: [..] string;
                for uuid {
                    array_add(*hex, tprint("%", formatInt(it, base = 16, minimum_digits = 2)));
                    if it_index == 3 || it_index == 5 || it_index == 7 || it_index == 9 array_add(*hex, "-");
                }
                id := join(..hex);
                if machine_id_usable(id) add(*parts, tprint("machine %", id));
            }
            boot := sysctl_text("kern.bootsessionuuid");
            if boot add(*parts, tprint("boot %", boot));
        }
    }
    return join(..parts, " ");
}

#if OS == .LINUX {
    // All of a file in /proc, however long, read until read() gives nothing.
    read_proc_file :: (path: *u8) -> string {
        builder: String_Builder;
        chunk: [4096] u8;
        file := Posix.open(path, Posix.O_RDONLY);
        if file < 0 return "";
        while true {
            count := Posix.read(file, chunk.data, chunk.count);
            if count <= 0 break;
            append(*builder, chunk.data, count);
        }
        Posix.close(file);
        return builder_to_string(*builder);
    }

    // Up to 255 bytes of a file, trimmed: a file in /proc says its size is 0, so it's read up to what read() gives.
    read_small_file :: (path: *u8) -> string {
        text: [256] u8;
        file := Posix.open(path, Posix.O_RDONLY);
        if file < 0 return "";
        count := Posix.read(file, text.data, text.count - 1);
        Posix.close(file);
        if count <= 0 return "";
        return copy_string(trim(to_string(text.data, count)));
    }
}

// systemd writes "uninitialized" until a first boot finishes, the same on every computer then.
machine_id_usable :: (id: string) -> bool { return trim(id) != "" && trim(id) != "uninitialized"; }

#if OS == .MACOS {
    sysctl_text :: (key: *u8) -> string {
        text: [128] u8;
        size: u64 = text.count - 1;
        if Posix.sysctlbyname(key, text.data, *size, null, 0) != 0 || size == 0 return "";
        return copy_string(trim(to_string(text.data)));
    }
}

// Whether the file was last written before this computer started: so a lock naming a live process ID is from before a
// restart, and that ID is someone else's now. Unknown counts as no.
written_before_this_boot :: (path: string) -> bool {
    #if OS == .WINDOWS { return false; }
    else {
        boot_unix: s64 = 0;
        #if OS == .LINUX {
            for split(read_proc_file("/proc/stat"), "\n") if begins_with(it, "btime ") {
                value, ok := string_to_int(trim(slice(it, 6, it.count - 6)));
                if ok boot_unix = value;
            }
        } else #if OS == .MACOS {
            boot: Posix.timeval;
            size: u64 = size_of(Posix.timeval);
            if Posix.sysctlbyname("kern.boottime", *boot, *size, null, 0) == 0 boot_unix = boot.tv_sec;
        }
        if boot_unix <= 0 return false;
        uptime := cast(s64) Posix.time(null) - boot_unix;
        modtime, _, exists := file_modtime_and_size(path);
        if !exists || uptime < 0 return false;
        // A few seconds' margin, for the clocks' rounding.
        started := current_time_consensus() - seconds_to_apollo(uptime + 5);
        return modtime < started;
    }
}

// True when `machine`, from a lock, is this computer before a restart: the same in all but its boot ID, with a machine ID to
// say it's the same computer. Without one, a host name and namespace could be another computer's, so that's never assumed.
restarted_since :: (machine: string) -> bool {
    here := this_machine();
    found_there, there_before, there_boot := split_from_left(machine, " boot ");
    found_here, here_before, here_boot := split_from_left(here, " boot ");
    if !found_there || !found_here || there_boot == here_boot return false;
    return there_before == here_before && contains(here_before, " machine ");
}

// Who a lock says owns it: on one line the process ID, on the next the machine. There's no ID a moment after a lock is made, and a lock that names
// an ID no system has is no use either.
lock_owner :: (lock: string) -> id: s64, machine: string, known: bool {
    text, ok := read_entire_file(tprint("%/%", lock, LOCK_OWNER), log_errors = false);
    if !ok return 0, "", false;
    _, first, machine := split_from_left(text, #char "\n");
    if !first first = text;
    id, parsed, rest := string_to_int(trim(first));
    return id, trim(machine), parsed && !rest && id > 0 && id <= 0x7fff_ffff;
}

// Whether to go on, and whether it did so holding the lock.
take_lock :: (b: Binding, lock: string) -> go_on: bool, held: bool {
    make_directory_if_it_does_not_exist(tprint("%/lib", b.folder));
    for attempt: 1..2 {
        if make_new_directory(lock) {
            write_entire_file(tprint("%/%", lock, LOCK_OWNER), tprint("%\n%\n", this_process(), this_machine()));
            return true, true;
        }
        // Nothing there, yet it can't be made: lib/ can't be written. Nor can another `libs`, and what's here may be all that's wanted.
        if !file_exists(lock) return true, false;
        owner, machine, known := lock_owner(lock);
        if !known return fail_build(b, tprint("another `libs` is working on it, or was stopped just as it started, as its lock names no process. If none is running, delete the folder %", from_anywhere(lock))), false;
        // A lock from before machines were recorded names none. One from this computer before a restart is taken over, but
        // only if the lock really was written before this boot. A boot ID can be faked, as in a mount namespace, while its owner
        // runs; and a cloned virtual machine or a sandbox sharing this one's machine ID and host name has its own processes, so
        // an ID dead here may be alive there.
        restarted := machine && restarted_since(machine) && written_before_this_boot(tprint("%/%", lock, LOCK_OWNER));
        if machine && machine != this_machine() && !restarted return fail_build(b, tprint("another `libs` (process %, on %) is working on it, or was: on another machine, in another container, or here before a restart. From here, %, there's no telling if that's still running. If it isn't, delete the folder %", owner, machine, this_machine(), from_anywhere(lock))), false;
        if !restarted && process_is_alive(owner) return fail_build(b, tprint("another `libs` (process %) is working on it. If none is running, that ID has gone to another program: delete the folder %", owner, from_anywhere(lock))), false;
        // Renamed first, as only one can do that, and checked after, in case another took the lock over since it was read.
        stale := tprint("%.stale-%", lock, this_process());
        if !file_move(lock, stale) return fail_build(b, tprint("a `libs` that's gone (process %) left a lock that can't be removed: delete the folder %", owner, from_anywhere(lock))), false;
        still := lock_owner(stale);
        if still != owner {
            file_move(stale, lock);
            return fail_build(b, tprint("another `libs` is working on it. If none is running, delete the folder %", from_anywhere(lock))), false;
        }
        delete_directory_tree(stale);
        if restarted print("note  % was left locked by a `libs` (process %) on this computer before it restarted, so taking it over\n", b.name, owner);
        else print("note  % was left locked by a `libs` that's gone (process %), so taking it over\n", b.name, owner);
    }
    return fail_build(b, tprint("another `libs` is working on it. If none is running, delete the folder %", from_anywhere(lock))), false;
}

release_lock :: (lock: string) { delete_directory_tree(lock); }

// How long one example may run: it's killed then, and counts as a failure. The slowest seen in CI took 15.4 s. This only
// names a hang and frees the runner quickly; a program that needs it has a bug to find.
EXAMPLE_TIME_LIMIT_MS :: 120_000;

// Runs a command with its output hidden unless it fails, and records the outcome. Paths in `args` are relative to `cwd`.
// With `show_summary`, a passing run also prints the line of its output with "Summary [" in it, as `jacket test`
// prints with its counts of tests run and skipped, so that skips show in CI logs.
step :: (what: string, args: ..string, cwd := "", show_output := false, timeout_ms := -1, show_summary := false, must_say := "") -> bool {
    start := seconds_since_init();
    result, out, err, timed_out := run_command(..args, working_directory = cwd, capture_and_return_output = true, timeout_ms = timeout_ms);
    ok := !timed_out && result.type == .EXITED && result.exit_code == 0;
    if ok && must_say && !contains(out, must_say) { print("it ended early: exit code 0, without saying \"%\"\n", must_say); ok = false; }
    print("%  % (%s)\n", ifx ok then "ok  " else "FAIL", what, formatFloat(seconds_since_init() - start, trailing_width = 1));
    if show_output && ok print("%", out);
    if show_summary && ok {
        summary := "";
        for text: string.[out, err] for line: split(text, "\n",, temp) if contains(line, "Summary [") summary = trim(line);
        if summary print("      %\n", summary);
        else print("      (no Summary line in the output)\n");
    }
    if !ok {
        if timed_out print("% hung or is too slow: killed after % s, the limit for one program\n", what, timeout_ms / 1000);
        else if result.type == .FAILED_TO_LAUNCH print("could not start %; is it on PATH?\n", args[0]);
        else print("% with code % (%)\n", result.type, result.exit_code, formatInt(cast,no_check(u32) result.exit_code, base = 16));
        print("%\n%\n", out, err);
        array_add(*failed, what);
    } else {
        passed += 1;
    }
    return ok;
}

has_archive :: (b: Binding) -> bool { return b.archive.count > 0; }

archive_missing :: (b: Binding) -> bool { return has_archive(b) && !file_exists(archive_path(b)); }

archive_path :: (b: Binding) -> string {
    #if OS == .WINDOWS file := tprint("%.lib", b.archive); else file := tprint("lib%.a", b.archive);
    return tprint("%/lib/%/%", b.folder, HOST, file);
}

has_published_archive :: (b: Binding) -> bool {
    sums, ok := read_entire_file(tprint("%/tools/prebuilts.sha256", b.folder), log_errors = false);
    return ok && contains(sums, tprint("%-%.", b.name, HOST));
}

// The first line of a fetch's stamp: which published asset it came from.
stamp_asset :: (folder: string) -> string, bool {
    stamp, ok := read_entire_file(tprint("%/.prebuilt.sha256", folder), log_errors = false);
    if !ok return "", false;
    found, first := split_from_left(stamp, #char "\n");
    return trim(ifx found then first else stamp), true;
}

// True when what's in `folder` was fetched from a published asset that tools/prebuilts.sha256 no longer lists, as after a
// `git pull` that moved to a new release. Something built here has no stamp, and is left alone.
fetched_is_old :: (b: Binding, folder: string) -> bool {
    asset, ok := stamp_asset(folder);
    if !ok return false;
    sums, has_sums := read_entire_file(tprint("%/tools/prebuilts.sha256", b.folder), log_errors = false);
    return has_sums && !contains(sums, asset);
}

verifier_state := 0;  // 0 not built, 1 built, -1 failed
VERIFIER :: ".build/verify_fetched.bin";

// Rehashes what was fetched into `folder` against the checksums recorded then. Compiled, as hashing gigabytes in the interpreter
// would take minutes: about 20 seconds for every library.
fetched_files_match :: (folder: string) -> bool {
    if verifier_state == 0 {
        make_directory_if_it_does_not_exist(".build");
        verifier_state = ifx step("checksum tool builds", "jaic", "tools/verify_fetched.jai", "-exe", VERIFIER) then 1 else -1;
    }
    if verifier_state < 0 return false;
    result, out := run_command(tprint("%/%", root, VERIFIER), folder, capture_and_return_output = true);
    if result.type == .EXITED && result.exit_code == 0 return true;
    print("%", out);
    return false;
}

// Forget a fetch, so that the next one installs afresh, or so that a local build isn't later taken for it.
clear_stamp :: (folder: string) { file_delete(tprint("%/.prebuilt.sha256", folder)); }

fetch_published :: (b: Binding) -> bool {
    // Compiled first: unpacking large archives under -interp takes minutes.
    fetcher := "tools/fetch.bin";
    if !step(tprint("% fetcher builds", b.name), "jaic", "tools/fetch.jai", "-exe", fetcher, cwd = b.folder) return false;
    return step(tprint("% archive downloaded", b.name), tprint("%/%/%", root, b.folder, fetcher), cwd = b.folder);
}

provide_archive :: (b: Binding, force: bool, prebuilt_only: bool) -> bool {
    // Once a run: several examples can need one library, and a failure has already been reported.
    if !force for provided if it.name == b.name return it.ok;
    ok := provide_archive_now(b, force, prebuilt_only);
    array_add(*provided, .{b.name, ok});
    return ok;
}

Provided :: struct { name: string; ok: bool; }
provided: [..] Provided;

provide_archive_now :: (b: Binding, force: bool, prebuilt_only: bool) -> bool {
    for need: b.needs for BINDINGS if it.name == need {
        if !provide_archive(it, false, prebuilt_only) return false;
    }
    lock := tprint("%/lib/%.lock", b.folder, HOST);
    holding := false;
    if has_archive(b) || file_exists(tprint("%/tools/fetch.jai", b.folder)) {
        go_on: bool;
        go_on, holding = take_lock(b, lock);
        if !go_on return false;
    }
    defer if holding release_lock(lock);
    if !has_archive(b) {
        // A library written in Jai can still have compiled files on a release, such as audio-plugin's examples' DSP.
        if !file_exists(tprint("%/tools/fetch.jai", b.folder)) {
            print("ok    % is pure Jai, with no archive\n", b.name);
            passed += 1;
            return true;
        }
        if !has_published_archive(b) {
            print("FAIL  % fetches compiled files, but tools/prebuilts.sha256 lists none for %\n", b.name, HOST);
            array_add(*failed, tprint("% compiled files", b.name));
            return false;
        }
        extras := tprint("%/examples", b.folder);
        _, fetched := stamp_asset(extras);
        if fetched && !fetched_is_old(b, extras) && fetched_files_match(extras) {
            print("ok    % compiled files present, and match their checksums\n", b.name);
            passed += 1;
            return true;
        }
        if offline return fail_offline(b, ifx fetched then "its compiled files are out of date or don't match their checksums" else "its compiled files aren't here");
        if fetched clear_stamp(extras);
        return fetch_published(b);
    }
    #if OS == .WINDOWS for need: b.windows_needs for BINDINGS if it.name == need {
        if !provide_archive(it, false, prebuilt_only) return false;
    }
    lib_folder := tprint("%/lib/%", b.folder, HOST);
    if file_exists(after_build(lib_folder)) && !file_exists(before_build(lib_folder)) {
        if !holding || !delete_directory_tree(after_build(lib_folder)) return fail_build(b, tprint("a build from source finished, but what was there before it, in %, wasn't removed, and can't be now. Delete it", from_anywhere(after_build(lib_folder))));
        print("note  a build of % from source had finished, so removing what was there before it\n", b.name);
    }
    if file_exists(before_build(lib_folder)) {
        if !holding return fail_build(b, tprint("a build from source didn't finish. % holds what it left, and % what was there before, and this can't write there to sort them out", from_anywhere(lib_folder), from_anywhere(before_build(lib_folder))));
        if !recover_from_killed_build(b, lib_folder) return false;
    }
    if force return build_from_source(b, lib_folder);
    if file_exists(archive_path(b)) {
        _, fetched := stamp_asset(lib_folder);
        if !fetched {
            if prebuilt_only {
                print("FAIL  % has an archive here that wasn't fetched, so nothing can check it. Delete % to fetch one\n", b.name, from_anywhere(lib_folder));
                array_add(*failed, tprint("% archive", b.name));
                return false;
            }
            print("ok    % archive present, built here or unpacked by hand, so nothing says which version it is, and it's kept. To have the published one, delete %\n", b.name, from_anywhere(archive_path(b)));
            passed += 1;
            return true;
        }
        if !fetched_is_old(b, lib_folder) {
            if fetched_files_match(lib_folder) {
                print("ok    % archive present, and matches its checksums\n", b.name);
                passed += 1;
                return true;
            }
            if offline return fail_offline(b, tprint("% doesn't match its checksums, so it's been left there", from_anywhere(archive_path(b))));
            print("% archive doesn't match its checksums, so fetching it again\n", b.name);
            clear_stamp(lib_folder);
            file_delete(archive_path(b));
        }
    }
    if has_published_archive(b) && !offline {
        if fetch_published(b) return true;
        if !prebuilt_only print("couldn't fetch %, so building it from source instead\n", b.name);
    }
    if prebuilt_only {
        if offline return fail_offline(b, ifx file_exists(archive_path(b)) then "its archive here is from an older release" else "its archive isn't here");
        print("FAIL  % has no usable published archive for %\n", b.name, HOST);
        array_add(*failed, tprint("% archive", b.name));
        return false;
    }
    // Forced, so that an old archive here is really replaced rather than "built" by being left alone.
    return build_from_source(b, lib_folder);
}

run_tests :: (b: Binding) {
    if archive_missing(b) { missing(b); return; }
    step(tprint("% tests", b.name), "jacket", "test", cwd = b.folder, show_summary = true);
}

run_examples :: (b: Binding, prebuilt_only: bool) {
    check_example_imports(b);
    // First, so that what a folder lists is here for all of them: it may name the library itself.
    usable: [..] bool;
    for b.example_folders array_add(*usable, provide_what_example_lists(b, it, prebuilt_only));
    if archive_missing(b) {
        missing(b);
    } else {
        for name: b.run {
            exe := tprint("examples/%.bin", name);
            if step(tprint("% builds %", b.name, name), "jaic", tprint("examples/%.jai", name), "-import_dir", "..", "-exe", exe, cwd = b.folder)
                step(tprint("% runs %", b.name, name), tprint("%/%/%", root, b.folder, exe), cwd = b.folder, timeout_ms = EXAMPLE_TIME_LIMIT_MS);
        }
        for name: b.compile
            step(tprint("% builds %", b.name, name), "jaic", tprint("examples/%.jai", name), "-import_dir", "..", "-exe", tprint("examples/%.bin", name), cwd = b.folder);
    }
    for example, index: b.example_folders {
        if !usable[index] continue;
        // jacket, unlike jaic, reads the folder's jacket.toml, so this is what someone running it there gets.
        for name: example.run {
            exe := tprint(".build/%.bin", name);
            if step(tprint("% builds %/%", b.name, example.name, name), "jacket", "build", tprint("%.jai", name), "-exe", exe, cwd = example.folder)
                step(tprint("% runs %/%", b.name, example.name, name), tprint("%/%/%", root, example.folder, exe), cwd = example.folder, timeout_ms = EXAMPLE_TIME_LIMIT_MS);
        }
        for name: example.compile
            step(tprint("% builds %/%", b.name, example.name, name), "jacket", "build", tprint("%.jai", name), "-exe", tprint(".build/%.bin", name), cwd = example.folder);
    }
}

provide_what_example_lists :: (b: Binding, example: Binding, prebuilt_only: bool) -> bool {
    ok := true;
    for need: example.needs {
        found := false;
        for BINDINGS if it.name == need {
            found = true;
            if !provide_archive(it, false, prebuilt_only) ok = false;
        }
        if !found {
            print("FAIL  %/%: it needs %, and no library has that name\n", from_anywhere(example.folder), MANIFEST, need);
            array_add(*failed, tprint("% %: needs", b.name, example.name));
            ok = false;
        }
    }
    return ok;
}

// A program must declare every library it imports: otherwise it builds only because something else happened to fetch that
// library, or, for one with nothing to link, it works here and fails for someone copying it out. Files directly in examples/,
// and folders without a jai-libs.toml, may use the library and what it `needs`, as `libs` fetches that on every platform; not
// its `windows_needs`, which `libs` fetches only on Windows. An example's own folder, what it lists. And the library's own
// module, only itself and its `needs`: every .jai file not in a folder named as in NOT_MODULE_FOLDERS, or a dot folder, at
// any depth, and every file of the library those `#load`, wherever it is.
check_example_imports :: (b: Binding) {
    Scan :: struct { b: *Binding; own: [..] string; examples: string; }
    scan: Scan;
    scan.b = *b;
    scan.examples = tprint("%/examples", b.folder);
    array_add(*scan.own, b.name);
    array_add(*scan.own, ..b.needs);
    visit_files(scan.examples, true, *scan, (info: *File_Visit_Info, scan: *Scan) {
        if !ends_with(info.full_name, ".jai") return;
        in_folder: *Binding;
        for * scan.b.example_folders if begins_with(info.full_name, tprint("%/", it.folder)) in_folder = it;
        allowed := ifx in_folder then in_folder.needs else cast([] string) scan.own;
        // The main program's folder, whose modules/ the compiler searches too: the example's folder, or examples/ for a single file and what it loads.
        main_dir := ifx in_folder then in_folder.folder else scan.examples;
        text, ok := read_entire_file(info.full_name, log_errors = false);
        if !ok return;
        for imported_libraries(info.full_name, text, main_dir) if !array_find(allowed, it) {
            if in_folder print("FAIL  % imports %, which %/% doesn't list in `needs`\n", from_anywhere(info.full_name), it, from_anywhere(in_folder.folder), MANIFEST);
            else print("FAIL  % imports %, which % doesn't need on every platform. An example that needs more than its library is a folder with its own %: see the top of build.jai\n", from_anywhere(info.full_name), it, scan.b.name, MANIFEST);
            array_add(*failed, tprint("% example imports %", scan.b.name, it));
        }
    });
    // A module is imported by programs elsewhere, so no main program's folder is known: only modules/ beside each file counts.
    // Folders of these names hold what isn't the module, at any depth, as in bindings/sqlite/orm/tests; a file in one that
    // the module `#load`s is part of it all the same, so those are followed.
    Module_Scan :: struct { b: *Binding; own: [] string; to_read: [..] string; read: [..] string; }
    module: Module_Scan;
    module.b = *b;
    module.own = scan.own;
    visit_files(b.folder, true, *module, (info: *File_Visit_Info, module: *Module_Scan) {
        if info.is_directory {
            if begins_with(info.short_name, ".") || array_find(NOT_MODULE_FOLDERS, info.short_name) info.descend_into_directory = false;
            return;
        }
        if ends_with(info.full_name, ".jai") array_add(*module.to_read, copy_string(info.full_name));
    }, visit_directories = true);
    while module.to_read.count {
        file := pop(*module.to_read);
        file = normalized_path(file);
        if array_find(module.read, file) continue;
        array_add(*module.read, file);
        // A `#load` from outside the library is another library's file, which this can't see: see imported_libraries.
        if !begins_with(file, tprint("%/", b.folder)) continue;
        text, ok := read_entire_file(file, log_errors = false);
        if !ok continue;
        loads: [..] string;
        for imported_libraries(file, text, "", *loads) if !array_find(module.own, it) {
            print("FAIL  % imports %, which %/% doesn't list in `needs`. That lists what the library itself imports, so that `libs` fetches it\n", from_anywhere(file), it, from_anywhere(b.folder), MANIFEST);
            array_add(*failed, tprint("% imports %", b.name, it));
        }
        array_add(*module.to_read, ..loads);
    }
}

NOT_MODULE_FOLDERS :: string.["examples", "tests", "tools", "benches", "vendor", "lib"];

// `path`, relative to the repository's root, with `.` and `..` worked out, so that one file has one name.
normalized_path :: (path: string) -> string {
    parts: [..] string;
    for split(path, "/") {
        if it == ".." { if parts.count parts.count -= 1; }
        else if it && it != "." array_add(*parts, it);
    }
    return join(..parts, "/");
}

// The libraries of this repository that a file's `#import`s name, with this file's own lexer: not in a comment or a string, and however
// they're spaced. `#import,file` and `,dir` count by where the path leads. A name the compiler finds before it reaches the import paths
// isn't the library: see found_before_libraries. It can't see a program's other import paths, or a `#load` of a file in another library.
imported_libraries :: (file: string, text: string, main_dir: string, loads: *[..] string = null) -> [] string {
    names: [..] string;
    lexer: Lexing.Lexer;
    Lexing.set_input_from_string(*lexer, text);
    next_is :: (lexer: *Lexing.Lexer, type: Lexing.Token_Type) -> bool { return Lexing.peek_next_token(lexer).type == type; }
    HASH  :: cast(Lexing.Token_Type) #char "#";
    COMMA :: cast(Lexing.Token_Type) #char ",";
    while !next_is(*lexer, .END_OF_INPUT) {
        is_hash := next_is(*lexer, HASH);
        Lexing.eat_token(*lexer);
        if !is_hash || !next_is(*lexer, .IDENT) continue;
        directive := Lexing.peek_next_token(*lexer).ident_value.name;
        if directive == "load" && loads {
            Lexing.eat_token(*lexer);
            if next_is(*lexer, .STRING) array_add(loads, tprint("%1%2", path_strip_filename(file), Lexing.peek_next_token(*lexer).string_value));
            continue;
        }
        if directive != "import" continue;
        Lexing.eat_token(*lexer);
        by_path := false;
        while next_is(*lexer, COMMA) {
            Lexing.eat_token(*lexer);
            flag := Lexing.peek_next_token(*lexer).ident_value.name;
            if flag == "file" || flag == "dir" by_path = true;
            Lexing.eat_token(*lexer);
        }
        if !next_is(*lexer, .STRING) continue;
        name := copy_string(Lexing.peek_next_token(*lexer).string_value);
        Lexing.eat_token(*lexer);
        here := path_strip_filename(file);
        if by_path {
            name = library_at(tprint("%1%2", here, name));
        } else {
            if found_before_libraries(name, here, main_dir) continue;
            slash := find_index_from_left(name, #char "/");
            if slash >= 0 name = slice(name, 0, slash);
        }
        for BINDINGS if it.name == name { array_add_if_unique(*names, name); break; }
    }
    // Its messages give a line and column only. What it objects to may be fine, as the compiler's own lexer decides.
    if lexer.reported_error print("note  that's in %, which this reads for its imports with Jai_Lexer. The compiler says if it's really wrong\n", from_anywhere(file));
    return names;
}

// Whether `#import "<name>"` finds a module before the import paths, where this repository's libraries are: as the compiler searches
// (docs/compiler/project.md in Jacket's source), <name>.jai or <name>/module.jai in modules/ beside the importing file, and then in
// modules/ in the main program's folder. A folder there without either file doesn't count: the compiler goes on to the library.
found_before_libraries :: (name: string, here: string, main_dir: string) -> bool {
    holds :: (root: string, name: string) -> bool {
        return file_exists(tprint("%/%.jai", root, name)) || file_exists(tprint("%/%/module.jai", root, name));
    }
    if holds(tprint("%modules", here), name) return true;
    return main_dir && holds(tprint("%/modules", main_dir), name);
}

// The name of the library a path relative to the repository's root is in, or nothing.
library_at :: (path: string) -> string {
    parts: [..] string;
    for split(path, "/") {
        if it == ".." { if parts.count parts.count -= 1; }
        else if it && it != "." array_add(*parts, it);
    }
    if parts.count < 2 return "";
    folder := tprint("%/%", parts[0], parts[1]);
    for BINDINGS if it.folder == folder return it.name;
    return "";
}

missing :: (b: Binding) {
    print("FAIL  % has no archive for %. Run: jaic \"%/build.jai\" -interp -- libs %\n", b.name, HOST, root, b.name);
    array_add(*failed, tprint("% archive", b.name));
}

// Both combined programs take seconds, 12 with every model here, so this names a hang rather than waiting for the job's limit.
COMBINED_TIME_LIMIT_MS :: 300_000;

// Builds a program that imports every binding and library, then runs it from the repo root. Ports aren't on its import path.
build_and_run_combined :: (label: string, source: string, exe: string) {
    for BINDINGS if archive_missing(it) { missing(it); return; }
    command: [..] string;
    array_add(*command, "jaic", source);
    array_add(*command, "-import_dir", "bindings");
    array_add(*command, "-import_dir", "libs");
    array_add(*command, "-exe", exe);
    if step(tprint("% builds", label), ..command) step(tprint("% runs", label), tprint("%/%", root, exe), show_output = true, timeout_ms = COMBINED_TIME_LIMIT_MS, must_say = " checks passed");
}

main :: () {
    set_working_directory(#filepath);
    root = get_working_directory();
    find_libraries();

    command := "all";
    force := false;
    prebuilt_only := false;
    if environment_variable("JAI_LIBS_OFFLINE") go_offline();
    chosen: [..] Binding;
    args := get_command_line_arguments();
    for arg, index: args {
        if index == 0 continue;
        if arg == "force" { force = true; continue; }
        if arg == "prebuilt-only" { prebuilt_only = true; continue; }
        if arg == "offline" { go_offline(); continue; }
        found := false;
        for BINDINGS if it.name == arg { array_add(*chosen, it); found = true; }
        if found continue;
        if array_find(string.["list", "libs", "test", "examples", "integration", "demo", "all"], arg) command = arg;
        else { print("unknown command or library: %. Libraries are the folders with a jai-libs.toml; see the top of build.jai.\n", arg); exit(2); }
    }
    if !chosen.count for BINDINGS array_add(*chosen, it);

    wants :: (command: string, name: string) -> bool { return command == "all" || command == name; }

    if command == "list" {
        for chosen print("%  %\n", ifx !has_archive(it) then "no archive" else ifx file_exists(archive_path(it)) then "present" else "missing", it.name);
        return;
    }
    if wants(command, "libs") {
        print("\n== archives for % ==\n", HOST);
        for chosen provide_archive(it, force, prebuilt_only);
    }
    if wants(command, "test") {
        print("\n== tests ==\n");
        for chosen run_tests(it);
    }
    if wants(command, "examples") {
        print("\n== examples ==\n");
        for chosen run_examples(it, prebuilt_only);
    }
    if wants(command, "integration") {
        print("\n== every binding in one program ==\n");
        build_and_run_combined("integration test", "tests/integration/all_bindings.jai", "tests/integration/all_bindings.bin");
    }
    if wants(command, "demo") {
        print("\n== demo ==\n");
        build_and_run_combined("demo", "tests/demo/demo.jai", "tests/demo/demo.bin");
    }

    print("\n");
    if failed.count {
        print("% FAILED, % passed:\n", failed.count, passed);
        for failed print("  %\n", it);
        exit(1);
    }
    print("ALL % PASSED on %\n", passed, HOST);
}
