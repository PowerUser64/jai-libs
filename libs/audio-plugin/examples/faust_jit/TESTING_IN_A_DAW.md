# Trying Faust JIT in a DAW

Nobody has done this yet. If you do, please report what happens, with the host, its version and the platform, at [jai-libs' issues](https://github.com/PowerUser64/jai-libs/issues). To build the plugin, see [README.md](README.md). Where to put it is in [audio-plugin's page on testing in a DAW](../../TESTING_IN_A_DAW.md), with FaustJit in place of Gain. On macOS, run `killall -9 AudioComponentRegistrar` after copying the `.component`, and `auval -v aufx 9z6c Jail` should pass.

| Try | What should happen |
|---|---|
| Add "Jai Faust JIT" from "jai-libs" to an audio track | It shows Drive, Level and Tone. The host's scan takes a few tens of milliseconds longer than for others |
| Set Tone to 1000 Hz, then Drive to 24 dB | Darker, then distorted |
| Automate a control, save the project and open it again | Both work as for other plugins |
| Put a changed `FaustJit.dsp` beside the plugin, for example with `wet = hslider("Wet", 1, 0, 1, 0.01);`, and make the host load it again. In REAPER: "Clear cache/re-scan", then add it again. Don't put it into a macOS bundle, as that breaks its signature | The new control is a parameter |
| In a project that uses it, remove one control from the program and keep another, then open the project | The one that stayed has its value and automation. The other's automation is lost, or shown as missing |
| Break the program, with `process = oops;`, and load it again | It passes the sound through without parameters, and `FaustJit.error.txt` has Faust's message |
| Load two instances, and CLAP and VST3 in one project | They don't disturb each other |
