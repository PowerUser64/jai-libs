// A small plain-data `T` that one thread writes and any number of threads read whole, such as meter levels or a
// transport position from the audio thread. Writing is wait-free and never waits for readers, so the real-time
// thread should be the writer. A read retries while a write is under way; [try_read] makes one attempt instead.
// `T` must not hold pointers to memory the writer changes, since only the pointer is copied.
//
// It is a sequence lock: the writer makes a counter odd, writes, and makes it even again, and a reader that sees the
// same even count before and after copying knows nothing changed in between. The value is stored as 8-byte words,
// each read and written atomically, so there is no data race. The zero value is ready to use.
//
// ```jai
// Meters :: struct {
//     peak: float;
//     rms: float;
// }
// meters: Seqlock(Meters);
// write(*meters, .{ peak = 0.9, rms = 0.3 }); // audio thread
// now := read(*meters); // GUI thread
// assert(now.peak == 0.9 && now.rms == 0.3);
// ```
Seqlock :: struct(T: Type) {
    gap0: [REALTIME_CACHE_LINE] u8;
    // Even when no write is under way; it goes up by 2 with each write.
    sequence: u64;
    words: [WORDS] u64;
    gap1: [REALTIME_CACHE_LINE] u8;
    WORDS :: (size_of(T) + 7) / 8;
}

// Writer: stores `value`. Only one thread may write at a time.
write :: (lock: *Seqlock($T), value: T) {
    copy: [lock.WORDS] u64; // zeroed, so the padding bytes past size_of(T) are too
    memcpy(copy.data, *value, size_of(T));
    // Relaxed: only this thread writes `sequence`.
    s := atomic_load_order(*lock.sequence, RELAXED);
    // Relaxed, and still not reordered after the words: each word's store below is a release, and a release keeps
    // every earlier store, this one included, before it.
    atomic_store_order(*lock.sequence, s + 1, RELAXED);
    // Release for each word: a reader whose acquire load sees a word of this write then also sees the odd count
    // stored above, so its second look at `sequence` can't still find the even count it started with.
    for copy atomic_store_order(*lock.words[it_index], it, RELEASE);
    // Release: a reader whose first acquire load sees this even count also sees every word written before it.
    atomic_store_order(*lock.sequence, s + 2, RELEASE);
}

// Reader: makes one attempt at copying the value. Returns it and true, or a zero `T` and false when a write was under
// way. Wait-free.
try_read :: (lock: *Seqlock($T)) -> value: T, ok: bool {
    // Acquire, pairing with the release that ends a write: the words that write stored are visible below.
    before := atomic_load_order(*lock.sequence, ACQUIRE);
    zero: T;
    if before & 1 return zero, false;
    copy: [lock.WORDS] u64 = ---;
    // Acquire for each word: pairs with the word stores' release (see write), and keeps the second look at
    // `sequence` after every word is read.
    for *copy it.* = atomic_load_order(*lock.words[it_index], ACQUIRE);
    // Relaxed: the acquire loads above keep it in place.
    after := atomic_load_order(*lock.sequence, RELAXED);
    #if REALTIME_TEST_MUTANT != MUTANT_SEQLOCK_NO_RECHECK {
        if after != before return zero, false;
    }
    value: T = ---;
    memcpy(*value, copy.data, size_of(T));
    return value, true;
}

// Reader: copies the value, trying again while a write is under way. Lock-free, not wait-free: a writer that writes
// without pause could keep it trying, and the writer never waits for it.
read :: (lock: *Seqlock($T)) -> T {
    while true {
        value, ok := try_read(lock);
        if ok return value;
    }
    zero: T;
    return zero;
}
