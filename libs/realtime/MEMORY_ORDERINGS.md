# realtime: memory orderings

Which memory ordering each atomic access of `realtime` uses, and why. You don't need this to use the library: see [README.md](README.md) for that.

The plain atomics of Jai's `Atomics` module are sequentially consistent, the strongest and slowest kind. On Jacket, this library uses the compiler's ordered intrinsics (`atomic_load_order` and others, in `atomics.jai`). They become `ldar` and `stlr` on ARM64, and plain moves on x64. Each access has a comment with its ordering and the reason.

| Access | Ordering | Why |
|---|---|---|
| Ring and queue: the producer publishes `head` | Release | The slots' contents must be visible before the count that says they're filled |
| Ring and queue: the consumer reads `head` | Acquire | It pairs with that, so the contents are seen |
| Ring and queue: the consumer publishes `tail` | Release | It must have finished reading the slots before they're used again |
| Ring and queue: the producer reads `tail` | Acquire | It pairs with that, so no slot is overwritten while it's read |
| Either side reads its own counter | Relaxed | Nobody else writes it |
| Triple buffer: both sides exchange the middle slot | Acquire and release | Publishes this side's slot, and sees what the other side did with the one that it gets |
| Triple buffer: is there something new? | Relaxed | It's only a hint. The exchange orders everything |
| Seqlock, writer: count odd | Relaxed | Each word after it is a release |
| Seqlock, writer: each word, then count even | Release | A reader that sees any word also sees the odd count, and one that sees the even count sees every word |
| Seqlock, reader: count, then each word | Acquire | The second look at the count stays after every word |
| Seqlock, reader: count again | Relaxed | |
| Pool: take a block | Acquire | What the thread that freed it wrote is visible |
| Pool: give one back | Release, and relaxed if it fails | This thread's writes come before the next owner's |

- **The pool's free list** has a 32-bit count of changes beside its head, so that an exchange can't succeed on a list that changed and changed back (the ABA problem).
- **The seqlock's value** is stored in words of 8 bytes, each read and written atomically, so a reader never races with the writer, even for a value that it will throw away.

## Without ordered atomics

Compilers without those intrinsics, among them the official Jai compiler, get plain `atomic_load`, `atomic_store`, `atomic_exchange`, `atomic_add` and `compare_and_swap`.

- **On Jacket** they're stronger than anything in the table, and slower. On one x64 machine, moving items through the ring one at a time took about four times as long, and in blocks of 256 about a fifth longer. `tests/plain_atomics.jai` builds this version there and runs the stress tests on it.
- **On the official compiler** we don't know what ordering they have. If it's weaker than the table asks for, the library is wrong there. The tests passed on Linux x64, but x64 processors keep loads in order and stores in order by themselves, so that says little about ARM64.
