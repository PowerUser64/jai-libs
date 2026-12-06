// Fixed-size blocks for a real-time thread, taken from memory set aside once by `init`. Taking and giving back a
// block is lock-free and safe from any number of threads at once, so one thread may allocate what another frees.
// After `init` it never calls another allocator, the system or a lock: when it runs out it returns null.
//
// Use it directly ([alloc_block], [free_block]) or as `context.allocator` through [as_allocator], where allocations
// of up to `block_size` bytes succeed while blocks last and larger ones return null.
//
// ```jai
// pool: Block_Pool;
// assert(init(*pool, block_size = 64, block_count = 2));
// defer close(*pool);
// a := alloc_block(*pool);
// b := alloc_block(*pool);
// assert(a && b && !alloc_block(*pool)); // both blocks taken
// free_block(*pool, a);
// x := New(u64,, as_allocator(*pool)); // reuses a's block
// assert(cast(*void) x == a);
// free(x,, as_allocator(*pool));
// free_block(*pool, b);
// ```
Block_Pool :: struct {
    // Bytes in a block, rounded up to the alignment, and how many blocks there are. Both 0 before init.
    block_size: int;
    block_count: int;
    // Allocations [as_allocator] refused: too large, or none left. Counted, not stored per caller.
    refused: s64;

    // The free list: the first free block's index in the low 32 bits, and a count of changes in the high 32, so a
    // compare-and-swap fails if the list changed and changed back since it was read (the ABA problem).
    gap0: [REALTIME_CACHE_LINE] u8;
    head: u64;
    gap1: [REALTIME_CACHE_LINE] u8;

    blocks: *u8;
    next: *u32; // per block, the next free block's index
    memory: *void;
    allocator: Allocator;
}

// Sets aside `block_count` blocks of `block_size` bytes, each starting at a multiple of `alignment` (a power of two),
// in one allocation from `context.allocator`. Returns false, leaving the pool zero, when a size is out of range
// (`block_count` up to 2^32 - 2) or the allocation fails.
init :: (pool: *Block_Pool, block_size: int, block_count: int, alignment := 16) -> ok: bool {
    if block_size <= 0 || block_count <= 0 || block_count >= cast(int) NIL return false;
    if alignment <= 0 || (alignment & (alignment - 1)) != 0 return false;
    stride := align_up(block_size, alignment);
    if stride > (1 << 40) / block_count return false;
    memory := alloc(stride * block_count + alignment + block_count * size_of(u32));
    if !memory return false;
    pool.* = .{};
    pool.memory = memory;
    pool.blocks = cast(*u8) align_up(cast(int) memory, alignment);
    pool.next = cast(*u32) (pool.blocks + stride * block_count);
    pool.block_size = stride;
    pool.block_count = block_count;
    pool.allocator = context.allocator;
    for 0..block_count - 2 pool.next[it] = cast(u32) (it + 1);
    pool.next[block_count - 1] = NIL;
    pool.head = 0; // block 0, tag 0
    return true;
} @Opens

// Gives the pool's memory back to the allocator `init` used and zeroes it. Safe on a zero pool and twice. No thread
// may be using it, and every block becomes invalid.
close :: (pool: *Block_Pool) {
    if pool.memory {
        push_allocator(pool.allocator);
        free(pool.memory);
    }
    pool.* = .{};
}

// Takes a free block, of `block_size` bytes, or returns null when none is left. The block holds whatever it last
// held. Lock-free.
alloc_block :: (pool: *Block_Pool) -> *void {
    assert(pool.memory != null, "realtime.alloc_block: the pool has no blocks; call init first");
    // Acquire, pairing with the release in free_block: the thread that freed the block finished with it, and wrote
    // its `next`, before the store that put it at the head; this thread sees both.
    old := atomic_load_order(*pool.head, ACQUIRE);
    while true {
        index := old & 0xFFFF_FFFF;
        if index == NIL {
            #if REALTIME_TEST_MUTANT == MUTANT_POOL_FALLBACK return alloc(pool.block_size,, pool.allocator);
            return null;
        }
        // Relaxed: the acquire above already makes it visible. It may be stale if another thread took the block
        // meanwhile; then `head` changed and the exchange below fails.
        after := atomic_load_order(*pool.next[index], RELAXED);
        new := (next_tag(old) << 32) | after;
        // Acquire on success, as for the first load: this thread now owns the block. Acquire on failure too, since
        // the value it returns is used like that load's.
        ok, seen := atomic_compare_exchange_order(*pool.head, old, new, #run cas_orders(ACQUIRE, ACQUIRE));
        if ok return pool.blocks + cast(int) index * pool.block_size;
        old = seen;
    }
    return null;
}

// Gives a block from [alloc_block] back. Null does nothing. Lock-free.
free_block :: (pool: *Block_Pool, block: *void) {
    if !block return;
    index := block_index(pool, block);
    assert(index >= 0, "realtime.free_block: % is not a block of this pool", block);
    // Relaxed: only a first guess; the exchange checks it.
    old := atomic_load_order(*pool.head, RELAXED);
    while true {
        // Relaxed: the release below publishes it.
        atomic_store_order(*pool.next[index], cast(u32) (old & 0xFFFF_FFFF), RELAXED);
        new := (next_tag(old) << 32) | cast(u64) index;
        // Release on success: this thread's writes to the block and its `next` happen before a thread that takes it
        // sees it at the head. Relaxed on failure: nothing was published, and it tries again.
        ok, seen := atomic_compare_exchange_order(*pool.head, old, new, #run cas_orders(RELEASE, RELAXED));
        if ok return;
        old = seen;
    }
}

// Whether `memory` is the start of one of this pool's blocks.
owns :: (pool: *Block_Pool, memory: *void) -> bool {
    return block_index(pool, memory) >= 0;
} @UseResult

// An `Allocator` taking memory from `pool`, for `context.allocator` or a `,, ` argument. Allocating up to
// `block_size` bytes takes a block, or returns null (and counts it in `refused`) when none is left; larger requests
// return null. Resizing within `block_size` keeps the block, and freeing gives it back. It never calls another
// allocator. `pool` must outlive everything allocated from it.
as_allocator :: (pool: *Block_Pool) -> Allocator {
    return .{ block_pool_allocator_proc, pool };
} @UseResult

// The procedure behind [as_allocator], with the pool as `allocator_data`.
block_pool_allocator_proc :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, allocator_data: *void) -> *void {
    pool := cast(*Block_Pool) allocator_data;
    if mode == {
        case .ALLOCATE;
            return take(pool, size);
        case .RESIZE;
            if !old_memory return take(pool, size);
            if size <= pool.block_size return old_memory;
            atomic_fetch_add_order(*pool.refused, 1, RELAXED);
            return null;
        case .FREE;
            free_block(pool, old_memory);
            return null;
        case .IS_THIS_YOURS;
            return ifx block_index(pool, old_memory) >= 0 then cast(*void) 1 else null;
        case .CAPS;
            if old_memory {
                name := cast(*string) old_memory;
                name.* = "realtime.Block_Pool";
            }
            caps := Allocator_Caps.MULTIPLE_THREADS | .FREE | .IS_THIS_YOURS;
            return cast(*void) cast(u64) caps;
    }
    return null;
}

#scope_file

NIL :: 0xFFFF_FFFF;

next_tag :: inline (word: u64) -> u64 {
    #if REALTIME_TEST_MUTANT == MUTANT_POOL_NO_TAG return 0;
    return ((word >> 32) + 1) & 0xFFFF_FFFF;
}

take :: (pool: *Block_Pool, size: s64) -> *void {
    block: *void;
    if size <= pool.block_size block = alloc_block(pool);
    // Relaxed: a statistic, with nothing ordered by it.
    if !block atomic_fetch_add_order(*pool.refused, 1, RELAXED);
    return block;
}

// The index of the block starting at `memory`, or -1.
block_index :: (pool: *Block_Pool, memory: *void) -> int {
    if !pool.blocks || !memory return -1;
    offset := cast(int) (cast(*u8) memory - pool.blocks);
    if offset < 0 || offset >= pool.block_size * pool.block_count || offset % pool.block_size != 0 return -1;
    return offset / pool.block_size;
}
