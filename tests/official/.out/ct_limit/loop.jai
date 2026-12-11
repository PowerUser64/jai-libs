PROGRESS :: "/projects/jai-bindings/.scratch/build-inproc/repo/tests/official/.out/ct_limit/progress.txt";
#import "Basic";
#import "File";
#run {
    start := seconds_since_init();
    i: s64 = 0;
    acc: u64 = 0;
    stopped_by_time := false;
    while i < 2_000_000_000 {
        acc ^= cast(u64) i;
        acc += 1;
        i += 1;
        if i % 10_000_000 == 0 {
            write_entire_file(PROGRESS, tprint("%", i));
            if seconds_since_init() - start > 30.0 { stopped_by_time = true; break; }
        }
    }
    elapsed := seconds_since_init() - start;
    write_entire_file(PROGRESS, tprint("% done % %", i, ifx stopped_by_time then "time" else "limit", cast(int) elapsed));
}
main :: () {}
