# ffmpeg: how to do common things

Each part is a piece of a program, with errors left out where they'd hide the point. [README.md](README.md) has the quick start and the list of calls, and [module.jai](module.jai) documents each.

## A thumbnail at a time

```jai,ignore
stream_in := best_stream(*media, .VIDEO);
frame, err := frame_at(*media, stream_in, media.duration_seconds / 10);
if err.kind { print("%\n", error_text(err)); return; }

// The path picks the encoder: "thumb.png" would be a PNG. For a JPEG, 2 is high quality.
writer, _ := create_media("thumb.jpg");
defer close(*writer);
settings := Media_Video_Settings.{ codec = .MJPEG, width = 128, height = 72, quality = 2 };
stream, _ := add_video_stream(*writer, settings);
begin_writing(*writer);
write_frame(*writer, stream, frame);
finish_writing(*writer);
```

- **`seek` reaches only the keyframe before a time,** which can be seconds away. `frame_at` goes on from there.
- **Turning:** `rotation_degrees` says how far clockwise. Use a filter: `transpose=clock` for 90, `hflip,vflip` for 180, and `transpose=cclock` for 270. `sample_aspect_ratio` says how wide a pixel is.

**How exact `frame_at` is,** compared with decoding from the beginning:

| What | Result |
|---|---|
| H.264, HEVC, MPEG-1, 2 and 4, VP8, Theora and MJPEG, in the ten containers tried | The same, bit for bit |
| AAC, MP3 | The same |
| MP2, AC-3 | A step of rounding differs, as these decoders dither. `ffmpeg -ss` differs in the same way |
| Opus, Vorbis | A few frames of Opus differ, and the last 0.3 s of Vorbis |
| PCM in WAV and AIFF | The samples are right, but a frame begins elsewhere |
| Raw H.264 | An error, as it has no times |

## Copying streams, to change the container or to cut

```jai,ignore
writer, _ := create_media("out.mkv");
defer close(*writer);
out: [..] *Media_Output_Stream;
for media.streams {
    stream, _ := add_copy_stream(*writer, it);   // Keeps its language, title and disposition.
    array_add(*out, stream);
}
writer.start_seconds = media.start_seconds + cut;   // Optional: the time that becomes zero.
copy_metadata(*writer, *media);                     // The file's tags and chapters.
begin_writing(*writer);
seek(*media, cut);
for packet: packets(*media) write_packet(*writer, out[packet.stream_index], packet);
finish_writing(*writer);
```

- **Each container takes only some codecs.** `begin_writing` fails on the rest, with the reason in FFmpeg's messages.
- **Text subtitles** change form between containers. `subtitles` and `add_subtitle_stream` can do that.
- **An MP4 for the web** wants `options = "movflags=faststart"`.
- **A stream that appears later** in a broadcast is left out, so a packet's `stream_index` is always within `media.streams`.

## Transcoding

It's the same with `add_video_stream` and `add_audio_stream`, a loop over `decoded_frames`, and `drain_decoder` at the end. The example [transcode](examples/transcode.jai) does it. Set `frame_rate` from the source, and for a variable rate `time_base` too.

A video frame that isn't later than the last one, in the stream's ticks, is an error from `write_frame`. That happens when the input is faster than the stream, for the same frame again, or with a second file. `late_frames` in the settings chooses something else:

| `late_frames` | What happens |
|---|---|
| `.DROP` | It's left out and counted in `stream.dropped_frames`, as `ffmpeg -r 25` does |
| `.NEXT_TICK` | It's kept, and the time slips. For holding a picture, or joining files |

A frame with `pts` set to `MEDIA_NO_TIMESTAMP` is always the next.

**To make a clip,** set `start_seconds` as above, and `seek` to a second before the cut, as the sound around a keyframe can be stored ahead of it. `write_frame` leaves out what's before the cut, and cuts sound to the sample.

## HLS

```jai,ignore
OPTIONS :: "hls_time=6:hls_list_size=0:hls_playlist_type=vod";
writer, _ := create_media("live.m3u8", "hls", OPTIONS);
```

Then encode or copy packets. The parts go beside the playlist, as `live0.ts` and so on, and begin at the first keyframe after each `hls_time`, so set `gop_size` to suit. Add `hls_segment_type=fmp4` for fragmented MP4. Only paths of files work, and nothing here can read a playlist back.

## Your own input and output

`open_media_stream` and `create_media_stream` take procedures in place of a path, for sockets, pipes and encryption. If one returns a negative number, FFmpeg stops what it's doing, with `.CANCELLED`. To stop a plain loop, use `break`. `finish_writing` then still leaves a file that works.

## Who owns what

| What | Comes from |
|---|---|
| A `Media_File`'s and `Media_Writer`'s bookkeeping | `context.allocator` when it's opened. `close` frees it there. `,, temp` works if you close before temporary storage is reset |
| Scalers, resamplers, filter graphs, frames | FFmpeg's own memory |
| Lists such as `ffmpeg_decoder_names` | `context.allocator`. The names in them are static |
| Frames from a loop, scaler, resampler or filter graph, and packets | Borrowed. Each call's comment says for how long |
| Errors' text | Temporary storage |
| `codec_name`, `container_name`, `pixel_format_name` | Static |
| `metadata`, `language`, `title`, `metadata_tags`, `chapters` | Borrowed until the file is closed |
| A subtitle's `text` | Borrowed until the loop goes on |

`Media_Frame` and `Media_Packet` are small values over FFmpeg's structs. A null `raw` means that there's no more. To set a field of a frame that was passed to you, write `frame.raw.pts = 1;`, as arguments are read-only in Jai.

`packets` and `frames` clear `m.last_error` when they start. `decoded_frames` and `filtered_frames` don't, so that a failure inside a longer loop stays until you look.
