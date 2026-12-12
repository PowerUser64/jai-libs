// The text commands, on lines and as stages, against known values and, where installed, the real tools.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "shell";
#load "helper/scratch.jai";   // for every file here: they make one program
#load "helper/build_child.jai";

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

talloc_text :: (count: int) -> string { s := talloc_string(count); memset(s.data, #char "a", count); return s; }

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

sorting_numbers :: (t: *Test) {
    check :: (lines: [] string, want: [] string, reverse := false, unique := false, loc := #caller_location) {
        got := sort(lines, numeric = true, reverse = reverse, unique = unique);
        expect_equal(got, want, loc = loc);
        free_lines(*got);
    }
    // Further apart than a float64 can tell.
    ids := string.["1733900000000000002 b", "1733900000000000001 a", "1733900000000000003 c"];
    check(ids, string.[ids[1], ids[0], ids[2]]);
    check(ids, string.[ids[1], ids[0], ids[2]], unique = true);
    check(ids, string.[ids[2], ids[0], ids[1]], reverse = true, unique = true);
    // Decimals, exactly, and equal however they're written.
    check(string.["0.30", ".3", "0.25", "0.3000000000000000000001", "-0.5", "-.25", "1"], string.["-0.5", "-.25", "0.25", ".3", "0.30", "0.3000000000000000000001", "1"]);
    // The first in the input is the one that's kept, not the first by bytes.
    check(string.["2", "1.50", "1.5", "01.5", "02"], string.["1.50", "2"], unique = true);
    check(string.["2", "1.50", "1.5", "01.5", "02"], string.["2", "1.50"], reverse = true, unique = true);
    // No number, and what isn't part of one, count as 0. So does -0. Blanks before it don't count.
    check(string.["  3", "\t-2", "x", "+5", "-0", "1e3", "1"], string.["\t-2", "+5", "-0", "x", "1", "1e3", "  3"]);
    check(string.["x", "-0", "0", ""], string.["x"], unique = true);
    // As many as there are, not as many squared: this took 20 s.
    many: [..] string;
    many.allocator = temp;
    for 1..30_000 array_add(*many, tprint("%", it * 7 % 1_000_003));
    began := current_time_monotonic();
    got := sort(many, numeric = true, unique = true);
    expect(to_milliseconds(current_time_monotonic() - began) < 5000, "sort -nu is slow");
    expect_equal(got.count, 30_000);
    free_lines(*got);
} @test @timeout(60)

edges_of_the_text_commands :: (t: *Test) {
    l := string.["One", "two", "stone"];
    check :: (got: [..] string, want: [] string, loc := #caller_location) { expect_equal(got, want, loc = loc); g := got; free_lines(*g); }
    through :: (filter: Shell_Filter, text: string, want: string, loc := #caller_location) {
        p := to_pipeline(filter);
        p.stdin = from_text(text);
        got, error := capture(p);
        expect_equal(error, "", loc = loc);
        expect_equal(got.output, want, loc = loc);
        free_result(*got);
    }
    // An empty pattern is in every line, also an empty one.
    for regex: bool.[false, true] for ignore: bool.[false, true] check(grep(string.["a", ""], "", regex, ignore), string.["a", ""]);
    check(grep(l, "ONE", ignore_case = true), string.["One", "stone"]);          // at the start and at the end
    check(tail(l, 5), l);
    check(tail(l, 0), .[]);
    check(head(l, -1), .[]);
    through(tail(0), "a\nb\n", "");
    through(tail(9), "a\nb", "a\nb\n");
    through(head(0), "a\nb\n", "");
    check(sed(string.["aXbXc"], "X", "-", all = false), string.["a-bXc"]);
    through(sed("X", "-", all = false), "aXbXc\n", "a-bXc\n");
    through(sed("X", "-"), "aXbXc\n", "a-b-c\n");
    edited, error := sed(l, "", "x");
    expect_equal(error, "sed: empty pattern");
    expect_equal(edited.count, 0);
    check(cut(string.["a:b:c", "plain", ":b", ""], .[1, 3], ":"), string.["a:c", "plain", "", ""]);
    check(cut(string.["a:b:c"], .[3, 1, 1, 9], ":"), string.["c:a:a"]);

    translate :: (text: string, from: string, to: string, want: string, loc := #caller_location) {
        got, error := tr(text, from, to);
        expect_equal(error, "", loc = loc);
        expect_equal(got, want, loc = loc);
        free(got);
    }
    translate("abcd", "abc", "xy", "xyyd");            // the last of the second set goes on
    translate("a-z", "a\\-z", "123", "123");           // an escaped dash is a dash
    translate("a-bm", "a-c", "A-C", "A-Bm");
    translate("a-", "a-", "_+", "_+");                 // and so is one at either end
    translate("-a", "-a", "_+", "_+");
    translate("-./0", "--/", "x", "xxx0");              // a range can begin with one
    translate("a\tb\nc\\", "\\t\\n\\\\", "TNB", "aTbNcB");
    for string.["z-a", "b-a"] {
        got: string;
        got, error = tr("abc", it, "x");
        expect(contains(error, "reversed"), error);
        expect_equal(got, "abc");
        free(got);
    }
    got: string;
    got, error = tr("abc", "a", "");
    expect_equal(error, "tr: the second set is empty");
    free(got);
    got, error = tr_delete("a-hello-z", "a\\-z");
    expect_equal(got, "hello");
    free(got);
    through(tr_delete("lo"), "hello\n", "he\n");
    p := to_pipeline(tr("z-a", "x"));
    p.stdin = from_text("x");
    result: Shell_Result;
    result, error = run(p);
    expect(contains(error, "reversed") && result.exit_code == 1, error);
} @test

patterns_and_paths :: (t: *Test) {
    Case :: struct { pattern, name: string; want: bool; }
    for Case.[.{"*.jai", "main.jai", true}, .{"*.jai", ".hidden.jai", false}, .{".*.jai", ".hidden.jai", true}, .{"c?.jai", "c1.jai", true},
              .{"c?.jai", "c.jai", false}, .{"c[!1].jai", "c2.jai", true}, .{"c[!1].jai", "c1.jai", false}, .{"[ab].*", "b.txt", true},
              .{"[a-c]x", "dx", false}, .{"*", "", true}, .{"", "", true}, .{"", "x", false}, .{"a*b*c", "a-b-b-c", true}, .{"a*b*c", "a-c", false},
              .{"[x", "[x", true}, .{"[]a]", "]", true}, .{"[!a-c]", "b", false}, .{"[^a-c]", "d", true}, .{"a**b", "ab", true}, .{"*a", "aXa", true},
              .{"*", "a/b", false}, .{"a*b", "a/b", false}, .{"a?b", "a/b", false}, .{"a[!x]b", "a/b", false}, .{"*/*.c", "src/main.c", true}, .{"*/*.c", "src/x/main.c", false}, .{"with space*", "with space é.txt", true}]
        expect_equal(glob_match(it.pattern, it.name), it.want, tprint("% on %", it.pattern, it.name));
    #if OS != .WINDOWS {
        expect(glob_match("\\*", "*") && !glob_match("\\*", "x"));
        // In a set too, where it makes a character of what would end it or make a range.
        expect(glob_match("[\\]]", "]") && glob_match("[a\\]]x", "]x") && !glob_match("[\\]]", "\\"));
        expect(glob_match("[a\\-c]", "-") && !glob_match("[a\\-c]", "b") && glob_match("[a-\\c]", "b"));
    }
    // The time for this one doubled with each star.
    name := talloc_string(200);
    memset(name.data, #char "a", name.count);
    expect(!glob_match("*a*a*a*a*a*a*a*a*a*a*a*a*a*a*a*a*a*a*a*a*b", name));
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

regular_expressions_in_detail :: (t: *Test) {
    // What's wrong is said in one line, for someone who wrote a pattern for grep.
    Bad :: struct { pattern, want: string; }
    for Bad.[.{"a(b", "`a(b`: missing closing )"}, .{"*a", "`*a`: nothing to repeat before *"}, .{"(a)\\1", "unknown escape \\1 (there are no backreferences)"},
             .{"(?=a)b", "(there's no look-ahead or look-behind)"}, .{"b(?<!a)", "(there's no look-ahead or look-behind)"}, .{"\\<word\\>", "\\< isn't the edge of a word here: write \\b"},
             .{"word\\>", "\\> isn't"}, .{"[a]\\<", "\\< isn't"}, .{"[]\\<]\\>", "\\> isn't"}, .{"\\Qa\\E\\<", "\\< isn't"}, .{"a\nb(", "`a\\nb(`: missing"}] {
        for stage: bool.[false, true] {
            error: string;
            if stage {
                p := to_pipeline(sed(it.pattern, "x", regex = true));
                p.stdin = from_text("a\n");
                _, error = run(p);
            } else {
                g: [..] string;
                g, error = grep(string.["a"], it.pattern, regex = true);
                free_lines(*g);
            }
            expect(contains(error, "bad regular expression") && contains(error, it.want) && !contains(error, "\n"), error);
        }
    }
    long := talloc_string(5000);
    memset(long.data, #char "(", long.count);
    g, error := grep(string.["a"], long, regex = true);
    expect(error.count > 100 && error.count < 300, error);
    g, error = grep(string.["a"], tprint("%é(", talloc_text(99)), regex = true);
    expect(contains(error, "aaa...`"), error);                                    // not half of the é

    // What it matches, where engines differ: RE2's rules, with \\w, \\d, \\s and \\b about ASCII.
    Case :: struct { pattern, text: string; want, ignore_case: bool; }
    for Case.[.{"\\bword\\b", "a word.", true, false}, .{"\\bword\\b", "swords", false, false}, .{"^\\w+$", "caf\xc3\xa9", false, false}, .{"^[\\pL\\d_]+$", "caf\xc3\xa9", true, false}, .{"^.$", "\xc3\xa9", true, false},
              .{"\xc3\x89", "\xc3\xa9", true, true}, .{"[[:alpha:]]", "1", false, false}, .{"[<\\>]", ">", true, false}, .{"^[[:alpha:]\\>]+$", "a>", true, false}, .{"\\Q\\<\\E", "\\<", true, false}, .{"(a|ab)(c|bcd)$", "abcd", true, false}, .{"", "", true, false}, .{"^$", "x", false, false},
              .{"x", "\xff x", true, false}] {
        g, error = grep(string.[it.text], it.pattern, regex = true, ignore_case = it.ignore_case);
        expect_equal(error, "", it.pattern);
        expect_equal(g.count == 1, it.want, tprint("% on %", it.pattern, it.text));
        free_lines(*g);
    }
    Edit :: struct { pattern, replacement, text, want: string; all: bool; }
    for Edit.[.{"(\\w+)@(\\w+)", "$2 at ${1}s", "ada@home, bob@work", "home at adas, work at bobs", true}, .{"(?P<key>\\w+)=(?P<value>\\w*)", "$value:${key}", "a=1 b=", "1:a :b", true},
              .{"x*", "-", "abc", "-a-b-c-", true}, .{"x*", "-", "abc", "-abc", false}, .{"(a)|(b)", "[$1$2]", "ab", "[a][b]", true}, .{"a", "$$1", "a", "$1", true}, .{"(a)", "$1st$9", "a", "", true}, .{"$", "!", "end", "end!", true},
              .{"", "-", "\xc3\xa9", "-\xc3\xa9-", true}, .{"b+", "$0$0", "abba", "abbbba", true}] {
        s, edit_error := sed(string.[it.text], it.pattern, it.replacement, regex = true, all = it.all);
        expect_equal(edit_error, "", it.pattern);
        expect_equal(s, string.[it.want], it.pattern);
        free_lines(*s);
    }
    // A pattern that's too large is refused, and how large is up to the program. Restored, as it's for the whole program.
    saved := shell_options.max_regex_instructions;
    defer shell_options.max_regex_instructions = saved;
    g, error = grep(string.["a"], "(a?){1000}(b?){1000}(c?){1000}(d?){1000}(e?){1000}(f?){1000}", regex = true);
    expect(contains(error, "too large") && contains(error, "shell_options.max_regex_instructions, now 10000"), error);
    g, error = grep(string.["\xc3\xa9"], "^[\\pL_][\\pL\\pN_]*$", regex = true);
    expect_equal(error, "");
    free_lines(*g);
    shell_options.max_regex_instructions = 500;
    g, error = grep(string.["\xc3\xa9"], "^[\\pL_][\\pL\\pN_]*$", regex = true);
    expect(contains(error, "now 500"), error);
    shell_options.max_regex_instructions = 100_000;
    g, error = grep(string.["f"], "(a?){1000}(b?){1000}(c?){1000}(d?){1000}(e?){1000}(f?){1000}", regex = true);
    expect_equal(error, "");
    free_lines(*g);
    shell_options.max_regex_instructions = saved;
    // Patterns that take a backtracking engine for ever.
    slow := talloc_string(3000);
    memset(slow.data, #char "a", slow.count);
    began := current_time_monotonic();
    for string.["^(a+)+$x", "(a*)*b", "(a|aa)+c", "(.*)(.*)(.*)(.*)(.*)d"] {
        g, error = grep(string.[slow], it, regex = true);
        expect_equal(g.count, 0);
        free_lines(*g);
    }
    expect(to_milliseconds(current_time_monotonic() - began) < 10_000, "not in linear time");
} @test @timeout(60)

// What the README shows: a procedure of the caller's own around cmd, with a check of its own, and one as a stage.
// `echo` stands in for git.
a_command_of_the_callers_own :: (t: *Test) {
    is_version :: (text: string) -> bool {
        if !begins_with(text, "v") return false;
        parts := split(slice(text, 1, text.count - 1), ".",, temp);
        for parts {
            if !it return false;
            for c: cast([] u8) it if c < #char "0" || c > #char "9" return false;
        }
        return parts.count == 3;
    }
    tag_release :: (git: string, version: string) -> string, error: string {
        if !is_version(version) return "", tprint("\"%\" isn't a version like v1.2.3", version);
        text, error := output(cmd(git, "tag", "-a", version, "-m", tprint("Release %", version)));
        return text, error;
    }
    tagged, tag_error := tag_release("echo", "v1.20.3");
    expect_equal(tag_error, "");
    expect_equal(tagged, "tag -a v1.20.3 -m Release v1.20.3");
    free(tagged);
    for string.["", "v", "v1.2", "v1..3", "v1.2.3.4", "1.2.3", "--delete", "v1.2.3 x; y", "v1.2.3\n"] { _, e := tag_release("echo", it); expect(contains(e, "isn't a version"), it); }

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
