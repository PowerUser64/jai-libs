// Checks that a library that says its version says the one in its jai-libs.toml:
//     jaic tests/versions/check.jai -interp -- [a folder with bindings/, libs/ and ports/ in it]
// It reads lines such as `DSP_VERSION :: "0.2.0";` and `CLAP_VERSION_TEXT :: "1.2.11";` in each library's module.jai. A package that's been made again has a number
// after its version ("0.2-1" for RNNoise 0.2), which the constant leaves out. Without a folder it checks this repository.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";

main :: () {
    args := get_command_line_arguments();
    root := ifx args.count > 1 && args[args.count - 1] != "--" then args[args.count - 1] else tprint("%../..", #filepath);
    checked, wrong := 0, 0;
    for kind: string.["bindings", "libs", "ports"] {
        if !file_exists(tprint("%/%", root, kind)) continue;
        listed := file_list(tprint("%/%", root, kind), recursive = true);
        for listed {
            if path_filename(it) != "jai-libs.toml" continue;
            folder := path_strip_filename(it);
            if contains(folder, "/examples") continue;
            manifest, manifest_ok := read_entire_file(it);
            module, module_ok := read_entire_file(tprint("%/module.jai", folder), log_errors = false);
            if !manifest_ok || !module_ok continue;
            version := "";
            for line: split(manifest, "\n") if begins_with(line, "version = ") version = quoted(line);
            for line: split(module, "\n") {
                found, name, rest := split_from_left(line, " :: ");
                if !found || contains(name, " ") || !(ends_with(name, "_VERSION") || ends_with(name, "_VERSION_TEXT")) continue;
                says := quoted(rest);
                if !says continue;
                checked += 1;
                if says == version || is_made_again(version, says) continue;
                wrong += 1;
                print("%: % is \"%\", and jai-libs.toml has \"%\"\n", folder, name, says, version);
            }
        }
    }
    print("% version constants, % wrong\n", checked, wrong);
    // None at all means that this looked in the wrong place.
    if wrong || !checked exit(1);
}

quoted :: (text: string) -> string {
    parts := split(text, "\"");
    return ifx parts.count >= 3 then parts[1] else "";
}

// Whether `version` is `says` with a hyphen and a number after it.
is_made_again :: (version: string, says: string) -> bool {
    if version.count < says.count + 2 || !begins_with(version, says) || version[says.count] != #char "-" return false;
    for says.count + 1..version.count - 1 if !is_digit(version[it]) return false;
    return true;
}
