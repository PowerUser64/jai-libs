// Maintainers and CI only. Makes one library's release assets, which are both what people download and what `build.jai`
// fetches:
//   jaic tools/package.jai -exe .build/package
//   .build/package <out folder> <library> <platform> <folder holding that platform's compiled files>
//   .build/package <out folder> <library> any         for a library with nothing compiled in it
//   .build/package <out folder> <library> source      upstream's source, for libraries whose manifest has `source`
//   .build/package <out folder> <library> meta        <library>-<version>.json, which the package index reads
// A platform's asset is <library>-<platform>.tar.gz, or .zip on Windows; `any` is one of each. Each holds <library>/, ready to
// drop into a modules folder. Only files tracked by git go in, so an asset can't pick up build output or anything else lying
// around, plus the compiled files given. A library imports others through `needs`, which the index lists: they aren't copied
// in. Run it from the repo root. publish-prebuilts.yml drives this.
//
// Needs `tar` and `zip` on PATH.
#load "build_common.jai";
#import "Extensions/Toml";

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
    version: string;
    license: string;
    archive: string;
    needs: [..] string;
    windows_needs: [..] string;
    shared: [..] string;
    source: [..] string;
    source_without: [..] string;   // paths in the one archive of `source`
    license_files: [..] string;
    gpl: bool;        // ports/: labelled in its file name
}

read_library :: (name: string) -> Library {
    for kind: string.["bindings", "libs", "ports"] {
        folder := tprint("%/%", kind, name);
        text, ok := read_entire_file(tprint("%/jai-libs.toml", folder), log_errors = false);
        if !ok continue;
        doc, error := parse_toml(text);
        if error.kind != .NONE die("%/jai-libs.toml: %", folder, error.message);
        lib: Library;
        lib.name = name;
        lib.folder = folder;
        lib.gpl = kind == "ports";
        one :: (doc: *Toml_Document, key: string) -> string {
            value := toml_get(doc.root, key);
            return ifx value then copy_string(value.text) else "";
        }
        many :: (doc: *Toml_Document, key: string, out: *[..] string) {
            value := toml_get(doc.root, key);
            if value for value.items array_add(out, copy_string(it.text));
        }
        lib.version = one(*doc, "version");
        lib.license = one(*doc, "license");
        lib.archive = one(*doc, "archive");
        many(*doc, "needs", *lib.needs);
        many(*doc, "windows_needs", *lib.windows_needs);
        many(*doc, "shared", *lib.shared);
        many(*doc, "source", *lib.source);
        many(*doc, "source_without", *lib.source_without);
        many(*doc, "license_files", *lib.license_files);
        if !lib.version die("%/jai-libs.toml has no version", folder);
        if !lib.license die("%/jai-libs.toml has no license", folder);
        return lib;
    }
    die("no library named %", name);
    return .{};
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
    name := path_filename(path);
    if contains(path, ".scratch") || contains(path, "pluginterfaces") || name == "aeffect.h" || name == "aeffectx.h"
        die("% looks like part of Steinberg's SDK, which must never be packaged", path);
}

left_out :: (relative: string) -> bool {
    for KEPT_FOR_EXAMPLES if begins_with(relative, it) return false;
    for LEFT_OUT_FOLDERS if begins_with(relative, it) || contains(relative, tprint("/%", it)) return !begins_with(relative, "vendor/");
    for LEFT_OUT_FILES if relative == it return true;
    return false;
}

// Every upstream license text the manifest lists must be there and tracked, and a library with an archive must list some: that
// compiled code carries other people's licenses, and any one text wouldn't show they're all here.
check_license_files :: (lib: *Library) {
    if lib.archive && !lib.license_files.count die("% has an archive, so its jai-libs.toml needs license_files", lib.name);
    tracked := tracked_files(lib.folder);
    for lib.license_files {
        if !array_find(tracked, tprint("%/%", lib.folder, it)) die("% lists %, which git doesn't track", lib.name, it);
    }
}

copy_into :: (source: string, dest: string) {
    make_directory_if_it_does_not_exist(path_strip_filename(dest), recursive = true);
    if !copy_file(source, dest) die("cannot copy % to %", source, dest);
}

copy_tree :: (from: string, to: string) {
    Copy :: struct { from: string; to: string; }
    state := Copy.{from, to};
    visit_files(from, true, *state, (info: *File_Visit_Info, state: *Copy) {
        relative := slice(info.full_name, state.from.count + 1, info.full_name.count - state.from.count - 1);
        copy_into(info.full_name, tprint("%/%", state.to, relative));
    });
}

// An example folder's jai-libs.toml, which travels with it, lists what it needs. This says so where a user will see it first.
write_what_examples_need :: (b: *String_Builder, lib: *Library) {
    if !file_exists(tprint("%/examples", lib.folder)) return;
    for tracked_files(tprint("%/examples", lib.folder)) {
        if path_filename(it) != "jai-libs.toml" continue;
        text, ok := read_entire_file(it);
        if !ok die("cannot read %", it);
        doc, error := parse_toml(text);
        if error.kind != .NONE die("%: %", it, error.message);
        needs: [..] string;
        value := toml_get(doc.root, "needs");
        if value for value.items if it.text != lib.name array_add(*needs, copy_string(it.text));
        if !needs.count continue;
        relative := slice(it, lib.folder.count + 1, it.count - lib.folder.count - 1);
        print_to_builder(b, "The example % also needs, beside this folder: %.\n", path_strip_filename(relative), join(..needs, ", "));
    }
}

// A short note beside the library's own README, saying what this file is.
write_note :: (dest: string, lib: *Library, platform: string) {
    b: String_Builder;
    print_to_builder(*b, "% %, from https://github.com/PowerUser64/jai-libs\nLicense: %\n\n", lib.name, lib.version, lib.license);
    if platform == "any" append(*b, "Written in Jai or types only, so this works on every platform jai-libs supports.\n\n");
    else print_to_builder(*b, "For %. Static archives are included, so a linker is all you need beside the compiler.\n\n", platform);
    print_to_builder(*b, "Copy this folder into your modules folder and `#import \"%\";`, or use `jaic main.jai -import_dir <the folder holding it>`.\njaic is Jacket's compiler. Whether this library works with the official Jai compiler: https://github.com/PowerUser64/jai-libs/blob/trunk/docs/OFFICIAL_STATUS.md\n", lib.name);
    needs := lib.needs;
    if needs.count print_to_builder(*b, "It imports these, which you need beside it: %.\n", join(..needs, ", "));
    write_what_examples_need(*b, lib);
    if platform == "windows-x64" && lib.windows_needs.count print_to_builder(*b, "On Windows it also needs: %.\n", join(..lib.windows_needs, ", "));
    if lib.gpl print_to_builder(*b, "\nTHIS LIBRARY IS UNDER THE GPL (GPL-2.0-or-later), unlike most of jai-libs. Section 2(b) of version 2 says: \"You must cause any work that you distribute or publish, that in whole or in part contains or is derived from the Program or any part thereof, to be licensed as a whole at no charge to all third parties under the terms of this License.\" What that means for your program is a legal question. The whole text is in LICENSE, and see NOTICE.\n");
    if lib.source.count print_to_builder(*b, "\nThis library, or a part of it, is under the LGPL, the MPL or the GPL. The License line above and the README's License section say which, and the texts are in this folder. Upstream's source and how this was built are on the same release, as %-%-source.tar.gz.\n", lib.name, lib.version);
    if !write_entire_file(tprint("%/PACKAGE.txt", dest), builder_to_string(*b)) die("cannot write PACKAGE.txt in %", dest);
}

stage_library :: (lib: *Library, platform: string, root: string, compiled: string) {
    dest := tprint("%/%", root, lib.name);
    for tracked_files(lib.folder) {
        relative := slice(it, lib.folder.count + 1, it.count - lib.folder.count - 1);
        refuse_sdk_paths(it);
        if left_out(relative) continue;
        copy_into(it, tprint("%/%", dest, relative));
    }
    if !file_exists(tprint("%/LICENSE", dest)) copy_into("LICENSE", tprint("%/LICENSE", dest));
    // The repository's NOTICE says what its MIT license doesn't cover. A library with its own NOTICE keeps that name.
    if file_exists("NOTICE") {
        copy_into("NOTICE", ifx file_exists(tprint("%/NOTICE", dest)) then tprint("%/NOTICE-jai-libs", dest) else tprint("%/NOTICE", dest));
    }
    check_license_files(lib);
    if compiled {
        // A library with an archive has it under lib/<platform>; audio-plugin's compiled files go under examples/.
        if lib.archive copy_tree(compiled, tprint("%/lib/%", dest, platform));
        else           copy_tree(compiled, tprint("%/examples", dest));
    }
    write_note(dest, lib, platform);
}

check_size :: (path: string) {
    file, ok := file_open(path);
    if !ok die("cannot open %", path);
    size := file_length(file);
    file_close(*file);
    print("%  % MiB\n", path, size / (1024 * 1024));
    if size >= ASSET_LIMIT die("% is %, over GitHub's limit of 2 GiB per release asset", path, size);
}

pack_tar :: (out: string, name: string, staged: string, top: string) {
    // Owner 0 and no names: without this, each file carries the name of whoever packed it. GNU tar spells this one way and bsdtar,
    // macOS's and Windows's, another. zip's -X leaves the owner out below.
    result, version, error := run_command("tar", "--version", capture_and_return_output = true);
    if contains(version, "GNU tar") run("tar", "--owner=0", "--group=0", "--numeric-owner", "-czf", tprint("%/%.tar.gz", out, name), "-C", staged, top);
    else run("tar", "--uid", "0", "--gid", "0", "--uname", "", "--gname", "", "-czf", tprint("%/%.tar.gz", out, name), "-C", staged, top);
    check_size(tprint("%/%.tar.gz", out, name));
}

pack_zip :: (out: string, name: string, staged: string, top: string) {
    run("zip", "-q", "-r", "-9", "-X", tprint("%/%.zip", out, name), top, cwd = staged);
    check_size(tprint("%/%.zip", out, name));
}

// Takes the files that aren't passed on out of upstream's archive, and returns the new one's path. Everything else in it stays as it
// is, byte for byte. GNU tar's --delete isn't used: on faust's archive it damaged other entries and said nothing.
take_out_of_source :: (path: string, without: [] string) -> string {
    if !ends_with(path, ".tar.gz") die("source_without is only for a .tar.gz, not %", path);
    run("gzip", "-d", path);
    tar := slice(path, 0, path.count - 3);
    bytes, ok := read_entire_file(tar);
    if !ok die("cannot read %", tar);
    file_delete(tar);

    BLOCK :: 512;
    field :: (header: string, at: s64, count: s64) -> string {
        s := slice(header, at, count);
        end := find_index_from_left(s, #char "\0");
        return ifx end < 0 then s else slice(s, 0, end);
    }
    changed := tprint("%-changed.tar", slice(tar, 0, tar.count - 4));
    out, opened := file_open(changed, for_writing = true);
    if !opened die("cannot write %", changed);
    taken := 0;
    start := 0;      // where this entry begins, with the extra headers that belong to it
    at := 0;
    while at + BLOCK <= bytes.count {
        header := slice(bytes, at, BLOCK);
        if header[0] == 0 break;      // the end: empty blocks
        size := 0;
        for trim(field(header, 124, 12)) {
            if it < #char "0" || it > #char "7" die("%: an entry's size isn't an octal number", tar);
            size = size * 8 + (it - #char "0");
        }
        at += BLOCK + (size + BLOCK - 1) / BLOCK * BLOCK;
        if at > bytes.count die("% ends inside an entry", tar);
        kind := header[156];
        if kind == #char "x" || kind == #char "L" || kind == #char "K" continue;      // about the next entry
        name := field(header, 0, 100);
        prefix := field(header, 345, 155);
        if prefix name = tprint("%/%", prefix, name);
        if array_find(without, name) taken += 1;
        else if !file_write(*out, slice(bytes, start, at - start)) die("cannot write %", changed);
        start = at;
    }
    if start != at die("% ends with a header and no entry", tar);
    if !file_write(*out, slice(bytes, at, bytes.count - at)) die("cannot write %", changed);
    file_close(*out);
    free(bytes);
    if taken != without.count die("% of the % files in source_without are in %", taken, without.count, tar);

    listed, names := run_command("tar", "-tf", changed, capture_and_return_output = true);
    if listed.type != .EXITED || listed.exit_code != 0 die("tar can't read %", changed);
    for split(names, "\n") if array_find(without, it) die("% still has %", changed, it);
    run("gzip", "-n", "-9", changed);
    return tprint("%.gz", changed);
}

// Upstream's archives, checked against the manifest, with how this was built and the license texts.
make_source :: (out: string, lib: *Library, work: string) {
    if !lib.source.count die("% lists no source", lib.name);
    top := tprint("%-%-source", lib.name, lib.version);
    root := tprint("%/%", work, top);
    make_directory_if_it_does_not_exist(tprint("%/upstream", root), recursive = true);
    b: String_Builder;
    if lib.source_without.count && lib.source.count != 1 die("%: source_without needs exactly one source", lib.name);
    as_it_is := ifx lib.source_without.count then "upstream's archive, changed as said below" else "upstream's archives, byte for byte";
    print_to_builder(*b, "The source of % % as jai-libs builds it.\n\nupstream/ holds %:\n", lib.name, lib.version, as_it_is);
    for entry: lib.source {
        found, url, sha := split_from_left(entry, #char "#");
        if !found die("% source should be <url>#<sha256>: %", lib.name, entry);
        file := path_filename(url);
        path := tprint("%/upstream/%", root, file);
        download(url, path);
        bytes, ok := read_entire_file(path);
        if !ok die("cannot read %", path);
        actual := sha256_hex(cast([] u8) bytes);
        if actual != sha die("sha256 mismatch for %: expected %, got %", url, sha, actual);
        if lib.source_without.count {
            changed := take_out_of_source(path, lib.source_without);
            print_to_builder(*b, "    %, made from % (sha256 %)\n\nThese files of upstream's are missing from it, and everything else is as upstream has it:\n", path_filename(changed), url, sha);
            for lib.source_without print_to_builder(*b, "    %\n", it);
            print_to_builder(*b, "We don't pass them on: https://github.com/PowerUser64/jai-libs/blob/trunk/%/README.md says why. Building doesn't need them: the build script downloads upstream's archive, and deletes them before it builds.\n", lib.folder);
        } else print_to_builder(*b, "    %  from %, sha256 %\n", file, url, sha);
    }
    print_to_builder(*b, "\nbuild/ holds this repository's build script, with any patches and shims, for that version. To rebuild, run it from % in a clone of jai-libs at this release:\n    jaic tools/build_libs.jai -interp -- force\n\nlicenses/ holds the license texts.\n", lib.folder);
    for tracked_files(tprint("%/tools", lib.folder)) {
        relative := slice(it, lib.folder.count + 7, it.count - lib.folder.count - 7);
        if relative == "prebuilts.sha256" || relative == "fetch.jai" continue;
        copy_into(it, tprint("%/build/%", root, relative));
    }
    copy_into("tools/build_common.jai", tprint("%/build/build_common.jai", root));
    for tracked_files(tprint("%/vendor", lib.folder)) {
        lower := to_lower_copy(path_filename(it));
        if contains(it, "/licenses/") || contains(lower, "licen") || begins_with(lower, "copying") copy_into(it, tprint("%/licenses/%", root, path_filename(it)));
    }
    copy_into("LICENSE", tprint("%/licenses/jai-libs-LICENSE", root));
    if file_exists("NOTICE") copy_into("NOTICE", tprint("%/licenses/jai-libs-NOTICE", root));
    if !write_entire_file(tprint("%/README.txt", root), builder_to_string(*b)) die("cannot write the README");
    pack_tar(out, top, work, top);
}

write_meta :: (out: string, lib: *Library) {
    list :: (items: [] string) -> string {
        b: String_Builder;
        append(*b, "[");
        for items { if it_index append(*b, ", "); print_to_builder(*b, "\"%\"", it); }
        append(*b, "]");
        return builder_to_string(*b);
    }
    text := tprint("{\n  \"name\": \"%\",\n  \"version\": \"%\",\n  \"license\": \"%\",\n  \"needs\": %,\n  \"windows_needs\": %,\n  \"compiled\": %,\n  \"kept_apart\": %\n}\n",
        lib.name, lib.version, lib.license, list(lib.needs), list(lib.windows_needs), ifx file_exists(tprint("%/tools/fetch.jai", lib.folder)) then "true" else "false", ifx lib.gpl then "true" else "false");
    if !write_entire_file(tprint("%/%-%.json", out, lib.name, lib.version), text) die("cannot write the metadata");
}

main :: () {
    args := get_command_line_arguments();
    if args.count < 4 die("usage: package <out folder> <library> <platform, any, source or meta> [compiled files]");
    out := args[1];
    make_directory_if_it_does_not_exist(out, recursive = true);
    out = get_absolute_path(out);
    lib := read_library(args[2]);
    what := args[3];
    compiled := "";
    if args.count > 4 compiled = get_absolute_path(args[4]);

    if what == "meta" { write_meta(out, *lib); return; }
    work := tprint("%/.package-work-%-%", out, lib.name, what);
    make_directory_if_it_does_not_exist(work, recursive = true);
    if what == "source" {
        make_source(out, *lib, work);
    } else if what == "any" {
        stage_library(*lib, what, work, compiled);
        name := tprint("%-any", ifx lib.gpl then tprint("%-GPL", lib.name) else lib.name);
        pack_tar(out, name, work, lib.name);
        pack_zip(out, name, work, lib.name);
    } else {
        if !array_find(PLATFORMS, what) die("unknown platform %", what);
        if !compiled die("% needs its compiled files for %", lib.name, what);
        stage_library(*lib, what, work, compiled);
        name := tprint("%-%", lib.name, what);
        if what == "windows-x64" pack_zip(out, name, work, lib.name);
        else pack_tar(out, name, work, lib.name);
    }
    delete_directory(work);
}
