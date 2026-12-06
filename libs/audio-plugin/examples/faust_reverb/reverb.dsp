// A stereo reverb: Faust's re.zita_rev1_stereo, after Fons Adriaensen's zita-rev1, an 8-line feedback delay network
// with an allpass diffuser on each line and a decay time set in two bands, mixed with the dry signal.
declare name "reverb";
import("stdfaust.lib");
predelay = hslider("[0]Pre-delay[unit:ms]", 40, 20, 100, 1);             // until the reverberation begins
crossover = hslider("[1]Low crossover[unit:Hz]", 200, 50, 1000, 1);      // between the low and mid decay bands
damping = hslider("[4]HF damping[unit:Hz]", 6000, 1500, 23520, 1);       // where the decay is half the mid band's
low_t60 = hslider("[2]Low decay[unit:s]", 3, 1, 8, 0.1);                  // T60 at 0 Hz
mid_t60 = hslider("[3]Mid decay[unit:s]", 2, 1, 8, 0.1);                  // T60 between the crossover and damping
mix = hslider("[5]Mix[unit:%]", 25, 0, 100, 1) / 100;                     // 0 all dry, 100 all reverberation
// 192000 sizes the delay lines for every sample rate up to 192 kHz.
process = _,_ <: (re.zita_rev1_stereo(predelay, crossover, damping, low_t60, mid_t60, 192000) : *(mix), *(mix)),
                 *(1 - mix), *(1 - mix) :> _,_;
