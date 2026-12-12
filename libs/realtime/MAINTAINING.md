# Maintaining realtime

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [libs/realtime in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/realtime). Packages leave out `tools/` and `tests/`.

`jacket test`, from this folder, runs everything below. [MEMORY_ORDERINGS.md](MEMORY_ORDERINGS.md) explains the atomics.

## The tests

On one thread: full and empty, wrapping round at every offset, partial transfers, rounding, zero values, the distance between cache lines, and the allocator's modes. On several:

| What | How it's checked |
|---|---|
| The ring | 10 million items one at a time, and 20 million in random pieces through small rings. Order, content and a checksum |
| The queue | 10 million messages of 1 to 16 bytes, copied and in place. Every byte |
| The triple buffer | 10 million values, the writer's count in all 16 fields. Two different counts in one value, or a count that goes back, fails |
| The seqlock | 1 million writes against three readers, checked the same way |
| The pool | Eight threads at once, and two that pass blocks through a ring. Each owner stamps its blocks, so one that's given out twice shows. Every block must come back |
| The pool's allocator | Wrapped to count calls: one for `init`, one for `close`, and none between, while four threads use the pool up and ask for too much |
| A producer facing a full ring | It stops when it's told to (`tests/producer_stops_with_full_ring.jai`) |

## Versions that are broken on purpose

`tests/mutants/` builds the library with `REALTIME_TEST_MUTANT` set, and each passes only if the stress tests catch the mistake:

| Mistake | What shows it |
|---|---|
| The ring's consumer gives a slot back before it has copied it | Wrong values |
| The triple buffer's writer keeps writing to the slot that it published | Torn values |
| The seqlock's reader doesn't look at the count again | Torn values |
| The pool's free list has no tag | Blocks given out twice |
| An empty pool asks the allocator | The count of calls |

`tests/mutants/relaxed_orderings.jai` makes every acquire and release relaxed, and counts what goes wrong. On x64 that's nothing, because of how the processor works. On linux-arm64 in CI it caught 77 violations the first time, where the correct version passed, and CI requires at least one there.
