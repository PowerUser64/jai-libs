# opus

Jai bindings for [libopus](https://opus-codec.org) 1.6.1, the audio codec of WebRTC and Discord, for speech and music at 6 to 510 kbit/s with little delay. Encode and decode packets for a network, with help for lost ones, and read and write `.opus` files. Reading is done by [opusfile](https://opus-codec.org/docs/opusfile_api-0.12/) 0.12 and [libogg](https://xiph.org/ogg/) 1.3.6.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | BSD-3-Clause, with [patents](#license) that are licensed free of charge: [details](#license) |
| **At run time** | Nothing but the C library. Opus is linked into your program |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

```jai
#import "Basic";
#import "Math";
#import "opus";

main :: () {
    // A second of a 440 Hz tone, to a file and back.
    tone := NewArray(48000, float32);
    for *tone it.* = 0.3 * sin(TAU * 440 * it_index / 48000.0);

    error := write_ogg_opus("tone.opus", tone, sample_rate = 48000, channels = 1);
    if error.kind { print("%\n", error_text(error)); exit(1); }
    audio, read_error := read_ogg_opus("tone.opus");   // Always at 48 kHz.
    defer free_audio(*audio);
    print("% samples back, of %\n", audio.samples.count, tone.count);

    // Packet by packet, as for a network.
    encoder, _ := open_opus_encoder(48000, channels = 1, .VOIP, .{bitrate = 24000});
    defer close(*encoder);
    decoder, _ := open_opus_decoder(48000, channels = 1);
    defer close(*decoder);
    packet := encode(*encoder, array_view(tone, 0, 960));   // 20 ms
    defer array_free(packet);
    out: [960] float32;
    samples := decode(*decoder, packet, out);
    print("% bytes for 20 ms, decoded to % samples\n", packet.count, samples);
}
```

[Install it](#install), save this as `main.jai`, and run:

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

## Install

You need [Jacket](https://github.com/matteopolak/jacket), an independent compiler for Jai, whose command is `jaic`, and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. Then choose one:

| From | Steps |
|---|---|
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | `jaic path/to/jai-libs/build.jai -interp -- libs opus` downloads the compiled library. Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=opus&expanded=true) | Unpack the one for your platform. Compile with `-import_dir` and the folder that holds `opus/`, or put `opus/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name opus --module bindings/opus --min-release-age 0`, then `jaic modules/opus/build.jai -interp -- libs opus`. Then `jacket run`, or compile with `-import_dir modules/opus/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## Packets

[module.jai](module.jai) documents each of these. Samples are interleaved `[] float32` or `[] s16`, at 8, 12, 16, 24 or 48 kHz. A packet holds 2.5, 5, 10, 20, 40, 60, 80, 100 or 120 ms.

| Call | What it does |
|---|---|
| `open_opus_encoder(rate, channels, application, options)`, `close(*e)` | An encoder for one or two channels. `application` is `.AUDIO`, `.VOIP` or one of the `.RESTRICTED_...` |
| `encode(*e, pcm, out)`, `encode(*e, pcm)` | Into your buffer, or as a new packet |
| `set_bitrate` and the like, `configure` | Changes a setting between packets |
| `bitrate(e)`, `lookahead(e)`, `in_dtx(e)`, `final_range(e)`, `reset(*e)` | Its state |
| `open_opus_decoder(rate, channels)`, `close(*d)` | A decoder, for any packet |
| `decode(*d, packet, out)`, `decode(*d, packet)` | Into your buffer, or as new samples |
| `conceal(*d, out)` | Fills in for a lost packet |
| `decode_fec(*d, next_packet, out)` | Restores a lost packet from the next one, if that carries the data |
| `set_gain(*d, db)`, `last_packet_duration(d)`, `pitch_hz(d)`, `reset(*d)` | |
| `packet_info(packet)`, `frame_samples(ms, rate)` | What a packet holds, and how many samples a time has |
| `merge_packets`, `split_packet`, `pad_packet`, `unpad_packet` | Without encoding again |
| `open_surround_encoder`, `open_multistream_encoder`, `open_multistream_decoder` | Up to 255 channels |

| `Opus_Encoder_Options` | For |
|---|---|
| `bitrate`, `vbr`, `constrained_vbr`, `complexity` | Size, and quality against speed |
| `inband_fec`, `packet_loss_percent`, `dtx` | Lost packets, and silence |
| `signal`, `bandwidth`, `max_bandwidth`, `force_channels`, `lsb_depth` | What the audio is like |
| `prediction_disabled`, `phase_inversion_disabled` | Special cases |

## Files

[ogg.jai](ogg.jai) documents each of these. Files are always read at 48 kHz, with their gain applied.

| Call | What it does |
|---|---|
| `write_ogg_opus(path, pcm, rate, channels, options)`, `encode_ogg_opus(...)` | Writes a whole file, or gives its bytes. More than two channels become surround |
| `read_ogg_opus(path)`, `decode_ogg_opus(bytes)`, `free_audio(*audio)` | Reads a whole file |
| `open_ogg_opus_encoder(path, rate, channels, options)`, `write(*e, pcm)`, `finish(*e)`, `close(*e)` | Writes a piece at a time. `make_ogg_opus_encoder` does it in memory |
| `open_ogg_opus(path, stereo)`, `open_ogg_opus_memory(bytes, stereo)`, `read(*f, out)`, `close(*f)` | Reads a piece at a time. `stereo` mixes everything down to two channels |
| `seek(*f, sample)`, `tell(f)`, `total_samples(f)`, `average_bitrate(f)` | Exact to the sample |
| `tags(f)`, `tag(f, "TITLE")` | Tags |
| `open_ogg_opus_writer(path, head, tags)`, `write_packet(*w, packet, samples)`, `finish(*w, total_samples)` | A file of packets that you encoded yourself |

## Good to know

- **Other sample rates** have to be converted first, for example with [soxr](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/soxr).
- **Delay:** decoded audio is `lookahead(e)` samples late: 312 at 48 kHz (6.5 ms), and 120 with `.RESTRICTED_LOWDELAY`. In files that's taken out, so they come back exactly as long and in time.
- **Lost packets:** `decode_fec` needs `inband_fec`, a `packet_loss_percent` above 0, and settings for speech at lower bitrates. The encoder still leaves the data out where it isn't worth it. `packet_info(p).has_fec` says.
- **Damaged packets** give `.INVALID_PACKET`. The decoder goes on working: call `conceal` and continue. In a file, `.HOLE` means that something was missing.
- **After a seek,** the sound takes a moment to become exactly what reading straight through gives. The position is exact.
- **Errors** come last, as an `Opus_Error`. Branch on its `kind` and print `error_text(error)`. A handle that's zero or closed gives `.NOT_OPEN`, but `lookahead`, `bitrate` and the like assert.
- **Memory:** what's returned comes from `context.allocator`. The libraries' own state comes from `malloc`, and `close` frees it. Closing twice is safe. Tags are good until `close`. **`open_ogg_opus_memory` reads your bytes in place,** so keep them until then.
- **Threads:** use a handle from one thread at a time. Separate ones can run on separate threads.

## Limits

| Not available | State |
|---|---|
| The neural parts (deep PLC, DRED, OSCE) | Not built. Upstream leaves them out too, unless asked, and they add about 20 MB |
| Ambisonics (`opus_projection_*`) | Only in the raw C API |
| Reading over HTTP | Not built |
| **On Windows, a second copy of libopus in the same program** | It clashes, as names can't be hidden there. FFmpeg's own decoder doesn't |

## Examples

Run them from this folder, such as `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`. Without arguments, they make their own input in `examples/`.

| Example | What it shows |
|---|---|
| [hello](examples/hello.jai) | A file and packets |
| [encode_wav](examples/encode_wav.jai) | A WAV file to Opus: `.build/encode_wav in.wav out.opus 96` |
| [decode_file](examples/decode_file.jai) | An Opus file to WAV, with its tags: `.build/decode_file in.opus out.wav` |

## The raw C API

It's in `opus/c`, and handles pass straight to it. C's `opus_encoder_ctl` and the like take variable arguments, which Jai can't call everywhere, so `opus_shim_encoder_set` and `opus_shim_encoder_get` do their work, and the same for decoders:

```jai,ignore
C :: #import "opus/c";
DURATION :: C.OPUS_SET_EXPERT_FRAME_DURATION_REQUEST;
C.opus_shim_encoder_set(encoder.handle, DURATION, C.OPUS_FRAMESIZE_ARG);
```

## Using it at compile time

On Linux x64, `#run` can call everything here, for example to encode a sound into the program. It needs `lib/linux-x64/libopus.so`, which comes with the compiled library. Without it, such a call gives an error: a `libopus` of the system's is never loaded instead.

## Testing

The codec's official test vectors all decode as they should. They're a large download, so a separate job in CI does that, on Linux and Windows. **On macOS, they're untested.** The other tests compare with known tones, delays and file layouts, and with FFmpeg. They and the examples pass in CI on all five platforms, except that the compile-time test runs only on Linux x64. [MAINTAINING.md](MAINTAINING.md) has the details, and says how to build the library from source. [CHANGELOG.md](CHANGELOG.md) lists the changes that can break a program.

## License

A program that you distribute must come with these notices, for example in its documentation, and may not use the contributors' names to endorse it.

| Part | License | File |
|---|---|---|
| libopus, by Xiph.Org, Skype, Octasic, CSIRO, Mozilla, Amazon and others | BSD-3-Clause | [opus-COPYING](vendor/licenses/opus-COPYING), [opus-more-copyrights.txt](vendor/licenses/opus-more-copyrights.txt) |
| opusfile, by Xiph.Org | BSD-3-Clause | [opusfile-COPYING](vendor/licenses/opusfile-COPYING) |
| libogg, by Xiph.Org | BSD-3-Clause | [libogg-COPYING](vendor/licenses/libogg-COPYING) |

**Packages up to 1.6.1 don't have** `opus-more-copyrights.txt`.

The binding's own code is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE).

**Patents:** Opus is covered by patents, whose holders license them free of charge for implementing it: [Xiph.Org](https://datatracker.ietf.org/ipr/1524/), [Microsoft](https://datatracker.ietf.org/ipr/1914/) and [Broadcom](https://datatracker.ietf.org/ipr/1526/). Those licenses have conditions. Broadly, they end for anyone who makes a patent claim against Opus, and they cover use of the codec as specified. Read their terms for your case. In 2022, the company Vectis IP announced a pool of other patents for Opus, while Xiph.Org maintains that Opus is free of royalties. We haven't checked how that stands now. This is a summary, and not legal advice.
