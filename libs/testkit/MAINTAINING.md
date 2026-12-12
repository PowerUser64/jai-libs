# Maintaining testkit

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [libs/testkit in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/testkit). Packages leave out `tools/` and `tests/`.

`jacket test`, from this folder, runs the tests.

## Using it in this repository

Add `../../libs` to `import-path` in the library's `jacket.toml`, and `libs/testkit/**` to the paths of its workflow, so that a change here tests it again.

## Rules

- **Names** must be safe to import plainly beside `Math`, dsp and the bindings. Types begin with `Testkit_`, and measurements with `signal_`.
- **Measurements** are written from their definitions, in `float64`, without an FFT and without code from dsp. So dsp's tests can use them as a second opinion.

## How it was checked

Known values for every helper: steps between floats worked out from their bits, a sine's RMS, a pure delay, an error of known energy, each kind of expected file with one that differs, an update refused in CI, `.npy` files built byte by byte from NumPy's description, and files written by hand.

`tests/failures.jai` has every check fail a test, with `@should_fail` and a word of the message. The word has no space in it, as a note can't have one on the official compiler. A new check gets a test there, and a line in each of the tests that count what was refused.

Each of these mistakes, made on purpose, was caught: each check always passes, says nothing when it fails, or leaves out the caller's message; each `require` does nothing, or goes on; a NaN, an infinity, or an array that's too short or too long passes; a file that differs passes, an update in CI is allowed, the tolerance is measured against the wrong side, a difference in length is missed, a frequency isn't refined, a delay loses its fraction, zero counts as a denormal, and the folder's name isn't copied.
