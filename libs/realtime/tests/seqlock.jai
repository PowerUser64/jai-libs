#import "Basic";
#import "Extensions/Testing";
#import "realtime";
#import,dir "shared";

seqlock_works_from_zero :: (t: *Test) {
    lock: Seqlock(Stamped);
    value := read(*lock);
    expect_equal(value.fields[3], 0);
    _, ok := try_read(*lock);
    expect(ok);
    expect_equal(lock.sequence, 0);
} @test

seqlock_reads_what_was_written :: (t: *Test) {
    Odd :: struct {
        a: u8;
        b: float64;
        c: u16;
    } // not a multiple of 8 bytes
    lock: Seqlock(Odd);
    for 1..5 {
        write(*lock, .{ a = cast(u8) it, b = it * 0.5, c = cast(u16) (it * 1000) });
        value := read(*lock);
        expect_equal(value.a, cast(u8) it);
        expect_equal(value.b, it * 0.5);
        expect_equal(value.c, cast(u16) (it * 1000));
    }
    expect_equal(lock.sequence, 10);
} @test

seqlock_try_read_fails_during_a_write :: (t: *Test) {
    lock: Seqlock(u64);
    write(*lock, 5);
    lock.sequence += 1; // as if a write were under way
    _, ok := try_read(*lock);
    expect(!ok);
    lock.sequence += 1;
    value, ok2 := try_read(*lock);
    expect(ok2);
    expect_equal(value, 5);
} @test

// A writer thread stores 10^6 stamped values while three threads read; no read may mix two of them.
seqlock_never_tears :: (t: *Test) {
    result := seqlock_stress(1_000_000, readers = 3);
    log(t, "seqlock: % reads in % s", result.items, result.seconds);
    expect_equal(result.errors, 0, result.first_error);
} @test @timeout(300)
