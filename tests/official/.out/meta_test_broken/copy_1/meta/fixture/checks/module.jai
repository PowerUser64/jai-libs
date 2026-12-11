// The fixture's assert helper. A check that fails records its message and the test carries on; the runner that
// build_meta.jai generates calls checks_finish() after the test, which prints the one result line the tool reads.
#import "Basic";

check :: (condition: bool, message: string) {
    if !condition note_failure(message);
}

check_equal :: (got: int, want: int, what: string) {
    if got != want note_failure(tprint("% is %, expected %", what, got, want));
}

check_text :: (got: string, want: string, what: string) {
    if got != want note_failure(tprint("% is \"%\", expected \"%\"", what, got, want));
}

// Prints "@@meta result PASS" or "@@meta result FAIL <first failed check's message>".
checks_finish :: () {
    if failed {
        print("@@meta result FAIL %\n", first_failure);
        exit(1);
    }
    print("@@meta result PASS\n");
}

#scope_file

failed := false;
first_failure := "";

note_failure :: (message: string) {
    if failed return;
    failed = true;
    first_failure = copy_string(message);
}
