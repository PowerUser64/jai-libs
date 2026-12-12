// Whether a test passed, from what its notes ask for and how its program ended. Decides, and prints nothing.

Verdict :: enum { PASS; SKIP; FAIL; }

// `mark` is what its result lines begin with, which only this run knows. `text` is why it failed or was skipped.
verdict_of :: (plan: Test_Plan, ended: Ended, mark: string) -> verdict: Verdict, text: string {
    // Before all else: with how it ended lost, not even a test that should fail is known to have done so.
    if ended.how == .LOST return .FAIL, unknown_end("something else took its result from the test runner, or it couldn't be ended");

    outcome, text := read_outcome(ended.output, mark);
    exited_well := ended.how == .EXITED && ended.code == 0;
    why := "";
    if ended.timed_out why = tprint("timed out after % s", plan.timeout_s);
    else if outcome == "fail" why = text;
    else if ended.how == .NOT_STARTED why = "its program couldn't be started";
    else if ended.how == .SIGNALED    why = tprint("ended by signal % without a result", ended.code);
    else if !exited_well              why = tprint("ended with exit code % %", exit_code_text(ended.code), ifx outcome.count then "after its result" else "without a result");
    else if !outcome.count            why = "its program ended early, with exit code 0 and without a result";

    if plan.must_fail && !ended.timed_out && ended.how != .NOT_STARTED && why.count && (outcome == "fail" || !exited_well) {
        expected := plan.expected_text;
        if !expected.count || holds(ended.error, expected) || failure_says(ended.output, mark, expected) return .PASS, "";
        why = tprint("it failed, as it should, but without saying \"%\": %", expected, why);
    } else if plan.must_fail && !why.count && outcome != "skip" why = "it should fail, and didn't";

    if why.count         return .FAIL, why;
    if outcome == "skip" return .SKIP, text;
    return .PASS, "";
}

// For one that has no result, whatever its notes ask for.
unknown_end :: (why: string) -> string { return tprint("how it ended isn't known: %", why); }

#scope_file

// Whether one of the test's failures has `text` in its message. What the test prints itself has no mark, so it doesn't count.
failure_says :: (output: string, mark: string, text: string) -> bool {
    start := tprint("@@test % check failed at ", mark);
    for lines_of(output) if begins(it, start) {
        place_and_message := from(it, start.count);
        colon := find(place_and_message, ": ");    // after the file's name, line and column
        if colon >= 0 && holds(from(place_and_message, colon + 2), text) return true;
    }
    return false;
}

// The last result line with this run's mark: "pass", "skip" or "fail", and what comes after it.
read_outcome :: (output: string, mark: string) -> outcome: string, text: string {
    start := tprint("@@test % ", mark);
    found := "";
    for lines_of(output) if begins(it, start) && !begins(it, tprint("%check failed at", start)) found = trimmed(from(it, start.count));
    space := find_byte(found, #char " ");
    if space < 0 return found, "";
    outcome := cut(found, 0, space);
    text := trimmed(from(found, space + 1));
    if outcome == "fail" {
        // "<count> <the first failure>"
        space = find_byte(text, #char " ");
        if space > 0 {
            count := cut(text, 0, space);
            text = trimmed(from(text, space + 1));
            if count != "1" text = tprint("% (the first of % failed checks)", text, count);
        }
    }
    return outcome, text;
}
