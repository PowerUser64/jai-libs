// A lock-free single-producer/single-consumer queue of messages, each up to `message_size` bytes, such as note
// events or commands from a GUI to an audio thread. A message is written into its slot in place ([begin_send],
// [end_send]) or copied in ([send]), and read the same two ways ([begin_receive], [end_receive], [receive]). Both
// sides are wait-free. It has the same orderings as [Spsc_Ring], which it is built like.
//
// ```jai
// queue: Spsc_Queue;
// init(*queue, message_size = 16, capacity = 8);
// defer close(*queue);
// note: u32 = 60;
// assert(send(*queue, *note));
// got: u32;
// assert(receive(*queue, *got) && got == 60);
// ```
Spsc_Queue :: struct {
    // Bytes a message may hold, and how many fit at once (a power of two). Both 0 before init.
    message_size: int;
    capacity: int;

    indices: Spsc_Indices;
    stride: int; // bytes from one slot to the next: message_size rounded up to 16
    payloads: *u8; // 16-byte aligned
    lengths: *u32; // each slot's message length
    memory: *void;
    allocator: Allocator;
}

// Allocates room for at least `capacity` messages of up to `message_size` bytes from `context.allocator`; the count
// is rounded up to a power of two. Returns false, leaving the queue zero, when either is under 1, `message_size` is
// 2^31 or more, or the allocation fails. Each message slot starts 16-byte aligned.
init :: (queue: *Spsc_Queue, message_size: int, capacity: int) -> ok: bool {
    count := power_of_two_at_least(capacity);
    if !count || message_size <= 0 || message_size >= (1 << 31) return false;
    stride := align_up(message_size, 16);
    total := cast(int) count;
    memory := alloc(total * stride + total * size_of(u32) + 16);
    if !memory return false;
    queue.* = .{};
    queue.memory = memory;
    queue.payloads = cast(*u8) align_up(cast(int) memory, 16);
    queue.lengths = cast(*u32) (queue.payloads + total * stride);
    queue.stride = stride;
    queue.message_size = message_size;
    queue.capacity = total;
    queue.indices.capacity = count;
    queue.allocator = context.allocator;
    return true;
} @Opens

// Frees the queue's memory with the allocator `init` used and zeroes it. Safe on a zero queue and twice. Neither
// thread may be using it.
close :: (queue: *Spsc_Queue) {
    if queue.memory {
        push_allocator(queue.allocator);
        free(queue.memory);
    }
    queue.* = .{};
}

// Producer: the next free slot, `message_size` bytes long, to write a message into, or an empty slice when the queue
// is full. Nothing is sent until [end_send]. The slot holds whatever was in it before.
begin_send :: (queue: *Spsc_Queue) -> slot: [] u8 {
    check_queue(queue, "begin_send");
    room, head := producer_room(*queue.indices, 1);
    if room < 1 return .[];
    slot: [] u8;
    slot.data = slot_data(queue, head);
    slot.count = queue.message_size;
    return slot;
}

// Producer: sends the first `count` bytes of the slot [begin_send] gave, which must not have been empty.
end_send :: (queue: *Spsc_Queue, count: int) {
    check_queue(queue, "end_send");
    assert(count >= 0 && count <= queue.message_size, "realtime.end_send: count % is outside 0..%", count, queue.message_size);
    head := atomic_load_order(*queue.indices.head, RELAXED); // only this thread writes it
    assert(head - queue.indices.tail_seen < queue.indices.capacity, "realtime.end_send: no slot was taken with begin_send");
    queue.lengths[head & (queue.indices.capacity - 1)] = cast(u32) count;
    producer_publish(*queue.indices, head + 1);
}

// Producer: copies `message` in as one message. Returns false, sending nothing, when the queue is full or the message
// is longer than `message_size`.
send :: (queue: *Spsc_Queue, message: [] u8) -> ok: bool {
    if message.count > queue.message_size return false;
    slot := begin_send(queue);
    if !slot.count return false;
    memcpy(slot.data, message.data, message.count);
    end_send(queue, message.count);
    return true;
}

// Producer: copies the bytes of `value` in as one message. Returns false when the queue is full or `T` is larger
// than `message_size`. A `T` holding pointers copies the pointers, not what they point to.
send :: (queue: *Spsc_Queue, value: *$T) -> ok: bool {
    bytes: [] u8;
    bytes.data = cast(*u8) value;
    bytes.count = size_of(T);
    return send(queue, bytes);
}

// Consumer: the oldest message, viewed in its slot, and true; or an empty slice and false when the queue is empty.
// The slot stays the consumer's, and the view valid, until [end_receive]. A message may have 0 bytes.
begin_receive :: (queue: *Spsc_Queue) -> message: [] u8, ok: bool {
    check_queue(queue, "begin_receive");
    ready, tail := consumer_ready(*queue.indices, 1);
    if ready < 1 return .[], false;
    message: [] u8;
    message.data = slot_data(queue, tail);
    message.count = queue.lengths[tail & (queue.indices.capacity - 1)];
    return message, true;
}

// Consumer: gives the slot of the message [begin_receive] returned back to the producer.
end_receive :: (queue: *Spsc_Queue) {
    check_queue(queue, "end_receive");
    tail := atomic_load_order(*queue.indices.tail, RELAXED); // only this thread writes it
    assert(queue.indices.head_seen != tail, "realtime.end_receive: no message was taken with begin_receive");
    consumer_release(*queue.indices, tail + 1);
}

// Consumer: copies the oldest message into `into`, which must hold `message_size` bytes, and returns the part of
// `into` it fills, and true; or an empty slice and false when the queue is empty.
receive :: (queue: *Spsc_Queue, into: [] u8) -> message: [] u8, ok: bool {
    assert(into.count >= queue.message_size, "realtime.receive: into holds % bytes; it needs message_size, %", into.count, queue.message_size);
    message, ok := begin_receive(queue);
    if !ok return .[], false;
    memcpy(into.data, message.data, message.count);
    end_receive(queue);
    result := into;
    result.count = message.count;
    return result, true;
}

// Consumer: copies the oldest message into `into`, when its length is exactly `size_of(T)`. Returns false when the
// queue is empty, or when the message has another length, leaving it in the queue (take it with [begin_receive]).
receive :: (queue: *Spsc_Queue, into: *$T) -> ok: bool {
    message, ok := begin_receive(queue);
    if !ok || message.count != size_of(T) return false;
    memcpy(into, message.data, size_of(T));
    end_receive(queue);
    return true;
}

#scope_file

check_queue :: inline (queue: *Spsc_Queue, name: string) {
    assert(queue.memory != null, "realtime.%: the queue has no slots; call init first", name);
}

slot_data :: inline (queue: *Spsc_Queue, count: u64) -> *u8 {
    return queue.payloads + cast(int) (count & (queue.indices.capacity - 1)) * queue.stride;
}
