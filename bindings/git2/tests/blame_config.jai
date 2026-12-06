// Blame and configuration. A file written by two known commits blames line by line as worked out by hand, and as
// `git blame --porcelain` says where `git` is installed; configuration values round-trip through files whose bytes
// are checked, at the levels they were written to, and `git config` reads what was written here and the other way
// round.
#import "Basic";
#import "File";
#import "String";
#import "Extensions/Testing";
#import "git2";
#import,dir "support";

// f.txt as Ada wrote it, then as Grace changed it: line 2 rewritten, line 4 added.
FIRST :: "one\ntwo\nthree\n";
SECOND :: "one\nTWO\nthree\nfour\n";

two_authors :: (t: *Test, name: string) -> Git_Repository, path: string, first: Git_Oid, second: Git_Oid {
    repo, path := new_repository(t, name);
    write_file(t, repo, "f.txt", FIRST);
    first := commit_all(t, repo, "First\n");
    write_file(t, repo, "f.txt", SECOND);
    second := commit_all(t, repo, "Second\n", sig = GRACE);
    return repo, path, first, second;
}

blame_gives_each_line_its_commit :: (t: *Test) {
    repo, _, first, second := two_authors(t, "blame");
    defer close(*repo);

    blame, error := blame_file(repo, "f.txt");
    defer close(*blame);
    expect(error.code == .OK, error_text(error));
    // Four hunks of one line: Ada's, Grace's, Ada's, Grace's.
    expect_equal(hunk_count(blame), 4);
    Expected :: struct {
        start: int;
        commit: Git_Oid;
        author: string;
        original_start: int;
    }
    expected := Expected.[
        .{ 1, first, "Ada Lovelace", 1 },
        .{ 2, second, "Grace Hopper", 2 },
        .{ 3, first, "Ada Lovelace", 3 },
        .{ 4, second, "Grace Hopper", 4 },
    ];
    count := 0;
    for hunks(blame) {
        count += 1;
        if it_index >= expected.count break;
        e := expected[it_index];
        expect_equal(it.start_line, e.start);
        expect_equal(it.line_count, 1);
        expect(it.commit_id == e.commit, tprint("line %: %", e.start, to_hex(it.commit_id)));
        expect_equal(it.author.name, e.author);
        expect_equal(it.original_start_line, e.original_start);
        expect_equal(it.original_path, "f.txt");
        // Lines from a first commit are boundary lines, as `git blame` marks them with "^".
        expect_equal(it.is_boundary, e.commit == first);
    }
    expect_equal(count, 4);
    hunk, found := hunk_for_line(blame, 2);
    expect(found && hunk.commit_id == second);
    expect_equal(hunk.author.email, "grace@example.com");
    expect_equal(hunk.author.time, GRACE.time);
    expect_equal(hunk.author.offset_minutes, -300);
    expect_equal(hunk.committer.name, "Grace Hopper");
    hunk, found = hunk_for_line(blame, 3);
    expect(found && hunk.commit_id == first);
    _, found = hunk_for_line(blame, 5);
    expect(!found);
    _, found = hunk_for_line(blame, 0);
    expect(!found);

    // As of the first commit, all three lines are Ada's, in one hunk.
    old: Git_Blame;
    old, error = blame_file(repo, "f.txt", .{ newest_commit = first });
    defer close(*old);
    expect_equal(hunk_count(old), 1);
    for hunks(old) {
        expect(it.commit_id == first);
        expect_equal(it.start_line, 1);
        expect_equal(it.line_count, 3);
    }

    // Lines 2 to 3 only.
    part: Git_Blame;
    part, error = blame_file(repo, "f.txt", .{ first_line = 2, last_line = 3 });
    defer close(*part);
    expect(error.code == .OK, error_text(error));
    lines := 0;
    for hunks(part) {
        expect(it.start_line >= 2 && it.start_line + it.line_count - 1 <= 3, tprint("% +%", it.start_line, it.line_count));
        lines += it.line_count;
    }
    expect_equal(lines, 2);

    // Stopping at the second commit puts Ada's lines down to it, as a boundary.
    bounded: Git_Blame;
    bounded, error = blame_file(repo, "f.txt", .{ oldest_commit = second });
    defer close(*bounded);
    hunk, found = hunk_for_line(bounded, 1);
    expect(found && hunk.commit_id == second && hunk.is_boundary, tprint("% %", to_hex(hunk.commit_id), hunk.is_boundary));
    hunk, found = hunk_for_line(bounded, 2);
    expect(found && hunk.commit_id == second && hunk.is_boundary);
    without, _ := hunk_for_line(blame, 2);
    expect(!without.is_boundary);

    // An edit not committed yet: the new line has no commit, the rest keep theirs.
    edited: Git_Blame;
    edited, error = blame_text(blame, "one\nTWO\ninserted\nthree\nfour\n");
    defer close(*edited);
    expect(error.code == .OK, error_text(error));
    hunk, found = hunk_for_line(edited, 3);
    expect(found && is_zero(hunk.commit_id), to_hex(hunk.commit_id));
    hunk, found = hunk_for_line(edited, 4);
    expect(found && hunk.commit_id == first);
    hunk, found = hunk_for_line(edited, 5);
    expect(found && hunk.commit_id == second);

    // Failures.
    _, error = blame_file(repo, "missing.txt");
    expect_equal(error.code, Git_Error_Code.NOT_FOUND);
    expect(begins_with(error.message, "git2.blame_file: "), error.message);
    _, error = blame_file(repo, "f.txt", .{ first_line = 3, last_line = 2 });
    expect_equal(error.code, Git_Error_Code.INVALID);
    missing, _ := parse_oid("1111111111111111111111111111111111111111");
    _, error = blame_file(repo, "f.txt", .{ newest_commit = missing });
    expect_equal(error.code, Git_Error_Code.NOT_FOUND);
    zero: Git_Blame;
    _, error = blame_text(zero, "x");
    expect_equal(error.code, Git_Error_Code.INVALID);
    expect_equal(hunk_count(zero), 0);
    for hunks(zero) fail(t, "a zero blame had hunks");
    close(*zero);
    close(*zero);
} @test

// `git blame --porcelain` names, for each line, the commit; the two must agree line by line.
blame_matches_git :: (t: *Test) {
    isolate_config(t);
    if !have_git() skip(t, "git isn't installed: nothing to compare with");
    repo, path, first, second := two_authors(t, "blame-git");
    defer close(*repo);
    write_file(t, repo, "f.txt", "zero\none\nTWO\nthree\nfour\nfive\n");
    third := commit_all(t, repo, "Third\n");

    output, ok := run_git(t, path, "blame", "--porcelain", "f.txt");
    // Each line's header is "<40 hex> <original line> <final line>[ <lines in group>]".
    git_lines: [..] string;
    git_lines.allocator = temp;
    for split(output, "\n",, temp) {
        words := split(it, " ",, temp);
        if words.count >= 3 && words[0].count == 40 {
            _, ok := parse_oid(words[0]);
            if ok array_add(*git_lines, words[0]);
        }
    }
    expect_equal(git_lines.count, 6);

    blame, error := blame_file(repo, "f.txt");
    defer close(*blame);
    expect(error.code == .OK, error_text(error));
    ours: [..] string;
    ours.allocator = temp;
    for hunk: hunks(blame) for 1..hunk.line_count array_add(*ours, to_hex(hunk.commit_id));
    expect_equal(join(..ours, " ",, temp), join(..git_lines, " ",, temp));
    // And as worked out by hand.
    expect_equal(join(..ours, " ",, temp), join(to_hex(third), to_hex(first), to_hex(second), to_hex(first), to_hex(second), to_hex(third), separator = " ",, temp));
} @test

config_round_trips_in_the_repository :: (t: *Test) {
    repo, path := new_repository(t, "config");
    defer close(*repo);

    config, error := open_config(repo);
    defer close(*config);
    expect(error.code == .OK, error_text(error));
    expect(set_string(config, "user.name", "Ada Lovelace").code == .OK);
    expect(set_int(config, "test.count", 42).code == .OK);
    expect(set_int(config, "test.big", 5000000000).code == .OK);
    expect(set_bool(config, "test.flag", true).code == .OK);
    expect(set_string(config, "test.size", "8k").code == .OK);
    expect(set_string(config, "test.word", "yes").code == .OK);
    expect(set_string(config, "test.spaced", "  two  words ; with # marks").code == .OK);

    // Written to the repository's own file, as git writes it.
    text := read_file(t, tprint("%/.git/config", path));
    expect(contains(text, "[user]\n\tname = Ada Lovelace\n"), text);
    expect(contains(text, "[test]\n\tcount = 42\n\tbig = 5000000000\n\tflag = true\n\tsize = 8k\n\tword = yes\n"), text);

    value: string;
    value, error = get_string(config, "user.name");
    expect_equal(value, "Ada Lovelace");
    // Names are case-blind in the section and key.
    value, error = get_string(config, "USER.Name");
    expect_equal(value, "Ada Lovelace");
    value, error = get_string(config, "test.spaced");
    expect_equal(value, "  two  words ; with # marks");
    number: int;
    number, error = get_int(config, "test.count");
    expect_equal(number, 42);
    number, error = get_int(config, "test.big");
    expect_equal(number, 5000000000);
    number, error = get_int(config, "test.size");
    expect_equal(number, 8192);
    flag: bool;
    flag, error = get_bool(config, "test.flag");
    expect(flag && error.code == .OK);
    flag, error = get_bool(config, "test.word");
    expect(flag && error.code == .OK);
    expect(set_string(config, "test.where", "/an/absolute/path").code == .OK);
    value, error = get_path(config, "test.where");
    expect_equal(value, "/an/absolute/path");
    expect(set_string(config, "test.home", "~/notes").code == .OK);
    value, error = get_path(config, "test.home");
    expect(error.code == .OK && ends_with(value, "/notes") && !begins_with(value, "~"), tprint("% %", value, error_text(error)));
    expect(set_bool(config, "test.flag", false).code == .OK);
    flag, error = get_bool(config, "test.flag");
    expect(!flag && error.code == .OK);

    // Only the repository's level, read from a separate handle.
    local: Git_Config;
    local, error = open_config(repo, .LOCAL);
    defer close(*local);
    expect(error.code == .OK, error_text(error));
    value, error = get_string(local, "user.name");
    expect_equal(value, "Ada Lovelace");
    found_level := false;
    for entries(local, "^user\\.") {
        expect_equal(it.name, "user.name");
        expect_equal(it.value, "Ada Lovelace");
        expect_equal(it.level, Git_Config_Level.LOCAL);
        found_level = true;
    }
    expect(found_level);
    // The tests point the user's levels at an empty folder. The global file isn't there, but its level opens, and
    // writing it makes the file there, which the whole configuration then reads, under the repository's own.
    global: Git_Config;
    global, error = open_config(repo, .GLOBAL);
    defer close(*global);
    expect(error.code == .OK, error_text(error));
    expect(set_string(global, "user.name", "Global Name").code == .OK);
    expect(set_string(global, "user.email", "global@example.com").code == .OK);
    expect_equal(read_file(t, tprint("%/empty-config/.gitconfig", temp_dir(t))), "[user]\n\tname = Global Name\n\temail = global@example.com\n");
    value, error = get_string(config, "user.email");
    expect_equal(value, "global@example.com");
    value, error = get_string(config, "user.name");
    expect_equal(value, "Ada Lovelace");
    // No worktree configuration in a plain repository.
    _, error = open_config(repo, .WORKTREE);
    expect_equal(error.code, Git_Error_Code.NOT_FOUND);

    // Several values for one name.
    expect(add_value(config, "remote.origin.fetch", "+refs/heads/*:refs/remotes/origin/*").code == .OK);
    expect(add_value(config, "remote.origin.fetch", "+refs/tags/*:refs/tags/*").code == .OK);
    fetches: [..] string;
    fetches.allocator = temp;
    for entries(config, "^remote\\.origin\\.fetch$") array_add(*fetches, copy_string(it.value,, temp));
    expect_equal(join(..fetches, " ",, temp), "+refs/heads/*:refs/remotes/origin/* +refs/tags/*:refs/tags/*");
    error = set_string(config, "remote.origin.fetch", "x");
    expect(error.code != .OK && error.error_class == .CONFIG, error_text(error));

    // Removing.
    expect(remove_entry(config, "test.word").code == .OK);
    _, error = get_string(config, "test.word");
    expect_equal(error.code, Git_Error_Code.NOT_FOUND);
    expect(!contains(read_file(t, tprint("%/.git/config", path)), "word = yes"));

    // Failures.
    _, error = get_string(config, "test.missing");
    expect_equal(error.code, Git_Error_Code.NOT_FOUND);
    expect(begins_with(error.message, "git2.get_string: "), error.message);
    _, error = get_int(config, "user.name");
    expect(error.code != .OK && error.error_class == .CONFIG, error_text(error));
    _, error = get_bool(config, "user.name");
    expect(error.code != .OK && error.error_class == .CONFIG, error_text(error));
    // A number is true unless it's 0, as `git config --type=bool` reads it.
    flag, error = get_bool(config, "test.count");
    expect(flag && error.code == .OK);
    error = set_string(config, "nosection", "x");
    expect(error.code != .OK && error.error_class == .CONFIG, error_text(error));
    expect_equal(remove_entry(config, "test.missing").code, Git_Error_Code.NOT_FOUND);
    error = remove_entry(config, "remote.origin.fetch");
    expect(error.code != .OK && error.error_class == .CONFIG, error_text(error));
} @test

config_levels_stack :: (t: *Test) {
    isolate_config(t);
    global_path := tprint("%/global.cfg", temp_dir(t));
    local_path := tprint("%/local.cfg", temp_dir(t));
    write_entire_file(global_path, "[user]\n\tname = Global Name\n\temail = global@example.com\n[core]\n\teditor = vi\n");
    write_entire_file(local_path, "[user]\n\tname = Local Name\n");

    config, error := make_config();
    defer close(*config);
    expect(error.code == .OK, error_text(error));
    expect(add_config_file(*config, global_path, .GLOBAL).code == .OK);
    expect(add_config_file(*config, local_path, .LOCAL).code == .OK);
    expect_equal(add_config_file(*config, local_path, .LOCAL).code, Git_Error_Code.EXISTS);

    // The higher level wins where both have a value; the lower one shows through elsewhere.
    value: string;
    value, error = get_string(config, "user.name");
    expect_equal(value, "Local Name");
    value, error = get_string(config, "user.email");
    expect_equal(value, "global@example.com");

    listed: [..] string;
    listed.allocator = temp;
    for entries(config, "^user\\.") array_add(*listed, tprint("% %=%", it.level, it.name, it.value));
    expect_equal(join(..listed, "\n",, temp), "GLOBAL user.name=Global Name\nGLOBAL user.email=global@example.com\nLOCAL user.name=Local Name");
    all := 0;
    for entries(config) all += 1;
    expect_equal(all, 4);

    // Writing a level alone writes its file alone.
    global: Git_Config;
    global, error = open_config(config, .GLOBAL);
    defer close(*global);
    value, error = get_string(global, "user.name");
    expect_equal(value, "Global Name");
    expect(set_string(global, "core.editor", "nano").code == .OK);
    expect_equal(read_file(t, global_path), "[user]\n\tname = Global Name\n\temail = global@example.com\n[core]\n\teditor = nano\n");
    expect_equal(read_file(t, local_path), "[user]\n\tname = Local Name\n");
    // The whole configuration writes to its highest level.
    expect(set_string(config, "user.email", "local@example.com").code == .OK);
    expect_equal(read_file(t, local_path), "[user]\n\tname = Local Name\n\temail = local@example.com\n");
    value, error = get_string(config, "user.email");
    expect_equal(value, "local@example.com");

    _, error = open_config(config, .SYSTEM);
    expect_equal(error.code, Git_Error_Code.NOT_FOUND);

    // Zero values.
    zero: Git_Config;
    _, error = get_string(zero, "user.name");
    expect_equal(error.code, Git_Error_Code.INVALID);
    expect_equal(set_int(zero, "a.b", 1).code, Git_Error_Code.INVALID);
    expect_equal(add_config_file(*zero, local_path, .LOCAL).code, Git_Error_Code.INVALID);
    list_error: Git_Error;
    for entries(zero, error = *list_error) fail(t, "a zero configuration had entries");
    expect_equal(list_error.code, Git_Error_Code.INVALID);
    close(*zero);
    close(*zero);
} @test

// `git config --file` reads what was written here, and this reads what it wrote.
config_files_match_git :: (t: *Test) {
    isolate_config(t);
    if !have_git() skip(t, "git isn't installed: nothing to compare with");
    folder := temp_dir(t);
    path := tprint("%/plain.cfg", folder);

    config, error := open_config_file(path);
    defer close(*config);
    expect(error.code == .OK, error_text(error));
    expect(set_string(config, "section.key", "value with spaces").code == .OK);
    expect(set_int(config, "section.size", 3 * 1024 * 1024).code == .OK);
    expect(set_bool(config, "section.on", true).code == .OK);
    got, _ := run_git(t, folder, "config", "--file", path, "--get", "section.key");
    expect_equal(got, "value with spaces\n");
    got, _ = run_git(t, folder, "config", "--file", path, "--type=int", "--get", "section.size");
    expect_equal(got, "3145728\n");
    got, _ = run_git(t, folder, "config", "--file", path, "--type=bool", "--get", "section.on");
    expect_equal(got, "true\n");

    run_git(t, folder, "config", "--file", path, "other.Name", "from git");
    run_git(t, folder, "config", "--file", path, "other.limit", "2m");
    run_git(t, folder, "config", "--file", path, "--add", "other.multi", "a");
    run_git(t, folder, "config", "--file", path, "--add", "other.multi", "b");
    reread, reread_error := open_config_file(path);
    defer close(*reread);
    expect(reread_error.code == .OK, error_text(reread_error));
    value: string;
    value, error = get_string(reread, "other.name");
    expect_equal(value, "from git");
    number: int;
    number, error = get_int(reread, "other.limit");
    expect_equal(number, 2 * 1024 * 1024);
    multi: [..] string;
    multi.allocator = temp;
    for entries(reread, "^other\\.multi$") array_add(*multi, copy_string(it.value,, temp));
    expect_equal(join(..multi, ",",, temp), "a,b");
    listed, _ := run_git(t, folder, "config", "--file", path, "--list");
    ours: [..] string;
    ours.allocator = temp;
    for entries(reread) array_add(*ours, tprint("%=%\n", it.name, it.value));
    expect_equal(join(..ours,, temp), listed);
} @test
