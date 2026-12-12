# Trying Jai Pitch Shift in a DAW

Nobody has done this yet. If you do, please report what happens, with the host and its version, at [jai-libs' issues](https://github.com/PowerUser64/jai-libs/issues). To build the plugin, see [README.md](README.md). Put it into the folder where your host looks for plugins: [audio-plugin](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/audio-plugin) lists them.

| Try | What should happen |
|---|---|
| Load it on an audio track: CLAP or VST3 in Bitwig Studio or REAPER, the Audio Unit in Logic Pro, GarageBand or REAPER | It shows four controls: Semitones, Cents, Preserve Formants and Reduce Imaging |
| With everything at 0, play a drum hit on one track with the plugin and one without, and invert one of them | They cancel completely, if the host's delay compensation is on. If it's off, the plugin's track is 6649 samples late at 44.1 or 48 kHz |
| Look at the latency that the host shows: in REAPER in the FX window's title ("PDC"), in Bitwig in the device's latency readout, in Logic in the Plug-in Manager or the mixer's tooltip | 6649 samples at 44.1 or 48 kHz |
| Play a sine, and set Semitones to 12, then to 7. Put a tuner after it | An octave up, then a fifth |
| Set Semitones to -12, with Reduce Imaging off, then on | Less metallic at the top with it on |
| On a voice, set Semitones to 5, with Preserve Formants off, then on | More natural with it on |
| Automate Cents from -100 to 100 while it plays | It glides without clicks |
| Automate Semitones in steps | Each change comes at its point |
| Switch the project to 96 kHz. Some hosts then need the plugin loaded again | The latency is 13293 samples, and tracks still line up |
| Save the project and open it again | The parameters come back |
