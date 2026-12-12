// What the build and its test runner (test_runner.jai) tell each other, as text. Both load this, and nothing here reads, writes or starts anything.

Job :: struct {
    alone: bool;                         // nothing else runs at the same time
    timeout_s: int;                      // 0 is none
    output_file, error_file: string;     // there already, and empty. Not used on Windows
    command: [..] string;                // the program first, an absolute path
}

Ended :: struct {
    how: enum { NOT_STARTED; EXITED; SIGNALED; LOST; };   // LOST: somebody else took its exit code, or it couldn't be ended
    code: s32;            // the exit code, or the signal
    timed_out: bool;
    output, error: string;
    note: string;         // what went wrong in ending it, or ""
}

// Every field ends with a zero byte, as no path or argument can hold one.
text_of_jobs :: (jobs: [] Job) -> string {
    b: String_Builder;
    field :: (b: *String_Builder, text: string) { append(b, text); append(b, "\0"); }
    for jobs {
        field(*b, ifx it.alone then "alone" else "together");
        field(*b, tprint("%", it.timeout_s));
        field(*b, it.output_file);
        field(*b, it.error_file);
        field(*b, tprint("%", it.command.count));
        for it.command field(*b, it);
    }
    return builder_to_string(*b);
}

jobs_of_text :: (text: string) -> jobs: [..] Job, ok: bool {
    jobs: [..] Job;
    left := text;
    while left.count {
        job: Job;
        how, timeout, count, ok := "", "", "", true;
        how, ok = next_field(*left);             if !ok return jobs, false;
        timeout, ok = next_field(*left);         if !ok return jobs, false;
        job.output_file, ok = next_field(*left); if !ok return jobs, false;
        job.error_file, ok = next_field(*left);  if !ok return jobs, false;
        count, ok = next_field(*left);           if !ok return jobs, false;
        if how != "alone" && how != "together" return jobs, false;
        job.alone = how == "alone";
        job.timeout_s = whole_number(timeout);
        words := whole_number(count);
        if job.timeout_s < 0 || words < 1 return jobs, false;
        for 1..words {
            word: string;
            word, ok = next_field(*left);
            if !ok return jobs, false;
            array_add(*job.command, word);
        }
        array_add(*jobs, job);
    }
    return jobs, true;
}

// How long each text is comes first, so that nothing a test prints can be taken for a result.
text_of_ended :: (number: int, e: Ended) -> string {
    return tprint("ended % % % % % % %\n%\n%\n%\n", number, cast(int) e.how, e.code, ifx e.timed_out then 1 else 0, e.output.count, e.error.count, e.note.count, e.output, e.error, e.note);
}

// `results` has one for each job. `told` says which of them came.
read_ended :: (text: string, results: [] Ended, told: [] bool) -> ok: bool {
    left := text;
    while left.count {
        line_end := find_byte(left, #char "\n");
        if line_end < 0 || !begins(left, "ended ") return false;
        numbers: [7] int;
        words := parts_of(cut(left, 6, line_end - 6), #char " ");
        if words.count != numbers.count return false;
        for words {
            negative := it_index == 2 && begins(it, "-");     // an exit code, on Windows
            numbers[it_index] = whole_number(ifx negative then from(it, 1) else it);
            if numbers[it_index] < 0 return false;
            if negative numbers[it_index] = -numbers[it_index];
        }
        left = from(left, line_end + 1);
        number := numbers[0];
        if number >= results.count || told[number] || numbers[1] > 3 || numbers[3] > 1 return false;
        e := *results[number];
        if numbers[1] == {
            case 0; e.how = .NOT_STARTED;
            case 1; e.how = .EXITED;
            case 2; e.how = .SIGNALED;
            case 3; e.how = .LOST;
        }
        e.code = cast,no_check(s32) numbers[2];
        e.timed_out = numbers[3] == 1;
        for count, which: int.[numbers[4], numbers[5], numbers[6]] {
            if left.count < count + 1 || left[count] != #char "\n" return false;
            part := cut(left, 0, count);
            if which == { case 0; e.output = part; case 1; e.error = part; case 2; e.note = part; }
            left = from(left, count + 1);
        }
        told[number] = true;
    }
    return true;
}

// How many checks a combined program says it passed, in its own last words: "<label>: 114 checks passed, 4 skipped" at the start of a line. -1 if it doesn't say, as when it ended early, whatever its exit code.
checks_passed :: (output: string, label: string) -> int {
    count := -1;
    start := tprint("%: ", label);
    for lines_of(output) {
        if !begins(it, start) continue;
        rest := from(it, start.count);
        space := find_byte(rest, #char " ");
        if space < 0 || !begins(from(rest, space), " checks passed") count = -1;
        else count = whole_number(cut(rest, 0, space));
    }
    return count;
}

// Why a job has no result, going by how the runner itself ended. `understood` is what read_ended said of all that it printed.
why_untold :: (runner: Ended, understood: bool) -> string {
    if runner.how == .NOT_STARTED return "the test runner couldn't be started";
    if runner.how == .SIGNALED    return tprint("the test runner was ended by signal %", runner.code);
    if runner.code                return tprint("the test runner ended with exit code %", runner.code);
    return ifx understood then "the test runner didn't say" else "what the test runner said isn't understood";
}

// What's wrong with how a program ended that should have ended with exit code 0 in time, or "".
how_it_failed :: (e: Ended, timeout_s: int) -> string {
    if e.timed_out           return tprint("it was stopped after % s, with what it had started", timeout_s);
    if e.how == .NOT_STARTED return "it was built, and couldn't be started";
    if e.how == .SIGNALED    return tprint("it was ended by signal %", e.code);
    if e.how == .LOST        return "how it ended was lost";
    if e.code                return tprint("it ended with exit code %", exit_code_text(e.code));
    return "";
}

// Windows' are addresses of a kind, such as c0000005, so they're shown in hexadecimal when large.
exit_code_text :: (code: s32) -> string {
    if code >= 0 && code < 1000 return tprint("%", code);
    return tprint("0x%", formatInt(cast,no_check(u32) code, base = 16));
}

#scope_file

next_field :: (left: *string) -> field: string, ok: bool {
    end := find_byte(left.*, 0);
    if end < 0 return "", false;
    field := cut(left.*, 0, end);
    left.* = from(left.*, end + 1);
    return field, true;
}
