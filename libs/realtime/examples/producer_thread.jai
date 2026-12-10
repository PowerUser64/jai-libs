// The producer thread of producer_consumer.jai and what it shares with the main thread. It's in a file of its own so
// that tests/producer_stops_with_full_ring.jai runs this same code.

Command :: struct {
    kind: enum u8 {
        SET_FREQUENCY;
        STOP;
    };
    frequency: float64;
}

Producer_State :: struct {
    frames_rendered: s64;
    frequency: float64;
}

Shared :: struct {
    samples: Spsc_Ring(float32);
    commands: Spsc_Queue;
    state: Triple_Buffer(Producer_State);
}

SAMPLE_RATE :: 48000.0;

producer :: (thread: *Thread) -> s64 {
    shared := cast(*Shared) thread.data;
    block: [256] float32;
    sent := block.count; // of the current block; all of it means it's time to render the next one
    phase: float64 = 0;
    frequency: float64 = 440;
    rendered: s64;
    while true {
        // Every pass looks at the commands, including one that finds the ring full. Don't spin on a full ring without
        // looking: a consumer that has finished stops reading, so that spin would never end and STOP would never be
        // seen, and the thread waiting for this one would wait for ever.
        command: Command;
        while receive(*shared.commands, *command) {
            if command.kind == .STOP return 0;
            frequency = command.frequency;
        }
        if sent == block.count {
            for *block {
                it.* = cast(float32) sin(phase);
                phase += TAU64 * frequency / SAMPLE_RATE;
                if phase > TAU64 phase -= TAU64;
            }
            sent = 0;
        }
        // Wait-free, so a full ring is a write of fewer samples; the rest goes on a later pass.
        sent += write(*shared.samples, array_view(block, sent, block.count - sent));
        if sent == block.count {
            rendered += block.count;
            write(*shared.state, .{ frames_rendered = rendered, frequency = frequency });
        }
    }
    return 0;
}
