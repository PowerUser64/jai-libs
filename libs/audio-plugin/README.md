# audio-plugin

Audio plugins in Jai: effects, instruments and MIDI effects for DAWs. You write one struct, whose marked fields are the parameters, and a `process` procedure. From that, a build of three lines makes CLAP, VST3, LV2 and, on macOS, Audio Unit plugins, with an editor. No C or C++ is compiled or linked.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | MIT, with notices that go along with a plugin: [details](#license) |
| **At run time** | Linux: the C library, and libX11 for editors. macOS: parts of the system. Windows: the C runtime |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

**Real DAWs are nearly untested.** The plugins pass the formats' validators and load in Bitwig Studio on Linux. [What's known, and what to try](TESTING_IN_A_DAW.md).

## Quick start

`gain.jai`:

```jai
#import "audio-plugin";

Gain :: struct {
    INFO :: Plugin_Info.{id = "org.example.gain", name = "Gain", vendor = "Example", features = .["utility"]};

    gain_db: float = 0; @Param(name=Gain,min=-60,max=24,unit=dB)

    process :: (using gain: *Gain, block: *Process_Block) {
        amplitude := db_to_amplitude(gain_db);
        for channel: 0..block.outputs.count - 1 {
            for i: 0..block.frames - 1  block.outputs[channel][i] = block.inputs[channel][i] * amplitude;
        }
    }
}

#insert #run export_plugin(Gain, .{formats = .[.CLAP, .VST3]});
```

`build.jai`, beside it:

```jai
#import "audio-plugin/build";
#run build_plugin(.{source = "gain.jai", name = "Gain"});
```

```sh
jaic build.jai -import_dir path/to/jai-libs/libs      # writes Gain.clap and Gain.vst3
```

[Install it](#install) first. [examples/gain](examples/gain/gain.jai) is this plugin in full, with every format. [TESTING_IN_A_DAW.md](TESTING_IN_A_DAW.md) says where hosts look for plugins.

## Install

You need [Jacket](https://github.com/matteopolak/jacket), an independent compiler for Jai, whose command is `jaic`, and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. Then choose one:

| From | Steps |
|---|---|
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | Compile with `-import_dir path/to/jai-libs/libs` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=audio-plugin&expanded=true) | Unpack it. Compile with `-import_dir` and the folder that holds `audio-plugin/`, or put `audio-plugin/` into `modules/` beside your program. It needs [audio-unit](https://github.com/PowerUser64/jai-libs/releases?q=audio-unit&expanded=true), [clap](https://github.com/PowerUser64/jai-libs/releases?q=clap&expanded=true), [dsp](https://github.com/PowerUser64/jai-libs/releases?q=dsp&expanded=true), [font](https://github.com/PowerUser64/jai-libs/releases?q=font&expanded=true), [lv2](https://github.com/PowerUser64/jai-libs/releases?q=lv2&expanded=true), [miniaudio](https://github.com/PowerUser64/jai-libs/releases?q=miniaudio&expanded=true) and [vst3](https://github.com/PowerUser64/jai-libs/releases?q=vst3&expanded=true) beside it |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name audio-plugin --module libs/audio-plugin --min-release-age 0`. Then `jacket run`, or compile with `-import_dir modules/audio-plugin/libs` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

The [standalone program](STANDALONE.md) also needs miniaudio's compiled part, and the Faust examples need compiled code: in a clone, `jaic path/to/jai-libs/build.jai -interp -- libs audio-plugin` gets both.

## What a plugin can have

[GUIDE.md](GUIDE.md) describes each of these.

| In the struct | What it's for |
|---|---|
| `INFO :: Plugin_Info.{...}` | The plugin's id, name, vendor, kind and channels. **Don't change `id` after a release:** hosts take it for another plugin then |
| `process` | The sound, between events, so a parameter's change is on its own sample |
| Fields with [`@Param`](GUIDE.md#parameters) | Parameters, with range, unit and [scale](GUIDE.md#parameter-scales), such as `scale=log`. **Renaming a field breaks saved projects.** An `id=` prevents that, but not in LV2, where hosts go by the field's name |
| `@Param_Group` | [Groups and arrays](GUIDE.md#groups-and-arrays), such as the bands of an equalizer |
| `event` | Notes, MIDI, and changes of parameters |
| `activate`, `deactivate`, `setup`, `teardown`, `reset` | When to allocate, free and clear |
| `sidechain_inputs`, in `INFO` | [A second input](GUIDE.md#sidechain), for a compressor's key |
| `latency` | [How late the sound is](GUIDE.md#latency), for hosts to make up for |
| `save_state`, `load_state`, `migrate_state` | [What a project saves](STATE_AND_PRESETS.md) besides parameters, and older projects |
| `PRESETS` | [Factory presets](STATE_AND_PRESETS.md#presets), checked while compiling |
| `editor`, `EDITOR_SIZE`, `EDITOR_LIMITS` | [An editor of your own](EDITORS.md). Without it, there's one with a knob for each parameter |

## What each format does

[FORMATS.md](FORMATS.md) has the details, and what's missing in each.

| | CLAP | VST3 | LV2 | Audio Unit |
|---|:---:|:---:|:---:|:---:|
| Automation on its own sample | ✅ | ✅ | At the start of a block | ✅ |
| Notes and MIDI in | ✅ | ✅ | ✅ | ✅ |
| Notes and MIDI out | ✅ | ✅ | ✅ | ❌ |
| Sidechain | ✅ | ✅ | ✅ | ✅ |
| The host's tempo and position | ✅ | ✅ | ❌ | ✅ |
| Factory presets in the host's list | ✅ | ❌ | ✅ | ✅ |
| The host can resize the editor | Not on macOS without `EDITOR_LIMITS` | Not on macOS without `EDITOR_LIMITS` | ❌ | With `EDITOR_LIMITS` |
| [Bypass](GUIDE.md#bypass), late by the latency, with a fade | ✅ | ✅ | ✅ | By the parameter. The host's `BypassEffect` passes the input straight through, as before |
| [Says when it renders offline](GUIDE.md#offline-rendering) | ✅ | ✅ | ✅ | ❌ |
| [The host's name](GUIDE.md#the-host) | ✅ | ✅ | ❌, LV2 has none | ❌ |
| The host's own slider follows `scale=log` | ❌, as CLAP can't say it | ✅ | ✅, if the host does it | ✅, if the host does it |

In every format, the editor has its own selector for presets, and its knobs follow the scale. VST 2 isn't supported, as Steinberg no longer licenses it.

## Good to know

- **On the audio thread, allocating stops the plugin,** with a message that says what allocated, so that you find it while developing. `audio_allocation_policy` changes that.
- **Threads:** parameters cross between the threads safely. For your own data, use a queue, such as [realtime](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/realtime)'s.
- **A wrong note or preset stops the build,** and the message names the field.
- **A procedure in the struct hides one of the same name elsewhere,** such as dsp's `process` and `reset`: [what to do](GUIDE.md#sample-accurate-events).
- **Meters** are parameters with `readonly`. CLAP hosts don't see them, but the editor shows them.
- **NaN and infinity from a host** never reach your plugin as parameters, velocities or times. Audio isn't checked.
- **A build writes over the files that it names, and deletes no folder.** So an old build's files can stay in a bundle, and [a host may load them](BUILDING.md#building-again).
- **Display scale:** editors follow the host's or the system's, and a right click on the background lets the user choose one, on Linux and Windows. [How it works](EDITORS.md#display-scale).

## Limits

| What | State |
|---|---|
| Plugins in one library | One |
| Sound | 32-bit floats, one layout of at most 32 channels, one main input and output, and a sidechain |
| [Parameter modulation](GUIDE.md#modulation) | CLAP only, and not yet tried in a DAW |
| Note names, VST3's note expression | Not supported |
| Editors | No keyboard, text entry or tooltips. On Linux they use X11, also on a Wayland desktop |
| Building for another system | Not possible: build on each |
| Signing on macOS | A build signs only ad hoc. To give a plugin to others, sign and notarize it yourself, or macOS can refuse to load a downloaded one |
| Live MIDI input in the standalone program | Not supported. It plays MIDI files |
| Bypass | By the core: its fade and delay aren't tried in a DAW yet. Plugins without a `bypass` parameter are bypassed by the host, as before |
| Real DAWs | Only Bitwig Studio on Linux was tried, and only in part |

## Examples

Build them from this folder, such as `jaic examples/gain/build.jai -import_dir ..`. [EXAMPLES.md](EXAMPLES.md) has more on them.

| Example | What it shows |
|---|---|
| [gain](examples/gain/gain.jai) | One parameter |
| [synth](examples/synth/synth.jai) | Voices, and an editor of its own |
| [faust_lowpass](examples/faust_lowpass/lowpass.jai), [faust_reverb](examples/faust_reverb/reverb.jai) | Faust programs, compiled before the plugin is built |
| [faust_jit](examples/faust_jit/README.md) | A Faust program that's compiled when the plugin is loaded |
| [denoise](examples/denoise/README.md) | Another library of this repository in a plugin |

## With the official compiler

On Linux x64, the gain example works as CLAP, VST3 and LV2. A plugin with code from Faust was built, but didn't load there. That's fixed, and the fix is untested there. Editor windows, DAWs, Windows and macOS are untested. [The details](BUILDING.md#the-official-jai-compiler).

## Testing

The tests load the built plugins as a host does, on all five platforms, and compare sound, timing, saved states and editors with values worked out elsewhere. clap-validator, pluginval, Steinberg's validator, the LV2 project's tools and Apple's `auval` check them too. [MAINTAINING.md](MAINTAINING.md) has the details, and how to add a format. [CHANGELOG.md](CHANGELOG.md) lists the changes that can break a program.

## License

audio-plugin is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE). **A plugin that you give to others contains more than that:**

| Part | License | What goes along |
|---|---|---|
| audio-plugin, dsp and font | MIT | Its notice |
| The editor's font, Noto Sans | SIL Open Font License 1.1 | Its text, which the build puts into `<name>-licenses/` beside the plugin |
| CLAP's API | MIT: see [clap](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/clap) | Its notice |
| Steinberg's VST3 C API | BSD-3-Clause: see [vst3](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/vst3) | Its notice |
| The LV2 headers | ISC: see [lv2](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/lv2) | Its notice |

No code of Apple's is in this repository. The validators and the LV2 tools run beside the plugins, and nothing of them is linked. VST is a trademark of Steinberg Media Technologies GmbH. This project isn't affiliated with Steinberg or endorsed by it.

**A plugin with Faust in it has more terms.** Some functions of Faust's library are under the GPL or AGPL: [how to check](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/faust/README.md#license). faust_jit contains libfaust, under the LGPL: see [its page](examples/faust_jit/README.md). What goes along with the lowpass and the reverb is in their `NOTICE` files.
