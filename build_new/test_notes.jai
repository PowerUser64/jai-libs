// What a test's notes ask for. Decides, and runs nothing. What each note means is at the top of tests.jai.

Test_Plan :: struct {
    timeout_s := DEFAULT_TIMEOUT_S;    // 0 is none
    alone: bool;
    slow: bool;
    must_fail: bool;
    expected_text: string;             // what it must say as it fails, or ""
    skip_reason: string;
    problem: string;                   // a note that this build doesn't know
}

// `os` is what OS is, as text.
read_notes :: (notes: [] string, os: string) -> Test_Plan {
    plan: Test_Plan;
    for notes {
        name, arguments, has_arguments := name_and_arguments(it);
        known := false;
        if name == {
            case "native_only"; #through;
            case "compile_time"; known = !has_arguments;
            case "slow";         known = !has_arguments; plan.slow = true;
            case "serial";       known = !has_arguments; plan.alone = true;
            case "should_fail";
                plan.must_fail = true;
                plan.expected_text = arguments;
                if arguments.count >= 2 && begins(arguments, "\"") && ends(arguments, "\"") plan.expected_text = cut(arguments, 1, arguments.count - 2);
                known = true;
            case "timeout";
                plan.timeout_s = whole_number(arguments);
                known = plan.timeout_s >= 0;
            case "only";
                here: bool;
                here, known = names_this_system(arguments, os);
                if known && !here plan.skip_reason = tprint("it's only for %", arguments);
        }
        if !known { plan.problem = tprint("this build doesn't know its note @%", it); return plan; }
    }
    return plan;
}

// ---- Choosing tests ----

// Whether a test is one of those that were asked for, when `texts` are parts of their names. None asks for all.
is_chosen :: (name: string, texts: [] string) -> bool {
    if !texts.count return true;
    for texts if holds(name, it) return true;
    return false;
}

// The texts that are in none of `names`: a test that was renamed, or is gone.
texts_without_a_test :: (texts: [] string, names: [] string) -> [..] string {
    missing: [..] string;
    for text: texts {
        found := false;
        for names if holds(it, text) found = true;
        if !found array_add(*missing, text);
    }
    return missing;
}

// What's wrong when tests were chosen and `ran` of them ran, or "". Somebody who names a test wants to see it run, so it's not enough that they were all skipped.
nothing_chosen_ran :: (texts: [] string, ran: int) -> string {
    return ifx texts.count && !ran then "every test that was chosen was skipped, so none has run" else "";
}

// For the last line of the results, so that nobody takes a few tests for all.
only_chosen :: (texts: [] string) -> string {
    return ifx texts.count then tprint(", only those with % in their names", joined(texts, " or ")) else "";
}

#scope_file

SYSTEMS :: string.["LINUX", "MACOS", "WINDOWS"];

// "timeout(5)" is timeout and 5.
name_and_arguments :: (note: string) -> name: string, arguments: string, has_arguments: bool {
    open := find_byte(note, #char "(");
    if open < 0 || !ends(note, ")") return note, "", false;
    return cut(note, 0, open), trimmed(cut(note, open + 1, note.count - open - 2)), true;
}

// `list` is such as ".LINUX, .MACOS".
names_this_system :: (list: string, os: string) -> here: bool, understood: bool {
    here := false;
    systems := parts_of(list, #char ",");
    for systems {
        system := trimmed(it);
        if !begins(system, ".") || !has(SYSTEMS, from(system, 1)) return false, false;
        if from(system, 1) == os here = true;
    }
    return here, systems.count > 0;
}
