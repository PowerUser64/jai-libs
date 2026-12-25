# Changes to opus

Only what can break a program, newest first. Versions are those of the packages.

## 1.6.1-1

- In the raw C API, C's `long` in `C.ogg_packet`, `C.ogg_page`, `C.ogg_stream_state` and `C.oggpack_buffer` is `C.C_Long`: 32 bits on Windows, 64 elsewhere. It was `s64` everywhere, **so on Windows a procedure given to `C.op_set_decode_callback` read wrong fields.** Code for Linux and macOS alone doesn't change. For an `s64` on every system, write `bytes: s64 = packet.bytes;`, not `bytes := packet.bytes;`.
