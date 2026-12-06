// The smallest program using realtime: one ring buffer, filled and drained on one thread.
// Build from libs/realtime: jaic examples/hello.jai -import_dir .. -exe .build/hello
#import "Basic";
#import "realtime";

main :: () {
    ring: Spsc_Ring(float);
    if !init(*ring, 8) {
        print("realtime: no memory\n");
        exit(1);
    }
    defer close(*ring);

    written := write(*ring, .[0.25, 0.5, 0.75]);
    out: [8] float;
    got := read(*ring, out);
    print("realtime %: wrote %, read % (% % %), % slots\n", realtime_version(), written, got, out[0], out[1], out[2], ring.capacity);
}
