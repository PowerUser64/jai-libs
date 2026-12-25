# Maintaining rnnoise

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/rnnoise in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/rnnoise). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder.

| Command | What it does | Needs |
|---|---|---|
| `jacket test` | Runs the tests | Jacket and a linker |
| `jaic tools/build_libs.jai -interp -- force` | Builds the archive from source | `cc`, `ld`, `objcopy`, `nm` and `ar` on Linux, Xcode Command Line Tools on macOS, a Visual Studio prompt on Windows |
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` from `vendor/include/` | libclang, `llvm-nm`, a C compiler, and the archive in `lib/` |
| `jaic tools/oracle.jai -interp` | Writes the expected output, from upstream's `rnnoise_demo` | Linux or macOS, `sh` and `make` |

## How it's built

`tools/build_libs.jai` compiles upstream's sources, without autotools, CMake or Python. It departs from upstream in three places:

- **`os_support.h`:** RNNoise 0.2's `src/vec_neon.h` includes it, but it's in neither the release nor RNNoise's git, so 0.2 doesn't build for ARM64 at all. `tools/include/os_support.h` has the one macro that's used, `OPUS_CLEAR`.
- **A fix:** `rnnoise_model_from_buffer` leaves the model's `file` unset, so `rnnoise_model_free` passes garbage to `fclose`. The build compiles a copy of `denoise.c` that sets it.
- **Names:** every internal name becomes `rnnoise_private_*`, and on Linux and macOS only the API is global, so nothing clashes with Opus or another RNNoise.

**SIMD:** on x64, the archive chooses AVX2 with FMA, SSE4.1 or SSE2 when it runs, as `--enable-x86-rtcd` does, which upstream recommends. ARM64 uses NEON.

**Rounding:** contraction into fused multiply-adds is off (`-ffp-contract=off`, `/fp:precise`), here and in the program that's compared with. Upstream's default build with GCC 16 differs from this by one step in 7 of 94560 samples on AVX2. MSVC lacks the macros that RNNoise looks for, so the script defines them, with `__FMA__` for the AVX2 file. Without that, it would round differently from the other compilers.

**The model:** since 0.2, RNNoise's git has no weights, and `autogen.sh` downloads them. The release was made after that step, so it has them, and the script downloads only the release.

| Download | SHA-256 |
|---|---|
| `rnnoise-0.2.tar.gz`, from GitHub's v0.2 release | `90fce4b00b9ff24c08dbfe31b82ffd43bae383d85c5535676d28b0a2b11c0d37` |
| The model by itself, version `0b50c45`, from media.xiph.org. It isn't used | `4ac81c5c0884ec4bd5907026aaae16209b7b76cd9d7f71af582094a2f98f4b43` |

## How it was checked

**Against upstream's own program,** bit for bit: `tools/oracle.jai` builds `rnnoise_demo` and `dump_weights_blob` with upstream's autotools, and records hashes of their output in `tests/golden/`, for a synthetic voice, tones and a chirp in noise, and noise alone. The built-in model must be the same as `weights_blob.bin`.

- **On x64 the output depends on the processor:** RNNoise begins some steps with `RCPPS`, whose approximate results differ between Intel and AMD. So the files are named for the code and a fingerprint of `RCPPS`: `avx2-45a86427.txt` is AMD's, `avx2-cfdcea0d.txt` is Intel's, and `neon.txt` is for ARM64.
- **In CI,** the `oracle` job builds upstream's program on each Linux and macOS machine and compares there. A missing file is a failure there.
- **The gap:** a machine whose fingerprint has no file skips this comparison and says so, and the run stays green. Upstream has no build for Windows to compare with, so a Windows machine with a new processor compares nothing. Accepting either of the known outputs would hide a real change.

**Quality,** on a synthetic voice in white noise. `tests/quality.jai` has every measurement:

| Voice against noise, before | Must improve by | Measured |
|---:|---:|---:|
| 0 dB | 9 dB | 11.7 to 11.9 dB |
| 5 dB | 6 dB | 7.8 to 8.0 dB |
| 10 dB | 2 dB | 3.4 to 3.5 dB |

Tones and chirps must come out at least 25 dB down (70 to 100 dB measured for tones). Silence stays silent. A voice must be found within its syllables (over 0.9), and not in noise (under 0.05 on average).

**The rest:** blocks of any size give exactly the output of whole frames, a frame later. The delays are found by correlation, without the constants. Upstream's `rnnoise_demo` drops only one frame, so its files are 10 ms late. Models that are damaged, cut short or missing fail with a reason, and one with changed weights gives other output.

**Real speech** needs a recording, so it's skipped in CI. Set `SHERPA_ONNX_MODELS`, or `RNNOISE_SPEECH_WAV` to a WAV of speech at 16 kHz. With LibriSpeech's utterance 1089-134686-0000 (CC BY 4.0), 80% of the frames read as voice, and it came out 7.8 dB better from 5 dB.
