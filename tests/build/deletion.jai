// Tests the decisions in build_new/deleting.jai against a made-up disk, and the deletion itself only in a folder it makes:
//
//     jaic tests/build/deletion.jai                    the decisions: deletes nothing, asks the real disk nothing
//     jaic tests/build/deletion.jai - real <folder>    also deletes, inside a new folder it makes in <folder>, which must be a
//                                                      temporary one
//
// It works at compile time, as the build does, and the compile fails if a check does.
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#load "../../build_new/text.jai";
#load "../../build_new/disk.jai";
#load "../../build_new/libraries.jai";
#load "../../build_new/deleting.jai";

#run {
    set_build_options_dc(.{do_output = false});
    decisions();
    words := get_build_options().compile_time_command_line;
    if words.count == 2 && words[0] == "real" real_deletion(words[1]);
    else if words.count check(false, "the words are: real <folder>");
    print("DONE deletion: % checks, % failed\n", checks, failures);
    if failures compiler_report("deletion checks failed");
}

checks, failures: int;

check :: (ok: bool, what: string, args: ..Any) {
    checks += 1;
    if ok return;
    failures += 1;
    print("FAIL ");
    print(what, ..args);
    print("\n");
}

// ---- A made-up disk ----

Node :: struct { path: string; kind: enum { FOLDER; FILE; LINK; UNTOLD; }; target: string; }
Model :: struct { nodes: [..] Node; unresolvable: string; odd_entry: string; resolve_elsewhere: string; }

node_at :: (m: *Model, path: string) -> *Node {
    for * m.nodes if it.path == path return it;
    return null;
}

// Follows links in every part of a path, as an operating system does.
model_resolve :: (m: *Model, path: string, depth := 0) -> string, bool {
    if depth > 20 || path == m.unresolvable return "", false;
    so_far := "";
    parts := parts_of(path, #char "/");
    for parts if it.count {
        so_far = tprint("%/%", so_far, it);
        n := node_at(m, so_far);
        if !n return "", false;
        if n.kind == .LINK {
            to, ok := model_resolve(m, n.target, depth + 1);
            if !ok return "", false;
            so_far = to;
        }
    }
    return copy_string(ifx so_far.count then so_far else "/"), true;
}

disk_of :: (m: *Model, never: [] string) -> Disk {
    d: Disk;
    d.data = m;
    d.never = never;
    d.link = (path: string, data: *void) -> Link_Answer {
        m := cast(*Model) data;
        // The folder it's in may be reached through a link; the last part is what's asked about.
        parent, ok := model_resolve(m, folder_of(path));
        if !ok return .NOTHING_THERE;
        n := node_at(m, tprint("%/%", parent, file_name_of(path)));
        if !n return .NOTHING_THERE;
        if n.kind == .LINK return .LINK;
        if n.kind == .UNTOLD return .UNKNOWN;
        return .NOT_A_LINK;
    };
    d.resolve = (path: string, data: *void) -> real_path: string, ok: bool {
        m := cast(*Model) data;
        p, ok := model_resolve(m, path);
        if ok && m.resolve_elsewhere.count && ends(path, "unpacking") return m.resolve_elsewhere, true;
        return p, ok;
    };
    d.is_file = (path: string, data: *void) -> bool {
        m := cast(*Model) data;
        p, ok := model_resolve(m, path);
        if !ok return false;
        n := node_at(m, p);
        return n != null && n.kind == .FILE;
    };
    d.entries = (folder: string, data: *void) -> [] Entry {
        m := cast(*Model) data;
        found: [..] Entry;
        p, ok := model_resolve(m, folder);
        if !ok return found;
        for m.nodes if folder_of(it.path) == p array_add(*found, .{file_name_of(it.path), it.kind != .FILE});
        if m.odd_entry.count array_add(*found, .{m.odd_entry, true});
        return found;
    };
    return d;
}

add :: (m: *Model, path: string, kind: type_of(Node.kind) = .FOLDER, target := "") {
    n: Node;
    n.path = copy_string(path); n.kind = kind; n.target = target;
    for * m.nodes if it.path == path { it.* = n; return; }
    array_add(*m.nodes, n);
}

ROOT :: "/work/repo";
PRECIOUS :: "/people/someone";

// A repository with one library and every one of the build's folders, and someone's files beside it.
usual_disk :: () -> Model {
    m: Model;
    for string.["/work", ROOT, "/people", PRECIOUS, "/work/repo/bindings", "/work/repo/libs", "/work/repo/bindings/a", "/work/repo/bindings/a/lib", "/work/repo/bindings/a/.build", "/work/repo/bindings/bare", "/work/repo/bindings/bare/lib"] add(*m, it);
    add(*m, "/work/repo/build_new.jai", .FILE);
    add(*m, "/work/repo/bindings/a/jai-libs.toml", .FILE);
    add(*m, "/people/someone/letter.txt", .FILE);
    for type_info(Folder_Kind).names {
        kind := cast(Folder_Kind) type_info(Folder_Kind).values[it_index];
        folder := tprint("/work/repo/bindings/a/%", place_in_library(kind, ifx kind == .STALE_LOCK then 7 else 0));
        add(*m, folder);
        add(*m, tprint("%/inside", folder));
        add(*m, tprint("%/inside/deep.txt", folder), .FILE);
        add(*m, tprint("%/top.txt", folder), .FILE);
    }
    add(*m, tprint("/work/repo/bindings/bare/%", place_in_library(.UNPACKING)));
    return m;
}

decide :: (m: *Model, library := "bindings/a", kind := Folder_Kind.UNPACKING, number := 0, root := ROOT, never: [] string = .[]) -> Deletion {
    d := disk_of(m, never);
    return plan_deletion(root, library, kind, number, *d);
}

refused :: (what: string, plan: Deletion, says: string) {
    check(plan.refusal.count > 0, "%: should be refused", what);
    check(!plan.files.count && !plan.folders.count, "%: a refusal comes with nothing to delete", what);
    check(holds(plan.refusal, says), "%: should say \"%\", says \"%\"", what, says, plan.refusal);
}

decisions :: () {
    unpacking := tprint("/work/repo/bindings/a/%", place_in_library(.UNPACKING));
    home := string.[PRECIOUS];

    // Each kind is allowed, and only what's in it goes.
    for type_info(Folder_Kind).names {
        kind := cast(Folder_Kind) type_info(Folder_Kind).values[it_index];
        number := ifx kind == .STALE_LOCK then 7 else 0;
        m := usual_disk();
        folder := tprint("/work/repo/bindings/a/%", place_in_library(kind, number));
        plan := decide(*m, kind = kind, number = number, never = home);
        check(plan.refusal == "", "%: refused: %", it, plan.refusal);
        check(plan.files.count == 2 && has(plan.files, tprint("%/top.txt", folder)) && has(plan.files, tprint("%/inside/deep.txt", folder)), "%: its two files go: %", it, plan.files);
        check(plan.folders.count == 2 && plan.folders[0] == folder && plan.folders[1] == tprint("%/inside", folder), "%: its two folders go, the outer one last: %", it, plan.folders);
        // The exact folders, so that a new or changed kind has to be looked at here.
        expected := "";
        if kind == {
            case .LIB;              expected = tprint("lib/%", HOST);
            case .LIB_BEFORE_BUILD; expected = tprint("lib/%.before-build", HOST);
            case .LIB_AFTER_BUILD;  expected = tprint("lib/%.after-build", HOST);
            case .LOCK;             expected = tprint("lib/%.lock", HOST);
            case .STALE_LOCK;       expected = tprint("lib/%.lock.stale-7", HOST);
            case .UNPACKING;        expected = tprint("lib/%.unpacking", HOST);
            case .TEST_FILES;       expected = ".build/tests";
        }
        check(place_in_library(kind, number) == expected, "%: is in the wrong place: %", it, place_in_library(kind, number));
    }

    // A folder that isn't there is nothing to do, and no problem.
    {
        m := usual_disk();
        plan := decide(*m, kind = .STALE_LOCK, number = 8);
        check(plan.refusal == "" && !plan.files.count && !plan.folders.count, "a folder that isn't there: %", plan.refusal);
    }

    // Names that aren't one of the repository's libraries.
    for string.["", "/", ".", "..", "bindings", "bindings/", "bindings/..", "bindings/.", "bindings/a/", "bindings/a/..", "bindings/a/../..", "../repo/bindings/a",
                "bindings//a", "/work/repo/bindings/a", "people/someone", "tests/build", "bindings/a b", "bindings/a\\b", "bindings/C:", "bindings/~", "bindings/*", "Bindings/a", "bindings/a/examples/b"] {
        m := usual_disk();
        // There, whatever it is, so that only the name can refuse it.
        refused(tprint("the library \"%\"", it), refusal_only(*m, it), "isn't a library's folder");
    }
    { m := usual_disk(); refused("a library with no manifest", decide(*m, library = "bindings/bare"), "has no jai-libs.toml"); }

    // Numbers.
    { m := usual_disk(); refused("a stale lock numbered 0", refusal_only(*m, "bindings/a", .STALE_LOCK, 0), "has no number"); }
    { m := usual_disk(); refused("a stale lock numbered -1", refusal_only(*m, "bindings/a", .STALE_LOCK, -1), "has no number"); }
    { m := usual_disk(); refused("a number on another kind", refusal_only(*m, "bindings/a", .LOCK, 7), "only a stale lock"); }
    { m := usual_disk(); refused("no such kind", refusal_only(*m, "bindings/a", cast(Folder_Kind) 99, 0), "isn't one of the build's folders"); }

    // Roots.
    { m := usual_disk(); refused("no root", refusal_only(*m, "bindings/a", root = ""), "no repository"); }
    { m := usual_disk(); refused("a root that isn't this repository", refusal_only(*m, "bindings/a", root = "/people/someone"), "isn't this repository"); }
    {
        // A whole disk made to look like the repository.
        m: Model;
        for string.["/bindings", "/bindings/a", "/bindings/a/lib"] add(*m, it);
        add(*m, "/build_new.jai", .FILE);
        add(*m, "/bindings/a/jai-libs.toml", .FILE);
        add(*m, tprint("/bindings/a/%", place_in_library(.UNPACKING)));
        refused("a root that is the whole disk", refusal_only(*m, "bindings/a", root = "/"), "whole disk");
    }
    { m := usual_disk(); m.unresolvable = ROOT; refused("a root whose real path can't be found", decide(*m), "real path"); }
    {
        // The repository itself may be reached through a link.
        m := usual_disk();
        add(*m, "/people/someone/repo", .LINK, ROOT);
        plan := decide(*m, root = "/people/someone/repo", never = string.["/people/someone/letter.txt"]);
        check(plan.refusal == "", "a repository reached through a link: %", plan.refusal);
    }

    // A link anywhere on the way, whatever it leads to.
    for string.["/work/repo/bindings", "/work/repo/bindings/a", "/work/repo/bindings/a/lib", unpacking] {
        for target: string.[PRECIOUS, "/work/elsewhere"] {
            m := usual_disk();
            // Everything the link hides is at its target too, so that nothing but the link is wrong.
            add(*m, "/work/elsewhere");
            for n: array_copy(m.nodes) if begins(n.path, tprint("%/", it)) add(*m, tprint("%1%2", target, from(n.path, it.count)), n.kind, n.target);
            kept: [..] Node;
            for n: m.nodes if n.path != it && !begins(n.path, tprint("%/", it)) array_add(*kept, n);
            m.nodes = kept;
            add(*m, it, .LINK, target);
            plan := decide(*m);
            refused(tprint("% as a link to %", it, target), plan, "is a link");
            check(!plan.files.count && !plan.folders.count, "% as a link: nothing is planned", it);
        }
    }
    for string.["/work/repo/bindings", "/work/repo/bindings/a", "/work/repo/bindings/a/lib", unpacking] {
        m := usual_disk();
        node_at(*m, it).kind = .UNTOLD;
        refused(tprint("% when there's no telling what it is", it), decide(*m), "no telling");
    }

    // The real path.
    { m := usual_disk(); m.unresolvable = unpacking; refused("a folder whose real path can't be found", decide(*m), "real path can't be found"); }
    { m := usual_disk(); m.resolve_elsewhere = PRECIOUS; refused("a folder that is really somewhere else", decide(*m), "it's really /people/someone"); }

    // Folders that must survive.
    for string.[unpacking, tprint("%/inside", unpacking)] {
        m := usual_disk();
        refused(tprint("a folder to keep at %", it), decide(*m, never = string.[it]), "is in it");
    }
    {
        m := usual_disk();
        add(*m, "/people/link", .LINK, tprint("%/inside", unpacking));
        refused("a folder to keep, named through a link", decide(*m, never = string.["/people/link"]), "is in it");
        refused("a folder to keep that can't be found", decide(*m, never = string.["/people/nobody"]), "must stay");
        check(decide(*m, never = string.[""]).refusal == "", "a home that isn't set is nothing to keep");
        // Beside it, and above it, are other folders.
        check(decide(*m, never = string.[tprint("/work/repo/bindings/a/lib/%.unpacking", "other"), ROOT]).refusal.count > 0, "one that isn't there is refused");
        check(decide(*m, never = string.[ROOT, "/work"]).refusal == "", "a folder to keep that this is inside");
    }

    // What's inside: links go themselves, and what they lead to stays.
    {
        m := usual_disk();
        add(*m, tprint("%/way_out", unpacking), .LINK, PRECIOUS);
        add(*m, tprint("%/inside/up", unpacking), .LINK, ROOT);
        add(*m, tprint("%/broken", unpacking), .LINK, "/nowhere");
        plan := decide(*m, never = home);
        check(plan.refusal == "", "links inside: %", plan.refusal);
        for string.["way_out", "inside/up", "broken"] check(has(plan.files, tprint("%/%", unpacking, it)), "the link % goes as a link", it);
        check(plan.files.count == 5 && plan.folders.count == 2, "nothing behind a link goes: % %", plan.files, plan.folders);
        for plan.files   check(begins(it, tprint("%/", unpacking)), "% is outside", it);
        for plan.folders check(it == unpacking || begins(it, tprint("%/", unpacking)), "% is outside", it);
    }
    {
        m := usual_disk();
        add(*m, tprint("%/inside/strange", unpacking), .UNTOLD);
        refused("something inside that there's no telling about", decide(*m), "no telling");
    }
    for string.["..", ".", "a/b", "../../../../people"] {
        m := usual_disk();
        m.odd_entry = it;
        refused(tprint("an entry called \"%\"", it), decide(*m), "lists something called");
    }

    // What a stopped build left beside a fetched archive: all but what's listed, and no folder that holds something listed.
    {
        m := usual_disk();
        lib := tprint("/work/repo/bindings/a/%", place_in_library(.LIB));
        for string.["include", "include/deeper", "empty"] add(*m, tprint("%/%", lib, it));
        add(*m, tprint("%/include/kept.h", lib), .FILE);
        add(*m, tprint("%/include/deeper/b.h", lib), .FILE);
        add(*m, tprint("%/way_out", lib), .LINK, PRECIOUS);
        going := without_listed(decide(*m, kind = .LIB, never = home), string.["top.txt", "include/kept.h"]);
        for string.["inside/deep.txt", "include/deeper/b.h", "way_out"] check(has(going.files, tprint("%/%", lib, it)), "% isn't listed, so it goes", it);
        check(going.files.count == 3, "nothing listed goes: %", going.files);
        for string.["inside", "include/deeper", "empty"] check(has(going.folders, tprint("%/%", lib, it)), "the folder % is left empty, so it goes", it);
        check(going.folders.count == 3, "the folder itself, and one with something listed, stay: %", going.folders);
    }
}

// The decision alone, for requests whose folder the model can't hold.
refusal_only :: (m: *Model, library: string, kind := Folder_Kind.UNPACKING, number := 0, root := ROOT) -> Deletion {
    d := disk_of(m, .[]);
    plan: Deletion;
    plan.refusal = refusal_to_delete(root, library, kind, number, *d);
    return plan;
}

// ---- Really deleting, in a folder of this test's own ----

#if OS == .WINDOWS {
    #import "Process";
} else {
    libc_for_links :: #system_library "libc";
    c_symlink :: (target: *u8, link: *u8) -> s32 #foreign libc_for_links "symlink";
}

real_deletion :: (temporary: string) {
    base := "";
    for 1..1000 {
        base = copy_string(tprint("%/deletion_test_%_%", temporary, this_process(), it));
        if make_new_folder(base) break;
        base = "";
    }
    if !base.count { check(false, "can't make a folder in %", temporary); return; }

    root := tprint("%/repo", base);
    library := tprint("%/bindings/a", root);
    outside := tprint("%/outside", base);
    make_folder(outside);
    write_entire_file(tprint("%/kept.txt", outside), "kept");
    make_folder(library);
    write_entire_file(tprint("%/build_new.jai", root), "");
    write_entire_file(tprint("%/jai-libs.toml", library), "");

    fill :: (folder: string) {
        make_folder(tprint("%/one/two", folder));
        make_folder(tprint("%/empty", folder));
        write_entire_file(tprint("%/one/two/deep.txt", folder), "x");
        write_entire_file(tprint("%/top.txt", folder), "x");
    }
    for type_info(Folder_Kind).names {
        kind := cast(Folder_Kind) type_info(Folder_Kind).values[it_index];
        number := ifx kind == .STALE_LOCK then 7 else 0;
        folder := tprint("%/%", library, place_in_library(kind, number));
        neighbour := tprint("%-neighbour", folder);
        fill(folder);
        fill(neighbour);
        problem := delete_build_folder_under(root, "bindings/a", kind, number);
        check(problem == "", "% is deleted: %", it, problem);
        check(!file_exists(folder), "% is gone", it);
        check(file_exists(tprint("%/one/two/deep.txt", neighbour)), "what's beside % stays", it);
        check(delete_build_folder_under(root, "bindings/a", kind, number) == "", "% deleted again is no problem", it);
    }
    unpacking := tprint("%/%", library, place_in_library(.UNPACKING));

    // All but what's listed.
    lib := tprint("%/%", library, place_in_library(.LIB));
    fill(lib);
    unlisted_problem := delete_unlisted_under(root, "bindings/a", string.["one/two/deep.txt"]);
    check(unlisted_problem == "" && file_exists(tprint("%/one/two/deep.txt", lib)), "what's listed stays: %", unlisted_problem);
    check(!file_exists(tprint("%/top.txt", lib)) && !file_exists(tprint("%/empty", lib)), "what isn't goes");

    // Only in a repository: without its marker, the same folder stays.
    fill(unpacking);
    file_delete(tprint("%/build_new.jai", root));
    problem := delete_build_folder_under(root, "bindings/a", .UNPACKING);
    check(holds(problem, "isn't this repository") && file_exists(tprint("%/top.txt", unpacking)), "no repository, no deletion: %", problem);
    write_entire_file(tprint("%/build_new.jai", root), "");

    #if OS != .WINDOWS {
        link :: (target: string, at: string) { check(c_symlink(temp_c_string(target), temp_c_string(at)) == 0, "making the link %", at); }
        // Links inside go, and what they lead to, in this test's own folder, stays.
        link(outside, tprint("%/way_out", unpacking));
        link(tprint("%/kept.txt", outside), tprint("%/one/file_link", unpacking));
        link("/nowhere/at/all", tprint("%/broken", unpacking));
        problem = delete_build_folder_under(root, "bindings/a", .UNPACKING);
        check(problem == "" && !file_exists(unpacking), "with links inside, it's deleted: %", problem);
        check(read_entire_file(tprint("%/kept.txt", outside)) == "kept", "what the links led to stays");

        // The folder itself as a link: refused, and nothing goes.
        link(outside, unpacking);
        problem = delete_build_folder_under(root, "bindings/a", .UNPACKING);
        check(holds(problem, "is a link"), "a link in its place is refused: %", problem);
        link(outside, tprint("%-aside", lib));
        check(file_move(lib, tprint("%-was", lib)) && file_move(tprint("%-aside", lib), lib), "a link in the place of lib/<platform>");
        problem = delete_unlisted_under(root, "bindings/a", string.["one"]);
        check(holds(problem, "is a link"), "it's refused for what isn't listed too: %", problem);
        check(link_at(unpacking) == .LINK && read_entire_file(tprint("%/kept.txt", outside)) == "kept", "and everything is as it was");
    } else {
        // A junction needs no rights, unlike a link. This one leads to this test's own folder.
        as_windows :: (path: string) -> string { r := copy_string(path); for i: 0..r.count-1 if r[i] == #char "/" r[i] = #char "\\"; return r; }
        junction :: (target: string, at: string) {
            result, out, err := run_command("cmd", "/c", "mklink", "/J", as_windows(at), as_windows(target), capture_and_return_output = true);
            check(result.exit_code == 0 && link_at(at) == .LINK, "making the junction %1: %2%3", at, out, err);
        }
        junction(outside, tprint("%/way_out", unpacking));
        run_command("cmd", "/c", "attrib", "+R", as_windows(tprint("%/top.txt", unpacking)));
        problem = delete_build_folder_under(root, "bindings/a", .UNPACKING);
        check(problem == "" && !file_exists(unpacking), "with a junction and a read-only file inside, it's deleted: %", problem);
        check(read_entire_file(tprint("%/kept.txt", outside)) == "kept", "what the junction led to stays");

        junction(outside, unpacking);
        problem = delete_build_folder_under(root, "bindings/a", .UNPACKING);
        check(holds(problem, "is a link"), "a junction in its place is refused: %", problem);
        check(link_at(unpacking) == .LINK && read_entire_file(tprint("%/kept.txt", outside)) == "kept", "and everything is as it was");
    }
}

main :: () {}
