// What the build has made for a test before it started: the plugins and programs that jai-libs.toml lists in `tests_need`. Loaded by every test file that needs one. build_new/built_first.jai has the other side.
//
// JAI_LIBS_BUILT is the path of a file with a line for each one that this run has built: its name, a tab, and its program, or nothing for a build script. <that path>.started is older than all of them. The
// variable is set for every test of the build, so where it isn't, another runner is at work, such as `jacket test`. A test never starts a compiler, so then it fails, saying how to run it with the build.
// The file that loads this one says how, with the words after `build_new.jai -`, such as RUN_THESE_TESTS_WITH :: "test audio-plugin";
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Extensions/Environment";

// `name` is as in the manifest, such as "tests/probe/build", and `file` what its script writes: a library, a bundle or a program. "" for something whose program is all that's wanted.
// `problem` is empty only if this run of the build has made it.
find_built :: (name: string, file := "") -> program: string, problem: string {
    list_path := environment_variable("JAI_LIBS_BUILT");
    if !list_path return "", not_run_by_the_build(name, RUN_THESE_TESTS_WITH);
    list, read := read_entire_file(list_path, log_errors = false,, temp);
    if !read return "", tprint("the build's list of what it has built, %, can't be read", list_path);
    listed, program := in_list(list, name);
    there, is_old := true, false;
    if file {
        started, _, _ := file_modtime_and_size(tprint("%.started", list_path));
        binary := largest_file(file);
        written, _, exists := file_modtime_and_size(binary);
        there = binary != "" && exists;
        is_old = there && written < started;
    }
    return program, built_problem(name, listed, file, there, is_old);
}

// For a script that builds one plugin, `plugin` with its extension left out, in every format of this platform. The program ends here if this run of the build hasn't made all of them.
built_plugin :: (name: string, plugin: string) {
    #if OS == .MACOS FORMATS :: string.[".clap", ".vst3", ".component"];
    else             FORMATS :: string.[".clap", ".vst3"];
    for FORMATS {
        _, problem := find_built(name, tprint("%1%2", plugin, it));
        assert(problem == "", "%", problem);
    }
}

in_list :: (list: string, name: string) -> listed: bool, program: string {
    for split(list, "\n",, temp) {
        tab := find_index_from_left(it, #char "\t");
        if tab >= 0 && slice(it, 0, tab) == name return true, slice(it, tab + 1, it.count - tab - 1);
    }
    return false, "";
}

built_problem :: (name: string, listed: bool, file: string, there: bool, is_old: bool) -> string {
    if !listed return tprint("the build hasn't built % for the tests: is it in `tests_need` in jai-libs.toml, and did it compile?", name);
    if !there  return tprint("% was built, and % isn't there", name, file);
    if is_old  return tprint("% is from an earlier run, though % was built in this one", file, name);
    return "";
}

// Without JAI_LIBS_BUILT. `command` is what follows `build_new.jai -`.
not_run_by_the_build :: (name: string, command: string) -> string {
    return tprint("% is made by the build before the tests, and JAI_LIBS_BUILT isn't set, so another runner is at work, such as `jacket test`. A test doesn't start a compiler: run these tests with the build, in jai-libs' folder: jaic build_new.jai - % (or `jai` for the official compiler)", name, command);
}

// The file itself, or in a bundle its binary. A script writes over a bundle's files, so the folder's own time says nothing.
largest_file :: (path: string) -> string {
    if !is_directory(path) return path;
    Largest :: struct { path: string; size: s64 = -1; }
    largest: Largest;
    visit_files(path, true, *largest, (info: *File_Visit_Info, largest: *Largest) {
        _, size, ok := file_modtime_and_size(info.full_name);
        if !ok || size <= largest.size return;
        largest.size = size;
        largest.path = copy_string(info.full_name,, temp);
    });
    return largest.path;
}
