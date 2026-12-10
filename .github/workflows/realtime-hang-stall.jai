// Measures what threads get from this machine: each of N threads spins on the clock for a few seconds and records how
// often, and for how long, it stopped running. Also how much work N threads get done compared with one.
#import "Basic";
#import "Thread";

Job :: struct {
    gaps_100us: s64;
    gaps_1ms: s64;
    longest_ns: s64;
    loops: s64;
    seconds: s64;
}

spin :: (thread: *Thread) -> s64 {
    job := cast(*Job) thread.data;
    begin := current_time_monotonic();
    last := begin;
    finish := begin + seconds_to_apollo(job.seconds);
    while true {
        now := current_time_monotonic();
        if now >= finish break;
        gap := to_nanoseconds(now - last);
        if gap > 100_000 job.gaps_100us += 1;
        if gap > 1_000_000 job.gaps_1ms += 1;
        if gap > job.longest_ns job.longest_ns = gap;
        job.loops += 1;
        last = now;
    }
    return 0;
}

main :: () {
    single: s64;
    for n: s32.[1, 2, 3, 4, 8] {
        jobs := NewArray(n, Job);
        threads := NewArray(n, Thread);
        for *threads {
            jobs[it_index].seconds = 3;
            thread_init(it, spin);
            it.data = *jobs[it_index];
        }
        for *threads thread_start(it);
        for *threads { thread_is_done(it, -1); thread_deinit(it); }
        loops, gaps, gaps_ms, longest: s64;
        for jobs {
            loops += it.loops;
            gaps += it.gaps_100us;
            gaps_ms += it.gaps_1ms;
            longest = max(longest, it.longest_ns);
        }
        if n == 1 single = loops;
        print("STALL threads=% work=%x stops_over_100us=% stops_over_1ms=% longest_ms=%\n", n,
              formatFloat(cast(float64) loops / single, trailing_width = 2), gaps, gaps_ms, longest / 1_000_000);
    }
}
