// comb.dsp as a user might change it: "gain" kept, "delay" gone (fixed at 1), a "mix" control added. MIT, jai-libs.
gain = hslider("gain[unit:dB]", 0, -60, 12, 0.01) : dbtolin;
mix = hslider("mix", 1, 0, 1, 0.01);
dbtolin(db) = pow(10, db / 20);
comb = _ <: *(1 - mix), (_ <: _, mem :> *(0.5) : *(mix)) :> *(gain);
process = comb, comb;
