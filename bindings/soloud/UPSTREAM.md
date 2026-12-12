# What's different from SoLoud

What this library changes in SoLoud at commit `e82fd32`. With these changes, SoLoud's own documentation describes what its 3D audio does. For everything else, see [README.md](README.md).

| | SoLoud, and packages up to `e82fd32-1` | This library |
|---|---|---|
| **Gain by distance** | Applied twice. The inverse model at ten times the minimum distance gives 0.01 | Applied once: 0.1, as `overall_volume` says |
| **Doppler** | The wrong way around. A source that comes nearer at a tenth of the speed of sound goes from 1000 Hz to 909 | 1111 Hz coming nearer, 909 going away |
| **`set_3d_distance_delay` with `play_3d_clocked`** | The delay is measured from the origin | From the listener, as with `play_3d` |
| **`LINEAR` with equal limits, or a minimum of 0 and a source at the listener's own place** | Comes out at full level | A gain of 1 |
| **A loop point above 0** | The loop is garbled, and starts in the wrong place at a play speed other than 1. With the loop point in the middle of a 0.1 s sound, 37% of what comes out is wrong at speed 1 | Plays just what's from the loop point on, at any speed, sample rate and resampler |
| **`seek` at a play speed other than 1**, in a sound that's in memory | Goes to the wrong place. At speed 2, `seek(voice, 1)` at the start goes to 2 s | Goes to the time you give. At speed 1, it's as in SoLoud |
| **Streams that loop or are sought** | WAV, FLAC and MP3 streams don't loop, and Ogg streams are up to a packet off | All go to the frame |
| **Stability** | Some settings can crash or hang the mixer, or make it write outside its memory | They don't |
