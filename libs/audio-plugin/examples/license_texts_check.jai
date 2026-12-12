// For the tests of the examples that use license_texts.jai: what the build put into the folder, compared with the libraries' own files. It goes by
// `license_files` in their jai-libs.toml, if there is one, from which packages are checked too. The build goes by what's in their vendor folders.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Extensions/Testing";

// Before the build, so that the texts of an earlier one aren't taken for this one's. Only the files in that folder itself.
delete_license_texts :: (folder: string) {
    push_allocator(temp);   // the file procedures' own lists
    if !is_directory(folder) return;
    for file_list(folder) expect(file_delete(it), tprint("can't delete %", it));
}

// `listed` are the libraries with a list in their jai-libs.toml, and `others` the texts of those without one, from the repository's root.
expect_license_texts :: (folder: string, listed: [] string, others: [] string) {
    push_allocator(temp);   // the file procedures' own lists
    root := tprint("%../../..", path_strip_filename(#filepath));
    expect_same_text(tprint("%/NotoSans-OFL.txt", folder), tprint("%/libs/font/data/OFL.txt", root));
    expect_same_text(tprint("%/jai-libs-LICENSE", folder), tprint("%/LICENSE", root));
    for others expect_same_text(tprint("%/%", folder, path_filename(it)), tprint("%/%", root, it));
    for library: listed {
        manifest, ok := read_entire_file(tprint("%/bindings/%/jai-libs.toml", root, library));
        expect(ok, tprint("% has no jai-libs.toml", library));
        // license_files = ["a", "b"], on one line or several: the texts are between the quotes.
        found, _, list := split_from_left(manifest, "license_files = [");
        expect(found, tprint("% names no license_files", library));
        _, list = split_from_left(list, "]");
        count := 0;
        for split(list, "\"") if it_index % 2 {
            expect_same_text(tprint("%/%", folder, path_filename(it)), tprint("%/bindings/%/%", root, library, it));
            count += 1;
        }
        expect(count > 0, tprint("% has an empty list of license_files", library));
    }
}

#scope_file

expect_same_text :: (built: string, original: string) {
    a, a_ok := read_entire_file(original);
    b, b_ok := read_entire_file(built);
    expect(a_ok && a.count > 0, tprint("can't read %", original));
    expect(b_ok, tprint("the build didn't write %", built));
    expect(a == b, tprint("% isn't the same as %", built, original));
}
