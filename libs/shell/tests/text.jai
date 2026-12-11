// The text commands, on lines and as stages, against known values and, where installed, the real tools.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "shell";
#load "helper/scratch.jai";   // for every file here: they make one program

// A script helper that changes this program's folder, so it has its own import: shell/interp.
#assert !#exists(script_start);

the_check_on_paths :: (t: *Test) {
    // What keeps the tests below in their own folder. It's only asked here; nothing is removed.
    dir := scratch(t);
    for string.["", "/", "/x", "x", "..", "C:/", dir, tprint("%/", dir), tprint("%0%", dir, "2/x"), tprint("%/../x", dir), tprint("%/a/../../x", dir),
                tprint("%/./x", dir), tprint("%/a//b", dir), tprint("%/x/", dir), tprint("%/..\\x", dir), tprint("%/x\0", dir), get_working_directory(,, temp)]
        expect(why_not_inside(it) != "", tprint("\"%\" was let through", it));
    for string.["x", "a/b/c", ".git", "with space é"] expect_equal(why_not_inside(tprint("%/%", dir, it)), "");
    #if OS == .WINDOWS link := cmd("cmd", "/d", "/c", "mklink", "/J", replace(tprint("%/up", dir), "/", "\\",, temp), replace(dir, "/", "\\",, temp));
    else link := cmd("ln", "-s", dir, inside(tprint("%/up", dir)));
    link.stdout = NULL_DEVICE;
    _, error := run(link);
    expect_equal(error, "");
    expect_equal(why_not_inside(tprint("%/up", dir)), "");        // the link itself
    expect(why_not_inside(tprint("%/up/x", dir)) != "");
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
} @test

text_stages_match_values :: (t: *Test) {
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
} @test

against_coreutils :: (t: *Test) {
    // Our results against the system's own tools on generated data, in the C locale. Skipped when a tool is missing.
    // On Windows those are the ones that come with Git, since the system's own `sort` is a different program.
    #if OS == .WINDOWS tool :: (name: string) -> string { return tprint("C:/Program Files/Git/usr/bin/%.exe", name); }
    else tool :: (name: string) -> string { return name; }
    for string.["sort", "uniq", "wc", "tr", "cut"] {
        #if OS == .WINDOWS { if !file_exists(tool(it)) skip(t, "Git's Unix tools aren't installed"); }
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

details_of_stages_and_sorting :: (t: *Test) {
    // Windows line endings, also on a last line with no "\n", and an empty line.
    seen :: (line: string) -> string { return tprint("[%]", line); }
    p := to_pipeline(map_lines(seen));
    p.stdin = from_text("a\r\n\r\nb\nc\r");
    text, error := output(p);
    expect_equal(error, "");
    expect_equal(text, "[a]\n[]\n[b]\n[c]");
    free(text);
    p = to_pipeline(grep("a", line_numbers = true));
    p.stdin = from_text("a\nb\nca\n");
    text, error = output(p);
    expect_equal(error, "");
    expect_equal(text, "1:a\n3:ca");
    free(text);
    // Equal numbers go by bytes, as `LC_ALL=C sort -n` has it.
    s := sort(string.["2", "1.0", "1", "01"], numeric = true);
    expect_equal(s, string.["01", "1", "1.0", "2"]);
    free_lines(*s);
    expect_equal(command_text(cmd("a b", "it's", "", "$x")), "'a b' 'it'\\''s' '' '$x'");
} @test

patterns_and_paths :: (t: *Test) {
    Case :: struct { pattern, name: string; want: bool; }
    for Case.[.{"*.jai", "main.jai", true}, .{"*.jai", ".hidden.jai", false}, .{".*.jai", ".hidden.jai", true}, .{"c?.jai", "c1.jai", true},
              .{"c?.jai", "c.jai", false}, .{"c[!1].jai", "c2.jai", true}, .{"c[!1].jai", "c1.jai", false}, .{"[ab].*", "b.txt", true},
              .{"[a-c]x", "dx", false}, .{"*", "", true}, .{"", "", true}, .{"", "x", false}, .{"a*b*c", "a-b-b-c", true}, .{"a*b*c", "a-c", false},
              .{"[x", "[x", true}, .{"with space*", "with space é.txt", true}]
        expect_equal(glob_match(it.pattern, it.name), it.want, tprint("% on %", it.pattern, it.name));
    words := brace_expand("{src,docs}/*.{jai,log}");
    expect_equal(words, string.["src/*.jai", "src/*.log", "docs/*.jai", "docs/*.log"]);
    free_lines(*words);
    words = brace_expand("{3..1}{x,{y,z}}");
    expect_equal(words, string.["3x", "3y", "3z", "2x", "2y", "2z", "1x", "1y", "1z"]);
    free_lines(*words);
    words = brace_expand("{a}{}");
    expect_equal(words, string.["{a}{}"]);
    free_lines(*words);
    expect_equal(shell_basename("/a/b.txt"), "b.txt");
    expect_equal(shell_basename("/a/b//"), "b");
    expect_equal(shell_dirname("/a/b.txt"), "/a");
    expect_equal(shell_dirname("/a//b/"), "/a");
    expect_equal(shell_dirname("b"), ".");
} @test

regular_expressions :: (t: *Test) {
    l := string.["v1.2", "v10", "none", "V3"];
    g, error := grep(l, "^v[0-9]+$", regex = true, ignore_case = true);
    expect_equal(error, "");
    expect_equal(g, string.["v10", "V3"]);
    free_lines(*g);
    s: [..] string;
    s, error = sed(l, "([0-9])", "<$1>", regex = true, all = false);
    expect_equal(s, string.["v<1>.2", "v<1>0", "none", "V<3>"]);
    free_lines(*s);
    s, error = sed(l, "([0-9])", "<$1>", regex = true);
    expect_equal(s, string.["v<1>.<2>", "v<1><0>", "none", "V<3>"]);
    free_lines(*s);
    g, error = grep(l, "(", regex = true);
    expect(contains(error, "bad regular expression"), error);
    expect_equal(g.count, 0);
    s, error = sed(l, "(", "", regex = true);
    expect(contains(error, "bad regular expression"), error);
    // In a stage, that fails the pipeline.
    p := to_pipeline(grep("(", regex = true));
    p.stdin = from_text("x\n");
    text: string;
    text, error = output(p);
    free(text);
    expect(contains(error, "bad regular expression"), error);
} @test

// What the README shows: a procedure of the caller's own around cmd, with a check of its own, and one as a stage.
// `echo` stands in for the real rm, so there's nothing it could delete.
a_command_of_the_callers_own :: (t: *Test) {
    my_rm :: (program: string, path: string) -> error: string {
        if !begins_with(path, "build/") || contains(path, "..") return tprint("my_rm: % isn't in build/", path);
        _, error := run(cmd(program, "-r", "--", path) | each_line((line: string, seen: *int) { seen.* += 1; }, *ran));
        return error;
    }
    expect_equal(my_rm("echo", "build/old"), "");
    expect_equal(ran, 1);
    for string.["", "src", "build/../src"] expect(contains(my_rm("echo", it), "isn't in build/"), it);
    expect_equal(ran, 1);

    total_of :: (input: *Shell_Reader, output: *Shell_Writer, factor: *int) -> error: string {
        total := 0;
        while true {
            line, ok := read_line(input);
            if !ok break;
            n, is_number := string_to_int(line);
            if !is_number return tprint("% isn't a number", line);
            total += n * factor.*;
        }
        write_line(output, tprint("%", total));
        return "";
    }
    factor := 2;
    p := grep("7", invert = true) | stage(total_of, *factor, "total");
    p.stdin = from_text("1\n7\n20\n");
    text, error := output(p);
    expect_equal(error, "");
    expect_equal(text, "42");
    free(text);
    p.stdin = from_text("1\nx\n");
    text, error = output(p);
    free(text);
    expect(contains(error, "`total`") && contains(error, "x isn't a number"), error);
} @test @only(.LINUX,.MACOS)

ran: int;
