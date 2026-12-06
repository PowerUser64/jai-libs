#import "Basic";
#import "Extensions/Testing";
#import "realtime";
#import,dir "shared";

triple_buffer_works_from_zero :: (t: *Test) {
    buffer: Triple_Buffer(int);
    value, fresh := read(*buffer);
    expect(!fresh);
    expect_equal(value.*, 0);
    write(*buffer, 1);
    value, fresh = read(*buffer);
    expect(fresh);
    expect_equal(value.*, 1);
    value, fresh = read(*buffer);
    expect(!fresh);
    expect_equal(value.*, 1);
} @test

triple_buffer_gives_the_latest_and_skips_the_rest :: (t: *Test) {
    buffer: Triple_Buffer(int);
    init(*buffer, -1);
    value, fresh := read(*buffer);
    expect(!fresh);
    expect_equal(value.*, -1);
    for 1..10 write(*buffer, it);
    value, fresh = read(*buffer);
    expect(fresh);
    expect_equal(value.*, 10);
    // The value read stays put while the writer goes on.
    held := value;
    for 11..20 write(*buffer, it);
    expect_equal(held.*, 10);
    value, fresh = read(*buffer);
    expect_equal(value.*, 20);
} @test

triple_buffer_writes_in_place :: (t: *Test) {
    State :: struct {
        gain: float;
        cutoff: float;
    }
    buffer: Triple_Buffer(State);
    seen: [3] bool;
    for round: 1..30 {
        slot := begin_write(*buffer);
        slot.* = .{ gain = cast(float) round, cutoff = cast(float) round * 100 };
        end_write(*buffer);
        value, fresh := read(*buffer);
        expect(fresh);
        expect_equal(value.gain, cast(float) round);
        expect_equal(value.cutoff, cast(float) round * 100);
        index := (cast(int) value - cast(int) *buffer.slots[0]) / size_of(Triple_Slot(State));
        seen[index] = true;
    }
    expect_equal(seen, bool.[true, true, true]); // all three slots took turns
} @test

triple_buffer_slots_are_on_separate_cache_lines :: (t: *Test) {
    buffer: Triple_Buffer(u8);
    expect(cast(int) *buffer.slots[1] - cast(int) *buffer.slots[0] >= REALTIME_CACHE_LINE);
    expect(cast(int) *buffer.back - cast(int) *buffer.middle >= REALTIME_CACHE_LINE);
    expect(cast(int) *buffer.front - cast(int) *buffer.back >= REALTIME_CACHE_LINE);
} @test

// A writer thread stamps a count into all 16 fields of 10^7 values; the reader must never see two counts at once.
triple_buffer_never_tears :: (t: *Test) {
    result := triple_buffer_stress(10_000_000);
    log(t, "triple buffer: % reads in % s", result.items, result.seconds);
    expect_equal(result.errors, 0, result.first_error);
    expect(result.items > 1000);
} @test @timeout(300)
