# Maintaining dsp

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [libs/dsp in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/dsp). Packages leave out `tools/`, `tests/` and `benches/`.

## Commands

Run them from this folder.

| Command | What it does | Needs |
|---|---|---|
| `jacket test` | Runs the tests | Jacket and a linker |
| `jacket bench` | Measures the speed of the filters (`benches/filters.jai`) and of the effects (`benches/blocks.jai`) | The same |
| `jaic tools/check_ebur128.jai -import_dir .. -import_dir ../../bindings -exe .build/check && .build/check` | Compares the K-weighting with libebur128. CI runs this too | The `ebur128` binding's archive |

`tools/bench/` compares the FFTs with PFFFT and pocketfft.

## Rules

- **One module,** with one file per area. Its names must be safe to import plainly beside `Math`, `Extensions/SIMD` and the other libraries here. So types are distinctive (`Fft_Plan`, `Biquad`), enums and errors start with `Dsp_`, and procedures carry a word of their area (`fft_forward`, `design_butterworth`).
- **Sample types:** everything works in `float32` and `float64`. Filter design is done in `float64`.
- **Real time:** `init`, `make_...` and the calls that take a whole signal may allocate, and say so. `process` and `tick` never allocate, lock or print. `tests/realtime.jai` runs each of those paths and counts allocations and temporary storage.
- **Tests** check exact formulas, and data made once by other software. Users and CI never need Python.
- **`libs/audio-plugin`** exports the decibel helpers and the floating-point mode of this library as its own.

## Golden data

Scripts in `tools/oracle/` write it, and print what goes into the other tests.

| Script | Writes | Needs |
|---|---|---|
| `fft_spectral.py` | `tests/golden/fft_spectral.txt` | NumPy, SciPy and librosa. The file in git is from NumPy 2.5, SciPy 1.18 and librosa 1.0 |
| `filters.py` | `tests/golden/filters.jai` | NumPy and SciPy |
| `oversample.py` | Prints the numbers in `tests/oversample.jai` and `tests/automation.jai` | NumPy and SciPy |
| `blocks.py` | `tests/golden/blocks.jai`: the compressor, limiter, chorus, phaser, crossovers and ladder | NumPy and SciPy. The file in git is from NumPy 2.5.5 and SciPy 1.18.1 |
| `atan2.py`, `pow.py` | `atan2.jai`, `pow.jai` and `svf.jai` in `tests/golden/` | Python |
| `poly_blep_aliasing.py` | Prints the saw's aliasing, as a second measurement | Python |

For example:

```sh
uv venv /path/to/venv
VIRTUAL_ENV=/path/to/venv uv pip install numpy scipy librosa
/path/to/venv/bin/python -I tools/oracle/fft_spectral.py tests/golden/fft_spectral.txt
```
