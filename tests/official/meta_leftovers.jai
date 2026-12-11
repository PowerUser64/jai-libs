// Question: which files does a run of the build prototype's "all" leave behind, and where? Runs it in a copy of meta/ under
// .out/meta_leftovers/, then lists every file that wasn't copied. Files in a folder named .build (the compiler's own) are
// only counted. Anything outside "meta/.out/" is a file the build would have to ignore or clean up.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "System";

ID :: "meta_leftovers";

#load "helpers/meta_copy.jai";

Found :: struct {
    in_out: [..] string;     // in meta/.out, not in a .build folder
    elsewhere: [..] string;
    build_in_out: int;       // files in .build folders
    build_elsewhere: int;
}

#run {
    copy, ok := copy_meta(here());
    if !ok { print("FAIL %: couldn't copy meta/ into .out/\n", ID); return; }
    output, code := run_meta(copy, "all");
    found: Found;
    look_in(copy, "", false, *found);
    print("INFO %: exit %; in meta/.out: % files [%] and % in .build folders; elsewhere: % files [%] and % in .build folders\n",
          ID, code, found.in_out.count, listed(found.in_out), found.build_in_out,
          found.elsewhere.count, listed(found.elsewhere), found.build_elsewhere);
}

look_in :: (copy: Meta_Copy, relative: string, in_build: bool, found: *Found) {
    entries: Entries;
    list_folder(ifx relative.count then tprint("%/%", copy.root, relative) else copy.root, *entries);
    for entries.files {
        path := copy_string(ifx relative.count then tprint("%/%", relative, it) else it);
        if has_line(copy.copied, path) continue;
        in_out := starts(path, "meta/.out/");
        if in_build { if in_out found.build_in_out += 1; else found.build_elsewhere += 1; }
        else if in_out array_add(*found.in_out, path);
        else array_add(*found.elsewhere, path);
    }
    for entries.folders {
        path := copy_string(ifx relative.count then tprint("%/%", relative, it) else it);
        look_in(copy, path, in_build || it == ".build", found);
    }
}

// In name order, at most 20.
listed :: (names: [..] string) -> string {
    for i: 0..names.count-1 for j: i+1..names.count-1 if before(names[j], names[i]) {
        t := names[i];
        names[i] = names[j];
        names[j] = t;
    }
    b: String_Builder;
    for names {
        if it_index == 20 { append(*b, " ..."); break; }
        if it_index append(*b, " ");
        append(*b, it);
    }
    return builder_to_string(*b);
}

before :: (a: string, b: string) -> bool {
    n := ifx a.count < b.count then a.count else b.count;
    for i: 0..n-1 if a[i] != b[i] return a[i] < b[i];
    return a.count < b.count;
}

here :: () -> string {
    dir := #filepath;
    if dir.count && dir[dir.count-1] != #char "/" && dir[dir.count-1] != #char "\\" return tprint("%/", dir);
    return dir;
}

main :: () {}
