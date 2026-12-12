// Putting files into a bundle (build/bundle.jai): what it refuses, decided over a made-up file system, and then in a folder of the
// test's own what only a real one shows. Nothing here builds a plugin. Every path that a call could change goes through
// `inside`, which ends the program if it's outside the test's folder.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Process";
#import "Extensions/Testing";
#load "../build/bundle.jai";
#load "../../shell/tests/helper/scratch.jai";

Made_Up :: struct { path: string; kind: Path_Kind; }
made_up: [] Made_Up;
made_up_kind :: (path: string) -> Path_Kind {
    for made_up if it.path == path return it.kind;
    return .MISSING;
}

BINARY :: "Contents/x86_64-linux/Gain.so";

put :: (folder: string, inside: string, source: string, any_folder := false) -> bool {
    files: [1] Put;
    files[0] = .{folder = folder, inside = inside, source = source, any_folder = any_folder};
    return put_files(files) == "";
}

what_a_plugin_can_be_called :: (t: *Test) {
    for string.["Gain", "Gain 1.0", "a.b.c", ".hidden", "..two", "Gäin ♪", "A & B", "x$(y)", "Ga%in %1", "-o"] expect_equal(name_problem(it), "");
    #if OS != .WINDOWS for string.["Bob's \"Gain\"", "a:b", "what?"] expect_equal(name_problem(it), "");
    for string.["", ".", "..", "../esc", "../../esc", "a/b", "/a", "a/", "a\\b", "..\\esc", "two\nlines", "a\0b", "tab\t"] expect(name_problem(it) != "", tprint("\"%\" was taken", it));
    #if OS == .WINDOWS for string.["C:x", "a:b", "a?", "a*", "a\"b", "a<b", "a|b"] expect(name_problem(it) != "", tprint("\"%\" was taken", it));
} @test

// The words a shell makes of it, whatever is in the path.
paths_survive_a_shell :: (t: *Test) {
    expect_equal(for_the_shell("--version-script=/a/b-c_d.map"), "--version-script=/a/b-c_d.map");
    expect_equal(for_the_shell("/a b"), "'/a b'");
    #if OS != .WINDOWS {
        for string.["/plain", "/a b", "/Bob's Gain", "/it's $HOME `x` \\ \"q\"", "/a'b'c", "/$x;y&z", "/tab\tnew\nline", "/Gäin ♪"] {
            result, out := run_command("sh", "-c", join("printf %s --x=", for_the_shell(it),, temp), capture_and_return_output = true,, temp);
            expect_equal(out, tprint("--x=%", it));
        }
    }
} @test

one_process_at_a_time_holds_a_lock :: (t: *Test) {
    path := inside(tprint("%/lock", scratch(t)));
    first, busy := lock(path);
    expect(!busy && first.handle >= 0, "the first couldn't have it");
    second, busy_2 := lock(path);
    expect(busy_2 && second.handle < 0, "two have it");
    unlock(second);
    _, still := lock(path);
    expect(still, "the one that was refused let it go");
    unlock(first);
    third, busy_3 := lock(path);
    expect(!busy_3 && third.handle >= 0, "it wasn't let go");
    unlock(third);
} @test

what_a_build_refuses_to_write :: (t: *Test) {
    refused :: (files: [] Made_Up, says: string, file := BINARY, any_folder := false, loc := #caller_location) {
        made_up = files;
        problem := problem_with("out/Gain.vst3", file, made_up_kind, any_folder);
        if says expect(contains(problem, says), tprint("\"%\" should say \"%\"", problem, says), loc = loc);
        else    expect_equal(problem, "", loc = loc);
    }
    // Nothing there, and a bundle from before.
    refused(.[], "");
    refused(.[.{"out/Gain.vst3", .FOLDER}, .{"out/Gain.vst3/Contents", .FOLDER}, .{"out/Gain.vst3/Contents/x86_64-linux", .FOLDER}, .{"out/Gain.vst3/Contents/x86_64-linux/Gain.so", .FILE}], "");
    // A link in the file's place is replaced, and one on the way to it is refused, at every level.
    refused(.[.{"out/Gain.vst3/Contents/x86_64-linux/Gain.so", .LINK}], "");
    refused(.[.{"out/Gain.vst3", .LINK}], "out/Gain.vst3 is a link");
    refused(.[.{"out/Gain.vst3/Contents", .LINK}], "out/Gain.vst3/Contents is a link");
    refused(.[.{"out/Gain.vst3/Contents/x86_64-linux", .LINK}], "out/Gain.vst3/Contents/x86_64-linux is a link");
    // Files and folders in each other's places.
    refused(.[.{"out/Gain.vst3", .FILE}], "out/Gain.vst3 is a file");
    refused(.[.{"out/Gain.vst3/Contents", .FILE}], "out/Gain.vst3/Contents is a file");
    refused(.[.{"out/Gain.vst3/Contents/x86_64-linux/Gain.so", .FOLDER}], "Gain.so is a folder");
    // The user's own output folder may be a link. What's in it may not.
    refused(.[.{"out/Gain.vst3", .LINK}], "", any_folder = true);
    refused(.[.{"out/Gain.vst3/Contents", .LINK}], "Contents is a link", any_folder = true);
    // Paths that leave the bundle, or name nothing.
    for string.["", "/Gain.so", "Contents//Gain.so", "Contents/", "./Gain.so", "../Gain.so", "Contents/../../Gain.so", "Contents\\..\\Gain.so", ".."] refused(.[], "isn't a path inside a bundle", it);
    made_up = .[];
    expect_equal(problem_with("", BINARY, made_up_kind), "no folder to write in");
} @test

files_go_into_a_bundle_and_others_stay :: (t: *Test) {
    dir := scratch(t);
    source := tprint("%/source.so", dir);
    write_entire_file(inside(source), "first");
    bundle := tprint("%/Gain.vst3", dir);
    binary := tprint("%/%", bundle, BINARY);
    expect(put(inside(bundle), BINARY, source));
    expect_equal(text_of(binary), "first");

    // A later build replaces its own files, and only those.
    write_entire_file(inside(tprint("%/Contents/notes.txt", bundle)), "mine");
    write_entire_file(inside(source), "second, and longer");
    expect(put(inside(bundle), BINARY, source));
    text: [1] Put;
    text[0] = .{folder = inside(bundle), inside = "Contents/Info.plist", text = "a list"};
    expect_equal(put_files(text), "");
    expect_equal(text_of(binary), "second, and longer");
    expect_equal(text_of(tprint("%/Contents/notes.txt", bundle)), "mine");
    expect_equal(text_of(tprint("%/Contents/Info.plist", bundle)), "a list");
    expect_equal(path_kind(bundle), Path_Kind.FOLDER);
    expect_equal(path_kind(binary), Path_Kind.FILE);
    expect_equal(path_kind(tprint("%/no such file", bundle)), Path_Kind.MISSING);

    // A single file, beside others in the output folder.
    expect(put(inside(tprint("%/out", dir)), "Gain.clap", source, any_folder = true));
    expect_equal(text_of(tprint("%/out/Gain.clap", dir)), "second, and longer");

    // A source that isn't there costs nothing.
    expect(!put(inside(bundle), BINARY, tprint("%/nothing here", dir)));
    expect_equal(text_of(binary), "second, and longer");
    // A folder where a file goes, and what's in it stays.
    make_directory_if_it_does_not_exist(inside(tprint("%/Other.vst3/Contents/x86_64-linux/Gain.so", dir)), recursive = true);
    write_entire_file(inside(tprint("%/Other.vst3/%/kept.txt", dir, BINARY)), "kept");
    expect(!put(inside(tprint("%/Other.vst3", dir)), BINARY, source));
    expect_equal(text_of(tprint("%/Other.vst3/%/kept.txt", dir, BINARY)), "kept");
} @test

// One refusal among several files, and nothing is written: what's there stays one version.
all_or_none_of_the_files_are_written :: (t: *Test) {
    dir := scratch(t);
    source := tprint("%/source.so", dir);
    write_entire_file(inside(source), "new");
    write_entire_file(inside(tprint("%/Gain.clap", dir)), "old");
    write_entire_file(inside(tprint("%/Gain.vst3", dir)), "a file where the folder goes");
    files: [3] Put;
    files[0] = .{folder = dir, inside = "Gain.clap", source = source, any_folder = true};
    files[1] = .{folder = inside(tprint("%/Gain.vst3", dir)), inside = BINARY, source = source};
    files[2] = .{folder = inside(tprint("%/Gain.lv2", dir)), inside = "Gain.so", source = source};
    expect(contains(put_files(files), "Gain.vst3 is a file"));
    expect_equal(text_of(tprint("%/Gain.clap", dir)), "old");
    expect_equal(path_kind(tprint("%/Gain.lv2", dir)), Path_Kind.MISSING);
    // The same for a source that isn't there, though it's the last.
    files[1].folder = inside(tprint("%/Other.vst3", dir));
    files[2].source = tprint("%/nothing here", dir);
    expect(contains(put_files(files), "there's no"));
    expect_equal(text_of(tprint("%/Gain.clap", dir)), "old");
    files[2].source = source;
    expect_equal(put_files(files), "");
    expect_equal(text_of(tprint("%/Gain.clap", dir)), "new");
} @test

#if OS != .WINDOWS {
    test_libc :: #system_library "libc";
    symlink :: (target: *u8, path: *u8) -> s32 #foreign test_libc;

    chmod :: (path: *u8, mode: u32) -> s32 #foreign test_libc;
    geteuid :: () -> u32 #foreign test_libc;

    // A folder of the last file's that's closed to this user: found before the first file is written.
    a_closed_folder_is_found_before_anything_is_written :: (t: *Test) {
        if geteuid() == 0 { skip(t, "root can write in any folder"); return; }
        dir := scratch(t);
        source := tprint("%/source.so", dir);
        write_entire_file(inside(source), "new");
        shut :: (path: string, mode: u32) { require(chmod(temp_c_string(inside(path)), mode) == 0, "couldn't change a folder's mode"); }
        // The bundle itself, a folder inside it with the file there and without, and one whose folders don't exist yet.
        Case :: struct { closed: string; inside: string; there: bool; }
        for Case.[.{"Gain.lv2", "Gain.so", true}, .{"Gain.vst3/Contents/Resources", "Contents/Resources/moduleinfo.json", true},
                  .{"Empty.lv2", "Gain.so", false}, .{"New.vst3/Contents", BINARY, false}] for mode: u32.[0x16D, 0] {     // 0555 and 0
            write_entire_file(inside(tprint("%/Gain.clap", dir)), "old");
            closed := tprint("%/%", dir, it.closed);
            make_directory_if_it_does_not_exist(inside(closed), recursive = true);
            bundle := it.closed;
            slash := find_index_from_left(bundle, "/");
            if slash >= 0 bundle.count = slash;
            path := tprint("%/%/%", dir, bundle, it.inside);
            if it.there write_entire_file(inside(path), "old");
            else if file_exists(path) file_delete(inside(path));    // from the mode before
            files: [2] Put;
            files[0] = .{folder = dir, inside = "Gain.clap", source = source, any_folder = true};
            files[1] = .{folder = inside(tprint("%/%", dir, bundle)), inside = it.inside, source = source};
            shut(closed, mode);
            problem := put_files(files);
            shut(closed, 0x1ED);
            expect(contains(problem, closed) && contains(problem, "permission"), tprint("%: \"%\"", it.closed, problem));
            expect_equal(text_of(tprint("%/Gain.clap", dir)), "old", it.closed);
            if it.there expect_equal(text_of(path), "old", it.closed); else expect(!file_exists(path), it.closed);
            expect_equal(put_files(files), "", it.closed);
            expect_equal(text_of(path), "new", it.closed);
        }
    } @test

    nothing_is_written_through_a_link :: (t: *Test) {
        dir := scratch(t);
        source := tprint("%/source.so", dir);
        write_entire_file(inside(source), "new");
        // What the links point at: a folder laid out as a bundle, so that following one would find every place ready.
        elsewhere := tprint("%/elsewhere", dir);
        for string.["Contents/x86_64-linux", "x86_64-linux"] make_directory_if_it_does_not_exist(inside(tprint("%/%", elsewhere, it)), recursive = true);
        for string.["Contents/x86_64-linux/Gain.so", "x86_64-linux/Gain.so", "Gain.so"] write_entire_file(inside(tprint("%/%", elsewhere, it)), "theirs");
        unharmed :: (elsewhere: string, loc := #caller_location) {
            for string.["Contents/x86_64-linux/Gain.so", "x86_64-linux/Gain.so", "Gain.so"] expect_equal(text_of(tprint("%/%", elsewhere, it)), "theirs", loc = loc);
        }
        link :: (target: string, path: string) { require(symlink(temp_c_string(target), temp_c_string(inside(path))) == 0, "couldn't make a link"); }

        // The bundle itself, each folder inside it, and a link that points nowhere.
        link(elsewhere, tprint("%/A.vst3", dir));
        expect_equal(path_kind(tprint("%/A.vst3", dir)), Path_Kind.LINK);
        expect(!put(inside(tprint("%/A.vst3", dir)), BINARY, source));
        unharmed(elsewhere);

        make_directory_if_it_does_not_exist(inside(tprint("%/B.vst3", dir)));
        link(elsewhere, tprint("%/B.vst3/Contents", dir));
        expect(!put(inside(tprint("%/B.vst3", dir)), BINARY, source));
        unharmed(elsewhere);

        make_directory_if_it_does_not_exist(inside(tprint("%/C.vst3/Contents", dir)), recursive = true);
        link(elsewhere, tprint("%/C.vst3/Contents/x86_64-linux", dir));
        expect(!put(inside(tprint("%/C.vst3", dir)), BINARY, source));
        unharmed(elsewhere);

        link(tprint("%/nowhere", dir), tprint("%/D.vst3", dir));
        expect_equal(path_kind(tprint("%/D.vst3", dir)), Path_Kind.LINK);
        expect(!put(inside(tprint("%/D.vst3", dir)), BINARY, source));
        expect(!file_exists(tprint("%/nowhere", dir)));

        // In the file's own place, the link goes, and what it points at stays. The same for one that points nowhere.
        make_directory_if_it_does_not_exist(inside(tprint("%/E.vst3/Contents/x86_64-linux", dir)), recursive = true);
        link(tprint("%/Gain.so", elsewhere), tprint("%/E.vst3/%", dir, BINARY));
        expect(put(inside(tprint("%/E.vst3", dir)), BINARY, source));
        expect_equal(path_kind(tprint("%/E.vst3/%", dir, BINARY)), Path_Kind.FILE);
        expect_equal(text_of(tprint("%/E.vst3/%", dir, BINARY)), "new");
        unharmed(elsewhere);

        link(tprint("%/nowhere", dir), tprint("%/Gain.clap", dir));
        expect(put(dir, "Gain.clap", source, any_folder = true));
        expect_equal(path_kind(tprint("%/Gain.clap", dir)), Path_Kind.FILE);
        expect(!file_exists(tprint("%/nowhere", dir)));
    } @test
}

// What someone may have put into a bundle, and whether codesign signs a bundle with it, by Apple's published sources. The first test
// asks signing_problem about each, on every system, and the second asks codesign, on a Mac.
Place :: struct {
    path: string;
    kind: enum u8 { FILE; SIGNED; BROKEN; FOLDER; BUNDLE; LINK; };      // BROKEN: a signed program that was changed. BUNDLE: a signed one
    signs: bool;
}
PLACES :: Place.[
    .{"Contents/.DS_Store", .FILE, true}, .{"Contents/MacOS/.DS_Store", .FILE, true}, .{"Contents/version.plist", .FILE, true},
    .{"Contents/embedded.provisionprofile", .FILE, true}, .{"Contents/Resources/notes.txt", .FILE, true}, .{"Contents/Resources/a.b/notes.txt", .FILE, true},
    .{"Contents/x86_64-linux/Gain.so", .FILE, true}, .{"Contents/other/old.bak/notes.txt", .FILE, true}, .{"Contents/MacOS/Gain.dSYM/Contents/notes.txt", .FILE, true},
    .{"Contents/empty", .FOLDER, true}, .{"Contents/MacOS/empty", .FOLDER, true}, .{"Contents/Library/notes.txt", .FILE, true}, .{".DS_Store", .FILE, true},
    .{"Contents/notes.txt", .FILE, false}, .{"Contents/Gain", .FILE, false}, .{"Contents/.hidden", .FILE, false}, .{"Contents/two words", .FILE, false},
    .{"Contents/MacOS/notes.txt", .FILE, false}, .{"Contents/MacOS/Info.plist", .FILE, false}, .{"Contents/MacOS/sub/notes.txt", .FILE, false}, .{"Contents/MacOS/sub/Gain", .FILE, false},
    .{"Contents/Frameworks/notes.txt", .FILE, false}, .{"Contents/SharedFrameworks/notes.txt", .FILE, false}, .{"Contents/PlugIns/notes.txt", .FILE, false},
    .{"Contents/Plug-ins/notes.txt", .FILE, false}, .{"Contents/XPCServices/notes.txt", .FILE, false}, .{"Contents/Helpers/a/b/notes.txt", .FILE, false},
    .{"Contents/Library/Automator/notes.txt", .FILE, false}, .{"Contents/Library/Spotlight/notes.txt", .FILE, false}, .{"Contents/Library/LoginItems/notes.txt", .FILE, false},
    .{"Contents/old.bak", .FOLDER, false}, .{"Contents/MacOS/old.bak", .FOLDER, false}, .{"Contents/Frameworks/a/old.bak", .FOLDER, false},
    .{"notes.txt", .FILE, false}, .{"notes", .FOLDER, false},
    .{"Contents/helper", .SIGNED, true}, .{"Contents/MacOS/helper", .SIGNED, true}, .{"Contents/Frameworks/a/helper", .SIGNED, true}, .{"helper", .SIGNED, false},
    .{"Contents/MacOS/helper", .BROKEN, true}, .{"Contents/Helpers/Helper.app", .BUNDLE, true},
];
// A link there is sealed as a link, even where a file would have to be a program.
LINKS :: Place.[
    .{"Contents/link.txt", .LINK, true}, .{"Contents/MacOS/link.txt", .LINK, true}, .{"Contents/Frameworks/a/link", .LINK, true},
    .{"link.txt", .LINK, false}, .{"Contents/MacOS/.DS_Store", .LINK, false},
];

// `signed` and `broken` are the bytes of a signed program, and of one whose signature doesn't hold. The bundles' own program is `signed` too.
make_place :: (bundle: string, place: Place, signed: string, broken: string) {
    make_small_bundle(bundle, "Gain", signed);
    path := tprint("%/%", bundle, place.path);
    if #complete place.kind == {
        case .FILE;   write_in_folder(path, "plain");
        case .SIGNED; write_in_folder(path, signed);
        case .BROKEN; write_in_folder(path, broken);
        case .FOLDER; make_directory_if_it_does_not_exist(inside(path), recursive = true);
        case .BUNDLE; make_small_bundle(path, "Helper", signed);
        case .LINK;
            #if OS != .WINDOWS {
                folder := path_strip_filename(path);
                folder.count -= 1;
                if folder != bundle make_directory_if_it_does_not_exist(inside(folder), recursive = true);
                // To a file that is there, so that following the link would show a file.
                expect(symlink(temp_c_string(tprint("%/Contents/Info.plist", bundle)), temp_c_string(inside(path))) == 0, tprint("no link at %", path));
            }
    }
}

make_small_bundle :: (bundle: string, name: string, program: string) {
    binary := tprint("%1/Contents/MacOS/%2", bundle, name);
    write_in_folder(binary, program);
    #if OS == .MACOS chmod(temp_c_string(inside(binary)), 0x1ed);      // 755
    write_in_folder(tprint("%/Contents/PkgInfo", bundle), "BNDL????");
    write_in_folder(tprint("%/Contents/Info.plist", bundle), tprint(#string XML
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>%1</string>
<key>CFBundleIdentifier</key><string>org.jai-libs.test.%1</string>
<key>CFBundlePackageType</key><string>BNDL</string>
</dict></plist>
XML, name));
}

write_in_folder :: (file: string, text: string) {
    folder := path_strip_filename(file);
    folder.count -= 1;      // its `/`
    make_directory_if_it_does_not_exist(inside(folder), recursive = true);
    expect(write_entire_file(inside(file), text), tprint("couldn't write %", file));
}

what_keeps_a_bundle_from_being_signed :: (t: *Test) {
    dir := scratch(t);
    // A file is signed if its text says so, and a bundle if its program is.
    has_signature :: (path: string) -> bool {
        if path_kind(path) == .FOLDER return text_of(tprint("%/Contents/MacOS/Helper", path)) == "signed";
        text := text_of(path);
        return text == "signed" || text == "broken";
    }
    same_name :: (a: string, b: string) -> bool { return a == b; }
    expect_equal(signing_problem(tprint("%/none.clap", dir), "Gain", has_signature, same_name), "");       // not built yet
    check :: (dir: string, n: int, place: Place) {
        bundle := tprint("%/%/Gain.clap", dir, n);
        make_place(bundle, place, "signed", "broken");
        // The bundle's own program has no signature before it's signed.
        write_entire_file(inside(tprint("%/Contents/MacOS/Gain", bundle)), "new");
        problem := signing_problem(bundle, "Gain", has_signature, same_name);
        if place.signs expect_equal(problem, "", place.path);
        else           expect(contains(problem, tprint("%/%", bundle, place.path)), tprint("% (%): \"%\"", place.path, place.kind, problem));
    }
    for PLACES check(dir, it_index, it);
    #if OS != .WINDOWS for LINKS check(dir, PLACES.count + it_index, it);

    // On most Macs' disks "gain", of an older build, is the file that the new "Gain" replaces. Elsewhere it's another file.
    bundle := tprint("%/case/Gain.clap", dir);
    make_small_bundle(bundle, "gain", "old");
    ignoring_case :: (a: string, b: string) -> bool { return equal_nocase(a, b); }
    expect_equal(signing_problem(bundle, "Gain", has_signature, ignoring_case), "");
    expect(contains(signing_problem(bundle, "Gain", has_signature, same_name), "MacOS/gain would keep"), "\"gain\" was taken for \"Gain\"");
} @test

#if OS != .WINDOWS {
    // Also what it prints is given back: this test fails if a call leaves memory behind.
    whether_a_program_succeeds :: (t: *Test) {
        expect(succeeds("sh", "-c", "echo out; echo err >&2"));
        expect(!succeeds("sh", "-c", "echo out; echo err >&2; exit 1"));
        expect(!succeeds("sh", "-c", "kill -9 $$"));
    } @test

    two_names_of_one_file :: (t: *Test) {
        dir := scratch(t);
        a, b, c := tprint("%/a", dir), tprint("%/b", dir), tprint("%/c", dir);
        write_entire_file(inside(a), "same");
        write_entire_file(inside(b), "same");
        expect(symlink(temp_c_string(a), temp_c_string(inside(c))) == 0, "no link");
        expect(is_same_file(a, a) && is_same_file(a, c), "one file was taken for two");
        expect(!is_same_file(a, b), "two files were taken for one");
        none := tprint("%/none", dir);
        expect(!is_same_file(a, none) && !is_same_file(none, a) && !is_same_file(none, none), "a file that isn't there was taken for one");
    } @test
}

#if OS == .MACOS {
    chmod :: (path: *u8, mode: u16) -> s32 #foreign test_libc;

    // codesign itself about the same places, with a small program of the system's. This compiles nothing.
    codesign_agrees_about_what_it_signs :: (t: *Test) {
        dir := scratch(t);
        signed := text_of("/usr/bin/true");
        require(signed.count > 0, "no /usr/bin/true");
        // A changed program: its signature is there and doesn't hold.
        broken := replace(signed, "/usr/lib/dyld", "/usr/lib/dylD",, temp);
        one := tprint("%/one", dir);
        write_entire_file(inside(one), broken);
        expect(codesign_finds_signature(one), "codesign shows no signature of a changed program");
        expect(!succeeds("codesign", "--verify", one), "the changed program's signature holds");

        check :: (dir: string, n: int, place: Place, signed: string, broken: string) {
            bundle := tprint("%/%/Gain.clap", dir, n);
            make_place(bundle, place, signed, broken);
            problem := signing_problem(bundle, "Gain", codesign_finds_signature, is_same_file);
            result, out, err := run_command("codesign", "--force", "--sign", "-", inside(bundle), capture_and_return_output = true,, temp);
            expect((result.exit_code == 0) == place.signs, tprint("% (%): codesign ends with %, and it should % the bundle:\n%", place.path, place.kind, result.exit_code, ifx place.signs then "sign" else "refuse", err));
            expect((problem == "") == place.signs, tprint("% (%): signing_problem says \"%\"", place.path, place.kind, problem));
        }
        for PLACES check(dir, it_index, it, signed, broken);
        for LINKS  check(dir, PLACES.count + it_index, it, signed, broken);

        // The disk's own idea of one name: where "gain" is "Gain", it's no stranger.
        bundle := tprint("%/case/Gain.clap", dir);
        make_small_bundle(bundle, "gain", "old");
        one_name := file_exists(tprint("%/Contents/MacOS/Gain", bundle));
        problem := signing_problem(bundle, "Gain", codesign_finds_signature, is_same_file);
        expect((problem == "") == one_name, tprint("one name: %, \"%\"", one_name, problem));
    } @test @timeout(300)
}

a_string_in_a_library_is_renamed_once :: (t: *Test) {
    renamed :: (text: string) -> string, problem: string {
        bytes := copy_string(text,, temp);
        problem := rename_string(bytes, "Class_1", "ClassC1");
        return bytes, problem;
    }
    // After a NUL, right after another section's bytes, which end in anything, and at both ends of the file.
    for string.["ab\0Class_1\0cd", "ab\x0bClass_1\0cd", "Class_1\0cd", "abClass_1\0"] {
        bytes, problem := renamed(it);
        expect_equal(problem, "");
        expect_equal(bytes, replace(it, "Class_1", "ClassC1",, temp));
    }
    // Only a whole string's end counts, and which of two is meant isn't known.
    for string.["", "Class_1", "ab\0Class_12\0", "ab\0Class_2\0", "ab\0Class_1"] {
        bytes, problem := renamed(it);
        expect(contains(problem, "there's no Class_1"), problem);
        expect_equal(bytes, it);
    }
    bytes, problem := renamed("\0Class_1\0Class_1\0");
    expect(contains(problem, "twice"), problem);
    expect_equal(bytes, "\0Class_1\0Class_1\0");
} @test

text_of :: (path: string) -> string {
    text := read_entire_file(path, log_errors = false,, temp);
    return text;
}
