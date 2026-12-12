// The ordered atomics everything here is built on, and the index pair the two SPSC structures share.

// Bytes kept between data that different threads write, so they never share a cache line. Apple's arm64 cores have
// 128-byte lines and x64 cores fetch 64-byte lines in pairs, so 128 suits both. The gaps are padding rather than
// `#align`, so the structures keep an ordinary alignment and `New` can allocate them; with at least this many
// bytes between the last byte of one field and the first of the next, the two never share a line, wherever the
// structure starts.
REALTIME_CACHE_LINE :: 128;

#scope_module

// Atomics with a memory order. The last argument is a compile-time order, with the values of C11's memory_order (minus
// consume): RELAXED, ACQUIRE, RELEASE, ACQ_REL, SEQ_CST. A compare-exchange takes `success | failure << 4`, and returns
// whether it stored `value` and, if it didn't, a value the target held.
//
// Jacket has them as intrinsics. The official compiler isn't known to, so there they are the plain atomics, which take no
// order and which a probe found in it (one thread, 8-byte integers, linux-x64). `order` is the weakest order that is correct at each call, so a stronger one is
// correct too, and Jacket's plain atomics are SEQ_CST, the strongest. What order the official compiler's have is not
// documented where we can read it: see "Memory orderings" in the README. BUILD_OS is a name only Jacket declares.
//
// Atomics is imported here and not inside the #if, where only the second half needs it: an import there that adds names to this scope could add BUILD_OS, so the
// official compiler can't settle the #exists. That's how we read its errors from round 9 ("blocked by an inserter that could not complete").
#import "Atomics";

#if #exists(BUILD_OS) && REALTIME_TEST_MUTANT != VARIANT_PLAIN_ATOMICS {
    atomic_load_order :: (pointer: *$T, order: s64) -> T #intrinsic;
    atomic_store_order :: (pointer: *$T, value: T, order: s64) #intrinsic;
    atomic_exchange_order :: (pointer: *$T, value: T, order: s64) -> T #intrinsic;
    atomic_fetch_add_order :: (pointer: *$T, value: T, order: s64) -> T #intrinsic;
    atomic_compare_exchange_order :: (pointer: *$T, expected: T, value: T, orders: s64) -> (bool, T) #intrinsic;
    ORDERED_ATOMICS :: true;
} else {
    ORDERED_ATOMICS :: false;
    atomic_load_order :: inline (pointer: *$T, order: s64) -> T { return atomic_load(pointer); }
    atomic_store_order :: inline (pointer: *$T, value: T, order: s64) { atomic_store(pointer, value); }
    atomic_exchange_order :: inline (pointer: *$T, value: T, order: s64) -> T { return atomic_exchange(pointer, value); }
    atomic_fetch_add_order :: inline (pointer: *$T, value: T, order: s64) -> T { return atomic_add(pointer, value); }
    atomic_compare_exchange_order :: inline (pointer: *$T, expected: T, value: T, orders: s64) -> (bool, T) {
        stored := compare_and_swap(pointer, expected, value);
        if stored return true, expected;
        return false, atomic_load(pointer);
    }
}

// The deliberately broken variants the tests build (REALTIME_TEST_MUTANT in module.jai):
MUTANT_NONE :: 0;
MUTANT_RELAXED :: 1; // every acquire and release below becomes relaxed: only weakly ordered CPUs notice
MUTANT_EARLY_RELEASE :: 2; // the ring's consumer hands slots back before copying them out
MUTANT_TRIPLE_NO_SWAP :: 3; // the triple buffer's writer keeps writing the slot it just published
MUTANT_SEQLOCK_NO_RECHECK :: 4; // a seqlock read doesn't check the sequence again after copying
MUTANT_POOL_FALLBACK :: 5; // an empty pool falls back to the allocator init used
MUTANT_POOL_NO_TAG :: 6; // the pool's free list has no ABA tag
// Not broken: on Jacket, use the plain atomics the official compiler gets, so the tests cover them.
VARIANT_PLAIN_ATOMICS :: 7;

RELAXED :: 0;
SEQ_CST :: 4;

#if REALTIME_TEST_MUTANT == MUTANT_RELAXED {
    ACQUIRE :: 0;
    RELEASE :: 0;
    ACQ_REL :: 0;
} else {
    ACQUIRE :: 1;
    RELEASE :: 2;
    ACQ_REL :: 3;
}

// Orders for a compare-exchange: what it does when it succeeds, and when it fails.
cas_orders :: (success: s64, failure: s64) -> s64 #compile_time {
    return success | (failure << 4);
}

// The two counters of a single-producer/single-consumer ring of `capacity` slots, a power of two. `head` counts the
// slots ever filled and `tail` those ever emptied; a slot's index is the count masked by `capacity - 1`. They are
// 64 bits wide so they never wrap (2^64 slots at 10^10 a second is 58 years). Each side writes one counter and
// keeps a stale copy of the other's, which it refreshes only when the copy says there's no room (or nothing to
// read), so the common case touches no cache line the other side writes. Neither side ever waits for the other:
// each operation is a bounded number of steps, so both sides are wait-free.
Spsc_Indices :: struct {
    gap0: [REALTIME_CACHE_LINE] u8;
    // Written by the producer only.
    head: u64;
    tail_seen: u64; // the producer's last view of `tail`
    gap1: [REALTIME_CACHE_LINE] u8;
    // Written by the consumer only.
    tail: u64;
    head_seen: u64; // the consumer's last view of `head`
    gap2: [REALTIME_CACHE_LINE] u8;
    // Fixed by init.
    capacity: u64;
}

// Producer: how many slots, up to `wanted`, it may fill now, and the count `head` they start at.
producer_room :: inline (using indices: *Spsc_Indices, wanted: u64) -> (room: u64, start: u64) {
    // Relaxed: only this thread writes `head`, so it reads back its own last store.
    h := atomic_load_order(*head, RELAXED);
    room := capacity - (h - tail_seen);
    if room < wanted {
        // Acquire, pairing with the consumer's release in consumer_release: it finished copying out of every slot
        // below `tail` before it published `tail`, so those reads happen before the writes this thread is about to
        // make to the same slots. Without it a slot could be overwritten while the consumer still reads it.
        tail_seen = atomic_load_order(*tail, ACQUIRE);
        room = capacity - (h - tail_seen);
    }
    return room, h;
}

// Producer: hands the filled slots below `new_head` to the consumer.
producer_publish :: inline (using indices: *Spsc_Indices, new_head: u64) {
    // Release, pairing with the consumer's acquire in consumer_ready: the writes into the slots happen before the
    // store that says they're filled, so a consumer that sees the new `head` sees their contents. Without it the
    // consumer could read a slot before the data in it arrives (on arm64 the stores can become visible out of order).
    atomic_store_order(*head, new_head, RELEASE);
}

// Consumer: how many filled slots, up to `wanted`, it may read now, and the count `tail` they start at.
consumer_ready :: inline (using indices: *Spsc_Indices, wanted: u64) -> (ready: u64, start: u64) {
    // Relaxed: only this thread writes `tail`.
    t := atomic_load_order(*tail, RELAXED);
    ready := head_seen - t;
    if ready < wanted {
        // Acquire, pairing with producer_publish's release: see there.
        head_seen = atomic_load_order(*head, ACQUIRE);
        ready = head_seen - t;
    }
    return ready, t;
}

// Consumer: hands the slots below `new_tail`, now read, back to the producer.
consumer_release :: inline (using indices: *Spsc_Indices, new_tail: u64) {
    // Release, pairing with producer_room's acquire: the reads out of the slots happen before the producer may
    // reuse them.
    atomic_store_order(*tail, new_tail, RELEASE);
}

// A slot count rounded up to a power of two, or 0 when `n` is out of range.
power_of_two_at_least :: (n: int) -> u64 {
    if n <= 0 || n > (1 << 40) return 0;
    p: u64 = 1;
    while p < cast(u64) n p <<= 1;
    return p;
}

// `n` rounded up to a multiple of `alignment`, a power of two.
align_up :: inline (n: int, alignment: int) -> int {
    return (n + alignment - 1) & ~(alignment - 1);
}
