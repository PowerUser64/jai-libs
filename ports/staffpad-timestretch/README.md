# staffpad-timestretch

**License: GNU GPL, version 2 or later, unlike nearly all of this repository.** A program that uses this and that you distribute must be under GPL-compatible terms, with its source. Read [what that means](#license) before you import it.

Audacity's high-quality time stretching and pitch shifting, ported to Jai: make audio longer or shorter without changing its pitch, or change its pitch and keep its length, with or without keeping a voice's formants. It's StaffPad's `TimeAndPitch`, from Audacity 3.7.9. It works on whole recordings and on streams.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | **GPL-2.0-or-later, for the whole program that uses it**: [details](#license) |
| **At run time** | Nothing but the C library. There's no C or C++ code to link |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

```jai
#import "Basic";
#import "staffpad-timestretch";

main :: () {
    samples := NewArray(44100, float32);   // Your audio.
    defer array_free(samples);

    slower := stretch(samples, 2.0);                 // Twice as long, at the same pitch.
    defer array_free(slower);

    higher := stretch(samples, 1.0, pitch = 1.5);    // As long as before, a fifth higher.
    defer array_free(higher);
    print("% and % samples\n", slower.count, higher.count);   // 88200 and 44100 samples
}
```

[Install it](#install), save this as `main.jai`, and run:

```sh
jaic main.jai -import_dir path/to/jai-libs/ports -exe main && ./main
```

## Install

You need [Jacket](https://github.com/matteopolak/jacket), an independent compiler for Jai, whose command is `jaic`, and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. Then choose one:

| From | Steps |
|---|---|
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | Compile with `-import_dir path/to/jai-libs/ports` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=staffpad-timestretch&expanded=true) | Unpack it. Compile with `-import_dir` and the folder that holds `staffpad-timestretch/`, or put `staffpad-timestretch/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name staffpad-timestretch --module ports/staffpad-timestretch --min-release-age 0`. Then `jacket run`, or compile with `-import_dir modules/staffpad-timestretch/ports` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

[module.jai](module.jai) documents each of these.

The output lines up with the input, as the latency is taken out.

**Whole recordings:**

| Call | What it does |
|---|---|
| `stretch(samples, ratio, pitch = 1.0, ...)` | Mono. Gives new samples from `context.allocator`, or an error |
| `stretch(left, right, ratio, pitch = 1.0, ...)` | Stereo |
| `output_frames(frames, ratio)` | How many frames that makes: `round(frames * ratio)` |

**Streams,** with a `Stretcher`. It takes blocks of any size, and gives the same samples as `stretch`, bit for bit:

| Call | What it does |
|---|---|
| `init(*s, channels = 1, ratio = 1.0, pitch = 1.0, ...)`, `deinit(*s)` | Sets it up, and frees it. `deinit` is safe twice, and after an `init` that failed |
| `push(*s, left, right)` | Takes input, and says how much. That can be less than you give, when there's output to collect |
| `pull(*s, left, right)` | Gives output. 0 means that it needs input, or after `finish`, that it's done |
| `finish(*s)` | Says that there's no more input |
| `set_ratio(*s, ratio, pitch = 1.0)` | Changes it while it runs |
| `latency_samples(*s)`, `reset(*s)` | Input that's taken before the first output, and a new start |

**Options** of `stretch` and `init`:

| Option | Default | Meaning |
|---|---|---|
| `ratio` | | The change in length: 2 is half speed |
| `pitch` | 1 | A factor for the frequency: 2 is an octave up. From 0.3 to 4. Upstream tested 0.5 to 2, and output far outside that can be noisy |
| `sample_rate` | 44100 | Chooses the window, as Audacity does: 4096 samples at 44.1 kHz, 8192 at 96 kHz |
| `fft_size` | from `sample_rate` | The window itself: a power of two from 32 to 2^20 |
| `preserve_formants` | `false` | Keeps voices natural when the pitch changes. The window is half as long then |
| `reduce_imaging` | `true` | Hides mirror images near the top of the spectrum when the pitch goes down |

`Time_And_Pitch` is StaffPad's own class, for code that's written for it. It leaves the latency in, and checks nothing. `s.core` is the one in a `Stretcher`. [AGREEMENT.md](AGREEMENT.md#names-of-the-original-class) lists its calls.

## Good to know

- **Audio threads:** only `init` and `deinit` allocate, so `push` and `pull` can run there.
- **Compile time:** everything works in `#run` and with `-interp`, about 40 times slower.
- **Unchanged audio:** with `ratio` within a millionth of 1 and `pitch` at 1, the samples are copied.
- **Optimize:** with `-o`, it runs at about 50 to 140 times real time on one core of a fast x64 machine. That's about 60% of the speed of Audacity's C++.

## Limits

- **One or two channels.** Stereo goes through mid and side, so that both stay together.
- **`ratio * pitch`** must be between `4 / fft_size` and `fft_size / 4`: 1/1024 to 1024 with the default window.
- **Sharp sounds** spread over a window, as there's no detector for them. A click's energy lands within 512 samples of where it should.
- **Formant preservation and `reduce_imaging`** work on the mid channel only, and `reset` doesn't start `reduce_imaging`'s random numbers again. Both are upstream's.

## Examples

Run them from this folder, such as `jaic examples/hello.jai -import_dir .. -interp`.

| Example | What it shows |
|---|---|
| [hello](examples/hello.jai) | Stretching and shifting in one call |
| [streaming](examples/streaming.jai) | `push` and `pull`. Build it with `-o` |
| [stretch_wav](examples/stretch_wav.jai) | A program for WAV files: `stretch_wav in.wav out.wav 1.5`. Build it with `-o` |
| [plugin](examples/plugin/README.md) | A real-time pitch shifter as a CLAP, VST3 and Audio Unit plugin |

## Testing

Built with the same `sin`, `cos`, `atan2` and `exp2`, Audacity's own C++ gives the same output bit for bit, in all 60 cases. [AGREEMENT.md](AGREEMENT.md) has the comparison, what differs with other math libraries, and where this port does something else. The tests and examples pass in CI on all five platforms, where the output is the same bits. [MAINTAINING.md](MAINTAINING.md) says how to repeat the comparison.

## License

**GNU General Public License, version 2 or later** ([LICENSE](LICENSE)). [NOTICE](NOTICE) has the attributions, and the BSD-style terms of the FFT, PFFFT. A port keeps its original's license. Audacity as a whole is under the GPL, version 3, and its `LICENSE.txt` says "GPL version 2 or (at your option) any later version" for files without other terms, as StaffPad's are. This is our reading, and not legal advice.

What it means for a program that imports this module:

- **It becomes part of your program,** which is then a combined work.
- **If you distribute the program,** all of it must be offered under GPL-compatible terms, with its complete source, and those who get it have the same rights. You can't ship it as closed source.
- **If you don't distribute it,** and only run it yourself or within your organization, the GPL asks nothing of you.
- **The audio that you process** isn't covered.
- **Using it only in `#run`,** so that none of its code is in the program, looks like running a GPL program as a tool. Ask a lawyer before you rely on that for closed source.
- **Other licenses:** MIT, BSD, zlib and similar code can be combined with it. Apache-2.0 needs version 3 of the GPL, which "or later" allows. Proprietary code can't be.

No other library in this repository uses this one. The [plugin](examples/plugin/README.md) does, so it's under the GPL too.
