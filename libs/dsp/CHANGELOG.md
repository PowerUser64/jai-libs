# Changes to dsp

Only what can break a program, newest first. Versions are those of the packages.

## After 0.2.0

- New types and procedures, which a program that imports dsp sees: `Compressor`, `Limiter`, `Gate`, `Adsr`, `Voice_Allocator`, `Chorus`, `Phaser`, `Panner`, `Dry_Wet`, `Crossover` and `Ladder`, the enums `Dsp_Adsr_Stage`, `Dsp_Adsr_Shape`, `Dsp_Voice_Steal`, `Dsp_Voice_State`, `Dsp_Pan_Law`, `Dsp_Mix_Law` and `Dsp_Ladder_Mode`, the structs `Dsp_Voice` and `Dsp_Voice_Start`, the constants `PHASER_MAX_CHANNELS` and `PHASER_MAX_STAGES`, and `compressor_gain_db`, `compressor_latency`, `limiter_latency`, `pan_gains` and `stereo_width`. Their other procedures are overloads for these types only (`note_on`, `set_mix`, `process_channels` and so on). A program's own declarations of the same names win over dsp's.

- `Complex(T)` is `Dsp_Complex(T)`, also where the type's name is printed and in compile errors. `Complex(T)` still works on Jacket. `Complex32` and `Complex64` are the same as before.
- `design_rbj` gives an error for an infinite `q`, such as `rbj_q_from_bandwidth` gives for 0 octaves. **In 0.2.0 and before, it returns a filter that rings for ever.**
