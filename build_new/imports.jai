// The import check: a program may only bring in libraries that are declared for it, or it works here and fails for someone who copies it out, as
// `libs` fetches only what's declared. The compiler says what each program imported and loaded, so there's no reading of source text.
//
//     a test, or a file directly in examples/    its library, what that needs, what those need, and so on. Tests may use testkit too, and on
//                                                Windows what's listed in `windows_needs`. Examples may not, as they must work on every platform
//     an example folder with its own jai-libs.toml    what that file lists, and what those need
//
// What this can't see, and the old check could: which file did the importing, so a library that imports what only its `needs`' own `needs`
// list passes; files that no program here compiles; and imports under an `#if` for another platform, which that platform's run sees.

TEST_HELPERS :: string.["testkit"];

// Tests that use another library too, when its archive happens to be here: library, what it uses. The old build never looked at what tests import.
TESTS_ALSO_USE :: string.[
    "opus", "ffmpeg",   // tests/with_ffmpeg.jai: each reads what the other wrote
    "audio-plugin", "shell",   // tests/bundle.jai loads shell/tests/helper/scratch.jai, which keeps a test's writes in its own folder. It uses nothing else of shell
    "audio-plugin", "faust",   // tests/faust_aot_check/check.jai compares examples/faust_reverb's archives with libfaust: tests/faust_aot.jai runs it
];

Import_Rules :: struct {
    allowed: [..] string;      // names of libraries
    declared_in: string;       // the file that should list what's missing
}

rules_for_library :: (l: Library, tests: bool) -> Import_Rules {
    r: Import_Rules;
    names: [..] string;
    array_add(*names, l.name);
    if tests {
        array_add(*names, ..TEST_HELPERS);
        #if OS == .WINDOWS array_add(*names, ..l.windows_needs);
        i := 0;
        while i + 1 < TESTS_ALSO_USE.count {
            if TESTS_ALSO_USE[i] == l.name array_add(*names, TESTS_ALSO_USE[i+1]);
            i += 2;
        }
    }
    r.allowed = with_needs(names);
    r.declared_in = tprint("%/%", l.folder, MANIFEST);
    return r;
}

rules_for_example_folder :: (example: Library, tests := false) -> Import_Rules {
    r: Import_Rules;
    names: [..] string;
    array_add(*names, ..example.needs);
    if tests for TEST_HELPERS add_once(*names, it);
    r.allowed = with_needs(names);
    r.declared_in = tprint("%/%", example.folder, MANIFEST);
    return r;
}

// The folders to put on a program's import path: those that hold what it's allowed, its own first. Not every folder of libraries, so that an
// import that isn't declared usually doesn't even compile.
import_paths_for :: (first: string, rules: Import_Rules) -> [..] string {
    paths: [..] string;
    add_once(*paths, from_anywhere(first));
    for rules.allowed {
        l := find_library(it);
        if l add_once(*paths, copy_string(from_anywhere(folder_of(l.folder))));
    }
    return paths;
}

// What's wrong with what a program brought in, or "".
undeclared_imports :: (program: Program, rules: Import_Rules) -> string {
    problems: [..] string;
    for program.used if !has(rules.allowed, it) {
        how := ifx has(program.loaded, it) then "loads a file of" else "brings in";
        array_add(*problems, tprint("it % %, which % doesn't list in `needs`", how, it, rules.declared_in));
    }
    return joined(problems, "; ");
}
