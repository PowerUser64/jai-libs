# ffmpeg: what's in the build

To use it, see [README.md](README.md). Everything in FFmpeg is off, and then what's here is on. It's FFmpeg's own code, with zlib 1.4 and dav1d 1.5.5. `ffmpeg_configuration()` says it when the program runs.

| Kind | Components |
|---|---|
| Video decoders | h264, hevc, vp8, vp9, mpeg1video, mpeg2video, mpeg4, h263, mjpeg, prores, dnxhd, theora, ffv1, ffvhuff, huffyuv, utvideo, rawvideo, qtrle, and AV1 as `libdav1d`, with 8, 10 and 12 bits |
| Video encoders | mpeg4, mpeg2video, mpeg1video, h263, mjpeg, prores, prores_ks, dnxhd, ffv1, ffvhuff, huffyuv, utvideo, rawvideo |
| Images | png, gif, bmp, tiff, qoi, targa, pam, pbm, pgm, pgmyuv, ppm, and webp only to read |
| Audio decoders | aac, aac_latm, mp1, mp2, mp3, flac, alac, vorbis, opus, ac3, eac3, wavpack, many kinds of pcm, adpcm_ms, adpcm_ima_wav |
| Audio encoders | aac, mp2, ac3, eac3, flac, alac, wavpack, many kinds of pcm, and opus and vorbis, which need `allow_experimental` |
| Subtitles | ass, ssa, srt, subrip, webvtt, movtext |

| Kind | Components |
|---|---|
| Containers to read | mov/mp4, matroska/webm, avi, mpegts, mpegps, ogg, flv, nut, wav, flac, aac, mp3, ac3, eac3, aiff, caf, h264, hevc, mpegvideo, m4v, mjpeg, ivf, yuv4mpegpipe, rawvideo, gif, image2, concat, subtitles, raw pcm |
| Containers to write | mp4, mov, m4v, ipod, matroska, webm, avi, mpegts, ogg, opus, flv, nut, wav, flac, adts, mp2, mp3, ac3, eac3, aiff, caf, raw h264, hevc, m4v and mjpeg, ivf, yuv4mpegpipe, rawvideo, gif, image2, segment, subtitles, raw pcm, null, framecrc, framemd5, md5, crc, hls |
| Filters for video | scale, format, fps, setpts, trim, crop, pad, hflip, vflip, transpose, rotate, overlay, colorspace, hstack, vstack, negate, lut, gblur, unsharp, bwdif, select, drawbox, tile, thumbnail, color, testsrc, split |
| Filters for audio | aresample, aformat, atrim, asetpts, volume, amix, amerge, pan, channelmap, channelsplit, aecho, loudnorm, dynaudnorm, highpass, lowpass, equalizer, atempo, sine, anoisesrc, showwaves |
| Protocols | file, pipe, data |

A few more filters are in it too. `tools/build_libs.jai` has the exact list.

## What's left out

| What | Why |
|---|---|
| Encoders for H.264, HEVC, VP8, VP9 and AV1 | FFmpeg has none of its own. x264 and x265 are separate libraries under the GPL. `add_video_stream` with `.H264` fails with a clear error |
| APNG, EXR, the `dash` muxer, the `hls` demuxer, subtitles that are images (DVD, Blu-ray), `drawtext`, `zscale`, `tonemap` | Not in the list |
| Hardware acceleration, capture devices, network protocols | Turned off |

**AV1** files open like others. By name, the decoder is `libdav1d`: `ffmpeg_has_decoder("av1")` is false, because FFmpeg's own `av1` decoder needs hardware. 12-bit AV1, and Matroska files with headers that zlib compressed, were checked by hand against a separate FFmpeg. The tests have neither.
