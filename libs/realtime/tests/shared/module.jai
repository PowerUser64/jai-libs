// Multi-threaded stress checks shared by the unit tests (which expect them to find nothing) and the mutant programs
// in tests/mutants (which build the library deliberately broken and expect them to find something). Each check runs
// real threads and returns how many violations it saw.

#import "Basic";
#import "Thread";
#import "Atomics";
#import "realtime";

// What a stress run saw.
Stress_Result :: struct {
    items: s64; // items, values or operations checked
    errors: s64; // violations: out of order, torn, corrupted, wrong checksum, or a block handed out twice
    seconds: float64;
    first_error: string; // what the first violation was; never freed
}

// Items through a ring. `value` counts up from 1, and `check` is derived from it, so a slot read before its data
// arrived (or after it was overwritten) shows as a wrong value, a wrong check, or both.
Ring_Item :: struct {
    value: u64;
    check: u64;
}

item_check :: inline (value: u64) -> u64 {
    return (value * 0x9E37_79B9_7F4A_7C15) ^ 0xD1B5_4A32_D192_ED03;
}

// Sends `total` items through a ring of `capacity` slots from a producer thread to this thread. When `max_chunk` is
// 1 it uses push and pop; otherwise write and read, with chunk sizes varying from 1 to `max_chunk`. Checks every
// item's order and check word, and a checksum of all values against the closed form.
ring_stress :: (total: s64, capacity: int, max_chunk: int) -> Stress_Result {
    ring: Spsc_Ring(Ring_Item);
    assert(init(*ring, capacity));
    defer close(*ring);

    shared := Ring_Job.{ ring = *ring, total = total, max_chunk = max_chunk };
    producer: Thread;
    assert(thread_init(*producer, ring_producer));
    producer.data = *shared;

    result: Stress_Result;
    buffer := NewArray(max_chunk, Ring_Item);
    defer array_free(buffer);
    expected: u64 = 1;
    sum: u64;
    random := cast(u64) 12345;
    started := current_time_monotonic();
    thread_start(*producer);
    while expected <= cast(u64) total {
        if max_chunk == 1 {
            item, ok := pop(*ring);
            if !ok continue;
            check_item(*result, item, expected);
            sum += item.value;
            expected += 1;
        } else {
            random = step(random);
            want := 1 + cast(int) (random % cast(u64) max_chunk);
            view := array_view(buffer, 0, want);
            got := read(*ring, view);
            for 0..got - 1 {
                check_item(*result, buffer[it], expected);
                sum += buffer[it].value;
                expected += 1;
            }
        }
    }
    result.seconds, _ = to_float64_seconds(current_time_monotonic() - started);
    thread_is_done(*producer, -1);
    thread_deinit(*producer);
    result.items = total;
    n := cast(u64) total;
    if sum != n * (n + 1) / 2 note(*result, tprint("checksum % is not n(n+1)/2 = %", sum, n * (n + 1) / 2));
    if read_available(*ring) != 0 note(*result, "items left over in the ring");
    return result;
}

// Sends `total` messages of varying length (1 to 16 bytes, each byte derived from the message's number) through a
// queue from a producer thread to this thread, alternating copied and in-place sends and receives.
queue_stress :: (total: s64, capacity: int) -> Stress_Result {
    queue: Spsc_Queue;
    assert(init(*queue, message_size = 16, capacity = capacity));
    defer close(*queue);
    // With the orderings relaxed on purpose (mutants/relaxed_orderings.jai), a message can show before its length does. The
    // first time round the queue that length is whatever the allocator left, and copying that many bytes can crash. No
    // message has 0 bytes, so a 0 is counted as a violation below instead.
    memset(queue.lengths, 0, queue.capacity * size_of(u32));

    shared := Queue_Job.{ queue = *queue, total = total };
    producer: Thread;
    assert(thread_init(*producer, queue_producer));
    producer.data = *shared;

    result: Stress_Result;
    buffer: [16] u8;
    expected: u64 = 1;
    started := current_time_monotonic();
    thread_start(*producer);
    while expected <= cast(u64) total {
        message: [] u8;
        ok: bool;
        in_place := (expected & 1) == 0;
        if in_place message, ok = begin_receive(*queue);
        else message, ok = receive(*queue, buffer);
        if !ok continue;
        length := message_length(expected);
        if message.count != length note(*result, tprint("message % has % bytes, not %", expected, message.count, length));
        else for message if it != message_byte(expected, it_index) {
            note(*result, tprint("message % byte % is %, not %", expected, it_index, it, message_byte(expected, it_index)));
            break;
        }
        if in_place end_receive(*queue);
        expected += 1;
    }
    result.seconds, _ = to_float64_seconds(current_time_monotonic() - started);
    thread_is_done(*producer, -1);
    thread_deinit(*producer);
    result.items = total;
    return result;
}

// A value every field of which the writer stamps with the same count, so a read that mixes two writes shows.
Stamped :: struct {
    fields: [16] u64;
}

// A writer thread publishes `total` stamped values through a triple buffer while this thread reads as fast as it
// can. Checks that no value read is torn and that counts never go backwards.
triple_buffer_stress :: (total: s64) -> Stress_Result {
    buffer: *Triple_Buffer(Stamped) = New(Triple_Buffer(Stamped));
    defer free(buffer);

    shared := Triple_Job.{ buffer = buffer, total = total };
    writer: Thread;
    assert(thread_init(*writer, triple_writer));
    writer.data = *shared;

    result: Stress_Result;
    last: u64;
    started := current_time_monotonic();
    thread_start(*writer);
    while last < cast(u64) total {
        value, fresh := read(buffer);
        result.items += 1;
        count := value.fields[0];
        for value.fields if it != count {
            note(*result, tprint("torn: field % is % while field 0 is %", it_index, it, count));
            break;
        }
        if count < last note(*result, tprint("went backwards from % to %", last, count));
        if fresh && count == last && count != 0 note(*result, tprint("value % read as new twice", count));
        last = count;
    }
    result.seconds, _ = to_float64_seconds(current_time_monotonic() - started);
    thread_is_done(*writer, -1);
    thread_deinit(*writer);
    return result;
}

// A writer thread stores `total` stamped values in a seqlock while `readers` threads read; as triple_buffer_stress.
seqlock_stress :: (total: s64, readers: int) -> Stress_Result {
    lock: *Seqlock(Stamped) = New(Seqlock(Stamped));
    defer free(lock);

    job := Seqlock_Job.{ lock = lock, total = total };
    threads := NewArray(readers + 1, Thread);
    defer array_free(threads);
    results := NewArray(readers, Stress_Result);
    defer array_free(results);
    jobs := NewArray(readers, Seqlock_Reader);
    defer array_free(jobs);

    assert(thread_init(*threads[0], seqlock_writer));
    threads[0].data = *job;
    for 0..readers - 1 {
        jobs[it] = .{ job = *job, result = *results[it] };
        assert(thread_init(*threads[it + 1], seqlock_reader));
        threads[it + 1].data = *jobs[it];
    }
    started := current_time_monotonic();
    for *threads thread_start(it);
    for *threads thread_is_done(it, -1);
    result: Stress_Result;
    result.seconds, _ = to_float64_seconds(current_time_monotonic() - started);
    for *threads thread_deinit(it);
    for results {
        result.items += it.items;
        result.errors += it.errors;
        if !result.first_error result.first_error = it.first_error;
    }
    return result;
}

// `threads` threads each take, stamp, check and give back blocks `rounds` times, holding up to 4 at once, from a
// pool smaller than they could hold together, so they contend for the free list and run it dry. A block handed out
// twice shows as a stamp overwritten by another thread. With `cross_thread`, one more pair of threads moves blocks:
// one allocates and passes them through a ring, and the other frees them.
pool_stress :: (threads: int, rounds: s64) -> Stress_Result {
    pool: Block_Pool;
    assert(init(*pool, block_size = 64, block_count = threads * 2));
    defer close(*pool);

    workers := NewArray(threads + 2, Thread);
    defer array_free(workers);
    jobs := NewArray(threads, Pool_Worker);
    defer array_free(jobs);
    results := NewArray(threads + 1, Stress_Result);
    defer array_free(results);

    ring: Spsc_Ring(*void);
    assert(init(*ring, 16));
    defer close(*ring);
    mover := Pool_Mover.{ pool = *pool, ring = *ring, rounds = rounds, result = *results[threads] };

    for 0..threads - 1 {
        jobs[it] = .{ pool = *pool, id = cast(u64) it + 1, rounds = rounds, result = *results[it] };
        assert(thread_init(*workers[it], pool_worker));
        workers[it].data = *jobs[it];
    }
    assert(thread_init(*workers[threads], pool_mover_allocate));
    assert(thread_init(*workers[threads + 1], pool_mover_free));
    workers[threads].data = *mover;
    workers[threads + 1].data = *mover;

    started := current_time_monotonic();
    for *workers thread_start(it);
    for *workers thread_is_done(it, -1);
    result: Stress_Result;
    result.seconds, _ = to_float64_seconds(current_time_monotonic() - started);
    for *workers thread_deinit(it);
    for results {
        result.items += it.items;
        result.errors += it.errors;
        if !result.first_error result.first_error = it.first_error;
    }
    // Every block must be back: take them all, and no more.
    taken: [..] *void;
    taken.allocator = temp;
    while taken.count <= pool.block_count {
        b := alloc_block(*pool);
        if !b break;
        array_add(*taken, b);
    }
    if taken.count != pool.block_count note(*result, tprint("% of % blocks came back", taken.count, pool.block_count));
    if taken.count <= pool.block_count for taken free_block(*pool, it);
    return result;
}

// Wraps another allocator and counts the calls that allocate, resize or free.
Counting_Allocator :: struct {
    parent: Allocator;
    calls: s64;
}

counting_allocator_proc :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, allocator_data: *void) -> *void {
    counting := cast(*Counting_Allocator) allocator_data;
    if mode == .ALLOCATE || mode == .RESIZE || mode == .FREE atomic_add(*counting.calls, 1);
    return counting.parent.proc(mode, size, old_size, old_memory, counting.parent.data);
}

// Puts a counting allocator over `context.allocator`, inits a pool under it, and uses the pool as an allocator from
// four threads whose `context.allocator` is the counting one too: allocating and freeing, exhausting it, asking for
// too much, resizing, and building arrays in it. Returns how many calls reached the wrapped allocator after init
// (should be 0), and how many init and close made (should be 1 each).
pool_calls_after_init :: () -> after_init: s64, by_init: s64, by_close: s64 {
    THREADS :: 4;
    threads: [THREADS] Thread;
    for *threads assert(thread_init(it, pool_allocator_user));

    counting := Counting_Allocator.{ parent = context.allocator };
    pool: Block_Pool;
    job: Pool_User_Job;
    {
        push_allocator(.{ counting_allocator_proc, *counting });
        assert(init(*pool, block_size = 256, block_count = 16));
    }
    by_init := counting.calls;
    job = .{ pool = *pool, counting = *counting };
    for *threads {
        it.data = *job;
        thread_start(it);
    }
    for *threads thread_is_done(it, -1);
    after_init := counting.calls - by_init;
    for *threads thread_deinit(it);
    {
        push_allocator(.{ counting_allocator_proc, *counting });
        close(*pool);
    }
    return after_init + job.foreign, by_init, counting.calls - by_init - after_init;
}

#scope_file

note :: (result: *Stress_Result, what: string) {
    // Copied to the heap a fresh context starts with: a worker thread's temporary storage goes when it does. It is
    // never freed, which only matters when a check has already failed.
    fresh: #Context;
    if !result.errors result.first_error = copy_string(what,, fresh.allocator);
    result.errors += 1;
}

step :: inline (x: u64) -> u64 {
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    return x;
}

check_item :: inline (result: *Stress_Result, item: Ring_Item, expected: u64) {
    if item.value != expected || item.check != item_check(expected)
        note(result, tprint("item % read as value % check %", expected, item.value, item.check));
}

Ring_Job :: struct {
    ring: *Spsc_Ring(Ring_Item);
    total: s64;
    max_chunk: int;
}

ring_producer :: (thread: *Thread) -> s64 {
    job := cast(*Ring_Job) thread.data;
    ring := job.ring;
    next: u64 = 1;
    total := cast(u64) job.total;
    chunk: [256] Ring_Item;
    assert(job.max_chunk <= chunk.count);
    random := cast(u64) 987654321;
    while next <= total {
        if job.max_chunk == 1 {
            if push(ring, .{ next, item_check(next) }) next += 1;
        } else {
            random = step(random);
            want := 1 + cast(int) (random % cast(u64) job.max_chunk);
            want = min(want, cast(int) (total - next + 1));
            for 0..want - 1 chunk[it] = .{ next + cast(u64) it, item_check(next + cast(u64) it) };
            // Writes may be partial: resend what didn't fit, from where it stopped.
            view := array_view(chunk, 0, want);
            sent := 0;
            while sent < want {
                sent += write(ring, array_view(view, sent, want - sent));
            }
            next += cast(u64) want;
        }
    }
    return 0;
}

message_length :: (n: u64) -> int {
    return 1 + cast(int) (n % 16);
}

message_byte :: (n: u64, i: int) -> u8 {
    return cast(u8) ((n * 31 + cast(u64) i * 7) & 0xFF);
}

Queue_Job :: struct {
    queue: *Spsc_Queue;
    total: s64;
}

queue_producer :: (thread: *Thread) -> s64 {
    job := cast(*Queue_Job) thread.data;
    bytes: [16] u8;
    n: u64 = 1;
    while n <= cast(u64) job.total {
        length := message_length(n);
        if n % 3 == 0 {
            slot := begin_send(job.queue);
            if !slot.count continue;
            for 0..length - 1 slot[it] = message_byte(n, it);
            end_send(job.queue, length);
        } else {
            for 0..length - 1 bytes[it] = message_byte(n, it);
            if !send(job.queue, array_view(bytes, 0, length)) continue;
        }
        n += 1;
    }
    return 0;
}

Triple_Job :: struct {
    buffer: *Triple_Buffer(Stamped);
    total: s64;
}

triple_writer :: (thread: *Thread) -> s64 {
    job := cast(*Triple_Job) thread.data;
    for n: 1..cast(u64) job.total {
        slot := begin_write(job.buffer);
        for *slot.fields it.* = n;
        end_write(job.buffer);
    }
    return 0;
}

Seqlock_Job :: struct {
    lock: *Seqlock(Stamped);
    total: s64;
    done: u32;
}

Seqlock_Reader :: struct {
    job: *Seqlock_Job;
    result: *Stress_Result;
}

seqlock_writer :: (thread: *Thread) -> s64 {
    job := cast(*Seqlock_Job) thread.data;
    value: Stamped;
    for n: 1..cast(u64) job.total {
        for *value.fields it.* = n;
        write(job.lock, value);
    }
    atomic_write(*job.done, 1);
    return 0;
}

seqlock_reader :: (thread: *Thread) -> s64 {
    reader := cast(*Seqlock_Reader) thread.data;
    result := reader.result;
    last: u64;
    while true {
        finished := atomic_read(*reader.job.done) != 0;
        value := read(reader.job.lock);
        result.items += 1;
        count := value.fields[0];
        for value.fields if it != count {
            note(result, tprint("torn: field % is % while field 0 is %", it_index, it, count));
            break;
        }
        if count < last note(result, tprint("went backwards from % to %", last, count));
        last = count;
        if finished break;
    }
    if last != cast(u64) reader.job.total note(result, tprint("last value read was %, not %", last, reader.job.total));
    return 0;
}

Pool_Worker :: struct {
    pool: *Block_Pool;
    id: u64;
    rounds: s64;
    result: *Stress_Result;
}

// Fills the block with words naming its holder and round.
stamp :: (block: *void, size: int, value: u64) {
    words := cast(*u64) block;
    for 0..size / 8 - 1 words[it] = value;
}

stamped :: (block: *void, size: int, value: u64) -> bool {
    words := cast(*u64) block;
    for 0..size / 8 - 1 if words[it] != value return false;
    return true;
}

pool_worker :: (thread: *Thread) -> s64 {
    job := cast(*Pool_Worker) thread.data;
    pool := job.pool;
    held: [4] *void;
    marks: [4] u64;
    random := job.id * 0x1234_5678_9ABC_DEF1;
    for round: 1..job.rounds {
        random = step(random);
        slot := cast(int) (random % 4);
        if held[slot] {
            if !stamped(held[slot], pool.block_size, marks[slot])
                note(job.result, tprint("thread %: a block it held was changed by another thread", job.id));
            free_block(pool, held[slot]);
            held[slot] = null;
        } else {
            block := alloc_block(pool);
            if block {
                if !owns(pool, block) {
                    note(job.result, "a block from outside the pool");
                    continue;
                }
                marks[slot] = (job.id << 48) | cast(u64) round;
                stamp(block, pool.block_size, marks[slot]);
                held[slot] = block;
            }
        }
        job.result.items += 1;
    }
    for held if it {
        if !stamped(it, pool.block_size, marks[it_index])
            note(job.result, tprint("thread %: a block it held was changed by another thread", job.id));
        free_block(pool, it);
    }
    return 0;
}

Pool_Mover :: struct {
    pool: *Block_Pool;
    ring: *Spsc_Ring(*void);
    rounds: s64;
    result: *Stress_Result;
}

pool_mover_allocate :: (thread: *Thread) -> s64 {
    job := cast(*Pool_Mover) thread.data;
    sent := 0;
    while sent < job.rounds {
        block := alloc_block(job.pool);
        if !block continue;
        stamp(block, job.pool.block_size, cast(u64) sent);
        while !push(job.ring, block) {}
        sent += 1;
    }
    while !push(job.ring, null) {}
    return 0;
}

pool_mover_free :: (thread: *Thread) -> s64 {
    job := cast(*Pool_Mover) thread.data;
    expected := 0;
    while true {
        block, ok := pop(job.ring);
        if !ok continue;
        if !block break;
        if !stamped(block, job.pool.block_size, cast(u64) expected) note(job.result, "a block changed on its way between threads");
        free_block(job.pool, block);
        expected += 1;
        job.result.items += 1;
    }
    return 0;
}

Pool_User_Job :: struct {
    pool: *Block_Pool;
    counting: *Counting_Allocator;
    foreign: s64; // allocations the pool returned that weren't its own blocks
}

pool_allocator_user :: (thread: *Thread) -> s64 {
    job := cast(*Pool_User_Job) thread.data;
    // Anything that slips past the pool lands in the counting allocator.
    push_allocator(.{ counting_allocator_proc, job.counting });
    pool := as_allocator(job.pool);
    for round: 1..20000 {
        // A struct, freed again.
        x := cast(*Stamped) alloc(size_of(Stamped),, pool);
        if x {
            x.fields[0] = cast(u64) round;
            if !owns(job.pool, x) {
                atomic_add(*job.foreign, 1);
                free(x);
            } else free(x,, pool);
        }
        // Run the pool dry: allocate until it refuses, check it refuses again, then free them all.
        if round % 1000 == 0 {
            taken: [17] *void; // one more than there are blocks
            n := 0;
            while n < taken.count {
                p := alloc(256,, pool);
                if !p break;
                if !owns(job.pool, p) {
                    atomic_add(*job.foreign, 1);
                    free(p);
                    break;
                }
                taken[n] = p;
                n += 1;
            }
            for 0..n - 1 free(taken[it],, pool);
        }
        // Too large: refused, never passed on.
        big := alloc(4096,, pool);
        if big {
            if owns(job.pool, big) free(big,, pool);
            else {
                atomic_add(*job.foreign, 1);
                free(big);
            }
        }
        // Growing within a block keeps it; growing past it is refused.
        small := alloc(16,, pool);
        if small {
            if !owns(job.pool, small) {
                atomic_add(*job.foreign, 1);
                free(small);
            } else {
                grown := realloc(small, 200, 16,, pool);
                if grown != small atomic_add(*job.foreign, 1);
                if realloc(small, 257, 200,, pool) atomic_add(*job.foreign, 1);
                free(small,, pool);
            }
        }
    }
    return 0;
}
