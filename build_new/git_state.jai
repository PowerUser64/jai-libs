// What git says of the repository, for `generate`: which files it doesn't have, or has in another form, and whether anything changed while a generator ran. Git is only asked, and may be missing, as in a
// repository that was downloaded without it.

Git_State :: struct {
    why_not: string;           // git can't say, and why. Then nothing else here means anything
    untracked: [..] string;    // files that it doesn't have and isn't told to ignore
    changed: [..] string;      // files that aren't as in the last commit
    differences: string;       // all of what's changed, as text
}

ask_git :: () -> Git_State {
    s: Git_State;
    out, problem := git("ls-files", "-z", "--", "build_new.jai");
    if problem.count       { s.why_not = problem; return s; }
    if !names_from_git(out).count { s.why_not = "this folder isn't one of its repositories"; return s; }
    out, problem = git("ls-files", "-z", "--others", "--exclude-standard");
    if problem.count { s.why_not = problem; return s; }
    s.untracked = names_from_git(out);
    // Without the programs that somebody may have set up for showing differences.
    out, problem = git("diff", "HEAD", "--name-only", "-z", "--no-ext-diff", "--no-textconv");
    if problem.count { s.why_not = problem; return s; }
    s.changed = names_from_git(out);
    s.differences, problem = git("diff", "HEAD", "--binary", "--no-ext-diff", "--no-textconv");
    if problem.count s.why_not = problem;
    return s;
}

#scope_file

git :: (words: ..string) -> output: string, problem: string {
    command: [..] string;
    array_add(*command, "git", "--no-optional-locks", "-c", "core.fsmonitor=false", "-c", "core.quotePath=false");
    array_add(*command, ..words);
    GIT_TIME_LIMIT_S :: 60;
    questions += 1;
    ended, unknown := run_by_itself(tprint("git-%", questions), repository, GIT_TIME_LIMIT_S, ..command);
    if unknown.count             return "", unknown;
    if ended.how == .NOT_STARTED return "", "there's no git here";
    if ended.timed_out           return "", tprint("git didn't answer in % s", GIT_TIME_LIMIT_S);
    if ended.how != .EXITED || ended.code != 0 return "", tprint("git says: %", one_line(ifx ended.error.count then ended.error else "nothing, and fails"));
    return ended.output, "";
}

questions := 0;
