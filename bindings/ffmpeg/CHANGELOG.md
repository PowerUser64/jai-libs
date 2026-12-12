# Changes to ffmpeg

Only what can break a program, newest first. Versions are those of the packages.

## After 9.1-2

In the raw C API, `ffmpeg/c`:

**Callbacks.** `AVFilterGraph.execute` is an `avfilter_execute_func`, and the `func` that it gets is an `avfilter_action_func`, to call as it is. Both were declared as pointers to procedure variables, where C has procedure pointers. If you set `graph.execute`:

| Your code | Now |
|---|---|
| Its parameter `func: *C.avfilter_action_func` | `func: C.avfilter_action_func`, and call it without a cast: `func(ctx, arg, job, nb_jobs)` |
| Variables, fields and parameters of type `*C.avfilter_execute_func` or `*C.avfilter_action_func` | Without the `*` |
| `graph.execute = xx my_execute` | `graph.execute = my_execute`. The old form compiles, but hides a procedure of the wrong type |

**Types.** These have just the names that they have in C:

- `C.AVFilterGraph`, which was `C.AVFilterGraph_1` or `C.AVFilterContext.AVFilterGraph`, and likewise `AVBitStreamFilter`, `AVBitStreamFilterGraph`, `AVCodecParser`, `AVHWAccel`, `AVOption` and `AVStreamGroup`.
- `C.AVCodecInternal`, which was `C.AVCodecContext.AVCodecInternal`.

**Numbers.**

- `C.AV_CODEC_FLAG_CLOSED_GOP` and `C.AV_CODEC_FLAG2_ICC_PROFILES` are `u32`, as in C. **Shifting them wraps at 32 bits, and `~C.AV_CODEC_FLAG_CLOSED_GOP` clears the upper half of a 64-bit mask too:** write `~cast(int) C.AV_CODEC_FLAG_CLOSED_GOP`.
- `C.AV_CODEC_ID_H265` and `C.AV_CODEC_ID_H266` need no cast where an `AVCodecID` is wanted. `x := C.AV_CODEC_ID_H265` is an `s64`: write `x: s32 = C.AV_CODEC_ID_H265;` for an `s32`.

## 9.1-2

- `write_frame` gives an error for a video frame that isn't later than the last one. It used to move it by a tick. `late_frames` chooses otherwise.
- `write_frame` places sound by the time of its frame. It used to begin at zero, whatever that was.
- An option that an encoder or container doesn't know, in `options`, is an error. It was ignored.
- Without a `codec`, `add_video_stream` looks at the path as well as the container. So `thumb.png` holds a PNG, where it held a JPEG. A path with an image format that isn't built, such as `.exr`, fails.
- A frame in the wrong range for the encoder is converted: limited to full for JPEG, and full to limited for an encoder without a tag. It was written as it was, and looked wrong.
- `add_copy_stream` keeps language, title, disposition and aspect ratio.
- `frames` on a subtitle or data stream gives `.INVALID_ARGUMENT`, where it ended the process. `decoded_frames` gives nothing for one.
- `read_packet` and `packets` leave out streams that appear after opening.
- `Ffmpeg_Error_Kind` has `.CANCELLED`.
- The `input` frame of `Ffmpeg_Filter_Iterator` is `frame`, and `input` is the number of the graph's input.
- `Ffmpeg_Scaler` follows a source's range for YUV output too. It did only for RGB.
