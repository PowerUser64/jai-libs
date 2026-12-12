// For the build scripts of examples that link other libraries: the license texts that have to go with a build.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";

// Copies the license texts of these libraries into `folder`, beside the font's, which build_plugin puts there: all files in a library's
// vendor/licenses, and those in its vendor folder whose names begin with LICENSE. So a text that's added there comes along by itself. This
// repository's own license goes there as jai-libs-LICENSE. False, with a message, if one can't be copied or a library has no text at all.
//
// In the repository, the libraries are in bindings/. With packages, they're in folders beside audio-plugin, which has the LICENSE itself.
copy_license_texts :: (folder: string, libraries: ..string) -> bool {
    audio_plugin := tprint("%..", path_strip_filename(#filepath));
    root := tprint("%/../..", audio_plugin);
    own := tprint("%/LICENSE", audio_plugin);
    if !file_exists(own) own = tprint("%/LICENSE", root);
    if !copy_text(own, tprint("%/jai-libs-LICENSE", folder)) return false;
    names: [..] string;     // two libraries must not write one file
    for library: libraries {
        home := tprint("%/../%", audio_plugin, library);
        if !is_directory(home) home = tprint("%/bindings/%", root, library);
        texts: [..] string;
        licenses := tprint("%/vendor/licenses", home);
        if is_directory(licenses) array_add(*texts, ..file_list(licenses));
        if is_directory(tprint("%/vendor", home)) for file_list(tprint("%/vendor", home)) if begins_with(path_filename(it), "LICENSE") array_add(*texts, it);
        if !texts {
            print("no license texts found in %/vendor\n", home);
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

copy_text :: (from: string, to: string) -> bool {
    if !copy_file(from, to) {
        print("couldn't copy % to %\n", from, to);
        return false;
    }
    print("wrote %\n", to);
    return true;
}
