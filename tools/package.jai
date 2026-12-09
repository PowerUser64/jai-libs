// Maintainers and CI only. Makes the downloadable packages: one per library per platform, one for each library that has
// nothing compiled in it, and one with all the libraries per platform, each as .tar.gz and .zip.
//   jaic tools/package.jai -exe .build/package && .build/package <out folder> <platform or "any">
// `any` makes the platform-independent packages, everything else one platform's. Published archives are downloaded and
// checked against each library's tools/prebuilts.sha256. Only files tracked by git go in, so a package can't pick up
// build output or anything else lying around. Run it from the repo root. .github/workflows/packages.yml drives this.
//
// Needs `tar` and `zip` on PATH.
#load "build_common.jai";
#import "Extensions/Toml";
#import "Sort";

PLATFORMS :: string.["linux-x64", "linux-arm64", "macos-arm64", "macos-x64", "windows-x64"];

// GitHub refuses a release asset of 2 GiB or more.
ASSET_LIMIT : s64 : 2147483648;

// Under a library's folder, these aren't part of what a user needs.
LEFT_OUT_FOLDERS :: string.["tests/", "tools/", "benches/", "lib/"];
LEFT_OUT_FILES :: string.["jacket.toml", "jai-libs.toml", ".gitignore"];
// Test data that the shipped examples read.
KEPT_FOR_EXAMPLES :: string.["tests/fonts/", "tests/fixtures/"];

Library :: struct {
    name: string;
    folder: string;
    archive: string;
    needs: [..] string;
    windows_needs: [..] string;
    published: bool;  // has compiled files on a release: its archive, or audio-plugin's examples' DSP
    gpl: bool;        // ports/: never in the all-libraries package
}

libraries: [..] Library;

find_library :: (name: string) -> *Library {
    for * libraries if it.name == name return it;
    die("no library named %", name);
    return null;
}

read_libraries :: () {
    for kind: string.["bindings", "libs", "ports"] {
        names: [..] string;
        visit_files(kind, false, *names, (info: *File_Visit_Info, names: *[..] string) {
            if info.is_directory array_add(names, copy_string(info.short_name));
        }, visit_files = false, visit_directories = true);
        quick_sort(names, compare_strings);
        for names {
            folder := tprint("%/%", kind, it);
            text, ok := read_entire_file(tprint("%/jai-libs.toml", folder), log_errors = false);
            if !ok continue;
            doc, error := parse_toml(text);
            if error.kind != .NONE die("%/jai-libs.toml: %", folder, error.message);
            lib: Library;
            lib.name = it;
            lib.folder = folder;
            lib.gpl = kind == "ports";
            value := toml_get(doc.root, "archive");
            if value lib.archive = copy_string(value.text);
            value = toml_get(doc.root, "needs");
            if value for value.items array_add(*lib.needs, copy_string(it.text));
            value = toml_get(doc.root, "windows_needs");
            if value for value.items array_add(*lib.windows_needs, copy_string(it.text));
            lib.published = file_exists(tprint("%/tools/prebuilts.sha256", folder));
            if lib.archive && !lib.published die("% has an archive but no tools/prebuilts.sha256: publish it first", lib.name);
            array_add(*libraries, lib);
        }
    }
}

// The library, and everything it needs on this platform, each once, in order.
closure :: (lib: *Library, platform: string, out: *[..] *Library) {
    array_add_if_unique(out, lib);
    for lib.needs closure(find_library(it), platform, out);
    if platform == "windows-x64" for lib.windows_needs closure(find_library(it), platform, out);
}

// True if this library's package differs between platforms.
is_compiled :: (lib: *Library) -> bool {
    all: [..] *Library;
    closure(lib, "windows-x64", *all);
    for all if it.published return true;
    return false;
}

tracked_files :: (folder: string) -> [] string {
    result, out, err := run_command("git", "ls-files", "--", folder, capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 die("git ls-files: %", err);
    files: [..] string;
    for split(out, "\n") if it array_add(*files, it);
    if !files.count die("git tracks nothing in %", folder);
    return files;
}

// Nothing of Steinberg's SDK is ever tracked here, but a package is no place to find out otherwise.
refuse_sdk_paths :: (path: string) {
    if contains(path, ".scratch") || contains(path, "vst2-sdk") || contains(path, "pluginterfaces")
        die("% looks like part of the VST 2 SDK, which must never be packaged", path);
}

left_out :: (relative: string) -> bool {
    for KEPT_FOR_EXAMPLES if begins_with(relative, it) return false;
    for LEFT_OUT_FOLDERS if begins_with(relative, it) || contains(relative, tprint("/%", it)) return !begins_with(relative, "vendor/");
    for LEFT_OUT_FILES if relative == it return true;
    return false;
}

// Upstream's license text must be there for anything with compiled code from upstream in it.
has_upstream_license :: (lib: *Library) -> bool {
    for tracked_files(lib.folder) {
        relative := to_lower_copy(slice(it, lib.folder.count + 1, it.count - lib.folder.count - 1));
        if begins_with(relative, "vendor/licenses/") return true;
        if begins_with(relative, "vendor/") && !contains(slice(relative, 7, relative.count - 7), "/") && (contains(relative, "licen") || contains(relative, "copying")) return true;
    }
    return false;
}

copy_into :: (source: string, dest: string) {
    make_directory_if_it_does_not_exist(path_strip_filename(dest), recursive = true);
    if !copy_file(source, dest) die("cannot copy % to %", source, dest);
}

fetch_version :: (lib: *Library) -> string {
    text, ok := read_entire_file(tprint("%/tools/fetch.jai", lib.folder));
    if !ok die("% has no tools/fetch.jai", lib.name);
    found, _, after := split_from_left(text, "VERSION :: \"");
    if !found die("%/tools/fetch.jai names no VERSION", lib.folder);
    _, version := split_from_left(after, #char "\"");
    return version;
}

// Downloads once per run: several packages use the same archive.
unpack_published :: (lib: *Library, platform: string, dest: string, work: string) {
    asset := tprint("%-%.tar.gz", lib.name, platform);
    sums, ok := read_entire_file(tprint("%/tools/prebuilts.sha256", lib.folder));
    if !ok die("no checksums for %", lib.name);
    want := "";
    for line: split(sums, "\n") {
        fields := split(line, "  ");
        if fields.count == 2 && trim(fields[1]) == asset want = trim(fields[0]);
    }
    if !want die("% has no published archive for %", lib.name, platform);
    url := tprint("%/%-%/%", PREBUILT_BASE, lib.name, fetch_version(lib), asset);
    make_directory_if_it_does_not_exist(dest, recursive = true);
    fetch_and_unpack(url, want, tprint("%/%", work, asset), dest);
}

stage_library :: (lib: *Library, platform: string, root: string, work: string) {
    dest := tprint("%/%", root, lib.name);
    for tracked_files(lib.folder) {
        relative := slice(it, lib.folder.count + 1, it.count - lib.folder.count - 1);
        refuse_sdk_paths(it);
        if left_out(relative) continue;
        copy_into(it, tprint("%/%", dest, relative));
    }
    if !file_exists(tprint("%/LICENSE", dest)) copy_into("LICENSE", tprint("%/LICENSE", dest));
    if lib.archive && !has_upstream_license(lib) die("% has no upstream license text: add it under vendor/licenses/", lib.name);
    if lib.published {
        if platform == "any" die("% has compiled files, so it can't be platform-independent", lib.name);
        if lib.archive unpack_published(lib, platform, tprint("%/lib/%", dest, platform), work);
        else           unpack_published(lib, platform, tprint("%/examples", dest), work);
    }
}

write_readme :: (root: string, title: string, libs: [] *Library, platform: string) {
    b: String_Builder;
    print_to_builder(*b, "%\n\n", title);
    if platform == "any" print_to_builder(*b, "Written in Jai or types only, so this works on every platform jai-libs supports.\n\n");
    else print_to_builder(*b, "For %. Static archives are included, so a linker is all you need beside Jacket.\n\n", platform);
    append(*b, "To use it, either copy the folders here into your modules folder, or point the compiler at this one:\n\n    jaic main.jai -import_dir <this folder>\n\nThen `#import \"<library>\";`. Each folder has the library's README, its license, and its upstream licenses under vendor/.\nWhat's here:\n\n");
    for libs print_to_builder(*b, "    %\n", it.name);
    for libs if it.gpl {
        print_to_builder(*b, "\n% IS UNDER THE GPL (GPL-2.0-or-later), UNLIKE THE REST OF jai-libs. A program using it must be distributed under the GPL's terms. See its LICENSE and NOTICE.\n", it.name);
    }
    for libs if it.name == "vst2" {
        append(*b, "\nvst2: this package holds only what's in the jai-libs repository and nothing from Steinberg's VST 2 SDK. If its README says the SDK is needed, you must supply your own copy.\n");
    }
    print_to_builder(*b, "\nLinking statically brings each library's license terms into your program: FFmpeg, libfaust, Chromaprint and libsoxr are LGPL as built, with relinking obligations for programs you distribute. See each README's License section.\n");
    if !write_entire_file(tprint("%/README.txt", root), builder_to_string(*b)) die("cannot write the README in %", root);
}

// One folder, as <name>.tar.gz and <name>.zip in `out`, with <name>/ at the top of each.
pack :: (out: string, name: string, staged: string) {
    run("tar", "czf", tprint("%/%.tar.gz", out, name), "-C", staged, name);
    run("zip", "-q", "-r", "-9", "-X", tprint("%/%.zip", out, name), name, cwd = staged);
    for extension: string.["tar.gz", "zip"] {
        path := tprint("%/%.%", out, name, extension);
        file, ok := file_open(path);
        if !ok die("cannot open %", path);
        size := file_length(file);
        file_close(*file);
        print("%  % MiB\n", path, size / (1024 * 1024));
        if size >= ASSET_LIMIT die("% is %, over GitHub's limit of 2 GiB per release asset", path, size);
    }
}

make_package :: (out: string, name: string, title: string, libs: [] *Library, platform: string, work: string) {
    staged := tprint("%/staging", work);
    root := tprint("%/%", staged, name);
    make_directory_if_it_does_not_exist(root, recursive = true);
    for libs stage_library(it, platform, root, work);
    write_readme(root, title, libs, platform);
    pack(out, name, staged);
    delete_directory(staged);
}

main :: () {
    args := get_command_line_arguments();
    if args.count != 3 die("usage: package <out folder> <platform or any>");
    out := args[1];
    platform := args[2];
    if platform != "any" && !array_find(PLATFORMS, platform) die("unknown platform %", platform);
    read_libraries();
    make_directory_if_it_does_not_exist(out, recursive = true);
    out = get_absolute_path(out);
    work := tprint("%/.package-work", out);
    make_directory_if_it_does_not_exist(work, recursive = true);

    bundle: [..] *Library;
    for * lib: libraries {
        libs: [..] *Library;
        closure(lib, platform, *libs);
        if lib.gpl {
            if platform == "any" make_package(out, tprint("%-GPL-any", lib.name), tprint("% (GPL-2.0-or-later)", lib.name), libs, platform, work);
            continue;
        }
        array_add(*bundle, lib);
        if is_compiled(lib) {
            if platform != "any" make_package(out, tprint("%-%", lib.name, platform), lib.name, libs, platform, work);
        } else if platform == "any" {
            make_package(out, tprint("%-any", lib.name), lib.name, libs, platform, work);
        }
    }
    if platform != "any" make_package(out, tprint("jai-libs-all-%", platform), "All jai-libs libraries", bundle, platform, work);
    delete_directory(work);
}
