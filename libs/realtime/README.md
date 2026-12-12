# realtime

Lock-free building blocks for real-time code, in pure Jai: what an audio callback needs to talk to a GUI or a worker
thread without locking, waiting or allocating. It needs no C library, so it builds anywhere Jacket does, with only a
linker.

| Type | For | Who calls what | Progress |
|---|---|---|---|
| `Spsc_Ring(T)` | streams of `T`, such as samples: `push`/`pop` one, `write`/`read` slices, partially when short | one producer, one consumer | wait-free both sides |
| `Spsc_Queue` | messages up to a fixed size, such as events or commands: copied (`send`/`receive`) or in place (`begin_send`/`end_send`, `begin_receive`/`end_receive`) | one producer, one consumer | wait-free both sides |
| `Triple_Buffer(T)` | the latest value, such as GUI state to the audio thread: `write` or `begin_write`/`end_write`, then `read` | one writer, one reader | wait-free both sides |
| `Seqlock(T)` | small plain data one thread writes and others read whole, such as meters: `write`, `read`, `try_read` | one writer, any readers | writer wait-free; `try_read` wait-free, `read` lock-free |
| `Block_Pool` | fixed-size blocks: `alloc_block`/`free_block`, or `as_allocator(*pool)` as a Jai `Allocator` | any threads | lock-free |

```jai
#import "realtime";

ring: Spsc_Ring(float);
init(*ring, 4096);              // capacity rounded up to a power of two
defer close(*ring);

// producer thread
written := write(*ring, block);  // how many fit: all, a first part, or 0

// consumer thread (the audio callback)
got := read(*ring, output);      // how many were there, up to output.count
```

`Triple_Buffer` and `Seqlock` work from their zero value; the others take `init` and `close`. Parameter smoothing is
in [dsp](../dsp), not here.

## Quick start

```sh
jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello
jaic examples/producer_consumer.jai -import_dir .. -o -exe .build/producer_consumer && .build/producer_consumer
```

`producer_consumer` streams a sine wave from a producer thread through a ring, sends commands back through a queue,
publishes the producer's state through a triple buffer, and prints throughput for the ring and the queue.

A thread retrying on a full ring has to look for its stop signal between tries, as `examples/producer_thread.jai` does.
A consumer that has finished reads no more, so a retry loop that only looks at the ring never ends.
`tests/producer_stops_with_full_ring.jai` runs that thread against a full ring.

## Getting it into a project

1. Copy `libs/realtime/` into `modules/` beside your program. It needs nothing else.
2. Or `jaic main.jai -import_dir path/to/jai-libs/libs`.
3. Or `jacket dep add https://github.com/PowerUser64/jai-libs --name realtime --module libs/realtime`, then `jacket run`.

## Real-time contract

- `init` allocates once from `context.allocator`; `close` frees with the same allocator. Nothing else allocates,
  locks, waits, prints or calls the system, so everything except `init` and `close` is safe on an audio thread.
- `Block_Pool` never calls another allocator after `init`. When it runs out, or a request is larger than a block, it
  returns null and counts the refusal in `pool.refused`. `New` and `array_add` assert on null, so size the pool for
  the worst case or use `alloc` and check.
- Single-producer/single-consumer means each side is one thread at a time. Two producers need their own rings.
- Hot data written by different threads is kept at least `REALTIME_CACHE_LINE` (128) bytes apart, by padding rather
  than `#align`, so the structures can still be allocated with `New`.

## Memory orderings

The stdlib's `Atomics` module and the built-in `atomic_load`/`atomic_store`/`atomic_exchange`/`compare_and_swap` are
sequentially consistent only. This library uses the compiler's ordered intrinsics (`atomic_load_order` and friends,
declared privately in `atomics.jai`), which LLVM lowers to `ldar`/`stlr` on arm64 and to plain moves on x64. Every
atomic access has a comment with its ordering and the reason; in short (the note on the official compiler is below):

| Operation | Ordering | Why |
|---|---|---|
| Ring/queue producer publishes `head` | release | the slot writes become visible before the count that says they're filled |
| Ring/queue consumer reads `head` | acquire | pairs with that: it sees the slot contents |
| Ring/queue consumer publishes `tail` | release | it finished reading the slots before the producer may reuse them |
| Ring/queue producer reads `tail` | acquire | pairs with that: it doesn't overwrite a slot still being read |
| Either side reads its own counter | relaxed | only it writes it |
| Triple buffer exchange of the middle slot, both sides | acq_rel | release publishes this side's slot; acquire sees the other side's writes into (or finished reads of) the slot it gets |
| Triple buffer "is there something new" check | relaxed | only a hint; the exchange does the ordering |
| Seqlock writer: count odd, then each data word, then count even | relaxed, release per word, release | a reader that sees any word of a write also sees the odd count; one that sees the even count sees every word |
| Seqlock reader: count, each word, count again | acquire, acquire per word, relaxed | the acquires keep the second look after every word |
| Pool take (load head, CAS) | acquire, acquire | the block and its free-list link, written by whoever freed it, are visible |
| Pool give back (CAS) | release (relaxed on failure) | this thread's writes to the block happen before the next owner's |

**The official Jai compiler.** Those intrinsics exist only in Jacket. Elsewhere the library is built over the plain
`atomic_load`, `atomic_store`, `atomic_exchange`, `atomic_add` and `compare_and_swap`, which a small probe found in the
official compiler on linux-x64. On Jacket they are sequentially consistent, so stronger than anything in the table, and slower: on one x64 machine,
passing items through the ring one at a time took about four times as long, and in blocks of 256 about a fifth longer.
`tests/plain_atomics.jai` builds this variant on Jacket and runs the stress checks on it. What ordering the official
compiler gives these operations isn't known to us: if it's weaker than the table asks for, the library is wrong there.
All 28 tests that were tried there passed, in December 2026 on linux-x64, with those that pass ten million items between
threads. That doesn't settle it: a test can miss a wrong order, and x64 orders memory more strictly than arm64.

The pool's free list carries a 32-bit change count beside the head index, so a compare-and-swap can't succeed on a
list that changed and changed back (ABA). The seqlock stores its value as 8-byte words, each accessed atomically, so
readers never race with the writer even while they read a value they will throw away.

## Tests

`jacket test` runs 42 tests: single-threaded semantics (full and empty, wraparound at every offset, partial bulk
transfers, rounding, zero values, cache-line separation, allocator modes), multi-threaded stress with real threads,
doc examples, and mutants:

- 10^7 items through the ring one at a time, and 2 x 10^7 in random chunks against small rings, each checked for order
  and content, plus a checksum against n(n+1)/2.
- 10^7 messages of 1 to 16 bytes through the queue, every byte checked, mixing copied and in-place calls.
- 10^7 values through the triple buffer, the writer stamping its count into all 16 fields; a read with two counts, or
  a count going backwards, fails.
- 10^6 seqlock writes against three reader threads, checked the same way.
- The pool under eight contending threads plus a pair moving blocks through a ring: each holder stamps its blocks,
  so a block handed out twice shows; every block must come back.
- The pool never allocating after init: the allocator `init` uses is wrapped to count calls, and four threads then
  allocate, free, exhaust the pool, ask for too much and resize through `as_allocator`. Exactly one call for `init`,
  none after, one for `close`.

**Ways to fail.** `tests/mutants/` are golden programs that build the library deliberately broken
(`REALTIME_TEST_MUTANT`, a program parameter that is 0 otherwise) and pass only when the stress checks catch it:

| Mutant | Caught by |
|---|---|
| ring consumer hands a slot back before copying it out | ring stress: wrong values |
| triple buffer writer keeps writing the slot it just published | triple buffer stress: torn values |
| seqlock read skips the second look at the count | seqlock stress: torn values |
| pool free list without its ABA tag | pool stress: blocks handed out twice, list corrupted |
| empty pool falls back to the allocator `init` used | the counting allocator |

`tests/mutants/relaxed_orderings.jai` builds every acquire and release as relaxed and reports how many violations the
stress checks see. That one is a measurement, not a pass/fail test: on x64 the hardware keeps stores and loads in
order and there are none; CI runs it on every platform and prints the counts. On the linux-arm64
runner it caught 77 violations in its first run (stale or overwritten ring items, a corrupted queue message, a torn
seqlock read) while the correct build passed the same checks, so there CI requires it to catch at least one.

## License

MIT, as the rest of this repository. Written from the standard designs (Lamport's SPSC ring, the triple buffer,
seqlocks per Boehm's "Can Seqlocks Get Along with Programming Language Memory Models?", a Treiber free list with a
tag); no code was copied from anywhere.
