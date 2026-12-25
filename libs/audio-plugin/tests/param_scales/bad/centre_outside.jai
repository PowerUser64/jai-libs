// test: compile_fail("knob: scale=skew needs centre= strictly between min 0 and max 1")
// A centre outside the range.
#import "audio-plugin";
Bad :: struct { knob: float = 1; @Param(min=0,max=1,centre=3) }
#run collect_params(Bad);
main :: () {}
