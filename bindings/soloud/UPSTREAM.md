# What's different from SoLoud

What this library changes in SoLoud at commit `e82fd32`. With these changes, SoLoud's own documentation describes what its 3D audio does. For everything else, see [README.md](README.md).

| | SoLoud, and packages up to `e82fd32-1` | This library |
|---|---|---|
| **Gain by distance** | Applied twice. The inverse model at ten times the minimum distance gives 0.01 | Applied once: 0.1, as `overall_volume` says |
| **Doppler** | The wrong way around. A source that comes nearer at a tenth of the speed of sound goes from 1000 Hz to 909 | 1111 Hz coming nearer, 909 going away |
| **`set_3d_distance_delay` with `play_3d_clocked`** | The delay is measured from the origin | From the listener, as with `play_3d` |
| **`LINEAR` with equal limits, or a minimum of 0 and a source at the listener's own place** | Comes out at full level | A gain of 1 |
| **Stability** | Some settings can crash or hang the mixer, or make it write outside its memory | They don't |

[The README's limits](README.md#limits) say what happens with many voices, high speeds, and NaN.
