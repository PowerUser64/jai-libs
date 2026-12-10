// The built-ins, inside a fresh temporary folder, against known values and, where installed, the real tools.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "shell";

make_tree :: (root: string) {
    mkdir(tprint("%/src/lib/deep", root), parents = true);
    mkdir(tprint("%/docs", root));
    write_file(tprint("%/src/main.jai", root), "main\n");
    write_file(tprint("%/src/lib/a.jai", root), "a\n");
    write_file(tprint("%/src/lib/b.txt", root), "b\n");
    write_file(tprint("%/src/lib/deep/c1.jai", root), "c\n");
    write_file(tprint("%/src/lib/deep/c2.jai", root), "c\n");
    write_file(tprint("%/src/.hidden.jai", root), "h\n");
    write_file(tprint("%/docs/big.log", root), talloc_string(5000));
    write_file(tprint("%/with space é.txt", root), "unicode\n");
}

relative :: (paths: [] string, root: string) -> [..] string {
    result: [..] string;
    result.allocator = temp;
    for paths array_add(*result, slice(it, root.count + 1, it.count - root.count - 1));
    return result;
}

globbing :: (t: *Test) {
    root := copy_string(temp_dir(t),, temp);
    make_tree(root);
    check :: (pattern: string, want: [] string, root: string, loc := #caller_location) {
        got := glob(tprint("%/%", root, pattern));
        defer free_lines(*got);
        expect_equal(relative(got, root), want, loc = loc);
    }
    check("src/*.jai", .["src/main.jai"], root);                        // * skips the hidden file
    check("src/.*.jai", .["src/.hidden.jai"], root);
    check("src/**/*.jai", .["src/lib/a.jai", "src/lib/deep/c1.jai", "src/lib/deep/c2.jai", "src/main.jai"], root);
    check("src/lib/deep/c?.jai", .["src/lib/deep/c1.jai", "src/lib/deep/c2.jai"], root);
    check("src/lib/deep/c[!1].jai", .["src/lib/deep/c2.jai"], root);
    check("src/lib/[ab].*", .["src/lib/a.jai", "src/lib/b.txt"], root);
    check("*/lib", .["src/lib"], root);
    check("nothing*", .[], root);
    check("with space*", .["with space é.txt"], root);
    words := brace_expand("{src,docs}/*.{jai,log}");
    defer free_lines(*words);
    expect_equal(words.count, 4);
    expect_equal(words[3], "docs/*.log");
} @test

finding :: (t: *Test) {
    root := copy_string(temp_dir(t),, temp);
    make_tree(root);
    found := find(root, .{name = "*.jai", kind = .FILE});
    defer free_lines(*found);
    expect_equal(relative(found, root), string.["src/lib/a.jai", "src/lib/deep/c1.jai", "src/lib/deep/c2.jai", "src/main.jai"]);
    dirs := find(tprint("%/src", root), .{kind = .DIR});
    defer free_lines(*dirs);
    expect_equal(relative(dirs, root), string.["src", "src/lib", "src/lib/deep"]);
    big := find(root, .{kind = .FILE, min_size = 1000});
    defer free_lines(*big);
    expect_equal(relative(big, root), string.["docs/big.log"]);
    shallow := find(root, .{kind = .FILE, max_depth = 1});
    defer free_lines(*shallow);
    expect_equal(relative(shallow, root), string.["with space é.txt"]);
    recent := find(root, .{kind = .FILE, name = "big.log", modified_within_seconds = 3600});
    defer free_lines(*recent);
    expect_equal(recent.count, 1);
    matches, error := grep_files("c", .[tprint("%/src", root)], recursive = true);
    defer free_matches(*matches);
    expect_equal(matches.count, 2);
    if matches.count == 2 expect_equal(matches[0].line_number, 1);
} @test

files_and_folders :: (t: *Test) {
    root := copy_string(temp_dir(t),, temp);
    a := tprint("%/a.txt", root);
    expect_equal(write_file(a, "one\n"), "");
    expect_equal(append_file(a, "two\n"), "");
    text, error := cat(a, a);
    expect_equal(text, "one\ntwo\none\ntwo\n");
    free(text);
    expect(is_file(a) && !is_dir(a) && exists(a));
    expect_equal(touch(tprint("%/empty", root)), "");
    expect_equal(file_info(tprint("%/empty", root)).size, 0);

    expect_equal(mkdir(tprint("%/x/y/z", root), parents = true), "");
    expect(mkdir(tprint("%/x", root)) != "");                   // exists, without -p
    expect_equal(mkdir(tprint("%/x", root), parents = true), "");
    expect_equal(cp(a, tprint("%/x", root)), "");                // into a folder
    expect(is_file(tprint("%/x/a.txt", root)));
    expect(cp(tprint("%/x", root), tprint("%/x2", root)) != ""); // a folder needs recursive
    expect_equal(cp(tprint("%/x", root), tprint("%/x2", root), recursive = true), "");
    expect(is_file(tprint("%/x2/a.txt", root)) && is_dir(tprint("%/x2/y/z", root)));
    expect_equal(mv(tprint("%/x2", root), tprint("%/x3", root)), "");
    expect(!exists(tprint("%/x2", root)) && is_dir(tprint("%/x3/y", root)));
    names, ls_error := ls(root);
    defer free_lines(*names);
    expect_equal(names, string.["a.txt", "empty", "x", "x3"]);

    expect(rm(tprint("%/x3", root)) != "");                      // a folder needs recursive
    expect_equal(rm(tprint("%/x3", root), recursive = true), "");
    expect(!exists(tprint("%/x3", root)));
    expect(rm(tprint("%/x3", root)) != "");                      // gone
    expect_equal(rm(tprint("%/x3", root), force = true), "");
    expect_equal(rm(a), "");
    expect(!exists(a));

    expect_equal(shell_basename("/a/b.txt"), "b.txt");
    expect_equal(shell_dirname("/a/b.txt"), "/a");
    expect_equal(shell_dirname("b"), ".");
    expect_equal(expand_tilde("~/x"), tprint("%/x", shell_home()));
} @test

links :: (t: *Test) {
    root := copy_string(temp_dir(t),, temp);
    mkdir(tprint("%/target", root));
    write_file(tprint("%/target/f", root), "f");
    error := ln_s("target", tprint("%/link", root));
    // Only Windows may refuse, and only for want of the privilege (Developer Mode or an administrator).
    #if OS == .WINDOWS { if contains(error, "needs a privilege") { skip(t, error); return; } }
    expect_equal(error, "");
    expect(is_link(tprint("%/link", root)));
    expect(is_file(tprint("%/link/f", root)));
    // rm of a link removes the link, never what it points to, even recursively.
    expect_equal(rm(tprint("%/link", root), recursive = true), "");
    expect(!is_link(tprint("%/link", root)));
    expect(is_file(tprint("%/target/f", root)));
} @test

rm_guards :: (t: *Test) {
    root := copy_string(temp_dir(t),, temp);
    mkdir(tprint("%/work/inner", root), parents = true);
    write_file(tprint("%/work/keep", root), "keep");
    refused :: (path: string, recursive := true, loc := #caller_location) {
        error := rm(path, recursive = recursive, force = true);
        expect(contains(error, "refusing"), tprint("rm % gave: %", path, error), loc = loc);
    }
    refused("");
    refused(".");
    refused("..");
    refused("./..");
    refused("/");
    #if OS == .WINDOWS refused("C:/");
    refused(shell_home());
    {
        error := push_dir(tprint("%/work/inner", root));
        expect_equal(error, "");
        refused(".");
        refused(shell_cwd());                       // the current folder
        refused(tprint("%/work", root));            // its parent
        refused(root);                              // and further up
        refused("../../work");
        refused("../inner");
        // A link pointing at the current folder's parent is removed as a link, not followed.
        if !ln_s(tprint("%/work", root), tprint("%/up", root)) {
            expect_equal(rm(tprint("%/up", root), recursive = true), "");
            expect(is_file(tprint("%/work/keep", root)));
        }
    }
    expect(is_file(tprint("%/work/keep", root)));
    // Outside the guarded set, removal works.
    expect_equal(rm(tprint("%/work", root), recursive = true), "");
    expect(!exists(tprint("%/work", root)));
} @test

rm_of_read_only_files :: (t: *Test) {
    // Being read-only protects a file's contents, not its name: on Unix that's the folder's business, and Windows has
    // to be told. Git makes its objects read-only, so this is what `rm -r .git` meets.
    root := copy_string(temp_dir(t),, temp);
    read_only, ok := parse_mode("444");
    expect(ok);
    one := tprint("%/one", root);
    expect_equal(write_file(one, "x"), "");
    expect_equal(chmod(one, read_only), "");
    expect_equal(rm(one), "");
    expect(!exists(one));
    tree := tprint("%/.git/objects/ab", root);
    expect_equal(mkdir(tree, parents = true), "");
    object := tprint("%/cdef", tree);
    expect_equal(write_file(object, "blob"), "");
    expect_equal(chmod(object, read_only), "");
    expect_equal(rm(tprint("%/.git", root), recursive = true), "");
    expect(!exists(tprint("%/.git", root)));
} @test

rm_guard_case_insensitive :: (t: *Test) {
    // Where a file system ignores case, the current folder spelled in other capitals is still the current folder.
    root := copy_string(temp_dir(t),, temp);
    work := tprint("%/Work", root);
    other := tprint("%/WORK", root);
    expect_equal(mkdir(work), "");
    if !exists(other) { skip(t, "this file system tells capitals apart"); return; }
    push_dir(work);
    error := rm(other, recursive = true);
    expect(contains(error, "refusing"), error);
    expect(is_dir(work));
} @test @only(.WINDOWS,.MACOS)

rm_guard_home_alias :: (t: *Test) {
    // The home folder named another way is still the home folder.
    home := copy_string(shell_home(),, temp);
    error := rm(tprint("%/.", home), recursive = true, force = true);
    expect(contains(error, "refusing"), error);
    error = rm(tprint("%/../%", home, shell_basename(home)), recursive = true, force = true);
    expect(contains(error, "refusing"), error);
} @test

KNOWN :: "pear 3\napple 10\nfig 2\napple 10\nbanana -1\nApple 7\n";

text_built_ins :: (t: *Test) {
    l := split_lines(KNOWN);
    defer free_lines(*l);
    s := sort(l);
    expect_equal(s, string.["Apple 7", "apple 10", "apple 10", "banana -1", "fig 2", "pear 3"]);
    free_lines(*s);
    s = sort(l, unique = true, reverse = true);
    expect_equal(s, string.["pear 3", "fig 2", "banana -1", "apple 10", "Apple 7"]);
    free_lines(*s);
    k := cut(l, .[2], " ");
    expect_equal(k, string.["3", "10", "2", "10", "-1", "7"]);
    n := sort(k, numeric = true);
    expect_equal(n, string.["-1", "2", "3", "7", "10", "10"]);
    free_lines(*n);
    free_lines(*k);
    g, error := grep(l, "^a", regex = true, ignore_case = true);
    expect_equal(g, string.["apple 10", "apple 10", "Apple 7"]);
    free_lines(*g);
    g, error = grep(l, "apple", invert = true, line_numbers = true);
    expect_equal(g, string.["1:pear 3", "3:fig 2", "5:banana -1", "6:Apple 7"]);
    free_lines(*g);
    h := head(l, 2);
    expect_equal(h, string.["pear 3", "apple 10"]);
    free_lines(*h);
    h = tail(l, 10);
    expect_equal(h.count, 6);
    free_lines(*h);
    sorted := sort(l);
    counts := uniq_counts(sorted);
    expect_equal(counts.count, 5);
    expect_equal(counts[1].count, 2);
    expect_equal(counts[1].line, "apple 10");
    array_free(counts);
    u := uniq(sorted);
    expect_equal(u.count, 5);
    free_lines(*u);
    free_lines(*sorted);
    c := wc(KNOWN);
    expect_equal(c.lines, 6);
    expect_equal(c.words, 12);
    expect_equal(c.bytes, KNOWN.count);
    up, tr_error := tr("hello", "a-y", "b-z");
    expect_equal(up, "ifmmp");
    free(up);
    gone, _ := tr_delete("a-b-c", "-");
    expect_equal(gone, "abc");
    free(gone);
    edited, sed_error := sed(.["a.b.c"], ".", "/", all = false);
    expect_equal(edited, string.["a/b.c"]);
    free_lines(*edited);
    expect_equal(field("  x   y  z", 3), "z");
    expect_equal(format_date("%Y-%m-%d", 86400 * 365).count, 10);
} @test

text_stages_match_values :: (t: *Test) {
    path := copy_string(tprint("%/tee.txt", temp_dir(t)),, temp);
    // The same commands as pipeline stages, fed by a Jai stage.
    feed :: (input: *Shell_Reader, output: *Shell_Writer, data: *void) -> string {
        write(output, KNOWN);
        return "";
    }
    nothing: int;
    text, error := output(stage(feed, *nothing) | grep("apple", ignore_case = true) | sort() | uniq(count = true));
    expect_equal(error, "");
    expect_equal(text, "1 Apple 7\n2 apple 10");
    free(text);
    text, error = output(stage(feed, *nothing) | cut(.[2], " ") | sort(numeric = true, reverse = true) | head(2));
    expect_equal(text, "10\n10");
    free(text);
    text, error = output(stage(feed, *nothing) | tr("a-z", "A-Z") | tail(1) | sed("APPLE", "Pomme"));
    expect_equal(text, "Pomme 7");
    free(text);
    text, error = output(stage(feed, *nothing) | wc());
    expect_equal(text, tprint("6 12 %", KNOWN.count));
    free(text);
    text, error = output(stage(feed, *nothing) | tee(path) | head(1));
    expect_equal(error, "");
    expect_equal(text, "pear 3");
    free(text);
    copy, cat_error := cat(path);
    expect_equal(cat_error, "");
    expect_equal(copy, KNOWN);
    free(copy);
} @test

against_coreutils :: (t: *Test) {
    // Our results against the system's own tools on generated data, in the C locale. Skipped when a tool is missing.
    // On Windows those are the ones that come with Git, since the system's own `sort` is a different program.
    #if OS == .WINDOWS tool :: (name: string) -> string { return tprint("C:/Program Files/Git/usr/bin/%.exe", name); }
    else tool :: (name: string) -> string { return name; }
    for string.["sort", "uniq", "wc", "tr", "cut"] {
        #if OS == .WINDOWS { if !exists(tool(it)) skip(t, "Git's Unix tools aren't installed"); }
        else { if !which(it) skip(t, tprint("% isn't installed", it)); }
    }
    builder: String_Builder;
    x: u32 = 12345;
    for 1..3000 {
        x = x * 1103515245 + 12345;
        print_to_builder(*builder, "w%\t%\t%\n", (x >> 16) % 50, cast(int) ((x >> 8) % 1000) - 500, ifx x % 7 == 0 then "Zeta" else "alpha beta");
    }
    data := builder_to_string(*builder,, temp);
    l := split_lines(data);
    defer free_lines(*l);
    compare :: (ours: [] string, c: Shell_Command, data: string, loc := #caller_location) {
        c2 := c;
        c2.stdin = from_text(data);
        set_env(*c2, "LC_ALL", "C");
        theirs, error := lines(c2);
        defer free_lines(*theirs);
        expect_equal(error, "", loc = loc);
        expect_equal(ours, theirs, loc = loc);
    }
    s := sort(l);                                compare(s, cmd(tool("sort")), data); free_lines(*s);
    s = sort(l, reverse = true);                 compare(s, cmd(tool("sort"), "-r"), data); free_lines(*s);
    s = sort(l, unique = true);                  compare(s, cmd(tool("sort"), "-u"), data); free_lines(*s);
    k := cut(l, .[2]);
    s = sort(k, numeric = true);                 compare(s, cmd(tool("sort"), "-n"), join_lines(k,, temp)); free_lines(*s);
    s = sort(k, numeric = true, unique = true);  compare(s, cmd(tool("sort"), "-nu"), join_lines(k,, temp)); free_lines(*s);
    free_lines(*k);
    k = cut(l, .[1, 3]);                         compare(k, cmd(tool("cut"), "-f", "1,3"), data); free_lines(*k);
    sorted := sort(l);
    u := uniq(sorted);                           compare(u, cmd(tool("uniq")), join_lines(sorted,, temp)); free_lines(*u);
    free_lines(*sorted);
    up, _ := tr(data, "a-z", "A-Z");
    theirs_c := cmd(tool("tr"), "a-z", "A-Z");
    theirs_c.stdin = from_text(data);
    theirs_up, _ := output(theirs_c);
    expect_equal(trim_right(up, "\n"), theirs_up);
    free(up);
    free(theirs_up);
    counts := wc(data);
    wc_c := cmd(tool("wc"));
    wc_c.stdin = from_text(data);
    wc_text, _ := output(wc_c);
    f := fields(wc_text);
    expect_equal(tprint("% % %", counts.lines, counts.words, counts.bytes), tprint("% % %", f[0], f[1], f[2]));
    free(wc_text);
} @test
