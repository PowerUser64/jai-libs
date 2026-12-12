// For the tests of the examples that use license_texts.jai: what the build put into the folder, compared with the libraries' own files. It looks at
// what's in their vendor folders and not at the lists in their jai-libs.toml, from which the build copies.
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

expect_license_texts :: (folder: string, libraries: ..string) {
    push_allocator(temp);   // the file procedures' own lists
    root := tprint("%../../..", path_strip_filename(#filepath));
    expect_same_text(tprint("%/NotoSans-OFL.txt", folder), tprint("%/libs/font/data/OFL.txt", root));
    expect_same_text(tprint("%/jai-libs-LICENSE", folder), tprint("%/LICENSE", root));
    for library: libraries {
        found := 0;
        for file_list(tprint("%/bindings/%/vendor", root, library), recursive = true) {
            path := with_forward_slashes(it);
            if !contains(path, "/vendor/licenses/") && !begins_with(path_filename(path), "LICENSE") continue;
            expect_same_text(tprint("%/%", folder, path_filename(path)), path);
            found += 1;
        }
        expect(found > 0, tprint("no license text found in bindings/%/vendor", library));
    }
}

#scope_file

with_forward_slashes :: (path: string) -> string {
    result := copy_string(path);
    for * cast([] u8) result if it.* == #char "\\" it.* = #char "/";
    return result;
}

expect_same_text :: (built: string, original: string) {
    a, a_ok := read_entire_file(original);
    b, b_ok := read_entire_file(built);
    expect(a_ok && a.count > 0, tprint("can't read %", original));
    expect(b_ok, tprint("the build didn't write %", built));
    expect(a == b, tprint("% isn't the same as %", built, original));
}
