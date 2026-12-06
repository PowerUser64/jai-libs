// Hands the latest `T` from one writer thread to one reader thread, such as GUI state to an audio callback or a
// spectrum from the audio thread to the GUI. The reader always gets a whole value, the newest one published before
// it asked, and older ones it never read are skipped. Both sides are wait-free: each owns one of three slots, and
// they trade through the third with one atomic exchange.
//
// The zero value is ready to use, and a reader that asks before anything is published gets a zero `T`.
//
// ```jai
// Gui_State :: struct {
//     gain: float;
//     cutoff: float;
// }
// shared: Triple_Buffer(Gui_State);
// write(*shared, .{ gain = 0.5, cutoff = 1000 }); // GUI thread
// state, fresh := read(*shared); // audio thread
// assert(fresh && state.cutoff == 1000);
// state, fresh = read(*shared);
// assert(!fresh && state.gain == 0.5); // the same value again
// ```
Triple_Buffer :: struct(T: Type) {
    // Each on its own cache lines, so writing one doesn't slow down reading another.
    slots: [3] Triple_Slot(T);
    gap0: [REALTIME_CACHE_LINE] u8;

    // Which slot is in the middle, plus NEW when it holds a value the reader hasn't taken. Written by both sides.
    middle: u32;
    gap1: [REALTIME_CACHE_LINE] u8;
    // The writer's slot. Written by the writer only.
    back: u32;
    gap2: [REALTIME_CACHE_LINE] u8;
    // The reader's slot. Written by the reader only.
    front: u32;
    gap3: [REALTIME_CACHE_LINE] u8;
}

// One slot of a [Triple_Buffer].
Triple_Slot :: struct(T: Type) {
    gap: [REALTIME_CACHE_LINE] u8;
    value: T;
}

// Sets all three slots to `value`, so a reader that asks before the first publish gets it rather than a zero `T`.
// Call it before either thread uses the buffer.
init :: (buffer: *Triple_Buffer($T), value: T) {
    buffer.* = .{};
    for *buffer.slots it.value = value;
}

// Writer: copies `value` in and publishes it.
write :: (buffer: *Triple_Buffer($T), value: T) {
    begin_write(buffer).* = value;
    end_write(buffer);
}

// Writer: the slot to write the next value into. It holds an older value, not necessarily the last one published, so
// write every field. Nothing is published until [end_write]; the pointer is valid until then.
begin_write :: (buffer: *Triple_Buffer($T)) -> *T {
    return *buffer.slots[slot_of_back(buffer.back)].value;
}

// Writer: publishes what was written into the slot [begin_write] gave, and takes a new slot for the next value.
end_write :: (buffer: *Triple_Buffer($T)) {
    mine := slot_of_back(buffer.back);
    // Acquire and release, both. Release: the writes into this slot happen before the exchange that publishes it, so
    // a reader that takes it with its own exchange sees them. Acquire: the slot handed back was the reader's before
    // its exchange put it in the middle; the reader's reads of it happen before that release, and this acquire makes
    // them happen before the writes this thread now makes into it.
    old := atomic_exchange_order(*buffer.middle, middle_word(mine, true), ACQ_REL);
    #if REALTIME_TEST_MUTANT != MUTANT_TRIPLE_NO_SWAP buffer.back = back_word(slot_of_middle(old));
}

// Reader: the newest published value, and whether it's new since the last read. The pointer stays valid, and the
// value it points to unchanged, until this reader's next `read`. Before anything is published it points to a zero
// `T`, or to what [init] set.
read :: (buffer: *Triple_Buffer($T)) -> value: *T, fresh: bool {
    // Relaxed: only a hint. When it shows NEW, the exchange below does the ordering, and when it doesn't, nothing
    // is read from another thread's slot.
    fresh := (atomic_load_order(*buffer.middle, RELAXED) & NEW) != 0;
    if fresh {
        mine := slot_of_front(buffer.front);
        // Acquire and release, both, as in end_write: acquire to see the writes into the slot taken; release so this
        // thread's reads of the slot given up happen before the writer reuses it.
        old := atomic_exchange_order(*buffer.middle, middle_word(mine, false), ACQ_REL);
        buffer.front = front_word(slot_of_middle(old));
    }
    return *buffer.slots[slot_of_front(buffer.front)].value, fresh;
}

#scope_file

// Slot numbers are stored so that the zero value means writer 0, middle 1, reader 2: each word holds its slot number
// xor its default.
NEW :: 4;

slot_of_back :: inline (word: u32) -> int {
    return cast(int) word;
}

slot_of_middle :: inline (word: u32) -> int {
    return cast(int) ((word & 3) ^ 1);
}

slot_of_front :: inline (word: u32) -> int {
    return cast(int) (word ^ 2);
}

back_word :: inline (slot: int) -> u32 {
    return cast(u32) slot;
}

middle_word :: inline (slot: int, fresh: bool) -> u32 {
    return cast(u32) ((slot ^ 1) | (ifx fresh then NEW else 0));
}

front_word :: inline (slot: int) -> u32 {
    return cast(u32) (slot ^ 2);
}
