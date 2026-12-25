// libs/audio-plugin's build_plugin from the outside: small plugins and build scripts written in a folder of the test's own, built with the
// jaic on PATH as an author does, and what the build says, leaves and refuses. Every path that a build could change is in that folder, also
// where the build would be wrong: the output folder is four levels down.
//
// These tests start the compiler, which the tests of a library mustn't, so they're a project of their own. Run them with `jacket test` in
// tests/build_plugin. They need the archives that audio-plugin imports. audio-plugin.yml runs them on every platform.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Process";
#import "Thread";
#import "Extensions/Testing";
#import "audio-plugin/host";
#load "../../../libs/audio-plugin/build/symbols.jai";
#load "../../../libs/shell/tests/helper/scratch.jai";

// A plugin that gives `level` for every sample, and a build script for it. Returns the output folder, with the script beside it.
write_plugin :: (root: string, name: string, level := "0.5") -> string {
    here := tprint("%/a/b/c", root);
    make_directory_if_it_does_not_exist(inside(here), recursive = true);
    write_entire_file(inside(tprint("%/mine.jai", here)), tprint(#string JAI
#import "audio-plugin";
Mine :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.mine", name = "Mine", vendor = "jai-libs", version = "1.2.3"};
    level: float = 0.5; @Param(min=0,max=1)
    process :: (p: *Mine, b: *Process_Block) { for b.outputs for * out: it out.* = %; }
}
#insert #run export_plugin(Mine, .{formats = .[.CLAP, .VST3, .LV2, .AU]});
JAI, level));
    // As the README has it: the result isn't looked at.
    write_entire_file(inside(tprint("%/build.jai", here)), tprint("#import \"audio-plugin/build\";\n#run build_plugin(.{source = \"mine.jai\", name = \"%\", output_dir = \"out\"});\n", name));
    return tprint("%/out", here);
}

run_build :: (root: string) -> code: int, said: string {
    libs, _ := get_absolute_path(tprint("%../../../libs", #filepath),, temp);
    result, out, err := run_command("jaic", "build.jai", "-import_dir", libs, working_directory = tprint("%/a/b/c", root), capture_and_return_output = true,, temp);
    return cast(int) result.exit_code, tprint("%\n%", out, err);
}

#if OS == .WINDOWS      VST3_BINARY :: "Contents/x86_64-win/%.vst3";
else #if OS == .MACOS   VST3_BINARY :: "Contents/MacOS/%";
else #if CPU == .ARM64  VST3_BINARY :: "Contents/aarch64-linux/%.so";
else                    VST3_BINARY :: "Contents/x86_64-linux/%.so";
#if OS == .WINDOWS      LV2_ENDING :: ".dll";
else #if OS == .MACOS   LV2_ENDING :: ".dylib";
else                    LV2_ENDING :: ".so";

binaries :: (out: string, name: string) -> [3] string {
    result: [3] string;
    #if OS == .MACOS result[0] = tprint("%1/%2.clap/Contents/MacOS/%2", out, name);
    else             result[0] = tprint("%1/%2.clap", out, name);
    result[1] = tprint("%1/%2.vst3/%3", out, name, tprint(VST3_BINARY, name));
    result[2] = tprint("%1/%2.lv2/%2%3", out, name, LV2_ENDING);
    return result;
}

bytes_of :: (path: string) -> string {
    bytes := read_entire_file(path, log_errors = false,, temp);
    return bytes;
}

// On Linux a linker doesn't mind a procedure that no library has, and a host then can't load the plugin, or crashes. The build says so, and
// writes nothing.
#if OS == .LINUX {
    Posix :: #import "POSIX";

    a_plugin_that_calls_what_nobody_has_fails_its_build :: (t: *Test) {
        Posix.unsetenv("LD_LIBRARY_PATH");
        root := scratch(t);
        out := write_plugin(root, "Mine", level = "nowhere(0.5)");
        source := inside(tprint("%/a/b/c/mine.jai", root));
        script := inside(tprint("%/a/b/c/build.jai", root));
        whole := read_entire_file(source,, temp);
        write_entire_file(source, tprint("%\nnowhere_lib :: #system_library \"libc\";\nnowhere :: (x: float) -> float #foreign nowhere_lib \"jai_libs_no_such_procedure\";\n", whole));
        code, said := run_build(root);
        expect(code != 0, said);
        expect(contains(said, "Mine.so calls jai_libs_no_such_procedure, and none of the libraries that it's linked with has it"), said);
        for binaries(out, "Mine") expect(!file_exists(it), tprint("% was written", it));
        // Nothing is said where it's meant, and where the loader may look elsewhere.
        for string.["check_symbols = false", "link_args = .[\"-Wl,-rpath,/nowhere\"]", "link_args = .[\"-Wl,--disable-new-dtags,-rpath,/nowhere\"]"] {
            write_entire_file(script, tprint("#import \"audio-plugin/build\";\n#run build_plugin(.{source = \"mine.jai\", name = \"Mine\", output_dir = \"out\", %});\n", it));
            code, said = run_build(root);
            expect(code == 0, tprint("with %: %", it, said));
        }
        // One that's in a library which the plugin names.
        write_plugin(root, "Mine", level = "nowhere(0.5)");
        write_entire_file(source, tprint("%\nnowhere_lib :: #system_library \"libm\";\nnowhere :: (x: float) -> float #foreign nowhere_lib \"tanf\";\n", whole));
        code, said = run_build(root);
        expect_equal(code, 0, said);
    } @test

    // The system's libm under the C library's name stands for an old or a new library beside the right one.
    what_any_library_of_a_name_has_counts :: (t: *Test) {
        Posix.unsetenv("LD_LIBRARY_PATH");
        dir := copy_string(temp_dir(t),, temp);
        find :: (name: string) -> string { for SYSTEM_FOLDERS if file_exists(tprint("%/%", it, name)) return tprint("%/%", it, name); return ""; }
        loader_name := ifx CPU == .ARM64 then "ld-linux-aarch64.so.1" else "ld-linux-x86-64.so.2";
        libm, libc, loader := find("libm.so.6"), find("libc.so.6"), find(loader_name);
        if !libm || !libc || !loader { skip(t, "no C library in the usual folders"); return; }
        write_entire_file(tprint("%/libc.so.6", dir), read_entire_file(libm,, temp));
        write_entire_file(tprint("%/%", dir, loader_name), read_entire_file(loader,, temp));       // which both name
        expect(missing_symbols(libm).count == 0, tprint("libm.so.6 lacks %", missing_symbols(libm)));
        expect(missing_symbols(libm, .[dir], cache = "").count > 0, "the wrong library alone has everything");
        Posix.setenv("LD_LIBRARY_PATH", "/nowhere", 1);
        expect(missing_symbols(libm, .[dir], cache = "").count == 0, "it says something while LD_LIBRARY_PATH is set");
        Posix.unsetenv("LD_LIBRARY_PATH");
        both: [..] string;
        both.allocator = temp;
        array_add(*both, dir);
        array_add(*both, ..SYSTEM_FOLDERS);
        expect(missing_symbols(libm, both, cache = "").count == 0, tprint("with the wrong one first it lacks %", missing_symbols(libm, both, cache = "")));
        // The right one is known to ldconfig's cache only, between others.
        cache := write_cache(dir, tprint("ld.so-1.7.0\0\x01junk\0libc.so.6\0/nowhere/libc.so.6\0%\0/nowhere/xlibc.so.6\0", libc));
        expect(missing_symbols(libm, .[dir], cache).count == 0, tprint("from the cache it lacks %", missing_symbols(libm, .[dir], cache)));
    } @test

    write_cache :: (dir: string, text: string) -> string { path := tprint("%/cache", dir); write_entire_file(path, text); return path; }
}

a_name_with_a_dot_is_kept_whole :: (t: *Test) {
    root := scratch(t);
    out := write_plugin(root, "Gain 1.0");
    code, said := run_build(root);
    expect_equal(code, 0, said);
    for binaries(out, "Gain 1.0") expect(file_exists(it), tprint("no %", it));
    json := bytes_of(tprint("%/Gain 1.0.vst3/Contents/Resources/moduleinfo.json", out));
    expect(contains(json, "\"Name\": \"Gain 1.0\""), json);
    manifest := bytes_of(tprint("%/Gain 1.0.lv2/manifest.ttl", out));
    expect(contains(manifest, join("<Gain%201.0", LV2_ENDING, ">",, temp)), manifest);
    expect(contains(manifest, "<Gain%201.0.ttl>"), manifest);
    expect(file_exists(tprint("%/Gain 1.0.lv2/Gain 1.0.ttl", out)), "no Gain 1.0.ttl");
    vst3, error := open_vst3(tprint("%/Gain 1.0.vst3", out));
    expect_equal(error, "");
    close(*vst3);
} @test

// Both ways a refusal was missed: the script's exit code, and files of two versions side by side.
a_refused_bundle_fails_the_build_and_changes_nothing :: (t: *Test) {
    root := scratch(t);
    out := write_plugin(root, "Mine");
    code, said := run_build(root);
    expect_equal(code, 0, said);
    before: [3] string;
    for binaries(out, "Mine") { before[it_index] = bytes_of(it); expect(before[it_index].count > 0, it); }

    // VST3 comes second of the three. A file stands where its folder goes.
    file_move(inside(tprint("%/Mine.vst3", out)), inside(tprint("%/kept.vst3", out)));
    write_entire_file(inside(tprint("%/Mine.vst3", out)), "not a folder");
    write_plugin(root, "Mine", "0.25");
    code, said = run_build(root);
    expect(code != 0, tprint("the build ended with exit code 0:\n%", said));
    expect(contains(said, "Mine.vst3 is a file"), said);
    after := binaries(out, "Mine");
    expect(bytes_of(after[0]) == before[0], "the CLAP changed");
    expect(bytes_of(after[2]) == before[2], "the LV2 changed");
    expect_equal(bytes_of(tprint("%/Mine.vst3", out)), "not a folder");

    file_delete(inside(tprint("%/Mine.vst3", out)));
    code, said = run_build(root);
    expect_equal(code, 0, said);
    for binaries(out, "Mine") expect(bytes_of(it) != before[it_index] && file_exists(it), tprint("% is still the old one", it));
} @test

a_name_cant_reach_outside_the_output_folder :: (t: *Test) {
    root := scratch(t);
    for string.["../../esc", "../esc", ".."] {
        out := write_plugin(root, it);
        // What an old build would have left there, and nobody asked to have deleted.
        for folder: string.["a/b", "a/b/c", "a/b/c/out"] {
            make_directory_if_it_does_not_exist(inside(tprint("%/%/esc", root, folder)), recursive = true);
            write_entire_file(inside(tprint("%/%/esc/CLAP.format", root, folder)), "theirs");
        }
        code, said := run_build(root);
        expect(code != 0, tprint("\"%\" was taken:\n%", it, said));
        expect(contains(said, "build_plugin: "), said);
        for folder: string.["a", "a/b", "a/b/c", "a/b/c/out"] for ending: string.[".clap", ".vst3", ".lv2", "-licenses"]
            expect(!file_exists(tprint("%/%/esc%", root, folder, ending)), tprint("it wrote %/esc%", folder, ending));
        for folder: string.["a/b", "a/b/c", "a/b/c/out"] expect_equal(bytes_of(tprint("%/%/esc/CLAP.format", root, folder)), "theirs");
        expect(!file_exists(tprint("%/.build", out)), "it made a work folder");
    }
} @test

builds_at_once_finish_or_say_why_not :: (t: *Test) {
    root := scratch(t);
    out := write_plugin(root, "Mine");
    Build :: struct { thread: Thread; root: string; code: int; said: string; }
    builds: [4] Build;
    for * builds {
        it.root = root;
        thread_init(*it.thread, (thread: *Thread) -> s64 {
            b := cast(*Build) thread.data;
            code, said := run_build(b.root);
            b.code = code;
            b.said = copy_string(said);
            return 0;
        });
        it.thread.data = it;
        thread_start(*it.thread);
    }
    finished := 0;
    for * builds {
        thread_is_done(*it.thread, -1);
        thread_deinit(*it.thread);
        if it.code == 0 finished += 1;
        else expect(contains(it.said, "another build of Mine is at work"), it.said);
        free(it.said);
    }
    expect(finished > 0, "none of them finished");
    first: string;
    for binaries(out, "Mine") {
        bytes := bytes_of(it);
        expect(bytes.count > 0, tprint("no %", it));
        #if OS != .MACOS { if it_index == 0 first = bytes; else expect(bytes == first, tprint("% is another build's", it)); }
    }
} @test

// The Audio Unit's compile-time files go beside the library, and nowhere when there's none: not to the root folder, as a name with
// an empty folder before it would. This type-checks for macOS, on every system.
an_audio_unit_that_isnt_built_writes_nothing :: (t: *Test) {
    root := scratch(t);
    write_entire_file(inside(tprint("%/check.jai", root)), #string JAI
AU :: #import "audio-plugin/au";
#assert #run AU.compile_folder() == "";
#assert #run AU.view_factory_object(.{id = "org.example.x", name = "x", vendor = "x"}, "a", "b") == "";
main :: () {}
JAI);
    libs, _ := get_absolute_path(tprint("%../../../libs", #filepath),, temp);
    bindings, _ := get_absolute_path(tprint("%../../../bindings", #filepath),, temp);
    result, out, err := run_command("jaic", "check.jai", "-check", "-os", "macos", "-import_dir", libs, "-import_dir", bindings, working_directory = root, capture_and_return_output = true,, temp);
    expect(result.exit_code == 0, tprint("%\n%", out, err));
} @test

#if OS != .WINDOWS {
    build_libc :: #system_library "libc";
    symlink  :: (target: *u8, path: *u8) -> s32 #foreign build_libc;
    hardlink :: (target: *u8, path: *u8) -> s32 #foreign build_libc "link";

    nothing_is_written_through_the_work_folder :: (t: *Test) {
        root := scratch(t);
        theirs := tprint("%/theirs", root);
        make_directory_if_it_does_not_exist(inside(tprint("%/Mine", theirs)), recursive = true);
        NAMES :: string.["moduleinfo.json", "CLAP.format", "VST3.format", "manifest.ttl", "Mine.ttl"];
        for NAMES { write_entire_file(inside(tprint("%/%", theirs, it)), "theirs"); write_entire_file(inside(tprint("%/Mine/%", theirs, it)), "theirs"); }
        unharmed :: (theirs: string, loc := #caller_location) {
            for NAMES {
                expect_equal(bytes_of(tprint("%/%", theirs, it)), "theirs", loc = loc);
                expect_equal(bytes_of(tprint("%/Mine/%", theirs, it)), "theirs", loc = loc);
            }
        }
        out := write_plugin(root, "Mine");
        make_directory_if_it_does_not_exist(inside(out));

        require(symlink(temp_c_string(theirs), temp_c_string(inside(tprint("%/.build", out)))) == 0, "no link");
        code, said := run_build(root);
        expect(code != 0 && contains(said, "is a link"), said);
        unharmed(theirs);
        file_delete(inside(tprint("%/.build", out)));

        make_directory_if_it_does_not_exist(inside(tprint("%/.build", out)));
        require(symlink(temp_c_string(theirs), temp_c_string(inside(tprint("%/.build/Mine", out)))) == 0, "no link");
        code, said = run_build(root);
        expect(code != 0 && contains(said, "is a link"), said);
        unharmed(theirs);
        file_delete(inside(tprint("%/.build/Mine", out)));

        // Files there that have another name elsewhere, by a symbolic link and by a hard one.
        make_directory_if_it_does_not_exist(inside(tprint("%/.build/Mine", out)));
        for NAMES {
            path := temp_c_string(inside(tprint("%/.build/Mine/%", out, it)));
            target := temp_c_string(tprint("%/%", theirs, it));
            require((ifx it_index & 1 then symlink(target, path) else hardlink(target, path)) == 0, "no link");
        }
        code, said = run_build(root);
        expect_equal(code, 0, said);
        unharmed(theirs);
        for binaries(out, "Mine") expect(file_exists(it), tprint("no %", it));
    } @test
}

#if OS == .MACOS {
    // A signature seals a bundle's files. Building again writes new ones, beside what someone else put in, and signs again. Right in
    // Contents, codesign takes a file for a program and refuses the bundle, so there the build refuses first, with nothing written.
    a_signed_bundle_can_be_built_again :: (t: *Test) {
        root := scratch(t);
        out := write_plugin(root, "Mine");
        code, said := run_build(root);
        expect_equal(code, 0, said);
        bundles := string.["Mine.clap", "Mine.vst3", "Mine.component"];
        for bundles is_signed(tprint("%/%", out, it));
        for bundles {
            make_directory_if_it_does_not_exist(inside(tprint("%/%/Contents/Resources", out, it)));
            write_entire_file(inside(tprint("%/%/Contents/Resources/notes.txt", out, it)), "left here");
            make_directory_if_it_does_not_exist(inside(tprint("%/%/Contents/x86_64-linux", out, it)));
            write_entire_file(inside(tprint("%/%/Contents/x86_64-linux/Mine.so", out, it)), "another system's");
            // A program with a signature of its own, which the LV2's library has.
            expect(copy_file(tprint("%/Mine.lv2/Mine.dylib", out), inside(tprint("%/%/Contents/MacOS/helper.dylib", out, it))), "no helper");
        }
        write_plugin(root, "Mine", "0.25");
        code, said = run_build(root);
        expect_equal(code, 0, said);
        for bundles {
            is_signed(tprint("%/%", out, it));
            expect_equal(bytes_of(tprint("%/%/Contents/Resources/notes.txt", out, it)), "left here");
            expect_equal(bytes_of(tprint("%/%/Contents/x86_64-linux/Mine.so", out, it)), "another system's");
        }
        // The view factory's class: the .component's copy has a name of its own, once, also the second time.
        name := bytes_of(tprint("%/.build/Mine/AUViewClass.txt", out));
        require(begins_with(name, "JaiAUViewFactory_"), name);
        in_library := join(name, "\0",, temp);
        in_component := replace(in_library, "JaiAUViewFactory_", "JaiAUViewFactoryC",, temp);
        expect_equal(count_of(bytes_of(tprint("%/Mine.component/Contents/MacOS/Mine", out)), in_component), 1);
        expect_equal(count_of(bytes_of(tprint("%/Mine.component/Contents/MacOS/Mine", out)), in_library), 0);
        expect_equal(count_of(bytes_of(tprint("%/Mine.clap/Contents/MacOS/Mine", out)), in_library), 1);

        // Where codesign wants a program, in the bundle that's signed last. libs/audio-plugin/tests/bundle.jai has the other places, and asks codesign.
        before: [3] string;
        for bundles before[it_index] = bytes_of(tprint("%/%/Contents/MacOS/Mine", out, it));
        notes := tprint("%/Mine.component/Contents/notes.txt", out);
        write_entire_file(inside(notes), "in the way");
        write_plugin(root, "Mine", "0.75");
        code, said = run_build(root);
        expect(code != 0, tprint("the build took a file in Contents:\n%", said));
        expect(contains(said, "Mine.component/Contents/notes.txt would keep codesign from signing"), said);
        for bundles expect(bytes_of(tprint("%/%/Contents/MacOS/Mine", out, it)) == before[it_index], tprint("% changed", it));
        expect_equal(bytes_of(notes), "in the way");
        file_delete(inside(notes));
        for bundles is_signed(tprint("%/%", out, it));
    } @test @timeout(300)       // three whole builds, of up to 33 s each on CI's Intel Macs while other tests run: 99 s, and Jacket's own limit is 120

    is_signed :: (path: string, loc := #caller_location) {
        result, out, err := run_command("codesign", "--verify", "--strict", "--verbose=2", path, capture_and_return_output = true,, temp);
        expect(result.exit_code == 0, tprint("%: %%", path, out, err), loc = loc);
    }

    count_of :: (text: string, part: string) -> int {
        n := 0;
        for 0..text.count - part.count if text[it] == part[0] && slice(text, it, part.count) == part n += 1;
        return n;
    }
}
