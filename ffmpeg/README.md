# ffmpeg for Jai

Bindings for [FFmpeg](https://ffmpeg.org) 9.1: open media files, iterate packets and decoded frames with `for`, scale, resample, filter, encode and mux. It's a static, LGPL, native-only build, with no system library dependencies.

## Quick start

No build step on `linux-x64` or `linux-arm64`: the archive is in `ffmpeg/lib/`. The macOS and Windows archives aren't in the repo yet, so on those run `jaic tools/build_libs.jai -interp` first (see [Maintainers](#maintainers)) until the `publish-prebuilts` workflow has added them.

```jai
#import "Basic";
#import "ffmpeg";

main :: () {
    media, err := open_media("movie.mp4");
    if err.code { print("%\n", err.message); exit(1); }   // "opening movie.mp4: No such file or directory"
    defer close_media(*media);

    for media.streams print("#%: % %\n", it.index, it.kind, it.codec_name);
    for frame: video_frames(*media) print("%x% at % s\n", frame.width, frame.height, frame_seconds(frame));
}
```

```sh
jaic main.jai -import_dir path/to/ffmpeg -exe main && ./main
```

`-import_dir` names the folder that contains the `ffmpeg/` module, so this folder when you run it from a clone of this repo. You can instead copy the inner `ffmpeg/` module folder to `modules/` beside your program.

Run the examples and tests from here. With no arguments, each example first generates a clip to work on.

```sh
jaic examples/hello.jai      -import_dir . -exe examples/hello.bin      && ./examples/hello.bin       # what the build contains
jaic examples/generate.jai   -import_dir . -exe examples/generate.bin   && ./examples/generate.bin    # synthesize and encode an MP4
jaic examples/probe.jai      -import_dir . -exe examples/probe.bin      && ./examples/probe.bin       # print streams
jaic examples/decode_raw.jai -import_dir . -exe examples/decode_raw.bin && ./examples/decode_raw.bin  # raw RGB24 and PCM
jaic examples/transcode.jai  -import_dir . -exe examples/transcode.bin  && ./examples/transcode.bin   # MP4 to FFV1 and FLAC, through a filter
jacket test
```

## What you need

Jacket and a platform linker, the same things a Jai hello world needs: `cc` on Linux, Xcode Command Line Tools on macOS, Visual Studio build tools on Windows. You don't need a C compiler for FFmpeg, nasm, make, or any system FFmpeg package. FFmpeg is linked statically, and the program depends only on the C library (and `bcrypt` and friends on Windows, which are part of the OS).

Targets are `linux-x64`, `linux-arm64`, `macos-arm64`, `macos-x64` and `windows-x64`. Any other target stops with a clear compile error. Tests and examples have run on `linux-x64` and, under qemu, on `linux-arm64`. On macOS and Windows the module and examples compile-check, but they haven't yet been linked or run.

## What's in the build

Everything is off (`--disable-everything --disable-autodetect --disable-network`), then this is on. `tools/build_libs.jai` holds the exact list, and `ffmpeg_configuration()` reports it at run time.

| Kind | Components |
|---|---|
| Video decoders | h264, hevc, vp8, vp9, mpeg1video, mpeg2video, mpeg4, h263, mjpeg, prores, dnxhd, theora, ffv1, ffvhuff, huffyuv, utvideo, rawvideo, qtrle |
| Video encoders | mpeg4, mpeg2video, mpeg1video, h263, mjpeg, prores, prores_ks, dnxhd, ffv1, ffvhuff, huffyuv, utvideo, rawvideo |
| Image codecs | gif, bmp, tiff, qoi, targa, pam, pbm, pgm, pgmyuv, ppm, and a webp decoder |
| Audio decoders | aac, aac_latm, mp1, mp2, mp3, flac, alac, vorbis, opus, ac3, eac3, wavpack, pcm (many), adpcm_ms, adpcm_ima_wav |
| Audio encoders | aac, mp2, ac3, eac3, flac, alac, opus and vorbis (both need `allow_experimental`), wavpack, pcm (many) |
| Subtitles | ass, ssa, srt, subrip, webvtt, movtext |
| Demuxers | mov/mp4, matroska/webm, avi, mpegts, mpegps, ogg, flv, nut, wav, flac, aac, mp3, ac3, eac3, aiff, caf, h264, hevc, mpegvideo, m4v, mjpeg, ivf, yuv4mpegpipe, rawvideo, gif, image2, concat, subtitles, raw pcm |
| Muxers | mp4, mov, m4v, ipod, matroska, webm, avi, mpegts, ogg, opus, flv, nut, wav, flac, adts, mp2, mp3, ac3, eac3, aiff, caf, raw h264/hevc/m4v/mjpeg, ivf, yuv4mpegpipe, rawvideo, gif, image2, segment, subtitles, raw pcm, null, framecrc, framemd5, md5, crc |
| Filters | scale, format, fps, setpts, trim, crop, pad, hflip, vflip, transpose, rotate, overlay, colorspace, hstack, vstack, negate, lut, gblur, unsharp, bwdif, select, drawbox, tile, thumbnail, color, testsrc, split, aresample, aformat, atrim, asetpts, volume, amix, amerge, pan, channelmap, channelsplit, aecho, loudnorm, dynaudnorm, highpass, lowpass, equalizer, atempo, sine, anoisesrc, showwaves, and a few more |
| Protocols | file, pipe, data. No network protocols |

What that leaves out, and why:

- **H.264, HEVC, VP8, VP9 and AV1 encoders**: FFmpeg has no native ones for these. x264 and x265 are GPL external libraries. `add_video_stream` with `.H264` fails with a clear error. For an MP4 that plays widely, use MPEG-4 Part 2 (the default here) or copy existing H.264 packets with `add_copy_stream`.
- **AV1 decoding**: FFmpeg's native AV1 decoder only drives hardware.
- **PNG, APNG, EXR**: they need zlib. Matroska and MP4 files with zlib-compressed headers won't open either.
- **Hardware acceleration, capture devices, network**: disabled.

## API

| Call | Purpose |
|---|---|
| `open_media(path)`, `open_media_memory(bytes)`, `close_media(*m)` | Open an input. `m.streams` has a typed `Stream_Info` per stream |
| `for packet: packets(*m)` | Every packet, in file order |
| `for frame: video_frames(*m)`, `audio_frames(*m)`, `frames(*m, stream)` | Decoded frames of one stream |
| `for frame: decoded_frames(*m, packet)` | The frames of one packet; for decoding several streams in one pass |
| `next_frame`, `read_packet`, `open_decoder`, `best_stream`, `seek_media`, `media_metadata` | The same without `for`, and the rest of input |
| `video_plane(frame, i)`, `plane_row(plane, y)` | Pixel bytes of a video frame |
| `audio_samples(frame, s16, channel)` | Samples of an audio frame as `[] T`, checked against its format |
| `frame_seconds`, `to_seconds`, `frame_pixel_format`, `frame_sample_format` | Times and formats |
| `alloc_video_frame`, `alloc_audio_frame`, `clone_frame`, `free_frame` | Frames of your own |
| `make_scaler`, `scale_frame`, `close_scaler` | Convert size and pixel format, honoring the source's range and colorspace tags |
| `make_resampler`, `resample_frame`, `close_resampler` | Convert rate, channels and sample format |
| `make_filter_graph`, `for out: filtered_frames(*g, frame)`, `close_filter_graph` | One-in, one-out filters, written like `-vf` and `-af` |
| `create_media`, `add_video_stream`, `add_audio_stream`, `add_copy_stream` | Start an output |
| `begin_writing`, `write_frame`, `write_packet`, `finish_writing`, `close_media_writer` | Write it. `write_frame` converts frames to fit the stream, and rechunks audio to the encoder's frame size |
| `set_ffmpeg_log_level`, `set_ffmpeg_log_handler`, `reset_ffmpeg_log_handler` | Control logging, or receive log lines as strings |
| `ffmpeg_version`, `ffmpeg_license`, `ffmpeg_configuration`, `has_decoder`, `has_encoder`, `decoder_names`, `encoder_names`, `muxer_names`, `demuxer_names` | What this build is |

**Errors** are `Av_Error` values, returned last: `code` is 0 on success or a negative FFmpeg code to compare with `AVERROR_EOF`, `AVERROR_INVALIDDATA` and so on, and `message` is readable text from `av_strerror`, in temporary storage. Iterators can't return values, so a failure ends the loop and sets `m.last_error`.

**C macros** are written by hand, with their C names: `AVERROR`, `AVUNERROR`, `FFERRTAG`, `MKTAG`, the `AVERROR_*` codes, `av_q2d`, `av_make_q`, `av_inv_q`, `av_cmp_q`, `av_err2str`, `AV_TIME_BASE_Q`, `AV_NOPTS_VALUE`, and the native-endian `AV_PIX_FMT_*` aliases. `AVERROR_EAGAIN` and `AVERROR_ENOSYS` have per-OS values, because errno does.

**The raw C API** is available as `C`, under FFmpeg's own names: `C.avcodec_send_packet`, `C.AVCodecContext`. `AVFrame`, `AVPacket`, `AVRational`, `AVPixelFormat` and similar types are also exported directly.

**Logging** goes to stderr at FFmpeg's default INFO level until you change it. A log handler can run on FFmpeg's worker threads with a fresh context.

## Maintainers

Only needed when upgrading FFmpeg, or for platforms without an archive. `tools/build_libs.jai` is written in Jai and drives FFmpeg's own `./configure` and `make`, so unlike consumers it needs these:

| Platform | Needs |
|---|---|
| Linux | `bash`, `make`, a C compiler, and `nasm` on x64 |
| macOS | Xcode Command Line Tools, and `nasm` on x64 |
| Windows | A Visual Studio developer prompt (`cl`, `link`, `lib`) and MSYS2 at `C:/msys64` (or `-- msys2=<dir>`) with `pacman -S make diffutils mingw-w64-x86_64-nasm`. The result is MSVC-linkable, built with `--toolchain=msvc` and `/MD` |

```sh
jaic tools/build_libs.jai -interp              # fetch pinned source, build ffmpeg/lib/<host>/, refresh vendor/ on linux-x64
jaic tools/build_libs.jai -interp -- force     # rebuild; add jobs=10 for make -j10
jaic tools/generate.jai -interp                # regenerate ffmpeg/c.jai from vendor/include; also needs llvm-nm
```

The committed Linux archives are built with `-- zig` and `-- zig-arm64`, which use `zig cc` for a glibc 2.28 floor. That's a convenience only: everything also builds with plain `cc`, which is what the workflow does.

`.github/workflows/ffmpeg.yml` installs those tools and tests on all five platforms. `ffmpeg/c_extra.jai` holds the few hand-written declarations, chiefly the `va_list` functions that the generator omits. C `long` appears once in the public headers, in `AVIOContext`, and changes its layout on Windows: `generate.jai` patches that and adds checks.

## License

FFmpeg here is built without `--enable-gpl` and `--enable-nonfree`, so it's under the **LGPL 2.1 or later** (`vendor/COPYING.LGPLv2.1`, `vendor/LICENSE.md`). Because this links FFmpeg statically into your program, distributing that program brings LGPL obligations, including giving recipients a way to relink it against a modified FFmpeg, such as by providing your object files. Some of the codecs included are also subject to patents in some countries. Neither of those is legal advice, so check what applies to you.
