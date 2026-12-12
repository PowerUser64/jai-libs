# realtime

Queues and buffers without locks, for code that mustn't wait, such as an audio callback that talks to a window or a worker thread. After they're set up, nothing here locks, waits, allocates or calls the system.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | MIT: [details](#license) |
| **At run time** | Nothing but the C library. There's no C code to link |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

```jai
#import "Basic";
#import "realtime";

main :: () {
    ring: Spsc_Ring(float);
    init(*ring, 4096);   // Rounded up to a power of two.
    defer close(*ring);

    // On the producer's thread: how many fit, which can be fewer than given, or none.
    written := write(*ring, .[0.1, 0.2, 0.3]);

    // On the consumer's thread, such as the audio callback: how many were there.
    output: [512] float;
    got := read(*ring, output);

    print("wrote %, read %\n", written, got);   // wrote 3, read 3
}
```

[Install it](#install), save this as `main.jai`, and run:

```sh
jaic main.jai -import_dir path/to/jai-libs/libs -exe main && ./main
```

## Install

You need [Jacket](https://github.com/matteopolak/jacket), an independent compiler for Jai, whose command is `jaic`, and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. Then choose one:

| From | Steps |
|---|---|
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | Compile with `-import_dir path/to/jai-libs/libs` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=realtime&expanded=true) | Unpack it. Compile with `-import_dir` and the folder that holds `realtime/`, or put `realtime/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name realtime --module libs/realtime --min-release-age 0`. Then `jacket run`, or compile with `-import_dir modules/realtime/libs` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

The comments in [module.jai](module.jai) and the files beside it have the details.

| Type | Use it for | Threads |
|---|---|---|
| `Spsc_Ring(T)` | A stream of `T`, such as samples | One producer, one consumer |
| `Spsc_Queue` | Messages up to a fixed size, such as events and commands | One producer, one consumer |
| `Triple_Buffer(T)` | The latest value, such as a window's settings for the audio thread | One writer, one reader |
| `Seqlock(T)` | A small plain value that others read whole, such as meters | One writer, any readers |
| `Block_Pool` | Blocks of a fixed size, also as a Jai `Allocator` | Any |

| Type | Calls | Never waits |
|---|---|---|
| `Spsc_Ring(T)` | `push`, `pop`, `write`, `read` | Both sides |
| `Spsc_Queue` | `send`, `receive`, or in place: `begin_send`, `end_send`, `begin_receive`, `end_receive` | Both sides |
| `Triple_Buffer(T)` | `write`, or `begin_write` and `end_write`, then `read` | Both sides |
| `Seqlock(T)` | `write`, `read`, `try_read` | The writer and `try_read`. `read` tries again while a write is going on |
| `Block_Pool` | `alloc_block`, `free_block`, `as_allocator(*pool)` | A call can try again when other threads change the pool |

`Triple_Buffer` and `Seqlock` work as they're declared. The others need `init`, and `close` at the end.

## Good to know

- **One thread for each side:** two producers on one `Spsc_Ring` or `Spsc_Queue` corrupt it. Give each its own.
- **Audio threads:** everything but `init` and `close` is safe there. `init` allocates once, from `context.allocator`, and `close` frees it.
- **A full ring and a thread that ends:** a producer that tries again while the ring is full must also look for its signal to stop. A consumer that's finished reads no more, so a loop that only looks at the ring never ends. [producer_thread.jai](examples/producer_thread.jai) shows how.
- **An empty pool** gives null, and counts it in `pool.refused`. So does a request that's larger than a block. `New` and `array_add` assert on null, so make the pool large enough for the worst case, or use `alloc` and check.
- **Cache lines:** what different threads write is kept at least `REALTIME_CACHE_LINE` (128) bytes apart.

## Limits

- **On the official Jai compiler,** whose atomic operations take no memory ordering, this library uses the plain ones. We don't know what ordering they guarantee. **If it's weaker than [what's needed](MEMORY_ORDERINGS.md), the library is wrong there.** Its tests passed there on Linux x64, but x64 processors hide most mistakes of that kind. On Jacket the orderings are exact.
- **It doesn't smooth parameters:** [dsp](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/dsp) does.

## Examples

Run them from this folder, such as `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`.

| Example | What it shows |
|---|---|
| [hello](examples/hello.jai) | The smallest program |
| [producer_consumer](examples/producer_consumer.jai) | A sine from another thread through a ring, commands back through a queue, the state through a triple buffer, and how fast it all is. Add `-o` |

## Testing

The tests move ten million items through the ring, the queue and the triple buffer between real threads, and check each one. They're shown to fail on versions of the library that are broken on purpose. They and the examples pass in CI on all five platforms. [MAINTAINING.md](MAINTAINING.md) has the details.

## License

This library is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE). It's written from the standard designs (Lamport's ring, the triple buffer, seqlocks as in Boehm's "Can Seqlocks Get Along with Programming Language Memory Models?", and Treiber's free list with a tag). No code was copied.
