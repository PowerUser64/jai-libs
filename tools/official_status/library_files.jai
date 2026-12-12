// For status.jai and ask.jai.

// The .jai files that users import, relative to the folder.
imported_files :: (folder: string) -> [] string {
    relative: [..] string;
    for file_list(folder, recursive = true, follow_directory_symlinks = false) {
        path := replace(it, "\\", "/");
        rest := slice(path, folder.count + 1, path.count - folder.count - 1);
        if !ends_with(rest, ".jai") continue;
        skip := false;
        for split(rest, "/") if array_find(string.["tests", "tools", "examples", "benches", "lib", "target"], it) || begins_with(it, ".") skip = true;
        if !skip array_add(*relative, rest);
    }
    return quick_sort(relative, compare_strings);
}

// Where ask.jai writes what it learned about a library.
report_path :: (root: string, library: string) -> string { return tprint("%/tools/official_status/.build/%.report", root, library); }

// What's there from when ask.jai starts until it has the answer. The compiler can end while it compiles a program, also with 0.
NOT_DONE :: "asking\n";

// The last line of a report that's whole.
END_OF_REPORT :: "end\n";
