# Maintaining taglib

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/taglib in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/taglib). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder.

| Command | What it does |
|---|---|
| `jacket test` | Runs the tests. They download nothing |
| `jaic tools/build_libs.jai -interp -- force` | Builds the archive, and builds and runs the tests of the stream and the check |
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` from `vendor/include/taglib_shim.h`. It needs libclang, `llvm-nm`, a C compiler, and the archive in `lib/` |

## How saving works

TagLib's own file stream doesn't check whether a write worked: on a full disk, a tag that grows can push the audio along and lose its end, and the save still reports success. So TagLib writes through [tools/edit_stream.h](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/taglib/tools/edit_stream.h), which notes the changes and puts them into the file once TagLib has finished. Before that, [tools/layout_check.h](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/taglib/tools/layout_check.h) looks at the result without TagLib.

Some faults of TagLib 2.3.2 are worked around in [tools/taglib_shim.cpp](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/taglib/tools/taglib_shim.cpp), where each is described. The worst: saving an MP4 twice through one handle broke it, fragmented MP4s with absolute positions lost their audio, and tags were put into the middle of a Matroska file with FLAC in it. Some titles and pictures gave Matroska files a size that means "unknown".

`C.taglib_shim_runtime_check()` throws and catches a C++ exception inside the archive and checks RTTI, which shows that the private runtime works in a given program.

## How it's built

`tools/build_libs.jai` replaces TagLib's CMake: it downloads the release tarball and utfcpp 4.2.0 (header-only, needed to compile TagLib's `tstring.cpp`, and nowhere else) with pinned SHA-256s, writes the two configuration headers CMake would generate, and compiles TagLib's sources with the shim, eight at a time. One function of TagLib's, `EBML::renderVINT`, is compiled under another name, and [tools/render_vint.cpp](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/taglib/tools/render_vint.cpp) has a corrected one in its place. It does nothing if the archive exists, unless given `-- force`.

| Platform | Needs | Then |
|---|---|---|
| Linux | `c++` (GCC, for its `libstdc++.a`, `libgcc_eh.a` and `libgcc.a`), `ld`, `objcopy`, `ar` | `ld -r` merges everything with the C++ runtime into one object, `objcopy --keep-global-symbols` leaves only the shim's C API global, and the script fails if anything still needs an outside C++ runtime |
| macOS | Xcode Command Line Tools | `ld -r -exported_symbols_list` hides everything but the C API; the system libc++ is linked by programs |
| Windows | A Visual Studio prompt (`cl`, `lib`) | `/MD`, `/EHs` (not `/EHsc`, which would let MSVC drop the shim's `try` around TagLib), `/std:c++17`; plain objects in a `.lib`. TagLib's names are all in its own C++ namespace |

The published archives are built by the `publish-prebuilts` workflow: Linux on Ubuntu 22.04 and its arm64 counterpart, which sets the glibc floor at 2.35 and keeps any `__isoc23_*` symbols out. The one for Windows is the largest, as every object in it keeps its own copies of the STL templates it uses. To cross-build for linux-arm64 locally, see the top of `tools/build_libs.jai`.

On Linux the script ends by linking and running a small C program against the archive. That catches a problem `nm` can't see: with `ld -r --gc-sections`, binutils 2.38 left `R_X86_64_NONE` relocations in `.eh_frame`, so programs linking the archive got no `.eh_frame_hdr` table, and C++ exceptions in other libraries of the same program stopped being caught. The linker says so only as a warning, which `jaic` doesn't show.

## How it's tested

The workflow that makes a package builds the archive on all five platforms, and runs the tests and `hello` with it there. `show_tags` is only compiled. If anything fails on one, nothing is published.

Tests that skip themselves on Windows:

- an unreadable file, as Windows has no portable way to take away read permission;
- no room on the disk, as Windows has no limit on file sizes that a test can set;
- an MP4 of nearly 4 GB, as a file with a hole takes its full size there;
- a file that something else changes or replaces, as Windows doesn't allow that while it's open.

On Linux it's also linked and run in one program with every other binding of this repository, where faust's C++ exceptions and this archive's both work.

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
