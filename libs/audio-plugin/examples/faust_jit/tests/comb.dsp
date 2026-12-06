// A test program for the Faust JIT example: y[n] = g (x[n] + x[n - d]) / 2 on each channel, so
// |H(f)| = g |cos(pi f d / SR)|. MIT, jai-libs.
gain = hslider("gain[unit:dB]", 0, -60, 12, 0.01) : dbtolin;
delay = nentry("delay", 1, 1, 64, 1) : int;
dbtolin(db) = pow(10, db / 20);
comb = _ <: _, @(delay) :> *(0.5 * gain);
process = comb, comb;
