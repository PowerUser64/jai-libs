// What is published for a library, and what's recorded about it once it's here. Archives are never in git: each is in a package on one of this
// repository's releases, named <library>-<platform>.tar.gz (.zip on Windows), and <library>/tools/prebuilts.sha256 has its checksum.
//
// A fetch leaves the file .prebuilt.sha256 (the "stamp") beside what it installed: the package's checksum on the first line, then one line
// for each file, with its own. An archive with no stamp was unpacked by hand, or built here. Nothing says which version it is, so it's compared with the published one. One that somebody
// keeps on purpose has the file .built-here instead, with a line of words and then the same lines for its files. It's another file than the stamp, as the old build would take it for that of an older
// release, and replace the archive.

Package :: struct {
    asset: string;       // the package's file name
    inside: string;      // only what's in this folder of the package is used; the rest is already in this repository
    only: string;        // and of that only what has this in its path, or everything for ""
    folder: string;      // where it goes, in the repository
    place: Place;        // the same, as the place that the build owns
    marker: string;      // the file there that says it's installed, put in last
}

STAMP :: ".prebuilt.sha256";
BUILT_RECORD :: ".built-here";
PREBUILT_BASE :: "https://github.com/PowerUser64/jai-libs/releases/download";

package_of :: (l: Library) -> Package, exists: bool {
    p: Package;
    #if OS == .WINDOWS p.asset = tprint("%-%.zip", l.name, HOST);
    else               p.asset = tprint("%-%.tar.gz", l.name, HOST);
    if l.archive.count {
        p.inside = tprint("%/lib/%/", l.name, HOST);
        p.folder = lib_folder(l);
        p.place  = .LIB;
        p.marker = archive_file(l);
        return p, true;
    }
    if l.folder == "libs/audio-plugin" {
        // Pure Jai, but an example links a compiled Faust program.
        #if OS == .WINDOWS file := "reverb_faust.lib";
        else               file := "libreverb_faust.a";
        p.inside = "audio-plugin/examples/";
        p.only   = "/faust/lib/";
        p.folder = "libs/audio-plugin/examples";
        p.place  = .EXAMPLE_FILES;
        p.marker = tprint("faust_reverb/faust/lib/%/%", HOST, file);
        return p, true;
    }
    return p, false;
}

// The checksum that tools/prebuilts.sha256 has for a package, or "" when it isn't listed. `has_list` is false without that file.
published_checksum :: (l: Library, p: Package) -> checksum: string, has_list: bool {
    path := from_anywhere(tprint("%/tools/prebuilts.sha256", l.folder));
    if !file_exists(path) return "", false;
    text, ok := read_entire_file(path);
    if !ok return "", false;
    for lines_of(text) {
        checksum, name, two := checksum_and_name(it);
        if two && name == p.asset return checksum, true;
    }
    return "", true;
}

// The version of the release that a library's packages are in, going by the text of its tools/prebuilts.sha256: the one that its checksums belong to, which lists <library>-<version>.json. The manifest
// names the next release as soon as somebody starts on it, so its `version` is only for a list without such a line. With two of them there's no telling.
version_of_release :: (l: Library, checksums: string) -> version: string, problem: string {
    found := "";
    start, end := tprint("%-", l.name), ".json";
    for lines_of(checksums) {
        _, name, two := checksum_and_name(it);
        if !two || !begins(name, start) || !ends(name, end) continue;
        version := cut(name, start.count, name.count - start.count - end.count);
        if !is_plain_path(version) || find_byte(version, #char "/") >= 0 continue;
        if found == version return "", tprint("it lists % twice", name);
        if found.count      return "", tprint("it has checksums of two releases, % and %", found, version);
        found = version;
    }
    return ifx found.count then found else l.version, "";
}

version_of_release :: (l: Library) -> version: string, problem: string {
    path := from_anywhere(tprint("%/tools/prebuilts.sha256", l.folder));
    if !file_exists(path) return l.version, "";
    text, ok := read_entire_file(path);
    if !ok return "", tprint("% can't be read", path);
    version, problem := version_of_release(l, text);
    return version, ifx problem.count then tprint("%: %", path, problem) else "";
}

// What's said about an archive that nothing is known of, `marker` being the path of that one file. It names no folder: what audio-plugin fetches is among its examples, which are somebody's source files.
unknown_archive :: (l: Library, marker: string, why: string) -> string {
    return tprint("%1 has no record of where it's from, and %2. It stays as it is. To have the published one, delete that one file and run this again. If it's yours on purpose, as one that you built, say so once: libs %3 keep", marker, why, l.name);
}

// One that is the user's own, where only a published one will do.
not_fetched :: (marker: string) -> string {
    return tprint("% was built here and is kept on purpose, so it isn't a published one. To have that, delete that one file", marker);
}

has_built_record :: (folder: string) -> bool { return file_exists(tprint("%/%", folder, BUILT_RECORD)); }

// The first words of the record of an archive that `libs <library> force` built, where one that its user keeps says "Kept on purpose".
BUILT_FROM_SOURCE :: "Built from source here";

is_built_from_source :: (folder: string) -> bool {
    text, ok := read_entire_file(tprint("%/%", folder, BUILT_RECORD), log_errors = false);
    return ok && begins(text, BUILT_FROM_SOURCE);
}

// Whether an archive with no record is the published one, when its files are compared with the package's: `same` says for each of those whether the one here is the same, `there` whether there is one.
// What's missing can be added, but nothing that's somebody's may be replaced. The archive itself has to be there.
is_the_published_one :: (names: [] string, there: [] bool, same: [] bool, marker: string) -> bool {
    found := false;
    for names {
        if there[it_index] && !same[it_index] return false;
        if it == marker found = there[it_index];
    }
    return found;
}

is_checksum :: (s: string) -> bool {
    if s.count != 64 return false;
    for i: 0..s.count-1 if !((s[i] >= #char "0" && s[i] <= #char "9") || (s[i] >= #char "a" && s[i] <= #char "f")) return false;
    return true;
}

// "<64 hex digits>  <name>".
checksum_and_name :: (line: string) -> checksum: string, name: string, ok: bool {
    gap := find(line, "  ");
    if gap < 0 || !is_checksum(cut(line, 0, gap)) return "", "", false;
    name := trimmed(from(line, gap + 2));
    return copy_string(cut(line, 0, gap)), copy_string(name), name.count > 0;
}

// The first line of a stamp: which package the files came from. `there` is false when there's no stamp, or one that doesn't begin with a checksum: then nothing says that the
// files were fetched.
stamped_package :: (folder: string) -> checksum: string, there: bool {
    text, ok := stamp_text(folder);
    if !ok return "", false;
    lines := lines_of(text);
    if !lines.count || !is_checksum(trimmed(lines[0])) return "", false;
    return copy_string(trimmed(lines[0])), true;
}

stamp_text :: (folder: string, record := STAMP) -> string, ok: bool {
    path := tprint("%/%", folder, record);
    if !file_exists(path) return "", false;
    text, ok := read_entire_file(path);
    return text, ok;
}
