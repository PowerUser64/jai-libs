// test: timeout(60)
// The example's producer must leave when told to, even when the ring is full and nobody is reading it. That is where
// it is when the consumer has taken all it wanted. It used to spin there without looking at the commands, so STOP was
// never seen and the program hung for good whenever the main thread was held up just after its last read.
#import "Basic";
#import "Math";
#import "Thread";
#import "realtime";

#load "../examples/producer_thread.jai";

main :: () {
    shared := New(Shared);
    if !init(*shared.samples, 8192) || !init(*shared.commands, size_of(Command), 64) exit(2);

    thread: Thread;
    thread_init(*thread, producer);
    thread.data = shared;
    thread_start(*thread);

    // Read nothing, and wait until the ring is full. The producer then starts one more block, which can't fit.
    while read_available(*shared.samples) < shared.samples.capacity sleep_milliseconds(1);
    sleep_milliseconds(50);

    stop := Command.{ kind = .STOP };
    while !send(*shared.commands, *stop) {}

    // Don't wait for ever: a thread that can't stop must fail this test by name.
    if !thread_is_done(*thread, 20_000) {
        print("the producer did not stop\n");
        exit(1);
    }
    thread_deinit(*thread);
    print("stopped with % samples in the ring\n", read_available(*shared.samples));
}
