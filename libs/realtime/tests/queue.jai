#import "Basic";
#import "Extensions/Testing";
#import "realtime";
#import,dir "shared";

queue_sends_and_receives_in_order :: (t: *Test) {
    queue: Spsc_Queue;
    require(init(*queue, message_size = 8, capacity = 3)); // rounded up to 4
    defer close(*queue);
    expect_equal(queue.capacity, 4);
    expect(send(*queue, cast([] u8) "one"));
    expect(send(*queue, cast([] u8) "two!"));
    expect(send(*queue, cast([] u8) "")); // a message may be empty
    expect(send(*queue, cast([] u8) "12345678")); // exactly message_size
    expect(!send(*queue, cast([] u8) "full")); // no room
    buffer: [8] u8;
    for string.["one", "two!", "", "12345678"] {
        message, ok := receive(*queue, buffer);
        expect(ok);
        expect_equal(cast(string) message, it);
    }
    _, ok := receive(*queue, buffer);
    expect(!ok);
} @test

queue_refuses_messages_that_are_too_long :: (t: *Test) {
    queue: Spsc_Queue;
    require(init(*queue, message_size = 4, capacity = 2));
    defer close(*queue);
    expect(!send(*queue, cast([] u8) "12345"));
    big: u64 = 7;
    expect(!send(*queue, *big)); // 8 bytes > 4
    _, ok := begin_receive(*queue);
    expect(!ok);
    expect(!init(*queue, message_size = 0, capacity = 2));
    expect(!init(*queue, message_size = 4, capacity = 0));
} @test

queue_fills_and_reads_slots_in_place :: (t: *Test) {
    Note :: struct {
        frame: u32;
        key: u8;
    }
    queue: Spsc_Queue;
    require(init(*queue, message_size = size_of(Note), capacity = 2));
    defer close(*queue);
    for round: 0..99 { // wraps many times
        slot := begin_send(*queue);
        require(slot.count == size_of(Note));
        expect_equal(cast(int) slot.data % 16, 0);
        note := cast(*Note) slot.data;
        note.* = .{ frame = cast(u32) round, key = cast(u8) (round % 128) };
        end_send(*queue, size_of(Note));
        message, ok := begin_receive(*queue);
        require(ok);
        expect_equal(message.count, size_of(Note));
        got := cast(*Note) message.data;
        expect_equal(got.frame, cast(u32) round);
        expect_equal(got.key, cast(u8) (round % 128));
        end_receive(*queue);
    }
    // A typed receive leaves a message of another length in the queue.
    expect(send(*queue, cast([] u8) "abc"));
    note: Note;
    expect(!receive(*queue, *note));
    message, ok := begin_receive(*queue);
    expect(ok);
    expect_equal(cast(string) message, "abc");
    end_receive(*queue);
} @test

queue_is_full_when_every_slot_is_taken :: (t: *Test) {
    queue: Spsc_Queue;
    require(init(*queue, message_size = 1, capacity = 2));
    defer close(*queue);
    expect(begin_send(*queue).count == 1);
    end_send(*queue, 1);
    expect(begin_send(*queue).count == 1);
    end_send(*queue, 1);
    expect(begin_send(*queue).count == 0);
} @test

// 10^7 messages of 1 to 16 bytes, every byte checked, mixing copied and in-place sends and receives.
queue_passes_ten_million_messages_between_threads :: (t: *Test) {
    result := queue_stress(10_000_000, capacity = 256);
    log(t, "queue: % messages in % s, % M messages/s", result.items, result.seconds, result.items / result.seconds / 1.0e6);
    expect_equal(result.errors, 0, result.first_error);
} @test @timeout(300)
