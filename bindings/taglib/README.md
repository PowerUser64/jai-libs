# taglib

Jai bindings for [TagLib](https://taglib.org) 2.3.2, which reads and writes what audio files say about themselves: title and artist, any other tag, cover pictures, and the length and sample rate. It handles MP3, FLAC, Ogg, MP4, WAV and [others](#formats), from files or from bytes in memory.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | MPL 1.1, chosen from that and the LGPL 2.1, with other parts: [details](#license) |
| **At run time** | Linux: the C library, glibc 2.35 or newer. macOS: parts of the system. Windows: the Visual C++ runtime |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

**Versions up to 2.3.2-2 could destroy a file's audio while `save` reported success.** Use a later one. What can still go wrong is under [Writing to people's files](#writing-to-peoples-files).

This reads a file's tags, and changes its title and artists:

```jai,no_run
#import "Basic";
#import "taglib";

main :: () {
    file, error := open_tag_file("song.mp3");
    defer close(*file);
    if error.kind { print("%\n", error_text(error)); exit(1); }

    t := tags(file);   // title, artist, album, comment, genre, year, track
    defer free_tags(*t);
    print("% by % (%)\n", t.title, t.artist, t.year);

    map := properties(file);   // every tag, as keys with lists of values
    defer free_properties(*map);
    for map print("%: %\n", it.key, it.values);

    audio := audio_properties(file);
    print("% ms at % Hz\n", audio.length_ms, audio.sample_rate);

    set_title(*file, "New title");
    set_property(*file, "ARTIST", "Ann", "Bo");
    error = save(*file);
    if error.kind print("%\n", error_text(error));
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
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | `jaic path/to/jai-libs/build.jai -interp -- libs taglib` downloads the compiled library. Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=taglib&expanded=true) | Unpack the one for your platform. Compile with `-import_dir` and the folder that holds `taglib/`, or put `taglib/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name taglib --module bindings/taglib --min-release-age 0`, then `jaic modules/taglib/build.jai -interp -- libs taglib`. Then `jacket run`, or compile with `-import_dir modules/taglib/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

[module.jai](module.jai) documents each of these.

| Call | What it does |
|---|---|
| `open_tag_file(path, audio = .AVERAGE)` | Opens a file, for writing too where that's allowed. Otherwise `file.read_only` is true |
| `open_tag_memory(data, audio = .AVERAGE)` | Opens a copy of bytes in memory |
| `save(*file)` | Writes the changes, or fails and leaves the file as it was: [details](#writing-to-peoples-files) |
| `bytes(file)` | The bytes of a file opened from memory, with what `save` wrote |
| `close(*file)` | Frees it, without saving. Safe twice, and after a failed open |
| `file.format` | What the contents are: `.MPEG`, `.FLAC`, `.OGG_VORBIS`, `.MP4`, `.WAV` and so on |
| `audio_properties(file)` | `length_ms`, `bitrate_kbps`, `sample_rate`, `channels`, `bits_per_sample` |
| `taglib_version()` | `"2.3.2"` |

Changes stay in memory until `save`.

| Tags | What it does |
|---|---|
| `tags(file)`, `free_tags(*t)` | `title`, `artist`, `album`, `comment`, `genre`, `year`, `track` |
| `set_title`, `set_artist`, `set_album`, `set_comment`, `set_genre`, `set_year`, `set_track`, `set_tags` | Change those |
| `properties(file)`, `free_properties(*map)` | Every tag, as `it.key` and `it.values` in a `for` loop |
| `property(file, key)` | One key's values, as `[] string` |
| `set_property(*file, key, ..values)`, `remove_property(*file, key)` | Replace or remove one key |
| `set_properties(*file, entries)` | Replaces all of them: keys that aren't listed are removed |

| Pictures | What it does |
|---|---|
| `pictures(file)` | `data`, `mime_type`, `description` and `picture_type` of each |
| `add_picture`, `set_pictures` | Adds one, or replaces all |
| `remove_pictures(*file)`, `remove_pictures(*file, .FRONT_COVER)` | Removes all, or those of one type |

## Formats

| Format | Tag | Reads | Writes | What's different |
|---|---|:---:|:---:|---|
| MP3, MP2, AAC (ADTS) | ID3v2.4 and ID3v1, APEv2 if it's there | ✅ | ✅ | |
| FLAC | Vorbis comments | ✅ | ✅ | |
| Ogg Vorbis, Opus, Speex, Ogg FLAC | Vorbis comments | ✅ | ✅ | |
| MP4: M4A with AAC or ALAC | iTunes' atoms | ✅ | ✅ | Pictures have no type or description. See below |
| WMA (ASF) | ASF's attributes | ✅ | ✅ | See below |
| WAV | RIFF INFO and ID3v2.4 | ✅ | ✅ | |
| AIFF, TrueAudio, DSF | ID3v2.4 | ✅ | ✅ | |
| DSDIFF | ID3v2.4, and title and artist in its own chunks if they're Latin-1 | ✅ | ✅ | |
| WavPack, Monkey's Audio, Musepack (SV7, SV8) | APEv2 | ✅ | ✅ | Pictures have no MIME type, and there's one of each picture type |
| Matroska, WebM | Matroska's tags and attachments | ✅ | ✅ | Pictures have no type. See below |
| Shorten | none | ✅ | ❌ | Audio properties only. `file.read_only` is true |

All of them have the basic tag, the property map, pictures and audio properties, except Shorten.

- **MP4:** AAC's length includes the encoder's delay. A fragmented file's length is 0.
- **WMA:** there's one artist, title and comment, and several are joined with " / ". Keys that TagLib has no ASF name for are `.REJECTED`.
- **Matroska:** TagLib doesn't take FFmpeg's `ALBUM` and `DATE` for `album` and `year`. They're in `properties(file)`. A title outside the tags, where FFmpeg puts it, can't be removed, only replaced.

## Writing to people's files

**A save succeeds, or it fails and the file is as it was.** Two things can still break a file: **a crash or a power cut in the middle of a save,** as the file is changed in place, and a disk that fails and then doesn't take back what was there. The error says `THE FILE MAY BE DAMAGED` then.

After a failure the changes are still set, so `save` can be called again, once there's room or with something smaller.

| What happens | `save` |
|---|---|
| There's no room on the disk | `.IO`. The room that the file grows by is written first |
| A later write fails, for any reason | `.IO`. Everything already done is undone |
| TagLib would break the file | `.IO`. Before anything is written, the result is opened again, and a check without TagLib looks at it: all of the audio has to be there, byte for byte, where the file says it is, in a sound structure |
| A text or picture isn't in the result as it was set, for example because it's too large for the format: a picture over 16 MB in a FLAC, or a title of 40,000 letters in a WMA | `.REJECTED`. Nothing is written |
| Something else has changed, replaced or deleted the file since it was opened | `.IO`. Open it again |
| The file can only be read | `.READ_ONLY` |

- **Tags that were there before** stay as they were, such as a track "A1" in an MP3, and the order of several composers in a WMA. A file that has only an ID3v1 tag gets its format's main one, with what was in the old one, and so does an MP3 with an APE tag and no ID3v2 tag.
- **What it writes** is TagLib's default for the format. An MP3 gets an ID3v2.4 tag, with text in Latin-1 where it fits and UTF-8 otherwise, and an ID3v1 tag for older players. A WAV gets RIFF INFO, in UTF-8, and an ID3v2 chunk. A tag left empty is removed.
- **A save that moves the audio waits for the disk,** so it can take a while for a large file.
- **Links, owner, permissions and attributes** of the file stay.

With these files, `save` can be refused, with nothing written, or do less well:

| File | What happens |
|---|---|
| WAV and AIFF that don't say how long their audio is, as when a recorder has crashed, or that end with something that isn't a chunk, such as an ID3v1 tag | `.INVALID_FILE` |
| M4A with a tag whose own name has a colon in it, such as `PERFORMER:GUITAR` | `.REJECTED` until that tag is removed, as TagLib can't write it |
| MP3, WAV, AIFF, DSF, DSDIFF or TrueAudio that's given an empty text as the first of several values | `.REJECTED`, or `.IO` for a WAV that had no tags |
| MP4 of nearly 4 GB, whose tables have 32 bits | `.IO` if the tags would move the audio past 4 GB |
| Ogg that's already damaged, with something else between its pages | Can play worse after a save. All of its audio is kept, but TagLib numbers only the pages before the damage anew |
| Any, on a full disk with btrfs, ZFS or APFS, which write changed data to a new place | Untested. A full disk was only tried on tmpfs |

## Good to know

- **Errors** are a `Taglib_Error`, returned last, with a `kind` to branch on and a message. `error_text(error)` gives one line. They never need freeing.

| `kind` | Means |
|---|---|
| `.NOT_FOUND`, `.PERMISSION_DENIED` | There's no such file, or this program may not read it |
| `.UNSUPPORTED_FORMAT` | It isn't audio that TagLib knows, whatever its name |
| `.INVALID_FILE` | Opening: a known format, but damaged or cut short, such as a FLAC that ends too early. `save`: [a WAV or AIFF that tags can't be added to](#writing-to-peoples-files) |
| `.REJECTED` | The format can't hold that tag, picture or name, or it's too large |
| `.READ_ONLY` | `save` on a file that this program may only read, or on a Shorten file |
| `.IO` | The path is a folder, or reading or writing failed: see [what `save` does](#writing-to-peoples-files) |
| `.NOT_OPEN` | The `Taglib_File` is zero or closed |
| `.INVALID_ARGUMENT`, `.NOT_AVAILABLE`, `.OUT_OF_MEMORY`, `.OTHER` | See [module.jai](module.jai) |

- **A wrong extension doesn't matter:** the contents decide. An M4A called `.mp3` is an MP4, and a picture called `.mp3` is `.UNSUPPORTED_FORMAT`.
- **Damaged files:** TagLib reads what it can. A WAV that's cut short still opens, with what its header says, and saving it corrects the size that its audio claims to have.
- **Keys** are upper case, and any case finds them: `TITLE`, `ARTIST`, `ALBUMARTIST`, `TRACKNUMBER`, `DATE`, `COMPOSER`, `LYRICS`, `MUSICBRAINZ_TRACKID` and so on. TagLib translates them to each format's own names, and keeps others where the format allows it.
- **Several artists:** `tags(file).artist` joins them as "Ann / Bo", and in MP4 as "Ann, Bo". `property(file, "ARTIST")` gives them apart.
- **Memory:** what you get is a copy from `context.allocator`, in one allocation for each call, so `,, temp` works. Free it with `free_tags`, `free_properties`, or `array_free` for arrays. TagLib's own state comes from C++'s `new`, and `close` frees it.
- **Threads:** use a `Taglib_File` on one thread at a time. Different files can be used on different threads.
- **Paths** are UTF-8, on Windows too.
- **Looping over `properties(file)`** with `for` needs a plain `#import "taglib"`, or a `using` of a named import.
- **Messages:** neither TagLib nor this module prints or logs anything.

## Limits

| What | State |
|---|---|
| Tracker formats: MOD, S3M, IT, XM | Not included, because of [their license](LICENSES.md) |
| Compressed ID3v2 frames, which are rare | Come back empty, as zlib isn't included |
| ID3v2 frames and MP4 atoms as such | Not available: only what the property map and the pictures reach |
| `#run` | Can't call TagLib. A library of the system's is never loaded instead |

## Examples

Run them from this folder.

| Example | What it shows |
|---|---|
| [hello](examples/hello.jai) | Writes a WAV file, tags it, adds a picture, and reads it all again: `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello` |
| [show_tags](examples/show_tags.jai) | Prints what's in the files that you name: `jaic examples/show_tags.jai -import_dir .. -exe .build/show_tags && .build/show_tags song.mp3` |

## The raw C API

TagLib's own API is C++, which Jai can't call. `taglib/c` is this binding's small C layer over it, declared in [taglib_shim.h](vendor/include/taglib_shim.h). `file.handle` passes straight to it:

```jai,ignore
C :: #import "taglib/c";
print("%\n", C.taglib_shim_read_only(file.handle));
```

On Linux, only those 32 functions are visible outside the library, and its C++ runtime is inside, so it can't clash with another C++ library in the same program.

## Testing

Each package is built and tested on all five platforms, and isn't published if a test fails on one. Every format is tested by reading its tags, and by writing longer and shorter ones where TagLib can, and the result is read without TagLib. Files that this binding wrote were also read by FFmpeg and mutagen. [MAINTAINING.md](MAINTAINING.md) has the details, says what isn't tested on Windows, and how to build the library from source. [CHANGELOG.md](CHANGELOG.md) lists the changes that can break a program or matter for your files.

## License

**This binding links TagLib statically, so a program that you distribute contains its code.** [LICENSES.md](LICENSES.md) says what that asks of you, with quotations. In short:

| Part | License |
|---|---|
| TagLib | LGPL 2.1 or MPL 1.1, your choice |
| [tools/render_vint.cpp](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/taglib/tools/render_vint.cpp), in place of a function of TagLib's | LGPL 2.1 or MPL 1.1, your choice, as TagLib |
| utfcpp | Boost Software License 1.0 |
| On Linux: libstdc++ and libgcc | GPL 3 with the GCC Runtime Library Exception. A part of libstdc++ is under the GPL 2 or later, and on ARM64 a part of libgcc under the LGPL 2.1 or later, each with a permission to link |
| This binding's shim and Jai code | [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE) |

**The archives here rely on the MPL 1.1,** and you may choose either. The MPL asks you to make the source of TagLib as used available, with any changes you made to its files, and to say in your program's notices that it's available under the MPL and where.

This binding doesn't change TagLib's files: the source is upstream's 2.3.2 release. One function is replaced when it's compiled. `EBML::renderVINT` in `matroska/ebml/ebmlutils.cpp` gets another name, and `tools/render_vint.cpp` has this binding's own in its place, which writes Matroska's sizes correctly.

The source of this package's archive is on its release page, as `taglib-<version>-source.tar.gz`: TagLib's and utfcpp's archives as upstream has them, and in `build/` the script, the shim and `render_vint.cpp`. The license texts are in [vendor/licenses](vendor/licenses).
