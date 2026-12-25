// dsp: signal processing in pure Jai. FFTs, windows, filter design and streaming filters, convolution, spectral
// analysis and features, oscillators, delay lines and sample-format conversion, for plugins, the audio bindings and
// machine-learning front ends. It needs no C library.
//
// ```jai
// assert(dsp_version() == DSP_VERSION);
// ```
//
// Memory: procedures that allocate say so and use `context.allocator`; `process` and `tick` procedures never
// allocate, lock or print, so they are safe on an audio thread.
//
// The parts of the library are loaded below, one file per area. See README.md for what's in each.

#import "Basic";
#import "Math";

DSP_VERSION :: "0.2.0";

// This library's version, as text. Static.
dsp_version :: () -> string { return DSP_VERSION; } @UseResult

#load "filter_design.jai"; // Loads filter.jai and smooth.jai too
#load "double_double.jai"; // Exact sums and products, private to the module
#load "atan2.jai";      // The angle of a point, private to the module
#load "pow.jai";        // Powers, private to the module
#load "synth.jai";      // oscillators, noise, delays, dynamics, envelopes, voices, effects, mixing, sample formats, decibels, denormals
// dsp-fft: complex numbers, FFTs, windows, the Hilbert transform, convolution, correlation, STFTs and audio features.
#load "complex.jai"; #load "fft.jai"; #load "window.jai"; #load "hilbert.jai"; #load "convolve.jai"; #load "correlate.jai"; #load "spectral.jai"; #load "features.jai"; #load "oversample.jai";
