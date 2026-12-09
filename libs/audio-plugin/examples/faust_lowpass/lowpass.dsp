// A stereo first-order Butterworth lowpass: Faust's fi.lowpass(1, cutoff), the bilinear transform of
// 1 / (1 + s/wc), prewarped so the response is exactly -3.01 dB at the cutoff.
declare name "lowpass";
import("stdfaust.lib");
cutoff = hslider("cutoff[unit:Hz][scale:log]", 1000, 20, 20000, 1);
process = fi.lowpass(1, cutoff), fi.lowpass(1, cutoff);
