# Maintaining opus

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/opus in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/opus). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder.

| Command | What it does | Needs |
|---|---|---|
| `jacket test` | Runs the tests | Jacket and a linker |
| `jaic tools/build_libs.jai -interp -- force` | Builds the archive from source | `cc`, `ld`, `objcopy`, `nm` and `ar` on Linux, Xcode Command Line Tools on macOS, a Visual Studio prompt on Windows |
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` from `vendor/include/` and `tools/opus_shim.h` | libclang, `llvm-nm`, a C compiler, and the archive in `lib/` |
| `jaic tools/make_shared.jai -interp` | Makes the shared library for `#run`, from the archive | Zig, or `cc` with `-- local`, for this machine only |
| `jaic tools/fetch_testvectors.jai -interp` | Downloads the codec's test vectors, 75 MB, into `.build/` | |

To build for ARM64 Linux elsewhere, put `cc` and `ar` that run `zig cc -target aarch64-linux-gnu.2.28` and `zig ar` first on the `PATH`, and add `target=linux-arm64 ld=ld.lld objcopy=llvm-objcopy nm=llvm-nm`.

## How it's built

`tools/build_libs.jai` compiles the three releases, whose SHA-256 are those that Xiph publishes, without CMake or autotools. It takes the lists of sources from opus's own `.mk` files, and the settings that its CMake would make: floating point, SSE, SSE2, SSE4.1 and AVX2 with FMA on x64, chosen when it runs, NEON on ARM64, hardening on, assertions off, and no neural networks.

- **Names:** on Linux and macOS the archive exports only the 155 functions of the public headers. On Windows, libogg's names become `opus_private_ogg_*`, and libopus's internal ones stay global.
- **Sizes:** about 0.6 to 1 MB.
- **Beside the others:** one program links this with every other binding in the repository, and runs.

### Why opusfile reads, and Jai writes

A reader has to handle what real files contain: several streams after one another, lost and damaged pages, wrong times, and seeking. opusfile is Xiph's, does all of that, and is small. Writing it again would trade tested code for new mistakes.

A writer has a header, tags, and packets in pages with a checksum, which RFC 7845 and RFC 3533 specify completely. That's a little over 200 lines of `ogg.jai`. Neither opusfile nor libogg trims the end or follows the RFC's rules for pages by itself.

## How it was checked

| What | How |
|---|---|
| The codec | The twelve test vectors of RFC 6716 and 8251, mono and stereo. Every packet must end in the recorded state, which checks decoding bit for bit, and pass upstream's measure of quality. On linux-x64, the average was 97.0% mono and 99.9% stereo |
| That measure | `opus_compare`, ported to Jai, against upstream's C on the same output. The quality agrees within 0.1, and the error within 3.5% |
| Packets | A 1 kHz sine at every size: within 0.05 Hz and 0.5 dB, after exactly the delay that the encoder says. Also delays by correlation, channels, pitch, and sizes |
| Lost packets | Concealment within half of the tone's level. Restored speech with less than 0.7 times the error of concealment. Silence in 2 bytes or less |
| What packets say | The table of RFC 6716, section 3.1, and invalid packets. Four merged packets decode to the same samples |
| Files | Pages by RFC 7845, with a parser in the test. Lengths, times, tags, gain, seeking, packets of 1 to 70000 bytes, a damaged page and a file that's cut short |
| FFmpeg, as a second opinion | A file that it wrote reads here to exactly its length, frequency and level, and it reads one written here |

- **The vectors** are skipped without the download. The `vectors` job in CI passed on linux-x64, linux-arm64 and windows-x64. Its only run on macOS was cancelled.
- **Mistakes on purpose** made tests fail: a delay that's one sample too long, another polynomial for the checksum, concealment in place of `decode_fec`, and no trimming at the end.
- `tests/opus_compare.jai` is ported from libopus's `src/opus_compare.c`, under its BSD license, whose notice is in the file.
