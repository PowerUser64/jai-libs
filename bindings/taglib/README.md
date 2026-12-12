# taglib for Jai

Bindings for [TagLib](https://taglib.org) 2.3.2, the library that reads and writes audio metadata: titles and artists, any other tag through a property map, embedded cover pictures, and audio properties, in ID3v1 and ID3v2 (MP3, WAV, AIFF), Vorbis comments (Ogg Vorbis, Opus, Speex, FLAC), MP4, APE, RIFF INFO, ASF, Matroska, WavPack, Musepack, TrueAudio, DSF and DSDIFF. From files on disk or bytes in memory. Linked statically, with the C++ runtime kept inside the archive on Linux.

## Quick start

The archive isn't in git. From the root of this repository, `jaic build.jai -interp -- libs taglib` downloads and checks it, into `lib/`. A [package](https://github.com/PowerUser64/jai-libs/blob/trunk/README.md#packages) already has it.

```jai
#import "Basic";
#import "taglib";

main :: () {
    file, error := open_tag_file("song.mp3");
    defer close(*file);
    if error.kind { print("%\n", error_text(error)); exit(1); }

    t := tags(file);                                    // title, artist, album, comment, genre, year, track
    defer free_tags(*t);
    print("% by % (%)\n", t.title, t.artist, t.year);

    map := properties(file);                            // every tag, as keys with lists of values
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

**Versions up to 2.3.2-2 could destroy a file's audio while `save` reported success.** Use a later one. What can still go wrong is under [Writing to people's files](#writing-to-peoples-files).

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

Run the examples and tests from here:

```sh
jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin
jaic examples/show_tags.jai -import_dir .. -exe examples/show_tags.bin && ./examples/show_tags.bin song.mp3 ...
jacket test
```

`hello` needs no arguments: it writes a WAV file, tags it, adds a picture, and reads it all back. `show_tags` prints what TagLib finds in the files you name.

## Getting it into a project

1. Copy this folder, `bindings/taglib/`, into `modules/` beside your program. It needs nothing else.
2. Or point at it: `jaic main.jai -import_dir path/to/jai-libs/bindings`.
3. Or with Jacket: `jacket dep add <this repository> --name taglib --module bindings/taglib`, then `jacket run`.

`for` over a property map needs a plain `#import "taglib"`, or a `using` of a named import.

## What you need

Jacket and the platform's linker, which Jacket uses for every program: Xcode Command Line Tools on macOS, MSVC Build Tools on Windows, and `cc`/`ld` on Linux. Nothing else at build time: no CMake, no TagLib package, no utfcpp, no zlib. At run time:

- **Linux:** libc and libm. TagLib is C++, and the archive holds the parts of the C++ runtime it needs (libstdc++, and libgcc's unwinder) as private symbols, so programs need neither `libstdc++.so` nor `libgcc_s.so`, and the runtime inside can't clash with another C++ library in the same program. Only the binding's 32 C functions are global.
- **macOS:** the system `libc++`, which is always there.
- **Windows:** the archive is built against the `/MD` CRT, so programs need the Visual C++ runtime (`MSVCP140.dll`), the normal redistributable.

## API

Everything from `#import "taglib"`. The doc comments in [module.jai](module.jai) have the details, and `jacket doc` renders them.

| | |
|---|---|
| `open_tag_file(path, audio = .AVERAGE)` | Opens by path, UTF-8 on every platform. Opens for writing where allowed, otherwise read-only (`file.read_only`) |
| `open_tag_memory(data, audio = .AVERAGE)` | Opens a copy of bytes in memory; `save` changes the copy, which `bytes(file)` returns |
| `close(*file)` | Frees it, without saving. Safe twice, and on a zero or failed value |
| `file.format` | `.MPEG`, `.FLAC`, `.OGG_VORBIS`, `.MP4`, `.WAV`, ...: what the file's contents are |
| `tags(file)`, `free_tags(*t)` | The basic tag: `title`, `artist`, `album`, `comment`, `genre`, `year`, `track` |
| `set_title`, `set_artist`, `set_album`, `set_comment`, `set_genre`, `set_year`, `set_track`, `set_tags` | Change the basic tag |
| `properties(file)`, `free_properties(*map)` | Every property, as `it.key` and `it.values` in a `for` loop |
| `property(file, key)` | One key's values, as `[] string`; `array_free` releases them |
| `set_property(*file, key, ..values)`, `remove_property(*file, key)` | Replace or remove one key, keeping the others |
| `set_properties(*file, entries)` | Replace the whole map |
| `pictures(file)` | Embedded pictures: `data`, `mime_type`, `description`, `picture_type`; `array_free` releases them |
| `add_picture`, `set_pictures`, `remove_pictures(*file)`, `remove_pictures(*file, .FRONT_COVER)` | Change them |
| `audio_properties(file)` | `length_ms`, `bitrate_kbps`, `sample_rate`, `channels`, `bits_per_sample` |
| `save(*file)` | Writes the changes, or fails and leaves the file as it was |
| `bytes(file)` | The bytes of a file opened from memory, with what `save` wrote |
| `taglib_version()` | "2.3.2" |

Things worth knowing:

- **Errors** are a `Taglib_Error` returned last: `kind` to branch on, `message` in temporary storage, `error_text(error)` for one line. A missing file is `.NOT_FOUND`; one this program may not read is `.PERMISSION_DENIED`; one that isn't audio TagLib knows is `.UNSUPPORTED_FORMAT`, whatever its name; a known format that's damaged or truncated is `.INVALID_FILE`; saving a file that could only be opened for reading is `.READ_ONLY`. A zero or closed `Taglib_File` gives `.NOT_OPEN`. Errors never need freeing.
- **Memory.** TagLib allocates its own state with C++ `new`, and `close` frees it. Everything this module returns is a copy from `context.allocator`, in one allocation per call, so `,, temp` works anywhere, and `free_tags`, `free_properties` or `array_free` releases it, even under another allocator.
- **Keys** in the property map are upper case and case-insensitive: "TITLE", "ARTIST", "ALBUMARTIST", "TRACKNUMBER", "DATE", "COMPOSER", "LYRICS", "MUSICBRAINZ_TRACKID" and so on. TagLib maps them to each format's frames, atoms or fields, and keeps keys it has no mapping for where the format allows, as ID3v2 `TXXX` frames for example. `tags(file).artist` joins several artists as "Ann / Bo", and in MP4 as "Ann, Bo"; `property(file, "ARTIST")` gives them apart.
- **What `save` writes** is TagLib's default for the format. An MP3 gets an ID3v2.4 tag, with text in Latin-1 where it fits and UTF-8 otherwise, and an ID3v1 tag at the end as well, so older players see the basic fields. A WAV gets both RIFF INFO, in UTF-8, and an ID3v2 chunk. A tag left empty is removed.
- **A save succeeds, or the file is as it was.** See [Writing to people's files](#writing-to-peoples-files).
- **Paths** are UTF-8 everywhere. On Windows they're converted to UTF-16 for `CreateFileW`, so any file name works.
- **Lenience.** TagLib reads what it can. A WAV cut short still opens, with whatever audio properties its header gives, rather than failing, and saving it corrects the size that its audio claims to have; a truncated FLAC or one with no metadata fails with `.INVALID_FILE`.
- **Not included:** TagLib's tracker formats (MOD, S3M, IT, XM), for license reasons given below, and zlib, so the rare ID3v2 frames stored compressed come back empty. Everything else TagLib reads is here.
- **Logging.** TagLib is built with `NDEBUG`, so its debug messages are compiled out and it prints nothing. This module logs nothing.
- **Threads.** One `Taglib_File` per thread. Separate files may be used on separate threads.

### The raw C API

TagLib's own API is C++, which Jai can't call. This binding has a small C layer of its own over it, [tools/taglib_shim.cpp](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/taglib/tools/taglib_shim.cpp) with [vendor/include/taglib_shim.h](vendor/include/taglib_shim.h), and the module above is written on that. It's private to the module, so that plain imports stay clean. To reach it, import it under a name you choose. It's the same module, so `file.handle` passes straight to it:

```jai
C :: #import "taglib/c";
print("%\n", C.taglib_shim_read_only(file.handle));
```

`C.taglib_shim_runtime_check()` throws and catches a C++ exception inside the archive and checks RTTI, which is how the tests show that the private runtime works in a given program.

There's nothing for ID3v2 frames or MP4 atoms as such beyond what the property map and pictures cover, since those reach almost everything people use; a frame-level API would mean more C++ in the shim.

### Compile time

There's no shared build of the archive, so TagLib can't be called from `#run`. `,no_dll` keeps `#run` from silently loading a system `libtag` instead.

## Formats

| Format | Tag | Reads | Writes | What's different |
|---|---|:---:|:---:|---|
| MP3, MP2, AAC (ADTS) | ID3v2.4 and ID3v1, APEv2 if it's there | ✅ | ✅ | |
| FLAC | Vorbis comments | ✅ | ✅ | |
| Ogg Vorbis, Opus, Speex, Ogg FLAC | Vorbis comments | ✅ | ✅ | |
| MP4: M4A with AAC or ALAC | iTunes' atoms | ✅ | ✅ | Pictures have no type or description. AAC's length includes the encoder's delay. A fragmented file's length is 0 |
| WMA (ASF) | ASF's attributes | ✅ | ✅ | One artist, title and comment: several are joined with " / ". Keys that TagLib has no ASF name for are `.REJECTED` |
| WAV | RIFF INFO and ID3v2.4 | ✅ | ✅ | |
| AIFF, TrueAudio, DSF | ID3v2.4 | ✅ | ✅ | |
| DSDIFF | ID3v2.4, and title and artist in its own chunks if they're Latin-1 | ✅ | ✅ | |
| WavPack, Monkey's Audio, Musepack (SV7, SV8) | APEv2 | ✅ | ✅ | Pictures have no MIME type, and there's one of each picture type |
| Matroska, WebM | Matroska's tags and attachments | ✅ | ✅ | Pictures have no type. TagLib doesn't take FFmpeg's `ALBUM` and `DATE` for `album` and `year`; they're in `properties(file)`. A title outside the tags, where FFmpeg puts it, can't be removed, only replaced |
| Shorten | none | ✅ | ❌ | Audio properties only. `file.read_only` is true |

All of them have the basic tag, the property map, pictures and audio properties, except Shorten.

## Writing to people's files

TagLib's own file stream doesn't check whether a write worked: on a full disk, a tag that grew could push the audio along and lose its end, and the save still reported success. Here TagLib writes through a stream of ours, [tools/edit_stream.h](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/taglib/tools/edit_stream.h), which notes the changes and puts them into the file once TagLib has finished:

- **No room:** the room that the file grows by is written first. If there isn't enough, `save` fails with `.IO`, and the file is as it was.
- **A write that fails later,** for any reason: everything already done is undone, and `save` fails. Should undoing fail as well, the error says that the file may be damaged.
- **What TagLib got wrong:** before anything is written, the result is opened again and has to hold the same texts and pictures. [tools/layout_check.h](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/taglib/tools/layout_check.h) then looks at it without TagLib: all of the audio has to be there, byte for byte, and where the file says it is, and the structure around it has to be sound, in every format.
- **What's too large for a format,** such as a picture over 16 MB in a FLAC or a title of 40,000 letters in a WMA, is `.REJECTED`, with nothing written.
- **Tags that were there before** stay as they were: a track "A1" in an MP3, and the order of several composers in a WMA. A file that has only an ID3v1 tag gets its format's main one, with what was in the old one.
- **The wrong extension:** the contents decide. An M4A called `.mp3` is an MP4, and a picture called `.mp3` is `.UNSUPPORTED_FORMAT`.
- **A file that something else has changed, replaced or deleted** since it was opened isn't written to. Open it again then.

After a failure the changes are still set, so `save` can be called again, once there's room or with something smaller.

The file is changed in place, so its links, owner, permissions and attributes stay. The price is that **a crash or a power cut in the middle of a save can still break the file.**

Other limits:

- **Full disks** were tried on tmpfs. On file systems that write changed data to a new place (btrfs, ZFS, APFS), a full disk was not tried.
- **MP4 files of nearly 4 GB** whose tables have 32 bits are refused if the tags would move the audio past 4 GB.
- **WAV and AIFF files** are refused with `.INVALID_FILE` if they don't say how long their audio is, as when a recorder has crashed, or if they end with something that isn't a chunk, such as an ID3v1 tag.
- **M4A files with a tag whose own name has a colon in it,** such as `PERFORMER:GUITAR`, are `.REJECTED` until that tag is removed, as TagLib can't write it.
- **An Ogg file that's already damaged,** with something else between its pages, can play worse after a save. All of its audio is kept, but TagLib numbers only the pages before the damage anew.

Some faults of TagLib 2.3.2 are worked around in [tools/taglib_shim.cpp](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/taglib/tools/taglib_shim.cpp), where each is described. The worst: saving an MP4 twice through one handle broke it, fragmented MP4s with absolute positions lost their audio, and tags were put into the middle of a Matroska file with FLAC in it. Some titles and pictures gave Matroska files a size that means "unknown".

## Platforms

linux-x64, linux-arm64, macos-arm64, macos-x64 and windows-x64. The archives are built on all five, and the tests and `hello` run with them there, while `show_tags` is only compiled. If that fails on one, nothing is published.

Tests that skip themselves on Windows:

- an unreadable file, as Windows has no portable way to take away read permission;
- no room on the disk, as Windows has no limit on file sizes that a test can set;
- an MP4 of nearly 4 GB, as a file with a hole takes its full size there;
- a file that something else changes or replaces, as Windows doesn't allow that while it's open.

On Linux it's also linked and run in one program with every other binding of this repository, where faust's C++ exceptions and this archive's both work.

## How it was checked

**All formats** are tested in [tests/formats.jai](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/taglib/tests/formats.jai), with 19 files of 0.1 to 5 KB in [tests/files.jai](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/taglib/tests/files.jai). [tools/test_files.py](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/taglib/tools/test_files.py) made them with FFmpeg and flac, or from the specifications where neither can write the format, and mutagen or FFmpeg tagged them. The Monkey's Audio and Shorten files are silence, and the Musepack, DSF and DSDIFF ones hold noise, so for Musepack only the headers and the framing are real.

- **Reading:** the tags, the picture and the audio properties, against what went in.
- **Writing:** a long title with letters from everywhere, several artists, a small and a 70 KB picture, then short tags, then none, and again, on disk, through a new handle each time and through one that stays open. [tests/containers.jai](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/taglib/tests/containers.jai) reads the result without TagLib. It checks sizes, Ogg's checksums and page numbers, and the places that MP4 and Matroska files store of their own parts, and that the audio is the same bytes as before.
- **What must not happen:** wrong names, files cut off at 19 places, read-only files, no room to grow and other tags after that (a limit on file sizes, on Linux and macOS), things that are too large, broken WAVs, positions past 4 GB, a second stream in an Ogg file, and a file that something else changes or replaces.
- **The stream and the check,** whenever the archive is built, on every platform: [tools/edit_stream_test.cpp](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/taglib/tools/edit_stream_test.cpp) makes every write of 800 saves fail in turn, and then the undo's writes too. [tools/layout_check_test.cpp](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/taglib/tools/layout_check_test.cpp) changes, takes out and puts in a byte of audio in 18 files.
- **By other programs,** by hand on linux-x64: `test_files.py check` had FFmpeg 9.1 and mutagen 1.48.1 read 54 files that this binding wrote. FFmpeg found the same audio packets at the same times, or for Monkey's Audio and Musepack, the bytes before the tag were the same, and the texts and pictures were what was written.
- **A full disk,** by hand: a 1 MB tmpfs without room, with 19 files of 13 formats.

MP3, WAV and FLAC have tests of their own besides. Their media is made in the tests, byte by byte from the specifications, in [tests/media.jai](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/taglib/tests/media.jai): MPEG-1 Layer III frames of silence with a Xing header, ID3v2.4 tags, WAV files with LIST/INFO chunks, and FLAC files with STREAMINFO, VORBIS_COMMENT and one verbatim frame with its CRC-8 and CRC-16. Nothing is downloaded.

- **Reading:** tags written here, in UTF-8, UTF-16 with a byte order mark, and several values to a frame, read through TagLib: basic fields, the property map, `TXXX`, `APIC`, Vorbis comments, RIFF INFO.
- **Writing:** what TagLib writes, parsed here and checked against the specifications: the ID3v2.4 header, syncsafe sizes, frame IDs and flags, text encodings, `COMM`'s language and description, `APIC`'s MIME type, picture type and data, the ID3v1 tag's fields and genre number, RIFF chunk sizes and padding and INFO's terminating zeros, FLAC's block headers, `VORBIS_COMMENT` and `PICTURE` layouts. The audio after the tags must come through byte for byte.
- **Audio properties** against what the files were built with: sample rate, channels, bits per sample, and length from the frame count, sample count or STREAMINFO.
- **Errors:** missing files and folders, a folder, an unreadable file, a read-only file that reads but won't save, text named `.flac`, truncated FLACs, bad arguments, and the zero value and a second `close`. A file name with non-ASCII characters is written, opened, saved and read again.

`C.taglib_shim_runtime_check()` throws and catches a C++ exception inside the archive on every platform. It found that MSVC's `/EHsc` dropped the shim's `try` blocks, hence `/EHs`.

By hand, on linux-x64, the test files were also given to other tools: `flac -t` 1.5 passed the hand-built FLAC and the one TagLib wrote, CRCs included, and `ffprobe` read the same tags, durations and sample rates from all six files.

## Maintainers

`tools/build_libs.jai` replaces TagLib's CMake: it downloads the release tarball and utfcpp 4.2.0 (header-only, needed to compile TagLib's `tstring.cpp`, and nowhere else) with pinned SHA-256s, writes the two configuration headers CMake would generate, and compiles TagLib's sources with the shim, eight at a time. One function of TagLib's, `EBML::renderVINT`, is compiled under another name, and [tools/render_vint.cpp](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/taglib/tools/render_vint.cpp) has a corrected one in its place. The script also builds and runs the tests of the stream and the check. It does nothing if the archive exists, unless given `-- force`.

| Platform | Needs | Then |
|---|---|---|
| Linux | `c++` (GCC, for its `libstdc++.a`, `libgcc_eh.a` and `libgcc.a`), `ld`, `objcopy`, `ar` | `ld -r` merges everything with the C++ runtime into one object, `objcopy --keep-global-symbols` leaves only the shim's C API global, and the script fails if anything still needs an outside C++ runtime |
| macOS | Xcode Command Line Tools | `ld -r -exported_symbols_list` hides everything but the C API; the system libc++ is linked by programs |
| Windows | A Visual Studio prompt (`cl`, `lib`) | `/MD`, `/EHs` (not `/EHsc`, which would let MSVC drop the shim's `try` around TagLib), `/std:c++17`; plain objects in a `.lib`. TagLib's names are all in its own C++ namespace |

The published archives are built by the `publish-prebuilts` workflow: Linux on Ubuntu 22.04 and its arm64 counterpart, which sets the glibc floor at 2.35 and keeps any `__isoc23_*` symbols out. The one for Windows is the largest, as every object in it keeps its own copies of the STL templates it uses. To cross-build for linux-arm64 locally, see the top of `tools/build_libs.jai`.

On Linux the script ends by linking and running a small C program against the archive. That catches a problem `nm` can't see: with `ld -r --gc-sections`, binutils 2.38 left `R_X86_64_NONE` relocations in `.eh_frame`, so programs linking the archive got no `.eh_frame_hdr` table, and C++ exceptions in other libraries of the same program stopped being caught. The linker says so only as a warning, which `jaic` doesn't show.

```sh
jaic tools/build_libs.jai -interp -- force     # the archive
jaic tools/generate.jai -interp                # c/module.jai, from vendor/include/taglib_shim.h
```

## License

TagLib is **dual-licensed: LGPL 2.1 (`COPYING.LGPL`) or MPL 1.1 (`COPYING.MPL`), at your option.** Each of its source files says so in its header, except three: `it/itfile.h` and `mod/modfileprivate.h` are LGPL 2.1 only, and `mpeg/id3v2/id3v2.h`, a documentation header, has no license header of its own. The first two belong to the tracker formats, which this build leaves out.

| Part | License | In the archive |
|---|---|---|
| TagLib 2.3.2, less the tracker formats | LGPL 2.1 or MPL 1.1, your choice | Yes |
| utfcpp 4.2.0 | Boost Software License 1.0 | Yes, inlined into TagLib's string code. The BSL asks for its notice in all copies "unless such copies or derivative works are solely in the form of machine-executable object code generated by a source language processor" |
| libstdc++ and libgcc, on Linux | GPL 3 with the GCC Runtime Library Exception | Yes, on Linux. Section 1 of the exception says: "You have permission to propagate a work of Target Code formed by combining the Runtime Library with Independent Modules, even if such propagation would otherwise violate the terms of GPLv3, provided that all Target Code was generated by Eligible Compilation Processes. You may then convey such a combination under terms of your choice, consistent with the licensing of the Independent Modules" ([vendor/licenses/libstdc++-COPYING3](vendor/licenses/libstdc++-COPYING3), [libstdc++-COPYING.RUNTIME](vendor/licenses/libstdc++-COPYING.RUNTIME), and older notices in [libstdc++-more-notices.txt](vendor/licenses/libstdc++-more-notices.txt)) |
| In libstdc++: its name demangler | GPL 2 or later, with "unlimited permission to link the compiled version of this file into combinations with other programs", and not the exception above. The whole notice is in [libstdc++-more-notices.txt](vendor/licenses/libstdc++-more-notices.txt) | Yes, on Linux |
| In libgcc: arithmetic for 128-bit floating point numbers, from the GNU C Library | LGPL 2.1 or later, with the same permission. The whole notice is in [libgcc-soft-fp.txt](vendor/licenses/libgcc-soft-fp.txt) | Yes, on linux-arm64 |
| [tools/render_vint.cpp](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/taglib/tools/render_vint.cpp), in place of a function of TagLib's | LGPL 2.1 or MPL 1.1, your choice, as TagLib | Yes |
| This binding's shim and Jai code | MIT, as the repository | Yes |

**Which to rely on, for a program you distribute.** This binding links TagLib statically, so the program contains TagLib's code.

- Under the **LGPL 2.1**, section 6 gives as one way to comply that you provide TagLib's source and your program "as object code and/or source code, so that the user can modify the Library and then relink to produce a modified executable containing the modified Library".
- Under the **MPL 1.1**, the license covers TagLib's own files and changes to them. Its section 3.7 is about putting them into a "Larger Work". Sections 3.2 and 3.6 ask you to make the source of TagLib as used available, with any changes you made to its files, and to say in your program's notices that TagLib's source is available under the MPL and where. This binding doesn't change TagLib's files: the source is upstream's 2.3.2 release, which `tools/build_libs.jai` names and checks by SHA-256. One function is replaced when it's compiled. `EBML::renderVINT` in `matroska/ebml/ebmlutils.cpp` gets another name, and `tools/render_vint.cpp` has this binding's own in its place, which writes Matroska's sizes correctly.

**We rely on the MPL 1.1 option** for the archives here, as the simpler fit for static linking, and you may choose either. This is our reading rather than legal advice, so check what it means for your project. Section 0 of the LGPL says: "Activities other than copying, distribution and modification are not covered by this License; they are outside its scope."

The source of this package's archive is on its release page, as `taglib-<version>-source.tar.gz`: TagLib's and utfcpp's archives as upstream has them, and in `build/` the script, the shim and `render_vint.cpp`. The texts are in [vendor/licenses/](vendor/licenses/). The shim and the rest of this folder, but for `tools/render_vint.cpp`, are under the repository's MIT License.
