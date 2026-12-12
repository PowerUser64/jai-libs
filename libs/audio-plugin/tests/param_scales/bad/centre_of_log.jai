// test: compile_fail("knob has centre=, which only scale=skew uses")
// A centre for a scale that doesn't use one.
#import "audio-plugin";
Bad :: struct { knob: float = 1; @Param(min=1,max=8,scale=log,centre=2) }
#run collect_params(Bad);
main :: () {}
