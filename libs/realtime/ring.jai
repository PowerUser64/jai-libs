// A lock-free single-producer/single-consumer ring of `T`, for streams such as audio samples between a device
// callback and a worker. One thread writes ([push], [write], [write_space]) and one reads ([pop], [read],
// [read_available]); both sides are wait-free. Items are copied in and out with `memcpy`.
//
// ```jai
// ring: Spsc_Ring(int);
// init(*ring, 3); // rounded up to 4
// defer close(*ring);
// assert(ring.capacity == 4);
// assert(push(*ring, 10) && push(*ring, 20));
// value, ok := pop(*ring);
// assert(ok && value == 10);
// ```
Spsc_Ring :: struct(T: Type) {
    // Slots, a power of two: what init's capacity was rounded up to. 0 before init.
    capacity: int;

    indices: Spsc_Indices;
    items: *T;
    allocator: Allocator;
}

// Allocates the slots from `context.allocator`, at least `capacity` of them: the count is rounded up to a power of
// two. Returns false, leaving the ring zero, when `capacity` is under 1 or above 2^40 or the allocation fails.
// Call it before either thread uses the ring, and pass the ring to them afterwards.
init :: (ring: *Spsc_Ring($T), capacity: int) -> ok: bool {
    count := power_of_two_at_least(capacity);
    if !count return false;
    items := cast(*T) alloc(cast(int) count * size_of(T));
    if !items return false;
    ring.* = .{};
    ring.items = items;
    ring.capacity = cast(int) count;
    ring.indices.capacity = count;
    ring.allocator = context.allocator;
    return true;
} @Opens

// Frees the slots with the allocator `init` used and zeroes the ring. Safe on a zero ring and twice. Neither thread
// may be using it.
close :: (ring: *Spsc_Ring($T)) {
    if ring.items {
        push_allocator(ring.allocator);
        free(ring.items);
    }
    ring.* = .{};
}

// Producer: copies `value` in. Returns false, copying nothing, when the ring is full.
push :: (ring: *Spsc_Ring($T), value: T) -> ok: bool {
    check_ring(ring, "push");
    room, head := producer_room(*ring.indices, 1);
    if room < 1 return false;
    ring.items[head & (ring.indices.capacity - 1)] = value;
    producer_publish(*ring.indices, head + 1);
    return true;
}

// Producer: copies as many of `items` in as fit, in order, and returns how many that was: all of them, a first
// part of them, or 0 when the ring is full.
write :: (ring: *Spsc_Ring($T), items: [] T) -> written: int {
    check_ring(ring, "write");
    if items.count <= 0 return 0;
    room, head := producer_room(*ring.indices, cast(u64) items.count);
    n := cast(int) min(room, cast(u64) items.count);
    if n == 0 return 0;
    copy_in(ring, head, items.data, n);
    producer_publish(*ring.indices, head + cast(u64) n);
    return n;
}

// Producer: how many items [write] would take now. More may become free at any moment, never fewer.
write_space :: (ring: *Spsc_Ring($T)) -> int {
    check_ring(ring, "write_space");
    room := producer_room(*ring.indices, cast(u64) ring.capacity);
    return cast(int) room;
} @UseResult

// Consumer: takes the oldest item out. Returns false, and a zero `T`, when the ring is empty.
pop :: (ring: *Spsc_Ring($T)) -> value: T, ok: bool {
    check_ring(ring, "pop");
    ready, tail := consumer_ready(*ring.indices, 1);
    if ready < 1 {
        zero: T;
        return zero, false;
    }
    #if REALTIME_TEST_MUTANT == MUTANT_EARLY_RELEASE consumer_release(*ring.indices, tail + 1);
    value := ring.items[tail & (ring.indices.capacity - 1)];
    #if REALTIME_TEST_MUTANT != MUTANT_EARLY_RELEASE consumer_release(*ring.indices, tail + 1);
    return value, true;
}

// Consumer: copies the oldest items out into `into`, as many as are there and fit, in order, and returns how many
// that was: 0 when the ring is empty.
read :: (ring: *Spsc_Ring($T), into: [] T) -> got: int {
    check_ring(ring, "read");
    if into.count <= 0 return 0;
    ready, tail := consumer_ready(*ring.indices, cast(u64) into.count);
    n := cast(int) min(ready, cast(u64) into.count);
    if n == 0 return 0;
    #if REALTIME_TEST_MUTANT == MUTANT_EARLY_RELEASE consumer_release(*ring.indices, tail + cast(u64) n);
    copy_out(ring, tail, into.data, n);
    #if REALTIME_TEST_MUTANT != MUTANT_EARLY_RELEASE consumer_release(*ring.indices, tail + cast(u64) n);
    return n;
}

// Consumer: how many items [read] would give now. More may arrive at any moment, never fewer.
read_available :: (ring: *Spsc_Ring($T)) -> int {
    check_ring(ring, "read_available");
    ready := consumer_ready(*ring.indices, cast(u64) ring.capacity);
    return cast(int) ready;
} @UseResult

#scope_file

check_ring :: inline (ring: *Spsc_Ring($T), name: string) {
    assert(ring.items != null, "realtime.%: the ring has no slots; call init first", name);
}

// Copies `n` items, `n` at most the capacity, into the slots from count `start` on, in two pieces when they wrap.
copy_in :: (ring: *Spsc_Ring($T), start: u64, source: *T, n: int) {
    first_slot := cast(int) (start & (ring.indices.capacity - 1));
    first := min(n, ring.capacity - first_slot);
    memcpy(ring.items + first_slot, source, first * size_of(T));
    if n > first memcpy(ring.items, source + first, (n - first) * size_of(T));
}

copy_out :: (ring: *Spsc_Ring($T), start: u64, dest: *T, n: int) {
    first_slot := cast(int) (start & (ring.indices.capacity - 1));
    first := min(n, ring.capacity - first_slot);
    memcpy(dest, ring.items + first_slot, first * size_of(T));
    if n > first memcpy(dest + first, ring.items, (n - first) * size_of(T));
}
