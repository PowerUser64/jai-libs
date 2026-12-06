// A producer thread renders a sine wave in blocks into a ring, and this thread, standing in for an audio callback,
// takes it out in blocks of another size. Commands go the other way through a queue, and the producer publishes its
// state through a triple buffer. At the end it prints throughput for each structure.
// Build from libs/realtime: jaic examples/producer_consumer.jai -import_dir .. -o -exe .build/producer_consumer
#import "Basic";
#import "Math";
#import "Thread";
#import "realtime";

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
    phase: float64 = 0;
    frequency: float64 = 440;
    rendered: s64;
    while true {
        command: Command;
        while receive(*shared.commands, *command) {
            if command.kind == .STOP return 0;
            frequency = command.frequency;
        }
        for *block {
            it.* = cast(float32) sin(phase);
            phase += TAU64 * frequency / SAMPLE_RATE;
            if phase > TAU64 phase -= TAU64;
        }
        // Wait-free, so a full ring is a write of fewer samples; spin until the rest fits.
        sent := 0;
        while sent < block.count sent += write(*shared.samples, array_view(block, sent, block.count - sent));
        rendered += block.count;
        write(*shared.state, .{ frames_rendered = rendered, frequency = frequency });
    }
    return 0;
}

main :: () {
    shared := New(Shared);
    defer free(shared);
    if !init(*shared.samples, 8192) || !init(*shared.commands, size_of(Command), 64) {
        print("producer_consumer: out of memory\n");
        exit(1);
    }
    defer close(*shared.samples);
    defer close(*shared.commands);

    thread: Thread;
    thread_init(*thread, producer);
    thread.data = shared;
    thread_start(*thread);

    // Take 10 seconds of audio at 48 kHz, in blocks of 480 (10 ms), as fast as it comes.
    TOTAL :: 480_000;
    block: [480] float32;
    taken := 0;
    energy: float64 = 0;
    started := current_time_monotonic();
    while taken < TOTAL {
        got := read(*shared.samples, block);
        for 0..got - 1 energy += block[it] * block[it];
        taken += got;
        if taken >= TOTAL / 2 && taken - got < TOTAL / 2 {
            command := Command.{ kind = .SET_FREQUENCY, frequency = 880 };
            send(*shared.commands, *command);
        }
    }
    elapsed, _ := to_float64_seconds(current_time_monotonic() - started);
    stop := Command.{ kind = .STOP };
    while !send(*shared.commands, *stop) {}
    thread_is_done(*thread, -1);
    thread_deinit(*thread);

    state := read(*shared.state);
    print("took % samples (% s of audio) in % ms; rms % (a sine's is 0.7071)\n", taken, taken / SAMPLE_RATE,
          formatFloat(elapsed * 1000, trailing_width = 1), formatFloat(sqrt(energy / taken), trailing_width = 4));
    print("producer: % frames rendered, last at % Hz\n", state.frames_rendered, state.frequency);

    benchmark_ring();
    benchmark_queue();
}

// One thread pushes N items of 8 bytes while this one pops them, one at a time and in blocks of 256.
benchmark_ring :: () {
    N :: 20_000_000;
    Job :: struct {
        ring: Spsc_Ring(u64);
        bulk: bool;
    }
    for bulk: bool.[false, true] {
        job: Job;
        job.bulk = bulk;
        init(*job.ring, 4096);
        defer close(*job.ring);
        send_all :: (thread: *Thread) -> s64 {
            job := cast(*Job) thread.data;
            if job.bulk {
                chunk: [256] u64;
                next: u64;
                while next < N {
                    for *chunk {
                        it.* = next + cast(u64) it_index;
                    }
                    sent := 0;
                    while sent < chunk.count sent += write(*job.ring, array_view(chunk, sent, chunk.count - sent));
                    next += chunk.count;
                }
            } else {
                for n: 0..cast(u64) N - 1 while !push(*job.ring, n) {}
            }
            return 0;
        }
        thread: Thread;
        thread_init(*thread, send_all);
        thread.data = *job;
        started := current_time_monotonic();
        thread_start(*thread);
        received: u64;
        sum: u64;
        chunk: [256] u64;
        while received < N {
            if bulk {
                got := read(*job.ring, chunk);
                for 0..got - 1 sum += chunk[it];
                received += cast(u64) got;
            } else {
                value, ok := pop(*job.ring);
                if ok {
                    sum += value;
                    received += 1;
                }
            }
        }
        seconds, _ := to_float64_seconds(current_time_monotonic() - started);
        thread_is_done(*thread, -1);
        thread_deinit(*thread);
        ok := sum == cast(u64) N * (N - 1) / 2;
        print("ring %: % M items/s (% MB/s), checksum %\n", ifx bulk then "write/read x256" else "push/pop       ",
              formatFloat(N / seconds / 1.0e6, trailing_width = 1), formatFloat(N * 8 / seconds / 1.0e6, trailing_width = 0),
              ifx ok then "ok" else "WRONG");
    }
}

// One thread sends N 16-byte messages while this one receives them.
benchmark_queue :: () {
    N :: 10_000_000;
    queue: Spsc_Queue;
    init(*queue, 16, 1024);
    defer close(*queue);
    send_all :: (thread: *Thread) -> s64 {
        queue := cast(*Spsc_Queue) thread.data;
        message: [2] u64;
        for n: 0..cast(u64) N - 1 {
            message[0] = n;
            message[1] = ~n;
            while !send(queue, *message) {}
        }
        return 0;
    }
    thread: Thread;
    thread_init(*thread, send_all);
    thread.data = *queue;
    started := current_time_monotonic();
    thread_start(*thread);
    wrong := 0;
    for n: 0..cast(u64) N - 1 {
        message: [2] u64;
        while !receive(*queue, *message) {}
        if message[0] != n || message[1] != ~n wrong += 1;
    }
    seconds, _ := to_float64_seconds(current_time_monotonic() - started);
    thread_is_done(*thread, -1);
    thread_deinit(*thread);
    print("queue 16-byte messages: % M messages/s, % wrong\n", formatFloat(N / seconds / 1.0e6, trailing_width = 1), wrong);
}
