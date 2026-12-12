# Changes to soloud

Only what can break a program or changes what it sounds like, newest first. Versions are those of the packages.

## After e82fd32-1

**Update:** with some settings, e82fd32-1 can crash, hang, or write outside its memory.

**Your program sounds different** if it uses `play_3d` with a distance model or with velocities:

| What | Change |
|---|---|
| Distant sounds | Louder: by 6 dB where the model's gain is a half, and by 20 dB where it's a tenth |
| What comes nearer | Rises in pitch. What goes away falls. It was the other way around |
| Sources that come nearer faster than `set_3d_sound_speed`, 343 units a second | Silent. Before, it was those that went away. Set the speed to suit your units |

**Loops and streams sound different too:** a loop point above 0 now plays just the samples from there on, and WAV, FLAC and MP3 streams loop. `seek` goes by the sound's own time at any play speed ([what's left](README.md#limits)): if you divided the time by the speed to make up for it, take that out.

If you turned a sound up, set a smaller rolloff or negated velocities to make up for the mistakes, take that out.

To get the old sound back:

- **Doppler:** `set_3d_doppler_factor(source, -1)`, or the negative of the factor you use.
- **Gain, `EXPONENTIAL`:** twice the rolloff, which gives the same gain.
- **Gain, `INVERSE` and `LINEAR`:** no setting does it. Multiply the volume you give by the model's gain once more, after each move: `set_volume(voice, volume * gain)`, with the formulas at `Attenuation_Model`.
