// realtime: lock-free building blocks for real-time threads, such as an audio callback talking to a GUI or a worker.
//
// - [Spsc_Ring]: a typed single-producer/single-consumer ring buffer with bulk reads and writes, for sample streams.
// - [Spsc_Queue]: a single-producer/single-consumer queue of messages up to a fixed size, filled in place or copied.
// - [Triple_Buffer]: hands the latest value from one writer to one reader, such as GUI state to the audio thread.
// - [Seqlock]: a small plain-data value one thread writes and others read whole, such as meter levels.
// - [Block_Pool]: fixed-size blocks, also usable as an `Allocator`, that never calls another allocator after `init`.
//
// ```jai
// ring: Spsc_Ring(float);
// init(*ring, 1024);
// defer close(*ring);
// written := write(*ring, .[1, 2, 3]);
// out: [4] float;
// got := read(*ring, out);
// assert(written == 3 && got == 3 && out[2] == 3);
// ```
//
// Memory: `init` allocates from `context.allocator` once, and `close` frees with the same allocator. Nothing else
// allocates, locks, waits or calls the system, so every other procedure is safe on an audio thread. Of the
// producer/consumer pairs, each side must be called from one thread at a time; the README says which side is which.
//
// Memory orderings are written out per operation, with the reason, beside each atomic access. They use the compiler's
// ordered atomic intrinsics (`atomic_load_order` and friends, declared in atomics.jai), because the stdlib's Atomics
// module offers only sequentially consistent operations. A compiler without those intrinsics gets the stdlib's: see
// "Memory orderings" in the README.

// test: skip_on(.WASM, reason = "needs threads")

// REALTIME_TEST_MUTANT is for this library's own tests, which build deliberately broken variants to show that the
// stress tests catch them. Leave it at 0. The values are listed in atomics.jai.
#module_parameters ()(REALTIME_TEST_MUTANT := 0);

#import "Basic";

REALTIME_VERSION :: "0.1.0";

// This library's version, as text. Static.
//
// ```jai
// assert(realtime_version() == REALTIME_VERSION);
// ```
realtime_version :: () -> string {
    return REALTIME_VERSION;
} @UseResult

#load "atomics.jai";
#load "ring.jai";
#load "queue.jai";
#load "triple_buffer.jai";
#load "seqlock.jai";
#load "pool.jai";

// For the programs in tests that build a variant, to check that they got the atomics they are about.
#if REALTIME_TEST_MUTANT != MUTANT_NONE {
    REALTIME_TEST_ORDERED_ATOMICS :: ORDERED_ATOMICS;
}
