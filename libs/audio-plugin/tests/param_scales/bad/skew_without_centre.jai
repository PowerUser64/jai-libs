// test: compile_fail("knob has scale=skew, which needs centre=")
// A skewed scale with no centre.
#import "audio-plugin";
Bad :: struct { knob: float = 1; @Param(min=0,max=1,scale=skew) }
#run collect_params(Bad);
main :: () {}
