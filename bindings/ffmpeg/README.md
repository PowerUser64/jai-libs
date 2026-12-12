# ffmpeg for Jai

Bindings for [FFmpeg](https://ffmpeg.org) 9.1: open media files, iterate packets and decoded frames with `for`, scale, resample, filter, encode and mux. It's a static LGPL build, with zlib and dav1d inside it and no system library dependencies.

## Quick start

The archive isn't in git. From the root of this repository, `jaic build.jai -interp -- libs ffmpeg` downloads and checks it, into `lib/`. A [package](../../README.md#packages) already has it.

```jai
#import "Basic";
#import "ffmpeg";

main :: () {
    media, err := open_media("movie.mp4");
    if err.kind { print("%\n", error_text(err)); exit(1); }   // "NOT_FOUND: opening movie.mp4: No such file or directory"
    defer close(*media);

    for media.streams print("#%: % %\n", it.index, it.kind, it.codec_name);
    for frame: video_frames(*media) print("%x% at % s\n", frame.width, frame.height, frame_seconds(frame));
    if media.last_error.kind print("%\n", error_text(media.last_error));
}
```

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

Run the examples and tests from here. With no arguments, each example first generates a clip to work on.

```sh
jaic examples/hello.jai      -import_dir .. -exe examples/hello.bin      && ./examples/hello.bin       # what the build contains
jaic examples/generate.jai   -import_dir .. -exe examples/generate.bin   && ./examples/generate.bin    # synthesize and encode an MP4
jaic examples/probe.jai      -import_dir .. -exe examples/probe.bin      && ./examples/probe.bin       # print streams
jaic examples/decode_raw.jai -import_dir .. -exe examples/decode_raw.bin && ./examples/decode_raw.bin  # raw RGB24 and PCM
jaic examples/transcode.jai  -import_dir .. -exe examples/transcode.bin  && ./examples/transcode.bin   # MP4 to FFV1 and FLAC, through a filter
jacket test
```

## Getting it into a project

1. Copy this folder, `bindings/ffmpeg/`, into `modules/` beside your program. It needs nothing else.
2. Or point at it: `jaic main.jai -import_dir path/to/jai-libs/bindings`.
3. Or with Jacket: `jacket dep add <this repository> --name ffmpeg --module bindings/ffmpeg`, then `jacket run`.

`for` over the iterators needs a plain `#import "ffmpeg";`. With a named import, a local `using` of it works too.

## What you need

Jacket and a platform linker, the same things a Jai hello world needs: `cc` on Linux, Xcode Command Line Tools on macOS, Visual Studio build tools on Windows. You don't need a C compiler for FFmpeg, nasm, make, or any system FFmpeg package. FFmpeg is linked statically, and the program depends only on the C library (and `bcrypt` and friends on Windows, which are part of the OS).

Targets are `linux-x64`, `linux-arm64`, `macos-arm64`, `macos-x64` and `windows-x64`. Any other target stops with a clear compile error. Tests and examples are linked and run in CI on all five, on native runners.

The archive is about 22 MB on linux-x64, 16 MB on linux-arm64, 20 MB on macos-x64, 16 MB on macos-arm64 and 35 MB on windows-x64; the download is 6.5 to 11.5 MB.

## What's in the build

Everything is off (`--disable-everything --disable-autodetect --disable-network`), then this is on, with FFmpeg's own code apart from zlib 1.4 and dav1d 1.5.5. `tools/build_libs.jai` holds the exact list, and `ffmpeg_configuration()` reports it at run time.

| Kind | Components |
|---|---|
| Video decoders | h264, hevc, vp8, vp9, mpeg1video, mpeg2video, mpeg4, h263, mjpeg, prores, dnxhd, theora, ffv1, ffvhuff, huffyuv, utvideo, rawvideo, qtrle, and AV1 through dav1d, 8, 10 and 12 bits, as the decoder `libdav1d` |
| Video encoders | mpeg4, mpeg2video, mpeg1video, h263, mjpeg, prores, prores_ks, dnxhd, ffv1, ffvhuff, huffyuv, utvideo, rawvideo |
| Image codecs | png, gif, bmp, tiff, qoi, targa, pam, pbm, pgm, pgmyuv, ppm, and a webp decoder |
| Audio decoders | aac, aac_latm, mp1, mp2, mp3, flac, alac, vorbis, opus, ac3, eac3, wavpack, pcm (many), adpcm_ms, adpcm_ima_wav |
| Audio encoders | aac, mp2, ac3, eac3, flac, alac, opus and vorbis (both need `allow_experimental`), wavpack, pcm (many) |
| Subtitles | ass, ssa, srt, subrip, webvtt, movtext |
| Demuxers | mov/mp4, matroska/webm, avi, mpegts, mpegps, ogg, flv, nut, wav, flac, aac, mp3, ac3, eac3, aiff, caf, h264, hevc, mpegvideo, m4v, mjpeg, ivf, yuv4mpegpipe, rawvideo, gif, image2, concat, subtitles, raw pcm |
| Muxers | mp4, mov, m4v, ipod, matroska, webm, avi, mpegts, ogg, opus, flv, nut, wav, flac, adts, mp2, mp3, ac3, eac3, aiff, caf, raw h264/hevc/m4v/mjpeg, ivf, yuv4mpegpipe, rawvideo, gif, image2, segment, subtitles, raw pcm, null, framecrc, framemd5, md5, crc, hls |
| Filters | scale, format, fps, setpts, trim, crop, pad, hflip, vflip, transpose, rotate, overlay, colorspace, hstack, vstack, negate, lut, gblur, unsharp, bwdif, select, drawbox, tile, thumbnail, color, testsrc, split, aresample, aformat, atrim, asetpts, volume, amix, amerge, pan, channelmap, channelsplit, aecho, loudnorm, dynaudnorm, highpass, lowpass, equalizer, atempo, sine, anoisesrc, showwaves, and a few more |
| Protocols | file, pipe, data. No network protocols |

What that leaves out, and why:

- **H.264, HEVC, VP8, VP9 and AV1 encoders**: FFmpeg has no native ones for these. x264 and x265 are GPL external libraries. `add_video_stream` with `.H264` fails with a clear error. For an MP4 that plays widely, use MPEG-4 Part 2 (the default here) or copy existing H.264 packets with `add_copy_stream`.
- **APNG, EXR**: not in the list.
- **Hardware acceleration, capture devices, network**: disabled.
- **The `dash` muxer, the `hls` demuxer, bitmap subtitles (DVD, Blu-ray), `drawtext`, and the `zscale` and `tonemap` filters**: not in the list. HDR video can be decoded, but not tone mapped to ordinary colors.

AV1 files open like any other, as FFmpeg picks the decoder by codec. By name, it's `libdav1d`: `ffmpeg_has_decoder("libdav1d")` is true, and `ffmpeg_has_decoder("av1")` is false, because FFmpeg's own `av1` decoder, which needs hardware, isn't built. 12-bit AV1 decodes too, and Matroska files with zlib-compressed headers open, both checked by hand against a separate ffmpeg; the tests here have neither.

## API

| Call | Purpose |
|---|---|
| `open_media(path)`, `open_media_memory(bytes)`, `open_media_stream(read, seek, user_data)`, `close(*m)` | Open an input, from a file, bytes or your own callbacks. `m.streams` has a typed `Media_Stream_Info` per stream, with rotation, title and disposition. `m.chapters` and `m.start_seconds` are there too |
| `for packet: packets(*m)` | Every packet, in file order |
| `for frame: video_frames(*m)`, `audio_frames(*m)`, `frames(*m, stream)` | Decoded frames of one stream |
| `for frame: decoded_frames(*m, packet)`, `drain_decoder(*m, stream)` | The frames of one packet, and what's left at the end; for decoding several streams in one pass |
| `frame_at(*m, stream, seconds)` | The frame showing at a time: seeks to the keyframe and decodes forward |
| `for cue: subtitles(*m, stream)` | Timed plain text of a text subtitle stream |
| `next_frame`, `read_packet`, `open_decoder`, `best_stream`, `seek`, `metadata`, `for tag: metadata_tags(*m)` | The same without `for`, and the rest of input |
| `position_seconds(*m, frame)`, `is_keyframe(frame or packet)`, `channel_layout_name(stream or frame)` | A frame's time from the start of the file, for progress; and some questions about what was read |
| `video_plane(frame, i)`, `plane_row(plane, y)` | Pixel bytes of a video frame |
| `audio_samples(frame, s16, channel)` | Samples of an audio frame as `[] T`, checked against its format |
| `frame.pixel_format`, `frame.sample_format`, `frame_seconds`, `to_seconds`, `to_float64` | Formats, times and fractions |
| `alloc_video_frame`, `alloc_audio_frame`, `clone_frame`, `make_writable`, `close(*frame)` | Frames of your own |
| `make_scaler`, `scale_frame`, `close(*s)` | Convert size and pixel format, honoring the source's range and colorspace tags |
| `make_resampler`, `resample_frame`, `flush_resampler`, `close(*r)` | Convert rate, channels and sample format |
| `make_filter_graph`, `make_filter_graph_inputs`, `for out: filtered_frames(*g, frame, input)`, `drain_filter(*g)`, `close(*g)` | Filters with one output and any of up to 8 inputs, written like `-vf`, `-af` and `-filter_complex` |
| `create_media(path, format, options)`, `create_media_stream(format, write, seek, user_data, options)` | Start an output, to a file or your own callback. `options` are the container's, such as `"movflags=faststart"` |
| `add_video_stream`, `add_audio_stream`, `add_copy_stream`, `add_subtitle_stream`, `set_metadata`, `copy_metadata` | Add its streams and metadata |
| `begin_writing`, `write_frame`, `write_packet`, `write_subtitle`, `finish_writing`, `close(*w)` | Write it. `write_frame` converts frames to fit the stream, and rechunks audio to the encoder's frame size |
| `set_ffmpeg_log_level`, `set_ffmpeg_log_handler`, `use_ffmpeg_context_logger`, `reset_ffmpeg_log_handler` | Control logging, or receive log lines |
| `ffmpeg_version`, `ffmpeg_license`, `ffmpeg_configuration`, `ffmpeg_has_decoder`, `ffmpeg_has_encoder`, `ffmpeg_decoder_names`, `ffmpeg_encoder_names`, `ffmpeg_muxer_names`, `ffmpeg_demuxer_names` | What this build is |

## Doing the usual things

**A thumbnail at a time.** `seek` only reaches the keyframe before a time, and in many files that's seconds away, so use `frame_at`. `seconds`, `seek` and `position_seconds` count from the start of the file. `frame_seconds` shows the timestamps as they are, which in most MPEG-TS start above 1.

`frame_at` gives what decoding from the beginning gives, bit for bit, on the video tried: H.264, HEVC, MPEG-1, 2 and 4, VP8, Theora and MJPEG, in MP4, MOV, Matroska, AVI, FLV, Ogg, NUT, IVF, MPEG-TS and MPEG-PS. Audio has the same time, with these limits, checked against linear decoding: AAC and MP3 match; MP2 and AC-3 differ by a rounding step, because those decoders dither as they go, and `ffmpeg -ss` differs the same way; a few Opus frames differ, and Vorbis in its last 0.3 s; PCM in WAV and AIFF has no fixed frames, so a seek starts them elsewhere, with the right samples. Raw H.264 has no timestamps to seek by, and gives an error.

```jai
frame, err := frame_at(*media, best_stream(*media, .VIDEO), media.duration_seconds / 10);
if err.kind { print("%\n", error_text(err)); return; }

// The path picks the encoder: "thumb.png" is a lossless PNG, with no settings needed. For a JPEG, 2 is high quality, as with ffmpeg -q:v.
writer, _ := create_media("thumb.jpg");
defer close(*writer);
stream, _ := add_video_stream(*writer, .{ codec = .MJPEG, width = 128, height = 72, quality = 2 });
begin_writing(*writer);
write_frame(*writer, stream, frame);
finish_writing(*writer);
```

Frames aren't turned for you. For a phone's video, `rotation_degrees` says how far clockwise to turn them, and a filter does that: `transpose=clock` for 90, `transpose=cclock` for 270, and `hflip,vflip` for 180. `sample_aspect_ratio` says the same for non-square pixels.

**Copying streams**, to change container or to cut without re-encoding:

```jai
writer, _ := create_media("out.mkv");
defer close(*writer);
out: [..] *Media_Output_Stream;
for media.streams {
    stream, _ := add_copy_stream(*writer, it); // Keeps its language, title and disposition.
    array_add(*out, stream);
}
writer.start_seconds = media.start_seconds + cut; // Optional: the time that becomes zero.
copy_metadata(*writer, *media);                   // The file's tags and chapters.
begin_writing(*writer);
seek(*media, cut);
// A packet's stream_index is always within media.streams: a stream that appears later in a broadcast is left out.
for packet: packets(*media) write_packet(*writer, out[packet.stream_index], packet);
finish_writing(*writer);
```

Each container takes only some codecs, and `begin_writing` fails on the rest, with the reason in FFmpeg's log. Text subtitles change form between containers, which `subtitles` and `add_subtitle_stream` can do. An MP4 for the web wants `options = "movflags=faststart"`.

**Transcoding** is the same, with `add_video_stream` and `add_audio_stream`, a `decoded_frames` loop and `drain_decoder` at the end. Set `frame_rate` from the source stream, and for variable frame rate set `time_base` too.

A video frame whose timestamp isn't after the last one's, in the stream's ticks, is an error from `write_frame`: faster input than the stream's rate, the same frame again, or a second file. `late_frames` in the settings chooses otherwise. `.DROP` leaves it out and counts it in `stream.dropped_frames`, as `ffmpeg -r 25` does. `.NEXT_TICK` keeps every frame and lets the time slip, for holding a picture or joining files. A frame with `pts` set to `MEDIA_NO_TIMESTAMP` is always the next.

To make a clip, set `start_seconds` the same way, and `seek` a second before the cut rather than to it, as the audio around a keyframe can be stored ahead of it. `write_frame` leaves out what's before the cut, and cuts audio there to the sample.

**HLS** to files: `create_media("live.m3u8", "hls", "hls_time=6:hls_list_size=0:hls_playlist_type=vod")`, then encode or copy packets. Segments go beside the playlist, as `live0.ts` and so on, and cut at the first keyframe after each `hls_time`, so set `gop_size` to suit. Add `hls_segment_type=fmp4` for fragmented MP4. Only file paths work: no network protocol is built, so an `http://` output is an error, and nothing here can read a playlist back, as the `hls` demuxer isn't built. The `segment` muxer still works too.

**Your own I/O.** `open_media_stream` and `create_media_stream` take procedures in place of a path, for sockets, pipes and encryption. A negative return stops whatever FFmpeg is doing with `.CANCELLED`. To cancel a plain loop, `break`, then `finish_writing` still leaves a valid file.

## Changes that can break a program

This API has no outside users yet, and these changed when it was tried against real programs' jobs.

- `write_frame` used to move a video frame not after the last along by a tick. It's now an error, until `late_frames` says otherwise.
- `write_frame` used to start audio at zero whatever its timestamps. A decoded frame's now places it.
- An option an encoder or container doesn't know, in `options`, used to be ignored. It's now an error.
- With no `codec`, `add_video_stream` looks at the path as well as the container, so `thumb.png` holds a PNG, where it used to hold a JPEG. A path naming an image format that isn't built, such as `.exr`, fails rather than holding a JPEG.
- A frame in the wrong range for the encoder is now converted: limited to full for JPEG, full to limited for an untagged encoder. It used to be written as it was, and looked wrong.
- `add_copy_stream` now keeps language, title, disposition and aspect ratio.
- `frames` on a subtitle or data stream is now `.INVALID_ARGUMENT`, where it aborted the process, and `decoded_frames` gives nothing for one.
- `read_packet` and `packets` leave out streams that appear after opening.
- `Ffmpeg_Error_Kind` gains `.CANCELLED`, and `Ffmpeg_Filter_Iterator`'s `input` frame is now `frame`, with `input` the number of the graph's input.
- `Ffmpeg_Scaler` honors a source's range for YUV output too, which it only did for RGB.

## Details

**Sizes** are plain `int`: a `w := 640` passes straight to a width. A size that isn't above zero, or doesn't fit FFmpeg's 32 bits, is an error.

**Errors** are `Ffmpeg_Error` values, returned last: `kind` is `.NONE` on success, or `.END_OF_FILE`, `.NOT_FOUND`, `.INVALID_DATA`, `.INVALID_ARGUMENT`, `.OUT_OF_MEMORY`, `.CANCELLED` or `.OTHER`. `code` is FFmpeg's own number, and `message` is readable text in temporary storage. `error_text(err)` gives one line. Errors never need freeing. Iterators can't return values, so a failure ends the loop and sets `m.last_error`, which `packets` and `frames` clear when they start. `decoded_frames` and `filtered_frames` run once per input inside a longer loop, so they leave it alone, and a failure stays until you look. A zero, failed or closed value gives `.INVALID_ARGUMENT`, or an empty result where the doc comment says so, and doesn't crash.

**Cleanup** is `close(*x)` for everything: it zeroes the value, and it's safe twice and on a zero or failed one, so `defer close(*x);` right after opening always works. Closing a borrowed frame only clears your copy.

**Memory.** FFmpeg allocates its contexts, frames and packets with its own `av_malloc`, not `context.allocator`.

| What | Comes from |
|---|---|
| `Media_File` and `Media_Writer` bookkeeping | `context.allocator` at the open, and freed there by `close`, whatever is current then. `,, temp` works if `close` comes before temporary storage is reset |
| `Ffmpeg_Scaler`, `Ffmpeg_Resampler`, `Ffmpeg_Filter_Graph`, frames | FFmpeg's. No allocator is involved |
| `ffmpeg_decoder_names` and the other lists | `context.allocator`, and `,, temp` works; the names in them are static |
| A frame from an iterator, scaler, resampler or filter graph, and a packet from `packets` | Borrowed. Each doc comment says for how long. `clone_frame` keeps one |
| `error.message`, `error_text` | Temporary |
| `codec_name`, `container_name`, `pixel_format_name` | Static |
| `metadata`, `language`, `title`, `metadata_tags`, `chapters` | Borrowed from the `Media_File`, until `close` |
| A cue's `text` from `subtitles` | Borrowed, during its iteration |

**Frames and packets** are `Media_Frame` and `Media_Packet`: small values with `using raw` over FFmpeg's structs, so `frame.width` and `frame.pts` work, and `frame.pixel_format` is `frame.format` with its type. A zero value has a null `raw`, which `next_frame`, `read_packet` and the like give for "no more". Arguments are read-only in Jai, so to set a field on a frame passed in, write `frame.raw.pts = 1;`.

**The raw C API** is out of plain imports, so another binding's `C` can't get in the way. To reach it, write `C :: #import "ffmpeg/c";` under FFmpeg's own names: `C.avcodec_send_packet`, `C.AVCodecContext`, and the hand-written macros `C.AVERROR_EOF`, `C.av_q2d`, `C.AV_PIX_FMT_RGB32`. It's the same module this one uses, so `frame.raw`, `packet.raw`, `media.format`, `stream.encoder` and `to_ffmpeg_error(code)` all connect straight to it. A few fields, such as `frame.color_range`, keep FFmpeg's C enums, because they come through `using`.

**Changed after 9.1-2:** in the raw module, `AVFilterGraph.execute` is an `avfilter_execute_func`, and the `func` it gets is an `avfilter_action_func` to call as it is. Both were declared as pointers to procedure variables, where C has function pointers. If you set `graph.execute`:

- **Your procedure has to change its own parameter**, or it no longer compiles: `func: *C.avfilter_action_func` becomes `func: C.avfilter_action_func`, and a cast of `func` before calling it goes: `func(ctx, arg, job, nb_jobs)`.
- Variables, fields and parameters of yours declared as `*C.avfilter_execute_func` or `*C.avfilter_action_func` lose the `*`.
- `graph.execute = xx my_execute` still compiles. Drop the `xx`, so that the compiler checks the procedure's type.

**Types:** seven have just the names they have in C: `C.AVFilterGraph`, which was `C.AVFilterGraph_1` or `C.AVFilterContext.AVFilterGraph`, and likewise `AVBitStreamFilter`, `AVBitStreamFilterGraph`, `AVCodecParser`, `AVHWAccel`, `AVOption` and `AVStreamGroup`. `C.AVCodecContext.AVCodecInternal` is `C.AVCodecInternal`. `C.AV_CODEC_ID_H265` and `C.AV_CODEC_ID_H266` pass where an `AVCodecID` is wanted, without a cast. `C.AV_CODEC_FLAG_CLOSED_GOP` and `C.AV_CODEC_FLAG2_ICC_PROFILES` are `u32`, as in C, so shifting them wraps at 32 bits, and `~C.AV_CODEC_FLAG_CLOSED_GOP` clears the upper half of a 64-bit mask too: write `~cast(int) C.AV_CODEC_FLAG_CLOSED_GOP`. `x := C.AV_CODEC_ID_H265` is an `s64`: write `x: s32 = C.AV_CODEC_ID_H265;` for an `s32`.

**Logging** goes to stderr at FFmpeg's default INFO level until you change it. `use_ffmpeg_context_logger()` sends it to `context.logger`, captured at that call. `set_ffmpeg_log_handler` sends it to a procedure instead. Either can run on FFmpeg's worker threads, with a fresh context that has its own temporary storage. All of these are process-wide.

## Using it at compile time

Compile-time code can call FFmpeg if a shared build sits beside the archive. At 13 MB it isn't published, so it's opt-in, on Linux only, and the file is git-ignored:

```sh
jaic tools/make_shared.jai -interp    # needs zig; writes lib/<host>/libffmpeg.so
```

With it in place, `#run ffmpeg_version()` and `#run` scaling work, and the final program still links the static archive, with no shared library at run time. Without it, `#run` gives a clear error, and can't silently load a system `libffmpeg`, which may be another version. It has been run on linux-x64 only. C can't yet call back into `#run` code, so `open_media_memory` and log handlers don't work there, and `tests/compile_time.jai` only exists as a test when the file is there.

## Maintainers

Only needed when upgrading FFmpeg, or for platforms without an archive. `tools/build_libs.jai` is written in Jai. It compiles zlib, and drives dav1d's own meson and FFmpeg's own `./configure` and `make`, then merges them into the one archive. Unlike consumers, it needs these:

| Platform | Needs |
|---|---|
| Linux | `bash`, `make`, a C compiler, `meson`, `ninja`, `pkg-config`, and `nasm` on x64. FFmpeg's own 128-bit arithmetic is used instead of the compiler's, and on x64 the script checks that nothing is needed from libgcc, which the official Jai compiler doesn't link. That holds for releases after 9.1-2 |
| macOS | Xcode Command Line Tools, `meson`, `ninja`, `pkg-config`, and `nasm` on x64 |
| Windows | A Visual Studio developer prompt (`cl`, `link`, `lib`) and MSYS2 at `C:/msys64` (or `-- msys2=<dir>`) with `pacman -S make diffutils pkgconf mingw-w64-x86_64-nasm`, and `pip install meson ninja`. The result is MSVC-linkable, built with `--toolchain=msvc` and `/MD` |

```sh
jaic tools/build_libs.jai -interp              # fetch pinned source, build lib/<host>/, refresh vendor/ on linux-x64
jaic tools/build_libs.jai -interp -- force     # rebuild; add jobs=10 for make -j10
jaic tools/generate.jai -interp                # regenerate c/module.jai from vendor/include; also needs llvm-nm
```

The published Linux archives are built with `-- zig` and `-- zig-arm64`, which use `zig cc` for a glibc 2.28 floor. That's a convenience only: everything also builds with plain `cc`, which is what the workflow does.

zlib's names are all `ffmpeg_z_...` in the archive, so it can't clash with the zlib in another library, or be quietly replaced by one. The script edits the unpacked `zconf.h` for that, with zlib's own `Z_PREFIX` as the first step, and fails if the finished archive defines an ordinary zlib name. It also fails if `CONFIG_GPL`, `CONFIG_NONFREE` or `CONFIG_VERSION3` are on, if PNG, HLS or dav1d fell out of the build, or if the archive holds no dav1d assembly. dav1d's assembly is on for all five platforms: NASM on x64, including with MSVC, and the C compiler's assembler on ARM. dav1d's own names aren't prefixed: the archive defines 2,132 global `dav1d_...` names, which would clash with another copy of dav1d linked into the same program. No other library here carries one. The AV1 clips in `tests/data/` were generated, with no third-party content: its README has the commands, and where the expected hashes come from.

`.github/actions/setup/action.yml` installs those tools, and `.github/workflows/ffmpeg.yml` tests on all five platforms. `c/c_extra.jai` holds the few hand-written declarations: the function-like macros, `ptrdiff_t`, and the `va_list` functions that the generator omits. C `long` appears once in the public headers, in `AVIOContext`, and changes its layout on Windows: `generate.jai` patches that and adds checks.

## License

FFmpeg here is built without `--enable-gpl`, `--enable-nonfree` and `--enable-version3`, so the whole is under the **LGPL 2.1 or later**.

### License as built

| Part | Version | License, from its own source | Text |
|---|---|---|---|
| FFmpeg | 9.1 | LGPL-2.1-or-later as configured | `vendor/COPYING.LGPLv2.1`, `vendor/LICENSE.md` |
| zlib | 1.4 | zlib License | `vendor/licenses/zlib-LICENSE` |
| dav1d | 1.5.5 | BSD-2-Clause | `vendor/licenses/dav1d-COPYING` |
| dav1d's `x86inc.asm` (x264 project), x64 only | as dav1d | ISC | `vendor/licenses/dav1d-x86inc-ISC.txt` |
| AV1 patents, for dav1d | | Alliance for Open Media Patent License 1.0 | `vendor/licenses/dav1d-PATENTS` |

Both new libraries' licenses allow use in an LGPL build, and FFmpeg's `configure` doesn't list either as needing GPL, version 3 or nonfree. A program you distribute has to carry those texts: zlib's notice and BSD's and ISC's conditions, and the AOM patent license, which says it must be reproduced in the documentation or legal notices of anything distributing an AV1 implementation. That license ends for anyone who brings a patent suit over an AV1 implementation, with the exceptions it lists, so read it if that could concern you. Each release's source archive holds FFmpeg's, zlib's and dav1d's exact upstream archives, and the script that built them.

Because this links FFmpeg statically into your program, distributing that program brings LGPL obligations, including giving recipients a way to relink it against a modified FFmpeg, such as by providing your object files. Some of the codecs included are also subject to patents in some countries. Neither of those is legal advice, so check what applies to you.
