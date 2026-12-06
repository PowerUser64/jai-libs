# dsp

Signal processing in pure Jai: FFTs, windows, filter design and streaming filters, convolution, spectral analysis and
features, oscillators, delay lines and sample-format conversion. It needs no C library, so it builds anywhere Jacket
does, with only a linker.

**Status: being written.** This folder is the skeleton; each area is added on its own branch and listed here once it
is merged and has passed CI on all five platforms.

## Quick start

```sh
jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello
```

## Design

- One module, `#import "dsp"`, with one file per area. Every exported name is safe to import plainly beside the
  stdlib's `Math` and `Extensions/SIMD` and the other libraries here: types are distinctive (`Fft_Plan`, `Biquad`),
  enums and errors start with `Dsp_`, and free procedures carry a domain word (`fft_forward`, `design_butterworth`).
- Polymorphic over `float32` and `float64`. Filter design is done in `float64`.
- Real-time contract: `init`, `make_*` and one-shot helpers allocate from `context.allocator` and say so; `process` and
  `tick` never allocate, lock or print.
- Tests check closed-form results, and golden data generated once by a maintainer-only Python script (SciPy, NumPy,
  librosa) under `tools/oracle/`. Consumers and CI never need Python.

## License

MIT, as the rest of this repository. Algorithms come from papers and permissively licensed references, credited in
NOTICE. Nothing is taken from GPL or LGPL code.
