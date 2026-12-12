// For the build scripts of examples that link other libraries: the license texts that have to go with a build.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";

// Copies the license texts of these libraries of the repository into `folder`, beside the font's, which build_plugin puts there: the files that
// `license_files` in the library's jai-libs.toml names, or if it names none, all in its vendor/licenses. So a text that's added there comes along
// by itself. This repository's own license goes there as jai-libs-LICENSE. False, with a message, if one can't be copied or has no text at all.
copy_license_texts :: (folder: string, libraries: ..string) -> bool {
    root := tprint("%../../..", path_strip_filename(#filepath));
    if !copy_text(tprint("%/LICENSE", root), tprint("%/jai-libs-LICENSE", folder)) return false;
    names: [..] string;     // two libraries must not write one file
    for library: libraries {
        home := tprint("%/bindings/%", root, library);
        texts := license_files_of(home);
        if !texts {
            print("% has no license texts\n", home);
            return false;
        }
        for texts {
            name := path_filename(it);
            if array_find(names, name) {
                print("two libraries have a license text called %\n", name);
                return false;
            }
            array_add(*names, name);
            if !copy_text(it, tprint("%/%", folder, name)) return false;
        }
    }
    return true;
}

#scope_file

license_files_of :: (home: string) -> [] string {
    files: [..] string;
    manifest, ok := read_entire_file(tprint("%/jai-libs.toml", home));
    if !ok return files;
    for line: split(manifest, "\n") {
        if !begins_with(line, "license_files") continue;
        // license_files = ["a", "b"]: the texts are between the quotes.
        for split(line, "\"") if it_index % 2 array_add(*files, tprint("%/%", home, it));
    }
    if !files array_add(*files, ..file_list(tprint("%/vendor/licenses", home)));
    return files;
}

copy_text :: (from: string, to: string) -> bool {
    if !copy_file(from, to) {
        print("couldn't copy % to %\n", from, to);
        return false;
    }
    print("wrote %\n", to);
    return true;
}
