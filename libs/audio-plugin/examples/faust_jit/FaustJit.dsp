declare name "FaustJit";
declare version "1.0";
declare license "MIT";
declare copyright "jai-libs contributors";

// The default program of the Faust JIT example plugin (libs/audio-plugin/examples/faust_jit): a soft drive, a tone
// control and an output level, on each of two channels. The plugin compiles this when it loads, unless a file named
// FaustJit.dsp sits beside it, which it compiles instead: copy this one there and change it.
//
// Written for jai-libs, MIT-licensed. From Faust's standard library it uses only maths.lib (ma.SR, ma.PI, ma.tanh),
// whose LGPL exception lets code compiled from it take any license.
//
// Each slider becomes a plugin parameter; [scale:log] makes its knob and hosts' automation lanes logarithmic (min above 0),
// as for Tone. [id:n] fixes the parameter's id, so saved projects and automation keep
// finding it when the slider is renamed or moved; without it the id is a hash of the slider's path.

import("stdfaust.lib");

drive = hslider("Drive[unit:dB][id:1]", 0, 0, 36, 0.1) : db2lin : smooth;
tone = hslider("Tone[unit:Hz][scale:log][id:2]", 20000, 200, 20000, 1) : smooth;
level = hslider("Level[unit:dB][id:3]", 0, -36, 12, 0.1) : db2lin : smooth;

db2lin(db) = pow(10, db / 20);

// A one-pole lowpass with its pole at fc Hz: y = (1 - p) x + p y', p = exp(-2 pi fc / SR).
onepole(fc) = *(1 - p) : + ~ *(p) with { p = exp(-2 * ma.PI * fc / ma.SR); };

// Parameter changes glide over a few milliseconds instead of clicking.
smooth = onepole(30);

channel = *(drive) : ma.tanh : /(drive) : onepole(tone) : *(level);

process = channel, channel;
