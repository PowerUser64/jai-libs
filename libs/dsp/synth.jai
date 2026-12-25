// Synthesis, effects and utilities: oscillators, noise, delay lines, dynamics, envelopes and voices, modulation
// effects, mixing, crossovers and the ladder filter, sample-format conversion, decibels and denormal control.
// One file per area, loaded here so module.jai needs one line for them all.
#load "oscillator.jai";
#load "noise.jai";
#load "delay.jai";
#load "dynamics.jai"; // Envelope followers, compressor, limiter, gate
#load "envelope.jai"; // ADSR
#load "voices.jai"; // Voice allocation
#load "modulation.jai"; // Chorus, flanger, phaser
#load "mix.jai"; // Pan laws, stereo width, dry/wet
#load "crossover.jai"; // Linkwitz-Riley
#load "ladder.jai"; // Moog-style ladder
#load "convert.jai";
#load "levels.jai";
#load "float_mode.jai";
