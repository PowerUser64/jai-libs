// Checks files a fetch installed against the checksums it recorded: `verify_fetched <folder>...`, each holding a
// .prebuilt.sha256. Exit code 1 if any differ or are gone. build.jai runs this before calling a fetched archive present. It
// has no HTTP in it, so that the source-checkout toolchain can build it too.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#load "sha256.jai";

main :: () {
    args := get_command_line_arguments();
    bad := 0;
    for folder, index: args {
        if index == 0 continue;
        stamp, ok := read_entire_file(tprint("%/.prebuilt.sha256", folder));
        if !ok { print("%: no .prebuilt.sha256\n", folder); bad += 1; continue; }
        lines := split(stamp, "\n");
        listed := 0;
        for line, number: lines {
            if number == 0 || !line continue;
            found, want, name := split_from_left(line, "  ");
            if !found { print("%: bad line in .prebuilt.sha256: %\n", folder, line); bad += 1; continue; }
            listed += 1;
            bytes, read_ok := read_entire_file(tprint("%/%", folder, name), log_errors = false);
            if !read_ok { print("%/% is missing\n", folder, name); bad += 1; continue; }
            if sha256_hex(cast([] u8) bytes) != want { print("%/% doesn't match its checksum\n", folder, name); bad += 1; }
            free(bytes);
        }
        if !listed { print("%: .prebuilt.sha256 lists no files, from an older fetch\n", folder); bad += 1; }
    }
    if bad exit(1);
}
