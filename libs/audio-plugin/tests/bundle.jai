// Putting files into a bundle (build/bundle.jai): what it refuses, decided over a made-up file system, and then in a folder of the
// test's own what only a real one shows. Nothing here builds a plugin. Every path that a call could change goes through
// `inside`, which ends the program if it's outside the test's folder.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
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
    expect(put_file(inside(bundle), BINARY, source));
    expect_equal(text_of(binary), "first");

    // A later build replaces its own files, and only those.
    write_entire_file(inside(tprint("%/Contents/notes.txt", bundle)), "mine");
    write_entire_file(inside(source), "second, and longer");
    expect(put_file(inside(bundle), BINARY, source));
    expect(put_text(inside(bundle), "Contents/Info.plist", "a list"));
    expect_equal(text_of(binary), "second, and longer");
    expect_equal(text_of(tprint("%/Contents/notes.txt", bundle)), "mine");
    expect_equal(text_of(tprint("%/Contents/Info.plist", bundle)), "a list");
    expect_equal(path_kind(bundle), Path_Kind.FOLDER);
    expect_equal(path_kind(binary), Path_Kind.FILE);
    expect_equal(path_kind(tprint("%/no such file", bundle)), Path_Kind.MISSING);

    // A single file, beside others in the output folder.
    expect(put_file(inside(tprint("%/out", dir)), "Gain.clap", source, any_folder = true));
    expect_equal(text_of(tprint("%/out/Gain.clap", dir)), "second, and longer");

    // A source that isn't there costs nothing.
    expect(!put_file(inside(bundle), BINARY, tprint("%/nothing here", dir)));
    expect_equal(text_of(binary), "second, and longer");
    // A folder where a file goes, and what's in it stays.
    make_directory_if_it_does_not_exist(inside(tprint("%/Other.vst3/Contents/x86_64-linux/Gain.so", dir)), recursive = true);
    write_entire_file(inside(tprint("%/Other.vst3/%/kept.txt", dir, BINARY)), "kept");
    expect(!put_file(inside(tprint("%/Other.vst3", dir)), BINARY, source));
    expect_equal(text_of(tprint("%/Other.vst3/%/kept.txt", dir, BINARY)), "kept");
} @test

#if OS != .WINDOWS {
    test_libc :: #system_library "libc";
    symlink :: (target: *u8, path: *u8) -> s32 #foreign test_libc;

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
        expect(!put_file(inside(tprint("%/A.vst3", dir)), BINARY, source));
        unharmed(elsewhere);

        make_directory_if_it_does_not_exist(inside(tprint("%/B.vst3", dir)));
        link(elsewhere, tprint("%/B.vst3/Contents", dir));
        expect(!put_file(inside(tprint("%/B.vst3", dir)), BINARY, source));
        unharmed(elsewhere);

        make_directory_if_it_does_not_exist(inside(tprint("%/C.vst3/Contents", dir)), recursive = true);
        link(elsewhere, tprint("%/C.vst3/Contents/x86_64-linux", dir));
        expect(!put_file(inside(tprint("%/C.vst3", dir)), BINARY, source));
        unharmed(elsewhere);

        link(tprint("%/nowhere", dir), tprint("%/D.vst3", dir));
        expect_equal(path_kind(tprint("%/D.vst3", dir)), Path_Kind.LINK);
        expect(!put_file(inside(tprint("%/D.vst3", dir)), BINARY, source));
        expect(!file_exists(tprint("%/nowhere", dir)));

        // In the file's own place, the link goes, and what it points at stays. The same for one that points nowhere.
        make_directory_if_it_does_not_exist(inside(tprint("%/E.vst3/Contents/x86_64-linux", dir)), recursive = true);
        link(tprint("%/Gain.so", elsewhere), tprint("%/E.vst3/%", dir, BINARY));
        expect(put_file(inside(tprint("%/E.vst3", dir)), BINARY, source));
        expect_equal(path_kind(tprint("%/E.vst3/%", dir, BINARY)), Path_Kind.FILE);
        expect_equal(text_of(tprint("%/E.vst3/%", dir, BINARY)), "new");
        unharmed(elsewhere);

        link(tprint("%/nowhere", dir), tprint("%/Gain.clap", dir));
        expect(put_file(dir, "Gain.clap", source, any_folder = true));
        expect_equal(path_kind(tprint("%/Gain.clap", dir)), Path_Kind.FILE);
        expect(!file_exists(tprint("%/nowhere", dir)));
    } @test
}

text_of :: (path: string) -> string {
    text := read_entire_file(path, log_errors = false,, temp);
    return text;
}
