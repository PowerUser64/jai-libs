# opus for Jai

Bindings for [libopus](https://opus-codec.org) 1.6.1, the codec of WebRTC, Discord and most of the web, for speech and music at 6 to 510 kbit/s and 2.5 to 120 ms of delay; with [opusfile](https://opus-codec.org/docs/opusfile_api-0.12/) 0.12 and [libogg](https://xiph.org/ogg/) 1.3.6 for reading `.opus` files, and an Ogg Opus writer in Jai. Encoder and decoder with every setting, packet loss concealment and forward error correction, surround sound, repacketizing, and whole files in one call. Linked statically, floating point, with SSE4.1, AVX2 and NEON code as upstream builds it.

## Quick start

No build step for consumers: `jaic build.jai -interp -- libs opus` downloads the archive for your platform into `lib/`, checked against `tools/prebuilts.sha256`.

```jai
#import "Basic";
#import "Math";
#import "opus";

main :: () {
    // A second of a 440 Hz tone, to a file and back.
    tone := NewArray(48000, float32);
    for * tone  it.* = 0.3 * sin(TAU * 440 * it_index / 48000.0);

    error := write_ogg_opus("tone.opus", tone, sample_rate = 48000, channels = 1, .{comments = .["TITLE=Tone"]});
    if error.kind { print("%\n", error_text(error)); exit(1); }

    audio, read_error := read_ogg_opus("tone.opus");    // always 48 kHz
    defer free_audio(*audio);
    print("% samples back, of %\n", audio.samples.count, tone.count);

    // Or packet by packet, as for a network stream.
    encoder, _ := open_opus_encoder(48000, channels = 1, .VOIP, .{bitrate = 24000, inband_fec = true, packet_loss_percent = 10});
    defer close(*encoder);
    decoder, _ := open_opus_decoder(48000, channels = 1);
    defer close(*decoder);
    packet := encode(*encoder, array_view(tone, 0, 960));    // 20 ms
    defer array_free(packet);
    out: [960] float32;
    samples := decode(*decoder, packet, out);
    print("% bytes for 20 ms, decoded to % samples\n", packet.count, samples);
}
```

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

Run the examples and tests from here:

```sh
jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin
jaic examples/encode_wav.jai -import_dir .. -exe examples/encode_wav.bin && ./examples/encode_wav.bin in.wav out.opus 96
jaic examples/decode_file.jai -import_dir .. -exe examples/decode_file.bin && ./examples/decode_file.bin in.opus out.wav
jacket test
```

All three examples run with no arguments, making their own input in `examples/`. `encode_wav` reads 16/24/32-bit PCM and float WAVs with any channel count, resampling rates Opus doesn't run at to 48 kHz with a small sinc resampler of its own; `decode_file` prints a file's header and tags and writes a WAV.

## Getting it into a project

1. Copy this folder, `bindings/opus/`, into `modules/` beside your program. It needs nothing else.
2. Or point at it: `jaic main.jai -import_dir path/to/jai-libs/bindings`.
3. Or with Jacket: `jacket dep add <this repository> --name opus --module bindings/opus`, then `jacket run`.

## What you need

Jacket and the platform's linker. Nothing at run time: the archive needs only libc and libm (Linux), libSystem (macOS) or the `/MD` CRT (Windows). It contains no C++.

## API

Everything from `#import "opus"`. The doc comments in [module.jai](module.jai) and [ogg.jai](ogg.jai) have the details, and `jacket doc` renders them.

**Packets.** Sample rates are 8, 12, 16, 24 or 48 kHz (`OPUS_SAMPLE_RATES`); frames last 2.5, 5, 10, 20, 40, 60, 80, 100 or 120 ms (`frame_samples(ms, rate)`). Samples are interleaved `[] float32` (nominally -1 to 1) or `[] s16`.

| | |
|---|---|
| `open_opus_encoder(rate, channels, application, options)`, `close(*e)` | One stream, 1 or 2 channels. `application` is `.AUDIO`, `.VOIP`, `.RESTRICTED_LOWDELAY`, `.RESTRICTED_SILK` or `.RESTRICTED_CELT` |
| `Opus_Encoder_Options` | `bitrate`, `complexity`, `vbr`, `constrained_vbr`, `inband_fec`, `packet_loss_percent`, `dtx`, `signal`, `max_bandwidth`, `bandwidth`, `force_channels`, `lsb_depth`, `prediction_disabled`, `phase_inversion_disabled`, with opus's defaults |
| `encode(*e, pcm, out)` → bytes, error | Into your buffer. `encode(*e, pcm)` returns a new packet instead |
| `set_bitrate`, `set_complexity`, `set_vbr`, `set_constrained_vbr`, `set_inband_fec`, `set_packet_loss_percent`, `set_dtx`, `set_signal`, `set_max_bandwidth`, `set_bandwidth`, `set_force_channels`, `set_lsb_depth`, `set_prediction_disabled`, `set_phase_inversion_disabled`, `set_application`, `configure` | Change settings between frames |
| `bitrate(e)`, `lookahead(e)`, `final_range(e)`, `in_dtx(e)`, `reset(*e)` | The bitrate in use; the delay in samples (Ogg's pre-skip); the range coder state; whether DTX is sending silence |
| `open_opus_decoder(rate, channels)`, `close(*d)` | Decodes any packet, at any rate, to 1 or 2 channels |
| `decode(*d, packet, out)` → samples per channel | `decode(*d, packet)` returns new samples instead. An empty packet means a lost one |
| `conceal(*d, out)` | Packet loss concealment, for `out`'s duration |
| `decode_fec(*d, next_packet, out)` | Rebuilds a lost packet from FEC data in the one after it |
| `set_gain(*d, db)`, `last_packet_duration(d)`, `final_range(d)`, `pitch_hz(d)`, `reset(*d)` | |
| `packet_info(packet)` | Mode (SILK, hybrid, CELT), bandwidth, channels, frames, samples, whether it carries FEC data |
| `merge_packets(packets)`, `split_packet(packet)`, `pad_packet(packet, size)`, `unpad_packet(packet)` | The repacketizer: frames joined or split without re-encoding |
| `open_surround_encoder(rate, channels, mapping_family)`, `open_multistream_encoder(...)`, `open_multistream_decoder(...)` | Up to 255 channels as several streams in one packet; family 1 is the Vorbis-order layouts up to 7.1. Same `encode`, `decode`, setters |
| `opus_version()` | "libopus 1.6.1" |

**Files.** Reading is at 48 kHz, with pre-skip, end trimming and the header's gain applied.

| | |
|---|---|
| `write_ogg_opus(path, pcm, rate, channels, options)`, `encode_ogg_opus(pcm, rate, channels, options)` | A whole file, or its bytes. `Ogg_Opus_Options`: `application`, `encoder`, `frame_ms`, `comments`, `vendor`, `output_gain_db`, `serial`. More than 2 channels become surround |
| `open_ogg_opus_encoder(path, rate, channels, options)`, `make_ogg_opus_encoder(...)`; `write(*e, pcm)`, `finish(*e)`, `close(*e)` | The same, streaming: any amount at a time |
| `open_ogg_opus_writer(path, head, tags)`, `make_ogg_opus_writer(head, tags)`; `write_packet(*w, packet, samples)`, `finish(*w, total_samples)`, `close(*w)` | Pages from packets you encoded yourself, with exact end trimming |
| `read_ogg_opus(path)`, `decode_ogg_opus(bytes)` → `Opus_Audio` | A whole file. Release with `free_audio(*audio)` |
| `open_ogg_opus(path, stereo)`, `open_ogg_opus_memory(bytes, stereo)`, `close(*f)` | `f.head` is the `Ogg_Opus_Head`; `stereo` downmixes everything to two channels |
| `read(*f, out)`, `seek(*f, sample)`, `tell(f)`, `total_samples(f)`, `average_bitrate(f)` | Sample-accurate seeking |
| `tags(f)`, `tag(f, "TITLE")` | Vendor and `KEY=value` comments |
| `ogg_crc(bytes)` | The Ogg page checksum |

Things worth knowing:

- **Errors** are an `Opus_Error` returned last: `kind` (an enum, `.NONE` on success, so `if error.kind`), `code` (opus's or opusfile's number) and `message` in temporary storage. `error_text(error)` gives one line. `.INVALID_PACKET` from `decode` leaves the decoder usable: conceal that packet and go on. `.HOLE` from `read` means data was missing; reading goes on after it.
- **Memory.** libopus and opusfile use `malloc` for their own state, which `close` frees. What this module returns (packets, samples, `Opus_Audio`, a writer's `bytes`) comes from `context.allocator`, so `,, temp` works. `tags(f)` and `tag(f, ...)` are borrowed until `close`. `open_ogg_opus_memory` reads your bytes in place: keep them until `close`.
- **Zero values and `close`.** Every `close` is safe twice and on a zero or failed value. A zero handle gives `.NOT_OPEN` from anything returning an error, and the getters (`lookahead`, `bitrate`, ...) assert.
- **Delay.** Decoded audio lags the encoder's input by `lookahead(e)` samples: 312 at 48 kHz (6.5 ms), 120 with `.RESTRICTED_LOWDELAY`. Ogg Opus stores it as pre-skip, and `read` removes it, so a file reads back sample-aligned and exactly as long as what was written.
- **FEC** applies only in SILK and hybrid modes (speech settings, lower bitrates), and needs `inband_fec` and a nonzero `packet_loss_percent`. The encoder still leaves it out of packets it judges cheap to conceal; `packet_info(p).has_fec` tells.
- **Seeking** restarts the decoder 80 ms early, as RFC 7845 asks; its state then converges on reading straight through rather than matching it at once (by about 6 dB per 20 ms on a pure tone). Positions are exact. opusfile likewise drops 80 ms after a gap in damaged data.
- **Sample rates** other than the five Opus has must be resampled first, for example with this repository's soxr binding; files always decode at 48 kHz.
- **Threads.** One handle per thread; separate ones are independent.
- **Logging.** libopus and opusfile log nothing (assertions are off). This module logs nothing.
- **`for` loops:** this module has none. Names that could clash are prefixed (`open_opus_encoder`, `Opus_Audio`, `opus_version`) and the rest resolve by their first argument's type, so a plain `#import` beside `ffmpeg` works, as `tests/with_ffmpeg.jai` does.
- **Not included:** opus's neural extras (deep PLC, DRED, OSCE), which upstream leaves off by default and which add about 20 MB of weights; the ambisonics projection API, which is in the raw API (`opus_projection_*`) but not wrapped; opusfile's HTTP streaming (libopusurl).

### The raw C API

It's private to the module, so that plain imports stay clean. To reach it, import it under a name you choose. It's the same module, so handles pass straight to it:

```jai
C :: #import "opus/c";
C.opus_shim_encoder_set(encoder.handle, C.OPUS_SET_EXPERT_FRAME_DURATION_REQUEST, C.OPUS_FRAMESIZE_ARG);
```

**Changed after 1.6.1:** C's `long` in `C.ogg_packet`, `C.ogg_page`, `C.ogg_stream_state` and `C.oggpack_buffer` is `C.C_Long`: 32 bits on Windows, 64 elsewhere. It was `s64` everywhere, so on Windows a procedure given to `C.op_set_decode_callback` read wrong fields. Code for Linux and macOS alone doesn't change. Elsewhere, write `bytes: s64 = packet.bytes;`, not `bytes := packet.bytes;`, for an `s64` on every system.

opus's `*_ctl` functions are variadic, which Jai can't call portably (arm64 macOS passes variadic arguments differently), so they're left out and reached through fixed-arity ones in [tools/opus_shim.c](tools/opus_shim.c): `opus_shim_encoder_set(st, request, value)`, `opus_shim_encoder_get(st, request, *value)` and the same for decoders and multistream ones.

### Using it at compile time

The linux-x64 archive comes with `lib/linux-x64/libopus.so`. With it in place, compile-time code can call everything here: `#run` can encode a sound into a constant, and the final program still links the static archive. Without that file, `#run` gives a clear error, and can't silently load a system `libopus`. `tools/make_shared.jai` makes it for the host, from the archive; publishing does this too. Only linux-x64 has been run. Nothing here calls back from C, so the known problem with callbacks into `#run` doesn't arise.

## Why opusfile for reading, and Jai for writing

An Ogg Opus *reader* has to handle what files in the wild contain: chained streams, pages lost or damaged in the middle, bad timestamps, seeking by bisection with the 80 ms pre-roll, gain, and end trimming. opusfile is Xiph's reader, does all of that, and is small (four C files over libogg's two), BSD-licensed like opus, and has no dependency beyond libogg. Rewriting it would trade tested code for new bugs.

A *writer* has none of that: an OpusHead packet, an OpusTags packet, then audio packets laced into pages with a CRC and a granule position, which RFC 7845 and RFC 3533 specify completely, in a little over 200 lines of [ogg.jai](ogg.jai). Neither opusfile nor libogg's API offers end trimming or the RFC's page rules directly (libopusenc would, at the cost of a third library and its own resampler), and libogg stays private to the archive, so nothing else in a program sees it. The writer's output is checked by opusfile, by FFmpeg's independent demuxer and decoder, and by a page parser in the tests.

## Platforms

| Platform | Status |
|---|---|
| linux-x64, linux-arm64, macos-arm64, macos-x64, windows-x64 | Tests and examples run by CI on Jacket 0.45.0, against archives built there |
| linux-x64, linux-arm64, windows-x64 | The `opus` workflow's `vectors` job also decodes the RFC 8251 test vectors (run 48503907263). It hasn't completed on macOS yet: its only macOS run was cancelled |
| linux-x64 | Also ran locally on Jacket 0.45.0 with the test vectors, and `#run` from the published `.so` |

The archives are published by the `publish-prebuilts` workflow (mode `release`) to this repository's release `opus-1.6.1-1`, about 0.6 to 1 MB each.

## How it was checked

What's committed in `tests/`, all with audio generated in the test:

- **RFC 6716/8251 test vectors** (`vectors.jai`): all twelve, decoded mono and stereo as upstream's `run_vectors.sh` does. Every packet must end in the range coder state recorded in the bitstream, which checks the entropy decoding bit for bit, and every decoding must pass upstream's `opus_compare` quality metric. On linux-x64 all 24 pass with no range mismatch; average quality 97.0 % mono and 99.9 % stereo. The vectors are a 75 MB download, so this skips without them; `tools/fetch_testvectors.jai` gets them, and the workflow's `vectors` job runs it on every platform it tests.
- **opus_compare** is ported to Jai (`opus_compare.jai`, BSD, from libopus), with an FFT in place of its direct DFT to make it 30 times faster. Against upstream's own C `opus_compare`, built from the 1.6.1 source and run on the same decodings, the quality agrees to the printed digit (93.5 and 93.5, 96.1 and 96.2, 99.8 and 99.8, and 100.0) and the weighted error within 3.5 %.
- **Round trips** against values known without libopus: a 1 kHz sine at every frame size from 2.5 to 120 ms keeps its frequency within 0.05 Hz and its level within 0.5 dB, with SNR over 20 dB, after exactly the lookahead the encoder reports; cross-correlation of noise measures that delay at 8, 16, 24 and 48 kHz and for low-delay mode (52, 104, 156, 312, 120 samples); stereo and 5.1 keep each channel's own tone on its channel; SILK reports the 200 Hz pitch of a buzz; CBR packets are exactly bitrate × duration / 8 bytes; VBR averages within 15 % of the target; encoder and decoder final ranges agree and a damaged packet breaks that.
- **PLC and FEC**: a lost packet in a tone is concealed to within half its RMS; with in-band FEC a lost speech-like packet is rebuilt from the next one with less than 0.7 times concealment's error. **DTX**: silence shrinks to packets of 2 bytes or less.
- **The TOC table** of RFC 6716 section 3.1 for SILK, hybrid and CELT configurations, frame-count codes and invalid packets; merging four packets decodes to exactly the same samples as decoding them in turn.
- **Ogg**: the CRC check value; the page layout of RFC 7845 (OpusHead alone on the BOS page, OpusTags ending its page, granule positions, EOS at pre-skip + length) by a page parser in the test; read back through opusfile to exactly the length written, sample-aligned, at 8 to 48 kHz, 1, 2 and 6 channels; tags, gain, sample-exact seeking; packets of 1 to 70000 bytes across page boundaries; a damaged page (one gap, the rest read) and a truncated file.
- **FFmpeg, independently** (`with_ffmpeg.jai`, through this repository's FFmpeg binding, in the same program): a file written by FFmpeg's native Opus encoder and Ogg muxer reads here to exactly its length, frequency, level and alignment, and every page's CRC agrees with `ogg_crc`; a stereo file written here reads in FFmpeg's demuxer and native decoder to exactly its length, with its tags and channels. By hand, `ffprobe` and `ffmpeg` 8 also read the examples' files, 5.1 included, and decode them to the exact sample count.
- **Errors and lifetimes**: bad rates, channel counts, frame sizes, settings and buffers; zero values; double `close`; writer states; `#run` at compile time.

Each of these mutations, tried one at a time on linux-x64, made tests fail: pre-skip one sample too long (1 of 4 Ogg tests), the CRC polynomial changed (6 of 7), `decode_fec` replaced by concealment (the FEC test), `lookahead` reported one sample high (both delay tests), and end trimming left out (3 of 4).

opus isn't in the integration test (`tests/integration/all_bindings.jai`) yet, so CI doesn't link it with every other binding in one program. On Linux and macOS the archive exports only the 155 functions of opus's, opusfile's and the shim's public headers; libopus's internal `celt_*`, `silk_*` and `ec_*` names and libogg are private to it. On Windows, where COFF can't hide them, libogg's names are still renamed at compile time (`opus_private_ogg_*`), but libopus's internal names stay global: a program that links another copy of libopus on Windows would clash. FFmpeg's own Opus decoder uses `ff_` names and doesn't.

## Maintainers

`tools/build_libs.jai` compiles opus, opusfile and libogg from their release tarballs (pinned SHA-256s, the same as Xiph's published `SHA256SUMS`) with `compile_c`, with no CMake or autotools, using the source lists in opus's own `.mk` files and the defines its CMake would set: floating point, `OPUS_HAVE_RTCD` with SSE, SSE2, SSE4.1 and AVX2+FMA on x86-64 (each in its own files with its own flags, picked at run time by CPUID), NEON presumed on arm64, hardening and stack protection on, no assertions, no DNN. It does nothing if the archive exists, unless given `-- force`.

| Platform | Needs |
|---|---|
| Linux | `cc`, `ld`, `objcopy`, `nm`, `ar` |
| macOS | Xcode Command Line Tools |
| Windows | A Visual Studio prompt (`cl`, `lib`) |

```sh
jaic tools/build_libs.jai -interp -- force       # the archive
jaic tools/generate.jai -interp                  # c/module.jai, from vendor/include/ and tools/opus_shim.h
jaic tools/make_shared.jai -interp               # the .so for compile-time use, on Linux
jaic tools/fetch_testvectors.jai -interp         # the RFC test vectors, into .build/
```

To cross-build for Linux arm64 with Zig: put `cc` and `ar` wrappers for `zig cc -target aarch64-linux-gnu.2.28` and `zig ar` first on PATH, then `jaic tools/build_libs.jai -interp -- force target=linux-arm64 ld=ld.lld objcopy=llvm-objcopy nm=llvm-nm`.

## License

| Part | License | Where |
|---|---|---|
| libopus 1.6.1 | BSD-3-Clause (Xiph.Org, Skype, Octasic, CSIRO, Mozilla, Amazon and others) | In the archive; [vendor/licenses/opus-COPYING](vendor/licenses/opus-COPYING), and the copyright lines that it leaves out, in [opus-more-copyrights.txt](vendor/licenses/opus-more-copyrights.txt) |
| opusfile 0.12 | BSD-3-Clause (Xiph.Org) | In the archive; [vendor/licenses/opusfile-COPYING](vendor/licenses/opusfile-COPYING) |
| libogg 1.3.6 | BSD-3-Clause (Xiph.Org) | In the archive; [vendor/licenses/libogg-COPYING](vendor/licenses/libogg-COPYING) |
| `tests/opus_compare.jai` | BSD (Xiph.Org, Mozilla), ported from libopus's `src/opus_compare.c`, notice kept in the file | Tests only |
| This binding's Jai code, `tools/opus_shim.c` | MIT, as the rest of this repository | |

All three are permissive: a program you distribute must reproduce their copyright notices and disclaimers (the files above) in its documentation, and may not use their contributors' names to endorse it. Nothing here is copyleft.

**Patents.** Opus is covered by patents, which their holders license royalty-free for implementing it. libopus's `COPYING` points to the licenses declared to the IETF by [Xiph.Org](https://datatracker.ietf.org/ipr/1524/), [Microsoft](https://datatracker.ietf.org/ipr/1914/) and [Broadcom](https://datatracker.ietf.org/ipr/1526/). These are conditional: broadly, they end for anyone who brings a patent claim against Opus implementations, and they cover use of the codec as specified. Read their terms for your case. Separately, a third-party patent pool for Opus was announced in 2022 by Vectis IP; Xiph.Org maintains that Opus is royalty-free. Unverified here: check current status. This is a summary, not legal advice.
