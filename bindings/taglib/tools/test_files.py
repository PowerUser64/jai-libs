#!/usr/bin/env python3
"""Makes the audio files that the tests use, and checks with other programs what this binding wrote into them.
Maintainers only. Nothing here uses TagLib.

  python3 tools/test_files.py make <folder>    writes the files into <folder>, and tests/files.jai, which holds them
  python3 tools/test_files.py check <folder>   checks what tools/tag_files.jai wrote there:

  python3 tools/test_files.py make /tmp/files
  jaic tools/tag_files.jai -import_dir .. -exe /tmp/tag_files && /tmp/tag_files /tmp/files
  python3 tools/test_files.py check /tmp/files

Needs ffmpeg and ffprobe, with libvorbis, libopus and libspeex, flac, and the Python package mutagen. tests/files.jai was
made with ffmpeg 9.1, flac 1.5.0 and mutagen 1.48.1. Other versions may give other bytes, and the same tags and lengths.

The sound is FFmpeg's sine generator, or numbers computed below. FFmpeg can't write Monkey's Audio, Musepack, DSF, DSDIFF
or Shorten, so those are built here from their specifications: the Monkey's Audio and Shorten files are silence that
FFmpeg decodes, DSF and DSDIFF are noise, and the Musepack files have correct headers and framing around noise, which
doesn't decode to sound. The tags are written by mutagen, and in two files by FFmpeg: mutagen has no Matroska, and
it breaks an MP4 in fragments as TagLib 2.3.2 does (see update_fragments in taglib_shim.cpp).
"""
import base64, json, os, struct, subprocess, sys, zlib

TITLE, ARTISTS, ALBUM, DATE, TRACK, GENRE = "Before é ☃", ["Ann", "Bø"], "Albüm", "1999", "7", "Jazz"
PICTURE = bytes([0x89, 0x50, 0x4E, 0x47, 13, 10, 26, 10]) + bytes(i * 7 & 255 for i in range(8, 120))  # As fake_png in tests/media.jai

# name: the format in Taglib_Format, the sample rate, channels and seconds of the sine, and FFmpeg's options
ENCODED = {
    "vorbis.ogg": ("OGG_VORBIS", 22050, 1, 0.3, ["-c:a", "libvorbis", "-q:a", "0"]),
    "opus.opus": ("OGG_OPUS", 48000, 1, 0.3, ["-c:a", "libopus", "-b:a", "16k"]),
    "flac.oga": ("OGG_FLAC", 16000, 1, 0.3, None),  # By flac, as FFmpeg leaves the number of samples out
    "speex.spx": ("OGG_SPEEX", 16000, 1, 0.3, ["-c:a", "libspeex"]),
    "aac.m4a": ("MP4", 22050, 1, 0.3, ["-c:a", "aac", "-b:a", "32k", "-movflags", "+faststart"]),  # moov before the audio
    "alac.m4a": ("MP4", 16000, 2, 0.2, ["-c:a", "alac"]),  # moov after it
    # In three fragments, each of which says where in the file its audio is.
    "fragments.m4a": ("MP4", 22050, 1, 0.3, ["-c:a", "aac", "-b:a", "32k", "-movflags", "+empty_moov", "-frag_duration", "100000"]),
    "pcm.aiff": ("AIFF", 8000, 2, 0.1, ["-c:a", "pcm_s16be"]),
    "wma.wma": ("ASF", 22050, 1, 0.3, ["-c:a", "wmav2", "-b:a", "32k"]),
    "wavpack.wv": ("WAVPACK", 16000, 2, 0.2, ["-c:a", "wavpack"]),
    "tta.tta": ("TRUE_AUDIO", 16000, 1, 0.2, ["-c:a", "tta"]),
    "flac.mka": ("MATROSKA", 8000, 1, 0.2, ["-c:a", "flac", "-cluster_time_limit", "60"]),  # With FLAC's "fLaC" near the start
    "opus.mka": ("MATROSKA", 48000, 1, 0.3, ["-c:a", "libopus", "-b:a", "16k", "-cluster_time_limit", "60"]),
}


def noise(count, seed):
    out = bytearray()
    for _ in range(count):
        seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF
        out.append(seed >> 16 & 255)
    return bytes(out)


def dsf():  # Sony's "DSF File Format Specification" 1.01
    data, samples = noise(4096, 1), 4096 * 8 - 100
    fmt = b"fmt " + struct.pack("<QIIIIIIQII", 52, 1, 0, 1, 1, 2822400, 1, samples, 4096, 0)
    data = b"data" + struct.pack("<Q", 12 + len(data)) + data
    return b"DSD " + struct.pack("<QQQ", 28, 28 + len(fmt) + len(data), 0) + fmt + data


def dsdiff():  # Philips' "DSDIFF 1.5 Specification"
    def chunk(name, body):
        return name + struct.pack(">Q", len(body)) + body + b"\0" * (len(body) & 1)
    prop = b"SND " + chunk(b"FS  ", struct.pack(">I", 2822400)) + chunk(b"CHNL", struct.pack(">H", 2) + b"SLFTSRGT")
    prop += chunk(b"CMPR", b"DSD \x0enot compressed\0")
    return chunk(b"FRM8", b"DSD " + chunk(b"FVER", struct.pack(">I", 0x01050000)) + chunk(b"PROP", prop) + chunk(b"DSD ", noise(3528, 3)))


def wav_header(size, rate, channels):
    return (b"RIFF" + struct.pack("<I", 36 + size) + b"WAVEfmt " +
            struct.pack("<IHHIIHH", 16, 1, channels, rate, rate * channels * 2, channels * 2, 16) + b"data" + struct.pack("<I", size))


def monkeys_audio():  # Version 3.99, as its MACLib.h describes the headers: two frames, each marked as silent
    per_frame, last = 73728 * 4, 10000
    frames = b"".join(struct.pack("<II", zlib.crc32(b"\0" * n * 4) >> 1 | 0x80000000, 3) + b"\0" * 24 for n in (per_frame, last))
    wav = wav_header((per_frame + last) * 4, 44100, 2)
    first = 52 + 24 + 8 + len(wav)
    descriptor = b"MAC " + struct.pack("<HHIIIIIII", 3990, 0, 52, 24, 8, len(wav), len(frames), 0, 0) + b"\0" * 16
    header = struct.pack("<HHIIIHHI", 2000, 0, per_frame, last, 2, 16, 2, 44100)
    return descriptor + header + struct.pack("<II", first, first + 32) + wav + frames


def musepack_7():  # trac.musepack.net's "SV7 specification": the frames are strings of bits, after their 20-bit lengths
    frames = 12
    header = b"MP+\x07" + struct.pack("<IHBB", frames, 0, 5 << 4, 0) + b"\0" * 8 + struct.pack("<I", 1 << 31 | 600 << 20) + b"\0\0\0\x73"
    bits = "".join(f"{300 + i:020b}" + "".join(f"{b:08b}" for b in noise(50, i + 5))[:300 + i] for i in range(frames))
    bits += "0" * (-len(bits) % 32)
    return header + b"".join(struct.pack("<I", int(bits[i:i + 32], 2)) for i in range(0, len(bits), 32))


def musepack_8():  # trac.musepack.net's "SV8 specification"
    def number(n):
        out = [n & 127]
        while n := n >> 7:
            out.insert(0, n & 127 | 128)
        return bytes(out)
    def packet(key, body):
        size = next(len(body) + 2 + n for n in (1, 2, 3) if len(number(len(body) + 2 + n)) == n)
        return key + number(size) + body
    header = b"\x08" + number(44100) + number(0) + bytes([27, 1 << 4])
    out = b"MPCK" + packet(b"SH", struct.pack(">I", zlib.crc32(header)) + header) + packet(b"RG", b"\x01" + b"\0" * 8)
    out += packet(b"EI", bytes([0x50, 1, 30, 1]))
    return out + b"".join(packet(b"AP", noise(30 + i, i + 9)) for i in range(39)) + packet(b"SE", b"")


def shorten():  # Version 2, as in Tony Robinson's shorten.c: a WAV's header as it is, then four blocks of zeros
    bits, blocks = [], 4
    def rice(n, k):
        bits.append("0" * (n >> k) + "1" + (f"{n & (1 << k) - 1:0{k}b}" if k else ""))
    def number(n):
        rice(n.bit_length(), 2)
        rice(n, n.bit_length())
    for n in (5, 1, 256, 0, 0, 0):  # 16 bits little-endian, mono, blocks of 256, and nothing of what's optional
        number(n)
    wav = wav_header(blocks * 256 * 2, 8000, 1)
    rice(9, 2)
    rice(len(wav), 5)
    for b in wav:
        rice(b, 8)
    for _ in range(blocks):
        rice(8, 2)
    rice(4, 2)
    text = "".join(bits)
    text += "0" * (-len(text) % 32)
    return b"ajkg\x02" + bytes(int(text[i:i + 8], 2) for i in range(0, len(text), 8)) + b"\0" * 8


# name: the format, and the file. The lengths, rates and so on are what went into it.
BUILT = {
    "silence.ape": ("APE", monkeys_audio, (round((73728 * 4 + 10000) / 44.1), 44100, 2, 16)),
    "sv7.mpc": ("MPC", musepack_7, (round((12 * 1152 - 576) / 44.1), 44100, 2, 0)),
    "sv8.mpc": ("MPC", musepack_8, (1000, 44100, 2, 0)),
    "noise.dsf": ("DSF", dsf, (round((4096 * 8 - 100) / 2822.4), 2822400, 1, 0)),
    "noise.dff": ("DSDIFF", dsdiff, (round(3528 * 4 / 2822.4), 2822400, 2, 0)),
    "silence.shn": ("SHORTEN", shorten, (128, 8000, 1, 0)),
}


def run(*args):
    r = subprocess.run(args, capture_output=True, text=True)
    if r.returncode:
        sys.exit(f"{' '.join(args)}\n{r.stderr}")
    return r.stdout


def tag_with_mutagen(path):
    import mutagen, mutagen.aiff, mutagen.dsdiff, mutagen.id3 as id3, mutagen.mp4 as mp4, mutagen.asf as asf, mutagen.flac
    from mutagen.apev2 import APEBinaryValue
    f = mutagen.File(path)
    if f.tags is None:
        f.add_tags()
    t, kind = f.tags, type(f.tags).__mro__
    names = {c.__name__ for c in kind}
    if "ID3" in names:
        for frame in (id3.TIT2(3, TITLE), id3.TPE1(3, ARTISTS), id3.TALB(1, ALBUM), id3.TDRC(0, DATE), id3.TRCK(0, TRACK),
                      id3.TCON(0, GENRE), id3.APIC(0, "image/png", 3, "Front", PICTURE)):
            t.add(frame)
        f.save(padding=lambda info: 0) if "TrueAudio" not in type(f).__name__ else f.save()
        return
    if "APEv2" in names:
        t.update({"Title": TITLE, "Artist": ARTISTS, "Album": ALBUM, "Year": DATE, "Track": TRACK, "Genre": GENRE})
        t["Cover Art (Front)"] = APEBinaryValue(b"Front\0" + PICTURE)
    elif "MP4Tags" in names:
        t.clear()
        t.update({"\xa9nam": [TITLE], "\xa9ART": ARTISTS, "\xa9alb": [ALBUM], "\xa9day": [DATE], "trkn": [(7, 12)], "\xa9gen": [GENRE]})
        t["covr"] = [mp4.MP4Cover(PICTURE, mp4.MP4Cover.FORMAT_PNG)]
        f.save(padding=lambda info: 0)
        return
    elif "ASFTags" in names:
        t.clear()
        t.update({"Title": TITLE, "Author": ARTISTS, "WM/AlbumTitle": ALBUM, "WM/Year": DATE, "WM/TrackNumber": TRACK, "WM/Genre": GENRE})
        mime, description = "image/png\0".encode("utf-16-le"), "Front\0".encode("utf-16-le")
        t["WM/Picture"] = asf.ASFByteArrayAttribute(b"\x03" + struct.pack("<I", len(PICTURE)) + mime + description + PICTURE)
    else:
        t.clear()
        t.update({"TITLE": TITLE, "ARTIST": ARTISTS, "ALBUM": ALBUM, "DATE": DATE, "TRACKNUMBER": TRACK, "GENRE": GENRE})
        p = mutagen.flac.Picture()
        p.data, p.mime, p.desc, p.type = PICTURE, "image/png", "Front", 3
        t["METADATA_BLOCK_PICTURE"] = base64.b64encode(p.write()).decode()
    f.save()


def make(folder):
    os.makedirs(folder, exist_ok=True)
    entries = []
    for name, (fmt, rate, channels, seconds, options) in ENCODED.items():
        path = f"{folder}/{name}"
        tags, by_ffmpeg = [], name in ("flac.mka", "opus.mka", "fragments.m4a")
        if by_ffmpeg:
            for k, v in (("title", TITLE), ("artist", ARTISTS[0]), ("album", ALBUM), ("date", DATE), ("track", TRACK), ("genre", GENRE)):
                tags += ["-metadata", f"{k}={v}"]
        source = ["-f", "lavfi", "-i", f"sine=f=440:r={rate}:d={seconds}", "-ac", str(channels)]
        if options:
            run("ffmpeg", "-v", "error", "-y", *source, *tags, "-fflags", "+bitexact", "-flags:a", "+bitexact", *options, path)
        else:
            run("ffmpeg", "-v", "error", "-y", *source, "-fflags", "+bitexact", path + ".wav")
            run("flac", "-s", "-f", "--ogg", "--serial-number=1", "--no-padding", "-o", path, path + ".wav")
            os.unlink(path + ".wav")
        if not by_ffmpeg:
            tag_with_mutagen(path)
        s = json.loads(run("ffprobe", "-v", "error", "-show_streams", "-select_streams", "a", "-of", "json", path))["streams"][0]
        assert int(s["sample_rate"]) == rate and s["channels"] == channels
        bits = 16 if s["codec_name"] in ("flac", "alac", "pcm_s16be", "wavpack", "tta") else 0
        entries.append((name, fmt, (round(seconds * 1000), rate, channels, bits)))
    for name, (fmt, build, expected) in BUILT.items():
        with open(f"{folder}/{name}", "wb") as f:
            f.write(build())
        if fmt != "SHORTEN":
            tag_with_mutagen(f"{folder}/{name}")
        entries.append((name, fmt, expected))
    here = os.path.dirname(os.path.abspath(__file__))
    with open(f"{here}/../tests/files.jai", "w", newline="\n") as out:
        out.write("// Small audio files for the tests in formats.jai, in base64. Made by tools/test_files.py, which says how: don't edit\n"
                  "// this. The sound is a sine, silence or noise, made there. The lengths, rates, channels and bits are those of\n"
                  "// the sound that went in.\n\n"
                  "Audio_File :: struct {\n    name: string;\n    format: Taglib_Format;\n    length_ms: int;\n    sample_rate: int;\n"
                  "    channels: int;\n    bits_per_sample: int; // 0 where the format has none\n    base64: string;\n}\n\n"
                  "AUDIO_FILES :: Audio_File.[\n")
        for name, fmt, (length, rate, channels, bits) in entries:
            out.write(f'    .{{"{name}", .{fmt}, {length}, {rate}, {channels}, {bits}, {constant(name)}}},\n')
        out.write("];\n")
        for name, _, _ in entries:
            with open(f"{folder}/{name}", "rb") as f:
                text = base64.b64encode(f.read()).decode()
            out.write(f"\n{constant(name)} :: #string END\n")
            for i in range(0, len(text), 120):
                out.write(text[i:i + 120] + "\n")
            out.write("END\n")


def constant(name):
    return name.upper().replace(".", "_")


def packets(path):
    """Every packet of the audio, with its time, as FFmpeg's demuxer finds it, and what FFmpeg decodes it to."""
    out = []
    for options in (["-c", "copy"], []):
        r = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-map", "0:a", *options, "-f", "framemd5", "-"], capture_output=True, text=True)
        out.append([[x.strip() for x in line.split(",")[:6]] for line in r.stdout.splitlines() if not line.startswith("#")])
    return out


def texts(path):
    """Title, artists, album and pictures, by mutagen, or by ffprobe for Matroska, where a picture is a stream."""
    import mutagen
    if path.endswith(".mka"):
        j = json.loads(run("ffprobe", "-v", "error", "-show_format", "-show_streams", "-of", "json", path))
        t = {k.upper(): v for k, v in j["format"].get("tags", {}).items()}
        sizes = [s.get("extradata_size", 70000) for s in j["streams"] if s["codec_type"] == "video"]
        return t.get("TITLE", ""), None, None, sizes
    f = mutagen.File(path)
    t = f.tags if f.tags is not None else {}
    kinds = {c.__name__ for c in type(t).__mro__}
    if "ID3" in kinds:
        get = lambda k: [str(x) for x in t[k].text] if k in t else []
        return "".join(get("TIT2")), get("TPE1"), "".join(get("TALB")), [len(p.data) for p in t.getall("APIC")]
    if "APEv2" in kinds:
        get = lambda k: list(t[k]) if k in t else []
        return "".join(get("Title")), get("Artist"), "".join(get("Album")), [len(v.value.split(b"\0", 1)[1]) for k, v in t.items() if k.lower().startswith("cover art")]
    if "MP4Tags" in kinds:
        return "".join(t.get("\xa9nam", [])), t.get("\xa9ART", []), "".join(t.get("\xa9alb", [])), [len(p) for p in t.get("covr", [])]
    if "ASFTags" in kinds:
        get = lambda k: [str(x) for x in t.get(k, []) if str(x)]
        pictures = [struct.unpack("<I", x.value[1:5])[0] for x in t.get("WM/Picture", [])]
        return "".join(get("Title")), [a for x in get("Author") for a in x.split(" / ")], "".join(get("WM/AlbumTitle")), pictures
    if not len(t):
        return "", [], "", []
    from mutagen.flac import Picture
    pictures = [len(Picture(base64.b64decode(p)).data) for p in t.get("METADATA_BLOCK_PICTURE", [])]
    return "".join(t.get("TITLE", [])), t.get("ARTIST", []), "".join(t.get("ALBUM", [])), pictures


def check(folder):
    long = "Näw ☃🎵"
    for _ in range(8):
        long = f"{long} {long}"
    want = {"long": (long, ["Ann 曲", "Bo"], "Älbum", [70000]), "short": ("S", [], "", []), "none": ("", [], "", [])}
    wrong = count = 0
    for name in [*ENCODED, *BUILT]:
        if name.endswith(".shn"):
            continue
        before = packets(f"{folder}/{name}")
        with open(f"{folder}/{name}", "rb") as f:
            whole = f.read()
        for step, expected in want.items():
            path, problems = f"{folder}/tagged/{step}-{name}", []
            if name.endswith((".ape", ".mpc")):
                # FFmpeg takes the tag for a part of the last packet, so here the audio is what's before the tag.
                audio = whole[:whole.index(b"APETAGEX")]
                with open(path, "rb") as f:
                    if not f.read().startswith(audio):
                        problems.append("the audio changed")
            elif packets(path) != before:
                problems.append("the audio changed, or FFmpeg can't find it")
            got = texts(path)
            for what, g, w in zip(("title", "artists", "album", "pictures"), got, expected):
                # In Matroska FFmpeg shows one artist and album of several, and keeps the title outside the tags.
                if g is not None and g != w and not (name.endswith(".mka") and (what == "pictures" and len(g) == len(w) or step == "none")):
                    problems.append(f"{what}: {str(g)[:60]} instead of {str(w)[:60]}")
            count += 1
            wrong += bool(problems)
            print(f"{'WRONG' if problems else 'ok   '} {step:5} {name} {'; '.join(problems)}")
    print(f"{count} files checked, {wrong} wrong")
    sys.exit(wrong > 0)


if __name__ == "__main__":
    if len(sys.argv) != 3 or sys.argv[1] not in ("make", "check"):
        sys.exit(__doc__)
    if sys.argv[1] == "make":
        make(sys.argv[2])
    else:
        check(sys.argv[2])
