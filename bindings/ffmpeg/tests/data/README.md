# AV1 test clips

Both clips were generated here, from FFmpeg's `testsrc2` test pattern. There's no third-party content in them. They're committed because this build has no AV1 encoder to make them with, and `.github/no-binaries/allowed.txt` lists them.

Made with Arch's `ffmpeg 9.1-2.1` (`n9.1`), `aom 3.15.3-1.1`:

```sh
ffmpeg -f lavfi -i "testsrc2=s=96x64:r=10:d=1,format=yuv420p"     -c:v libaom-av1 -cpu-used 6 -crf 40 -g 5 -f ivf av1_8bit.ivf
ffmpeg -f lavfi -i "testsrc2=s=96x64:r=10:d=1,format=yuv420p10le" -c:v libaom-av1 -cpu-used 6 -crf 40 -g 5 -f ivf av1_10bit.ivf
```

| File | SHA-256 |
|---|---|
| `av1_8bit.ivf` | `ff4ee51b1d24a091dbe7999ff8b4724338e11f957ab6078b0c0f892e04c3e643` |
| `av1_10bit.ivf` | `f921c38b4ef740c9bf9a3c0ca023f33d85739c182e60660c5aa7c1cdeb5a4a0b` |

An encoder's output can change between versions, so regenerated clips may differ: then record the new values below too.

## Where the expected hashes come from

The per-frame MD5s in `../archive_features.jai` are from the system ffmpeg, not from this wrapper or this archive. Two independent decoders, libaom (`aom 3.15.3`) and libdav1d (Arch's `dav1d 1.5.5`), gave identical files for each clip:

```sh
ffmpeg -c:v libaom-av1 -i av1_8bit.ivf -f framemd5 aom.txt
ffmpeg -c:v libdav1d   -i av1_8bit.ivf -f framemd5 dav1d.txt
cmp aom.txt dav1d.txt
```

Each hash is the MD5 of a frame's planes, row by row with no padding, little-endian for 10-bit.
