#import "Basic";
#import "Extensions/Testing";
#import "realtime";
#import,dir "shared";

version_is_the_constant :: (t: *Test) {
    expect_equal(realtime_version(), REALTIME_VERSION);
} @test

ring_rounds_capacity_up_to_a_power_of_two :: (t: *Test) {
    for n: int.[1, 2, 3, 5, 1000, 1024, 1025] {
        ring: Spsc_Ring(u8);
        require(init(*ring, n));
        want := 1;
        while want < n want *= 2;
        expect_equal(ring.capacity, want);
        close(*ring);
        expect_equal(ring.capacity, 0);
    }
    ring: Spsc_Ring(u8);
    expect(!init(*ring, 0));
    expect(!init(*ring, -4));
    expect_equal(ring.capacity, 0);
    close(*ring);
    close(*ring);
} @test

ring_is_empty_then_full :: (t: *Test) {
    ring: Spsc_Ring(int);
    require(init(*ring, 4));
    defer close(*ring);
    expect_equal(read_available(*ring), 0);
    expect_equal(write_space(*ring), 4);
    _, ok := pop(*ring);
    expect(!ok);
    for 1..4 expect(push(*ring, it * 10));
    expect(!push(*ring, 50)); // full: refused, nothing changes
    expect_equal(read_available(*ring), 4);
    expect_equal(write_space(*ring), 0);
    expect_equal(write(*ring, .[1, 2]), 0);
    for 1..4 {
        value, ok := pop(*ring);
        expect(ok);
        expect_equal(value, it * 10);
    }
    _, ok = pop(*ring);
    expect(!ok);
    out: [3] int;
    expect_equal(read(*ring, out), 0);
} @test

ring_wraps_around :: (t: *Test) {
    // A capacity of 8 and 3 items at a time: the slots wrap on almost every step, at every offset.
    ring: Spsc_Ring(u32);
    require(init(*ring, 8));
    defer close(*ring);
    next: u32 = 0;
    want: u32 = 0;
    for round: 1..1000 {
        chunk: [3] u32;
        for *chunk {
            it.* = next;
            next += 1;
        }
        expect_equal(write(*ring, chunk), 3);
        out: [3] u32;
        expect_equal(read(*ring, out), 3);
        for out {
            expect_equal(it, want);
            want += 1;
        }
    }
    expect_equal(read_available(*ring), 0);
} @test

ring_transfers_partly_when_short :: (t: *Test) {
    ring: Spsc_Ring(int);
    require(init(*ring, 8));
    defer close(*ring);
    expect_equal(write(*ring, .[1, 2, 3, 4, 5, 6]), 6);
    expect_equal(write(*ring, .[7, 8, 9, 10]), 2); // only 2 fit
    expect_equal(write_space(*ring), 0);
    out: [5] int;
    expect_equal(read(*ring, out), 5); // only as many as `into` holds
    expect_equal(out, int.[1, 2, 3, 4, 5]);
    expect_equal(write(*ring, .[9, 10, 11, 12]), 4); // wraps: 3 at the end, 1 at the start
    big: [20] int;
    got := read(*ring, big); // only as many as are there
    expect_equal(got, 7);
    expect_equal(array_view(big, 0, got), int.[6, 7, 8, 9, 10, 11, 12]);
    expect_equal(write(*ring, .[]), 0);
    expect_equal(read(*ring, .[]), 0);
} @test

ring_copies_structs :: (t: *Test) {
    Event :: struct {
        frame: s32;
        note: u8;
        velocity: float;
    }
    ring: Spsc_Ring(Event);
    require(init(*ring, 2));
    defer close(*ring);
    expect(push(*ring, .{ frame = 12, note = 60, velocity = 0.5 }));
    event, ok := pop(*ring);
    expect(ok);
    expect_equal(event.frame, 12);
    expect_equal(event.note, 60);
    expect_equal(event.velocity, 0.5);
} @test

ring_keeps_the_two_sides_on_separate_cache_lines :: (t: *Test) {
    ring: Spsc_Ring(u8);
    head := cast(int) *ring.indices.head;
    tail := cast(int) *ring.indices.tail;
    capacity := cast(int) *ring.indices.capacity;
    expect(tail - head >= REALTIME_CACHE_LINE);
    expect(capacity - tail >= REALTIME_CACHE_LINE);
} @test

// 10^7 items one at a time, from a producer thread, each checked for order and content.
ring_passes_ten_million_items_between_threads :: (t: *Test) {
    result := ring_stress(10_000_000, capacity = 1024, max_chunk = 1);
    log(t, "push/pop: % items in % s, % M items/s", result.items, result.seconds, result.items / result.seconds / 1.0e6);
    expect_equal(result.errors, 0, result.first_error);
} @test @timeout(300)

// 10^7 items in chunks of 1 to 256 against a small ring, so writes and reads are often partial and wrap.
ring_passes_ten_million_items_in_chunks :: (t: *Test) {
    result := ring_stress(10_000_000, capacity = 64, max_chunk = 64);
    log(t, "write/read: % items in % s, % M items/s", result.items, result.seconds, result.items / result.seconds / 1.0e6);
    expect_equal(result.errors, 0, result.first_error);
    result = ring_stress(10_000_000, capacity = 4096, max_chunk = 256);
    log(t, "write/read: % items in % s, % M items/s", result.items, result.seconds, result.items / result.seconds / 1.0e6);
    expect_equal(result.errors, 0, result.first_error);
} @test @timeout(300)
