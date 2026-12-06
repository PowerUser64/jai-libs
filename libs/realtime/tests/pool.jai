#import "Basic";
#import "Extensions/Testing";
#import "realtime";
#import,dir "shared";

pool_hands_out_every_block_once :: (t: *Test) {
    pool: Block_Pool;
    require(init(*pool, block_size = 24, block_count = 5, alignment = 32));
    defer close(*pool);
    expect_equal(pool.block_size, 32);
    blocks: [5] *void;
    for *blocks {
        it.* = alloc_block(*pool);
        require(it.* != null);
        expect_equal(cast(int) it.* % 32, 0);
        expect(owns(*pool, it.*));
    }
    expect_null(alloc_block(*pool));
    // All different and inside the pool.
    for i: 0..4 for j : i + 1..4 expect(blocks[i] != blocks[j]);
    expect(!owns(*pool, cast(*u8) blocks[0] + 1));
    x: int;
    expect(!owns(*pool, *x));
    free_block(*pool, blocks[2]);
    again := alloc_block(*pool);
    expect(again == blocks[2]);
    for blocks free_block(*pool, it);
    free_block(*pool, null);
} @test

pool_rejects_bad_sizes :: (t: *Test) {
    pool: Block_Pool;
    expect(!init(*pool, block_size = 0, block_count = 4));
    expect(!init(*pool, block_size = 8, block_count = 0));
    expect(!init(*pool, block_size = 8, block_count = 4, alignment = 24));
    expect_equal(pool.block_count, 0);
    close(*pool);
    close(*pool);
} @test

pool_works_as_an_allocator :: (t: *Test) {
    pool: Block_Pool;
    require(init(*pool, block_size = 64, block_count = 3));
    defer close(*pool);
    a := as_allocator(*pool);
    p := alloc(64,, a);
    expect(owns(*pool, p));
    expect(realloc(p, 48, 64,, a) == p); // shrinking keeps the block
    expect_null(realloc(p, 65, 64,, a)); // growing past a block is refused
    expect_null(alloc(65,, a));
    expect_equal(pool.refused, 2);
    free(p,, a);
    numbers: [..] u32;
    numbers.allocator = a;
    for 1..8 array_add(*numbers, cast(u32) it);
    expect(owns(*pool, numbers.data));
    expect_equal(numbers[7], 8);
    array_free(numbers);
    // Three blocks, then refusal.
    q: [3] *void;
    for *q it.* = alloc(1,, a);
    for q expect(it != null);
    expect_null(alloc(1,, a));
    for q free(it,, a);
    name: string;
    caps := cast(Allocator_Caps) cast(u64) a.proc(.CAPS, 0, 0, *name, a.data);
    expect(caps & .MULTIPLE_THREADS != 0);
    expect_equal(name, "realtime.Block_Pool");
} @test

// The allocator `init` used is wrapped to count calls. Four threads then allocate and free through the pool,
// exhaust it, ask it for too much, and grow arrays in it: none of that may reach the wrapped allocator.
pool_never_allocates_after_init :: (t: *Test) {
    after_init, by_init, by_close := pool_calls_after_init();
    expect_equal(by_init, 1);
    expect_equal(after_init, 0);
    expect_equal(by_close, 1);
} @test @timeout(300)

// Eight threads contend for 16 blocks, stamping each block they hold, while a pair of threads passes blocks from
// one to the other through a ring. No block may be handed to two holders at once, and all must come back.
pool_survives_contention :: (t: *Test) {
    result := pool_stress(threads = 8, rounds = 500_000);
    log(t, "pool: % operations in % s", result.items, result.seconds);
    expect_equal(result.errors, 0, result.first_error);
} @test @timeout(300)
