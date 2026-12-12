# ffmpeg

Jai bindings for [FFmpeg](https://ffmpeg.org) 9.1. Open video and audio files, loop over their frames with `for`, scale, resample, filter, encode and write them, in your own program and without an installed FFmpeg. It reads the common formats. **It can't write H.264, HEVC or AV1,** whose encoders aren't part of it.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | **LGPL-2.1-or-later**, which asks something of programs that you distribute: [details](#license) |
| **At run time** | Nothing but the C library (on Linux, glibc 2.28 or later). FFmpeg is linked into your program |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

```jai,no_run
#import "Basic";
#import "ffmpeg";

main :: () {
    media, err := open_media("movie.mp4");
    if err.kind { print("%\n", error_text(err)); exit(1); }
    defer close(*media);

    for media.streams print("#%: % %\n", it.index, it.kind, it.codec_name);
    for frame: video_frames(*media) {
        print("%x% at % s\n", frame.width, frame.height, frame_seconds(frame));
    }
    if media.last_error.kind print("%\n", error_text(media.last_error));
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
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | `jaic path/to/jai-libs/build.jai -interp -- libs ffmpeg` downloads the compiled library. Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=ffmpeg&expanded=true) | Unpack the one for your platform. Compile with `-import_dir` and the folder that holds `ffmpeg/`, or put `ffmpeg/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name ffmpeg --module bindings/ffmpeg --min-release-age 0`, then `jaic modules/ffmpeg/build.jai -interp -- libs ffmpeg`. Then `jacket run`, or compile with `-import_dir modules/ffmpeg/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## What it can do

| Codec | Reads | Writes |
|---|:---:|:---:|
| H.264, HEVC, VP8, VP9, AV1 | yes | **no** |
| MPEG-1, MPEG-2, MPEG-4 Part 2, H.263, MJPEG, ProRes, DNxHD, FFV1 | yes | yes |
| PNG, GIF, BMP, TIFF, QOI, TGA, PNM | yes | yes |
| WebP | yes | no |
| AAC, AC-3, E-AC-3, FLAC, ALAC, WavPack, MP2, PCM | yes | yes |
| Opus, Vorbis | yes | yes, with `allow_experimental` |
| MP3 | yes | no |
| Text subtitles: ASS, SRT, WebVTT, MP4's | yes | yes |

Containers include MP4, MOV, Matroska, WebM, AVI, MPEG-TS, Ogg, FLV, WAV, AIFF and MP3, and HLS for writing. [COMPONENTS.md](COMPONENTS.md) lists everything, with the filters, and says why some things are left out.

**For an MP4 that plays nearly everywhere,** copy existing H.264 packets with `add_copy_stream`, or write MPEG-4 Part 2, which is the default here.

## API

[module.jai](module.jai) documents each of these. **[GUIDE.md](GUIDE.md) shows how to make a thumbnail, copy or cut streams, transcode, write HLS, and use your own input and output.**

**Reading**

| Call | What it does |
|---|---|
| `open_media(path)`, `open_media_memory(bytes)`, `open_media_stream(read, seek, user_data)`, `close(*m)` | Opens a file, bytes, or what your procedures give. It has `streams`, `chapters` and `start_seconds` |
| `for video_frames(*m)`, `for audio_frames(*m)`, `for frames(*m, stream)` | Decoded frames of one stream |
| `for packets(*m)`, `for decoded_frames(*m, packet)`, `drain_decoder(*m, stream)` | Packets, and their frames, for several streams at once |
| `frame_at(*m, stream, seconds)`, `seek` | The frame at a time, and the keyframe before one |
| `for subtitles(*m, stream)` | Text with times |
| `best_stream`, `metadata`, `metadata_tags`, `position_seconds`, `is_keyframe` | About the file |

**Frames**

| Call | What it does |
|---|---|
| `video_plane(frame, i)`, `plane_row(plane, y)`, `audio_samples(frame, s16, channel)` | Pixels and samples |
| `frame_seconds`, `frame.pixel_format`, `frame.sample_format` | Time and format |
| `alloc_video_frame`, `alloc_audio_frame`, `clone_frame`, `make_writable`, `close(*frame)` | Frames of your own |
| `make_scaler`, `scale_frame` | Another size or pixel format |
| `make_resampler`, `resample_frame`, `flush_resampler` | Another rate, other channels or samples |
| `make_filter_graph`, `for filtered_frames(*g, frame, input)`, `drain_filter(*g)` | Filters, written as for `-vf`, `-af` and `-filter_complex` |

**Writing**

| Call | What it does |
|---|---|
| `create_media(path, format, options)`, `create_media_stream(format, write, seek, user_data, options)` | Starts a file, or output to your procedure |
| `add_video_stream`, `add_audio_stream`, `add_copy_stream`, `add_subtitle_stream` | Adds streams |
| `set_metadata`, `copy_metadata` | Tags and chapters |
| `begin_writing`, `write_frame`, `write_packet`, `write_subtitle`, `finish_writing`, `close(*w)` | Writes them. Frames are converted to fit |

**The library:** `set_ffmpeg_log_level`, `set_ffmpeg_log_handler`, `use_ffmpeg_context_logger`, `ffmpeg_version`, `ffmpeg_license`, `ffmpeg_configuration`, `ffmpeg_has_decoder`, `ffmpeg_has_encoder`, and lists of names.

## Good to know

- **Frames and packets from a loop are borrowed.** They're good until it goes on. `clone_frame` keeps one.
- **Errors in a loop** end it and set `m.last_error`, so look at that afterwards. Elsewhere, an `Ffmpeg_Error` comes last. Branch on its `kind` and print `error_text(err)`. Never free it.
- **Rotation:** frames aren't turned for you. `rotation_degrees` says how far clockwise a phone's video has to be.
- **Times** for `seek` and `frame_at` count from the start of the file. `frame_seconds` gives the file's own, which can begin elsewhere.
- **A video frame that isn't later than the last one** is an error from `write_frame`. `late_frames` can drop it or move it instead.
- **Closing** is safe twice, and on a value that's zero or failed.
- **Memory:** FFmpeg has its own. A file's bookkeeping comes from `context.allocator`, and `close` frees it. Names and metadata are good until then.
- **Messages** go to stderr. `use_ffmpeg_context_logger()` sends them to `context.logger`, for the whole process and also from FFmpeg's threads.
- **Loops** need a plain `#import "ffmpeg"`, or a local `using`.

## Limits

| Not available | Instead |
|---|---|
| Encoders for H.264, HEVC, VP8, VP9 and AV1 | `add_copy_stream` keeps existing ones |
| Network protocols | `open_media_stream` and `create_media_stream`, with your own connection |
| Hardware acceleration, cameras and screens | None |
| Reading HLS, writing DASH, subtitles that are images, `drawtext`, tone mapping of HDR | None. HDR video can be decoded |
| A second copy of dav1d in the same program | It clashes |

## Examples

Run them from this folder, such as `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`. Without arguments, they make a clip first.

| Example | What it shows |
|---|---|
| [hello](examples/hello.jai) | What this build contains |
| [generate](examples/generate.jai) | A made-up clip as an MP4 |
| [probe](examples/probe.jai) | A file's streams |
| [decode_raw](examples/decode_raw.jai) | Raw pixels and samples |
| [transcode](examples/transcode.jai) | An MP4 to FFV1 and FLAC, through a filter |

## The raw C API

It's in `ffmpeg/c`, with FFmpeg's own names. `frame.raw`, `packet.raw`, `media.format`, `stream.encoder` and `to_ffmpeg_error(code)` connect to it:

```jai,ignore
C :: #import "ffmpeg/c";
print("%\n", C.av_q2d(media.format.streams[0].time_base));
```

**If you set `AVFilterGraph.execute`, read [CHANGELOG.md](CHANGELOG.md) first.** Its type was wrong in the package 9.1-2.

## Using it at compile time

`#run` can call FFmpeg on Linux x64 with a shared library that you make yourself, as it's too large to publish. In a clone, with Zig: `jaic tools/make_shared.jai -interp`. Your own input procedures, `open_media_memory` and log handlers don't work there. Without it, such a call gives an error: a `libffmpeg` of the system's is never loaded instead.

## Testing

The tests make clips and compare frames, times and samples with known ones, and with a separate FFmpeg. They and the examples pass in CI on all five platforms. [MAINTAINING.md](MAINTAINING.md) says how to build the library from source. [CHANGELOG.md](CHANGELOG.md) lists the changes that can break a program.

## License

**FFmpeg is built here under the LGPL, version 2.1 or later, and it's linked statically, so a program that you distribute contains LGPL code.** The LGPL then asks, among other things, that the people who get the program can link it again with a changed FFmpeg, for example because you give them your object files. This is a summary, and not legal advice. The program must also come with these texts:

| Part | License | File |
|---|---|---|
| FFmpeg 9.1, without its GPL, version 3 and nonfree parts | LGPL-2.1-or-later | `vendor/COPYING.LGPLv2.1`, `vendor/LICENSE.md` |
| zlib 1.4 | zlib License | `vendor/licenses/zlib-LICENSE` |
| dav1d 1.5.5, which decodes AV1 | BSD-2-Clause | `vendor/licenses/dav1d-COPYING` |
| `x86inc.asm` in dav1d, on x64 | ISC | `vendor/licenses/dav1d-x86inc-ISC.txt` |
| Patents for AV1 | Alliance for Open Media Patent License 1.0 | `vendor/licenses/dav1d-PATENTS` |

- **The patent license** must be in the documentation or legal notices of what you distribute. It ends for anyone who brings a patent suit over an AV1 implementation, with exceptions that it lists.
- **Other codecs** are subject to patents in some countries.
- **The source** of FFmpeg, zlib and dav1d is on the [same release](https://github.com/PowerUser64/jai-libs/releases?q=ffmpeg&expanded=true) as the packages, as `ffmpeg-<version>-source.tar.gz`, with the script that built them.

The binding's own code is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE).
