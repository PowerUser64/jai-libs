// test: compile_fail("knob has @Param scale=cubic; known scales are linear, log, exp and skew")
// A scale that there isn't.
#import "audio-plugin";
Bad :: struct { knob: float = 1; @Param(min=1,max=8,scale=cubic) }
#run collect_params(Bad);
main :: () {}
